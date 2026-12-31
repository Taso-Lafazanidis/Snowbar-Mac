import Foundation

enum FetchError:Error,Equatable,LocalizedError {
    case invalid, offline, response(Int), cooldown
    var errorDescription:String? {
        switch self {
        case .invalid: "Unexpected forecast data"
        case .offline: "Network unavailable"
        case .response(let code): "Open-Meteo HTTP \(code)"
        case .cooldown: "Refresh paused · retry later"
        }
    }
}
struct Response:Sendable {
    let data:Data
    let status:Int
    var delay:TimeInterval? = nil
}
protocol Transport:Sendable { func load(_ url:URL) async throws -> Response }
struct HTTPS:Transport {
    func load(_ url:URL) async throws -> Response {
        try await ForecastBudget.shared.reserve(url)
        let request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:20)
        let (data,response) = try await URLSession.shared.data(for:request)
        guard let http = response as? HTTPURLResponse, http.url?.host == url.host, http.url?.scheme == "https" else { throw FetchError.invalid }
        let retry = http.value(forHTTPHeaderField:"Retry-After")
        let f = DateFormatter()
        f.locale = Locale(identifier:"en_US_POSIX")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
        let delay = retry.flatMap { Double($0) ?? f.date(from:$0)?.timeIntervalSinceNow }
        return Response(data:data,status:http.statusCode,delay:delay)
    }
}

enum OpenMeteo {
    static let fields = ["temperature_2m","apparent_temperature","snowfall","rain","wind_speed_10m","wind_gusts_10m","wind_direction_10m","weather_code"]
    static let units = ["°C","°C","cm","mm","km/h","km/h","°","wmo code"]
    static func url(_ resort:Resort,_ top:Bool) -> URL {
        var c = URLComponents(string:"https://api.open-meteo.com/v1/forecast")!
        let args = ["latitude":String(resort.latitude),"longitude":String(resort.longitude),
                    "elevation":String(resort.elevation(top).rounded()),"timezone":"GMT","timeformat":"unixtime",
                    "past_days":"1","forecast_days":"9","hourly":fields.joined(separator:","),
                    "wind_speed_unit":"kmh","temperature_unit":"celsius","precipitation_unit":"mm"]
        c.queryItems = args.sorted{$0.key < $1.key}.map { URLQueryItem(name:$0.key,value:$0.value) }
        return c.url!
    }
    struct Payload:Decodable {
        let hourly_units:[String:String]
        let hourly:[String:[Double?]]
        let utc_offset_seconds:Int
    }
    static func parse(_ data:Data,resort:Resort,top:Bool,now:Date) throws -> Forecast {
        guard let p = try? JSONDecoder().decode(Payload.self,from:data),
              p.utc_offset_seconds == 0, p.hourly_units["time"] == "unixtime",
              let times = p.hourly["time"], (1...480).contains(times.count) else { throw FetchError.invalid }
        let combined = p.hourly["snowfall_best_match"] != nil
        let keys = combined ? fields.map { $0+"_best_match" }:fields
        for (field,unit) in zip(keys,units) {
            guard p.hourly_units[field]?.lowercased() == unit.lowercased(), p.hourly[field]?.count == times.count else { throw FetchError.invalid }
        }
        var rows = [Hour]()
        for (i,time) in times.enumerated() {
            guard let t = time, t.truncatingRemainder(dividingBy:3600)==0, abs(t-now.timeIntervalSince1970)<20*86400 else { throw FetchError.invalid }
            let end = Date(timeIntervalSince1970:t)
            if let last = rows.last, last.end >= end { throw FetchError.invalid }
            func value(_ n:Int,_ range:ClosedRange<Double>) throws -> Double? {
                guard let v = p.hourly[keys[n]]?[i] else { return nil }
                guard range.contains(v) else { throw FetchError.invalid }
                return v
            }
            rows.append(try Hour(end:end,snow:value(2,0...2000),rain:value(3,0...5000),temp:value(0,-150...100),feels:value(1,-200...150),wind:value(4,0...1000),gust:value(5,0...1000),direction:value(6,0...360),code:value(7,0...99).map(Int.init)))
        }
        guard rows.contains(where:{$0.end > now && ($0.snow != nil || $0.temp != nil)}) else { throw FetchError.invalid }
        var forecast=Forecast(resort:resort,top:top,fetched:now,hours:rows)
        if combined {
            forecast.models=try? parseModels(data,resort:resort,top:top,now:now)
        }
        return forecast
    }
}

actor ForecastService {
    let transport:any Transport
    let clock:@Sendable () -> Date
    private var active = [String:Task<Forecast,Error>]()
    private var cooldown = [String:Date]()
    private var failures = [String:Int]()
    private var limitedUntil = Date.distantPast
    // Snow station hosts. Their limits never pause weather forecasts.
    private var stationLimits = [String:Date]()
    private var nextRequest = Date.distantPast
    init(transport:any Transport = HTTPS(),clock:@Sendable @escaping () -> Date = Date.init) { self.transport=transport; self.clock=clock }
    // Let the queue skip blocked keys instead of occupying both workers on retries.
    func retryDates(for key:String) -> (key:Date,provider:Date) {
        (cooldown[key] ?? .distantPast,limitedUntil)
    }
    func fetch(_ resort:Resort,top:Bool,withModels:Bool=false) async throws -> Forecast {
        try Task.checkCancellation()
        let key = Forecast.key(resort,top)
        if let work = active[key] { return try await work.value }
        let now = clock()
        guard now >= limitedUntil, now >= cooldown[key,default:.distantPast] else { throw FetchError.cooldown }
        let delay = max(0,nextRequest.timeIntervalSince(now))
        nextRequest = now.addingTimeInterval(delay+0.45)
        let task = Task<Forecast,Error> {
            if delay>0 { try await Task.sleep(for:.seconds(delay)) }
            guard clock() >= limitedUntil else { throw FetchError.cooldown }
            let result = try await transport.load(withModels ? OpenMeteo.modelURL(resort,top):OpenMeteo.url(resort,top))
            try Task.checkCancellation()
            if result.status == 429 || result.delay != nil {
                limitedUntil = max(limitedUntil,clock().addingTimeInterval(max(60,result.delay ?? 120)))
            }
            guard result.status == 200 else { throw FetchError.response(result.status) }
            return try OpenMeteo.parse(result.data,resort:resort,top:top,now:clock())
        }
        active[key] = task
        defer { active[key] = nil }
        do {
            let snapshot = try await task.value
            failures[key] = 0
            cooldown[key] = clock().addingTimeInterval(30)
            return snapshot
        } catch {
            if error as? FetchError == .cooldown {limitedUntil=max(limitedUntil,clock().addingTimeInterval(60))}
            // One disconnected Mac affects every favorite. Avoid walking the
            // whole catalog until the next minute check or a later wake.
            if (error as? URLError)?.code == .notConnectedToInternet {
                limitedUntil=max(limitedUntil,clock().addingTimeInterval(60))
            }
            failures[key,default:0] += 1
            cooldown[key] = clock().addingTimeInterval(min(1800,30*pow(2,Double(failures[key] ?? 1))) + Double.random(in:0...8))
            throw error
        }
    }
}

actor DiskCache {
    let file:URL
    private var version = -1
    init(file:URL) { self.file = file }
    func read() -> [String:Forecast] {
        guard let data = try? Data(contentsOf:file), let result = try? JSONDecoder().decode([String:Forecast].self,from:data) else { return [:] }
        return result.filter { $0.key == $0.value.key && $0.value.resort.valid }
    }
    func write(_ values:[String:Forecast], revision:Int) throws {
        guard revision > version else { return }
        version = revision
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONEncoder().encode(values).write(to:file, options:.atomic)
    }
}

extension OpenMeteo {
    static let modelIDs=["gfs_global","ecmwf_ifs025","icon_global"]
    static func modelURL(_ resort:Resort,_ top:Bool) -> URL {
        var c=URLComponents(url:url(resort,top),resolvingAgainstBaseURL:false)!
        c.queryItems?.append(URLQueryItem(name:"models",value:(["best_match"]+modelIDs).joined(separator:",")))
        return c.url!
    }

    static func parseModels(_ data:Data,resort:Resort,top:Bool,now:Date) throws -> SnowModels {
        guard let p=try? JSONDecoder().decode(Payload.self,from:data),
              p.utc_offset_seconds==0, p.hourly_units["time"]=="unixtime",
              let times=p.hourly["time"], (1...480).contains(times.count) else { throw FetchError.invalid }
        var ends=[Date]()
        for time in times {
            guard let t=time, t.truncatingRemainder(dividingBy:3600)==0,
                  abs(t-now.timeIntervalSince1970)<20*86400,
                  t > (ends.last?.timeIntervalSince1970 ?? 0) else { throw FetchError.invalid }
            ends.append(Date(timeIntervalSince1970:t))
        }
        var totals=[Date:[String:Double]]()
        for (name,id) in zip(SnowModels.names,modelIDs) {
            let field="snowfall_"+id
            guard p.hourly_units[field]=="cm", let values=p.hourly[field],values.count==ends.count else {continue}
            let hours=zip(ends,values).map { end,value in
                Hour(end:end,snow:value.flatMap { (0...2000).contains($0) ? $0:nil })
            }
            let forecast=Forecast(resort:resort,top:top,fetched:now,hours:hours)
            for (date,cm) in forecast.reading.totals { totals[date,default:[:]][name]=cm }
        }
        guard !totals.isEmpty else { throw FetchError.invalid }
        return SnowModels(fetched:now,totals:totals)
    }
}

extension ForecastService {
    private static func isWeather(_ url:URL) -> Bool { url.host?.hasSuffix("open-meteo.com") == true }
    private func limit(for url:URL) -> Date {
        Self.isWeather(url) ? limitedUntil : stationLimits[url.host ?? "",default:.distantPast]
    }
    private func verificationData(_ url:URL) async throws -> Data {
        guard clock()>=limit(for:url) else {throw FetchError.cooldown}
        let wait=max(0,nextRequest.timeIntervalSince(clock()))
        nextRequest=clock().addingTimeInterval(wait+0.6)
        if wait>0 {try await Task.sleep(for:.seconds(wait))}
        guard clock()>=limit(for:url) else {throw FetchError.cooldown}
        let result=try await transport.load(url)
        if result.status==429 {
            let until=clock().addingTimeInterval(max(120,result.delay ?? 900))
            if Self.isWeather(url) {limitedUntil=max(limitedUntil,until)}
            else {stationLimits[url.host ?? ""]=max(limit(for:url),until)}
        }
        guard result.status==200 else {throw FetchError.response(result.status)}
        return result.data
    }

    // Daily observations can arrive before the historical verification window closes.
    func stationReports(_ r: Resort, preferred: String?) async throws -> SnowCheck.Reports? {
        let today = r.calendar.startOfDay(for: clock())
        let first = r.calendar.date(byAdding: .day, value: -30, to: today)!
        let data = try await verificationData(SnowCheck.observationURL(r, first: first, last: today))
        return try SnowCheck.reports(data, r, first: first, preferred: preferred)
    }

    func verifySnow(_ r:Resort,previous:SnowVerification?) async throws -> SnowVerification? {
        let now=clock(),cal=r.calendar
        let today=cal.startOfDay(for:now)
        let first=cal.date(byAdding:.day,value:-30,to:today)!
        let last=cal.date(byAdding:.day,value:-1,to:today)!
        let data=try await verificationData(SnowCheck.observationURL(r,first:first,last:last))
        guard let reports=try SnowCheck.reports(data,r,first:first,preferred:previous?.station.id) else {return nil}
        let station=reports.station
        var record=SnowVerification(station:station,checked:now)
        if let old=previous,old.station.id==station.id,old.station.hour==station.hour {
            record=old
        }
        record.checked=now
        record.delayed=false
        let cutoff=now.addingTimeInterval(-180*86400)
        record.actual=record.actual.filter{$0.key>=cutoff && $0.key<=first}
        record.actual.merge(reports.amounts){_,new in new}
        record.archived=record.archived.filter{$0.key>=cutoff}
        record.saved=record.saved.filter{$0.key>=cutoff}
        record.issued=record.issued.filter{$0.key>=cutoff}
        record.trials=(record.trials ?? []).filter{$0.end>=cutoff}
        // Reuse one keyless station request for all three time horizons.
        var targets=[Date:Int]()
        for offset in 0...6 {
            guard let midnight=cal.date(byAdding:.day,value:offset,to:today),
                  let start=cal.date(byAdding:.hour,value:station.hour,to:midnight),
                  cal.component(.hour,from:start)==station.hour%24,
                  let end=cal.date(byAdding:.day,value:1,to:start),end.timeIntervalSince(start)==86400 else {continue}
            let lead=Int(ceil(end.timeIntervalSince(now)/86400))-1
            guard SmartTrial.leads.contains(lead) else {continue}
            let exists=record.trials?.contains{$0.end==end && $0.lead==lead} ?? false
            if !exists || (lead==1 && record.saved[end]==nil) {targets[end]=lead}
        }
        if !targets.isEmpty {
            do {
                let live=try await verificationData(SnowCheck.forecastURL(station,archive:false,first:first,last:last))
                let batch=try SnowCheck.totals(live,ends:Array(targets.keys),archive:false)
                let stamp=clock()
                for (end,lead) in targets {
                    guard let row=batch[end],stamp<end.addingTimeInterval(-86400*Double(lead)) else {continue}
                    record.saveTrial(end:end,issued:stamp,lead:lead,row:row)
                    if lead==1 && record.saved[end]==nil {
                        let original=row.filter{SnowVerification.names.contains($0.key)}
                        if original.count==4 {
                            record.saved[end]=original
                            record.issued[end]=stamp
                        } else {record.delayed=true}
                    }
                }
            } catch {record.delayed=true}
        }
        let missing=reports.amounts.keys.filter{record.archived[$0]==nil}
        if let begin=missing.min(),let end=missing.max() {
            do {
                let raw=try await verificationData(SnowCheck.forecastURL(station,archive:true,first:begin,last:end))
                let rows=try SnowCheck.totals(raw,ends:missing,archive:true)
                for (date,row) in rows where SnowVerification.archive.allSatisfy({row[$0] != nil}) {
                    record.archived[date]=row
                }
            } catch {record.delayed=true}
        }
        return record
    }
}

// Keep headroom for weighted requests, retries and other users on the same IP.
// Include the entire oldest minute in each rolling window. 31 * 8000 < 300000.
actor ForecastBudget {
    static let shared=ForecastBudget()
    private static let key="forecast.units.byMinute.v1"
    private var buckets:[Int:Int]
    private let persistent:Bool
    init(persistent:Bool=true) {
        self.persistent=persistent
        if persistent,let data=UserDefaults.standard.data(forKey:Self.key),
           let saved=try? JSONDecoder().decode([Int:Int].self,from:data) {
            buckets=saved
        } else { buckets=[:] }
    }

    static func units(_ url:URL) -> Int {
        if url.host=="previous-runs-api.open-meteo.com" { return 4 }
        guard url.host=="api.open-meteo.com" else {return 0}
        let items=URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
        func count(_ name:String)->Int {
            items.first{$0.name==name}?.value?.split(separator:",").count ?? 1
        }
        let models=count("models")
        return max(models,(count("hourly")*models+9)/10)
    }

    func reserve(_ url:URL,at now:Date=Date()) throws {
        let units=Self.units(url)
        guard units>0 else {return}
        let minute=Int(now.timeIntervalSince1970/60)
        buckets=buckets.filter{$0.key>=minute-1440}
        var short=0,hour=0,day=0
        for (bucket,n) in buckets {
            if bucket>=minute-1 {short+=n}
            if bucket>=minute-60 {hour+=n}
            day+=n
        }
        guard short+units<=450,hour+units<=4000,day+units<=8000 else {throw FetchError.cooldown}
        buckets[minute,default:0]+=units
        if persistent {UserDefaults.standard.set(try JSONEncoder().encode(buckets),forKey:Self.key)}
    }
}
