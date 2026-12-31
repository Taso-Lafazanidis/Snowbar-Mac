import Foundation

struct Resort: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var region: String
    var latitude, longitude, base, summit: Double
    var zone = "America/New_York"
    var report: String?
    var camera: String?
    var calendar: Calendar {
        var c = Calendar(identifier:.gregorian)
        c.timeZone = TimeZone(identifier:zone) ?? .gmt
        return c
    }
    func elevation(_ top:Bool) -> Double { top ? summit : base }
    func samePoint(as other:Resort) -> Bool {
        id==other.id && latitude==other.latitude && longitude==other.longitude &&
        base==other.base && summit==other.summit && zone==other.zone
    }
    static func web(_ string:String?) -> URL? {
        guard let string, let c = URLComponents(string:string), c.scheme?.lowercased() == "https",
              c.user == nil, c.password == nil, let host = c.host?.lowercased(), host.contains("."),
              !host.hasSuffix(".local"), !host.hasSuffix(".localhost"), host.last?.isLetter == true,
              c.port == nil || c.port == 443 else { return nil }
        return c.url
    }
    var valid: Bool {
        !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && name.count <= 70 &&
        (-90...90).contains(latitude) && (-180...180).contains(longitude) &&
        base >= -500 && summit <= 9000 && summit >= base && TimeZone(identifier:zone) != nil &&
        (report == nil || Self.web(report) != nil) && (camera == nil || Self.web(camera) != nil)
    }
    var epic:EpicMountain? { EpicMountain.byID[id] }
    func matches(_ text:String,epicOnly:Bool)->Bool {
        if epicOnly && epic==nil {return false}
        let suffix=epic.map{" Epic Pass "+$0.code} ?? ""
        let aliases=id=="whistler" ? " Whistler Mountain":""
        let haystack=(name+" "+region+suffix+aliases).replacingOccurrences(of:".",with:"")
        return text.split(whereSeparator:{$0.isWhitespace}).allSatisfy {
            haystack.localizedCaseInsensitiveContains(String($0).replacingOccurrences(of:".",with:""))
        }
    }
    static let catalog:[Resort] = [
        Resort(id:"belleayre", name:"Belleayre", region:"New York, USA", latitude:42.13086, longitude:-74.51154, base:2025*0.3048, summit:3429*0.3048, report:"https://www.belleayre.com/mountain/conditions/",camera:"https://www.belleayre.com/mountain/web-cams/"),
        Resort(id:"hunter", name:"Hunter Mountain", region:"New York, USA", latitude:42.2045, longitude:-74.2107, base:1600*0.3048, summit:3200*0.3048, report:"https://www.huntermtn.com/the-mountain/mountain-conditions/snow-and-weather-report.aspx",camera:"https://www.huntermtn.com/the-mountain/mountain-conditions/mountain-cams.aspx"),
        Resort(id:"killington",name:"Killington",region:"Vermont, USA",latitude:43.625,longitude:-72.797,base:1165*0.3048,summit:4241*0.3048,report:"https://killington.com/mountain-report",camera:"https://killington.com/webcams"),
        Resort(id:"whiteface", name:"Whiteface",region:"New York, USA", latitude:44.3748,longitude:-73.8794,base:1220*0.3048,summit:4867*0.3048,report:"https://whiteface.com/mountain/conditions/",camera:"https://whiteface.com/mountain/webcams/")
    ] + EpicMountain.all.filter{$0.id != "hunter"}.map(\.resort).sorted{$0.name<$1.name}
}

struct Units: Sendable {
    let metric: Bool
    var snowUnit:String { metric ? "cm" : "in" }
    var windUnit:String { metric ? "km/h" : "mph" }
    func amount(_ cm:Double?) -> String {
        guard let cm else { return "—" }
        let x = metric ? cm : cm / 2.54
        if x > 0 && x < 0.1 { return "<0.1" }
        return x.formatted(.number.precision(.fractionLength(0...1)))
    }
    func snow(_ cm:Double?) -> String { cm == nil ? "—" : amount(cm) + " " + snowUnit }
    func temp(_ c: Double?) -> String {
        guard let c else { return "—" }
        return String(Int((metric ? c : c*1.8+32).rounded())) + "°"
    }
    func speed(_ km:Double?) -> String {
        guard let km else { return "—" }
        return String(Int((metric ? km : km/1.609344).rounded())) + " " + windUnit
    }
    func elevation(_ m:Double) -> String { String(Int((metric ? m : m/0.3048).rounded())) + (metric ? " m" : " ft") }
}

struct Hour: Codable, Identifiable, Sendable {
    var id:Date { end }
    let end:Date
    var snow, rain, temp, feels, wind, gust, direction:Double?
    var code:Int?
}

struct Window: Sendable {
    let start, end:Date
    let centimeters:Double?
    let coverage:Double
    let high,low,peakGust:Double?
    var percent:String { "\(Int((min(1,coverage)*100).rounded(.down)))%" }
}

struct Forecast: Codable, Sendable {
    var resort:Resort
    let top:Bool
    let fetched:Date
    let hours:[Hour]
    var history:[SnowReading]? = nil
    var models:SnowModels? = nil
    var verification:SnowVerification? = nil
    var key:String { Self.key(resort,top) }
    static func key(_ resort:Resort,_ top:Bool) -> String { resort.id + (top ? "-summit":"-base") }
    func stale(at now:Date) -> Bool { now.timeIntervalSince(fetched) >= 7200 || fetched > now.addingTimeInterval(60) || current(now) == nil }
    func current(_ now:Date) -> Hour? { hours.last { $0.end <= now && now.timeIntervalSince($0.end) < 3600 } }
    // A value stamped t covers (t - 1h, t]. Prorate just the shared duration.
    func window(_ start:Date,_ end:Date) -> Window {
        var snow = 0.0, seconds = 0.0, temperatures = [Double](), gusts = [Double]()
        for hour in hours {
            let overlap = min(end,hour.end).timeIntervalSince(max(start,hour.end.addingTimeInterval(-3600)))
            if overlap > 0 {
                if let cm = hour.snow { snow += cm * overlap / 3600; seconds += overlap }
                if let gust = hour.gust { gusts.append(gust) }
            }
            if hour.end >= start && hour.end < end, let t = hour.temp { temperatures.append(t) }
        }
        let total = end.timeIntervalSince(start)
        let full = total > 0 && abs(seconds-total)<0.001
        return Window(start:start,end:end,centimeters:full ? snow:nil,coverage:total>0 ? seconds/total:0,high:temperatures.max(),low:temperatures.min(),peakGust:gusts.max())
    }
    func next(_ now:Date,_ n:Int) -> Window { window(now,now.addingTimeInterval(Double(n)*3600)) }
    func days(_ now:Date) -> [Window] {
        let cal = resort.calendar, midnight = resort.calendar.startOfDay(for:now)
        return (0..<7).compactMap { i in
            guard let s = cal.date(byAdding:.day,value:i,to:midnight),
                  let e = cal.date(byAdding:.day,value:1,to:s) else { return nil }
            return window(s,e)
        }
    }
    func night(_ now:Date) -> Window {
        let cal = resort.calendar
        let day = cal.startOfDay(for:now)
        let tomorrow = cal.date(byAdding:.day,value:1,to:day)!
        let six = cal.date(bySettingHour:6,minute:0,second:0,of:day)!
        if now < six { return window(now,six) }
        let evening = cal.date(bySettingHour:18,minute:0,second:0,of:day)!
        return window(max(now,evening),cal.date(bySettingHour:6,minute:0,second:0,of:tomorrow)!)
    }
    func summary(_ now:Date, _ u:Units) -> String {
        let w = next(now,24)
        guard let snow = w.centimeters else { return "Next 24h snow unavailable · \(w.percent) coverage" }
        let prefix = snow == 0 ? "No snowfall forecast" : "\(u.snow(snow)) of snow forecast"
        return prefix + " in 24h" + (w.peakGust.map { " · gusts to " + u.speed($0) } ?? "")
    }
}

extension Date {
    func local(_ format:String, _ resort:Resort) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier:"en_US_POSIX")
        f.timeZone = resort.calendar.timeZone
        f.dateFormat = format
        return f.string(from:self)
    }
}

struct SnowReading: Codable, Sendable {
    let fetched: Date
    let totals: [Date:Double]
}

struct SnowModels: Codable, Sendable {
    static let names = ["GFS","ECMWF","ICON"]
    let fetched: Date
    let totals: [Date:[String:Double]]

    func usable(_ now:Date) -> Bool {
        (0..<14400).contains(now.timeIntervalSince(fetched))
    }

    static func mean(_ values:[Double]) -> Double? {
        guard values.count>=2 else {return nil}
        return values.reduce(0,+)/Double(values.count)
    }

    // All amounts in cm. Require both absolute and relative disagreement.
    static func disagreement(_ values:[Double],best:Double?) -> Bool {
        guard let avg=mean(values),let best else {return false}
        return abs(best-avg) >= max(1.27,0.4*max(best,avg))
    }

    static func confidence(_ values:[Double],best:Double?,lead:Int) -> String {
        guard let best,let avg=mean(values),let low=values.min(),let high=values.max() else {return "Unavailable"}
        let spread=high-low
        if disagreement(values,best:best) || lead>=5 || spread>max(5.08,high*0.6) {return "Low"}
        if lead<=2 && values.count==3 && spread<=max(1.27,high*0.2)
            && abs(best-avg)<=max(0.635,0.2*max(best,avg)) {return "High"}
        return "Moderate"
    }
}

extension Forecast {
    func pairedModels(at now:Date) -> SnowModels? {
        guard let models,models.fetched==fetched,models.usable(now),!stale(at:now) else {return nil}
        return models
    }

    var reading: SnowReading {
        var totals=[Date:Double]()
        for day in days(fetched) { totals[day.start]=day.centimeters }
        return SnowReading(fetched:fetched,totals:totals)
    }

    mutating func record(after previous:Forecast?) {
        let prior = previous?.resort == resort && previous?.top == top ? previous : nil
        verification=prior?.verification
        var entries=prior?.history ?? prior.map { [$0.reading] } ?? []
        let cutoff=fetched.addingTimeInterval(-7*86400)
        entries.removeAll { $0.fetched < cutoff || $0.fetched >= fetched }
        // Keep the latest snapshot per hour, including the initial cached baseline.
        if entries.count > 1, let last=entries.last,
           floor(last.fetched.timeIntervalSince1970/3600) == floor(fetched.timeIntervalSince1970/3600) {
            entries.removeLast()
        }
        entries.append(reading)
        history=Array(entries.suffix(170))
    }
}
