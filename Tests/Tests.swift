import Foundation

struct TestFailure:Error { let message:String }
func expect(_ condition:Bool, _ message:String) throws {
    if !condition { throw TestFailure(message:message) }
    print("PASS",message)
}
func iso(_ s:String) -> Date { ISO8601DateFormatter().date(from:s)! }
func close(_ a:Double?,_ b:Double) -> Bool { abs((a ?? -.infinity)-b) < 0.00001 }

let now = iso("2026-12-12T14:30:00Z")
let r = Resort.catalog[1]
func fixture(_ from:Date = now, amount:Double? = 1) -> Forecast {
    let t = floor(from.timeIntervalSince1970/3600)*3600
    let rows = (-24...200).map { n in
        Hour(end:Date(timeIntervalSince1970:t+Double(n)*3600),snow:amount,rain:2,temp:0,feels:-2,wind:20,gust:30)
    }
    return Forecast(resort:r,top:true,fetched:from,hours:rows)
}
func payload(_ override:String = "") throws -> Data {
    var fields = [String:Any]()
    var units = [String:String]()
    fields["time"] = [1797084000,1797087600,1797091200]
    units["time"] = "unixtime"
    for (field,u) in zip(OpenMeteo.fields,OpenMeteo.units) {
        fields[field] = [0,1,2]
        units[field] = u
    }
    switch override {
    case "unit": units["snowfall"] = "mm"
    case "negative": fields["snowfall"] = [0,-1,3]
    case "short": fields["wind_gusts_10m"] = [3]
    case "duplicate": fields["time"] = [1797084000,1797084000,1797091200]
    case "missing": fields["snowfall"] = [0,NSNull(),1] as [Any]
    default: break
    }
    return try JSONSerialization.data(withJSONObject:["hourly_units":units,"hourly":fields,"utc_offset_seconds":0])
}
actor Stub:Transport {
    let result:Response
    var calls = 0
    init(_ code:Int,_ data:Data) { result = Response(data:data,status:code) }
    func load(_ url:URL) async throws -> Response {
        calls += 1
        try await Task.sleep(for:.milliseconds(25))
        if result.status == -1 { throw URLError(.timedOut) }
        if result.status == -2 { throw URLError(.notConnectedToInternet) }
        return result
    }
}

// A bad location must not prevent the remaining favorites from receiving data.
private actor MixedForecasts:Transport {
    let data:Data
    var calls=[URL]()
    init() throws {
        let start=floor(Date().timeIntervalSince1970/3600)*3600
        var sample=try JSONSerialization.jsonObject(with:payload()) as! [String:Any]
        var rows=sample["hourly"] as! [String:Any]
        rows["time"]=[start-3600,start,start+3600]
        sample["hourly"]=rows
        data=try JSONSerialization.data(withJSONObject:sample)
    }
    func load(_ url:URL) async throws->Response {
        calls.append(url)
        let lat=URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first{$0.name=="latitude"}?.value
        return Response(data:data,status:lat==String(r.latitude) ? 400:200)
    }
}

@MainActor private func queueChecks() async throws {
    func finish(_ store:Store) async throws {
        for _ in 0..<500 {
            if store.busy.isEmpty {return}
            if store.busy.count>2 {throw TestFailure(message:"more than two requests queued")}
            try await Task.sleep(for:.milliseconds(20))
        }
        throw TestFailure(message:"forecast queue did not settle")
    }
    let transport=try MixedForecasts()
    let store=Store(isolated:true,service:ForecastService(transport:transport))
    let second=Resort.catalog[0], last=Resort.catalog[2]
    store.options.favorites=[r,second,last]
    store.refreshDue()
    store.select(last)
    store.reload()
    try expect(store.busy.count==2,"manual refresh respects both occupied forecast slots")
    try await finish(store)
    let calls=await transport.calls
    try expect(calls.count==6 && store.errors.count==2 && store.snapshots.count==4,"failed summit and base do not starve other resorts")
    try expect(calls[2]==OpenMeteo.modelURL(last,true),"manually requested selection is next in line")
    store.refreshDue()
    try expect(store.busy.isEmpty,"backoff skips failed keys without tying up workers")
    store.remove(r)
    try expect(store.errors.isEmpty && store.snapshots.count==4,"removing resort clears only its own errors")
    let limited=Stub(429,Data())
    let paused=Store(isolated:true,service:ForecastService(transport:limited))
    paused.options.favorites=[r,second,last]
    paused.refreshDue()
    try await finish(paused)
    paused.select(last)
    try expect(await limited.calls==1 && paused.busy.isEmpty && paused.forecastError(for:paused.currentKey) != nil,"provider pause covers later favorites and prevents endless loading")
    try expect(paused.retryDate(for:paused.currentKey) != nil && !paused.refreshing,"rate limit gives a retry time instead of a stuck spinner")
    let offline=Stub(-2,Data())
    let disconnected=Store(isolated:true,service:ForecastService(transport:offline))
    disconnected.options.favorites=[r,second,last]
    disconnected.snapshots[Forecast.key(r,true)]=fixture(Date().addingTimeInterval(-7500))
    disconnected.refreshDue()
    try await finish(disconnected)
    try expect(await offline.calls==1 && disconnected.snapshot != nil && disconnected.status.0.hasSuffix(" !"),"offline Mac retains stale forecast and pauses the remaining requests")
    let removed=Store(isolated:true,service:ForecastService(transport:try MixedForecasts()))
    removed.options.favorites=[r,second]
    removed.refreshDue()
    removed.remove(r)
    try await finish(removed)
    try expect(removed.errors.isEmpty && removed.snapshots.count==2 && removed.resort==second,"removing an in-flight resort does not restore errors or stall the remaining favorite")
    let stale=Store(isolated:true,service:ForecastService(transport:try MixedForecasts()))
    stale.options.favorites=[second]
    stale.refreshDue()
    stale.clear()
    try await Task.sleep(for:.milliseconds(600))
    try expect(stale.busy.isEmpty && stale.snapshots.isEmpty && stale.errors.isEmpty,"clearing cache rejects in-flight results")
    let compare=Store(isolated:true,service:ForecastService(transport:try MixedForecasts()))
    compare.options.favorites=[second,last]
    let old=Date().addingTimeInterval(-90)
    for resort in compare.favorites {
        for summit in [true,false] {
            let value=Forecast(resort:resort,top:summit,fetched:old,hours:fixture(old).hours)
            compare.snapshots[value.key]=value
        }
    }
    compare.top=false
    compare.compare=true
    compare.reload()
    try await finish(compare)
    try expect(compare.favorites.allSatisfy{compare.snapshots[Forecast.key($0,true)]!.fetched>old && compare.snapshots[Forecast.key($0,false)]!.fetched==old},"compare refresh targets all summit forecasts only")
}

@MainActor func alertChecks() throws {
    let station = SnowStation(id:"1",name:"Station A",lat:42,lon:-74,meters:600,km:4,hour:7)
    func check(_ inches: Double, age: Double = 1, sent: Date? = nil, tiers: [SnowTier] = SnowTier.defaults, metric: Bool = false) -> SnowAlert? {
        SnowAlert((station,[now:inches*2.54]),resort:r,tiers:tiers,units:Units(metric:metric),now:now.addingTimeInterval(age),lastSent:sent)
    }
    try expect(check(0) == nil && check(0.99) == nil, "trace and below-minimum readings stay silent")
    for (value,title) in [(1.0,"Little sprinkles"),(3.0,"Fresh snow"),(6.0,"POW DAY"),(11.99,"POW DAY"),(12.0,"IT’S DUMPING"),(30.0,"IT’S DUMPING")] {
        try expect(check(value)?.title.hasPrefix(title) == true, "alert at \(value) inches")
    }
    try expect(check(9,age:-1) == nil && check(9,age:86400) == nil, "ignore future and stale observations")
    try expect(check(12,sent:now) == nil && check(12,sent:now.addingTimeInterval(60)) == nil, "ignore duplicate, revised and older reports")
    let dry = SnowAlert((station,[now:0,now.addingTimeInterval(-3600):25.4]),resort:r,tiers:SnowTier.defaults,units:Units(metric:false),now:now,lastSent:nil)
    try expect(dry == nil, "do not fall back to older snow when latest reading is dry")
    var levels = SnowTier.defaults
    levels[0] = SnowTier(cm:1.27,message:"Ride {resort}")
    try expect(check(0.5,tiers:levels)?.title == "Ride " + r.name, "fractional thresholds and title customization")
    try expect(check(10,metric:true)?.body.contains("25.4 cm") == true && check(10)?.body.contains("Station A") == true, "station attribution and unit conversion")
    let domain = "SnowbarTests." + UUID().uuidString
    let prefs = UserDefaults(suiteName:domain)!
    defer { prefs.removePersistentDomain(forName:domain) }
    let alerts = SnowAlerts(defaults:prefs)
    try expect(!alerts.enabled, "alerts default off")
    let sample = levels[0].testRequest(resort:"Hunter", units:Units(metric:false))
    try expect(sample.content.title == "Test · Ride Hunter" && sample.content.body.hasPrefix("0.5 in"), "preview labels a custom level and uses the selected units")
    try expect(sample.trigger == nil && sample.identifier.hasPrefix("snowbar.preview."), "preview is immediate and separate from real reports")
    let metricTest = alerts.tiers[2].testRequest(resort:"Hunter", units:Units(metric:true))
    try expect(metricTest.content.body.contains("15.2 cm") && metricTest.content.title.contains("POW DAY"), "metric preview uses the selected level")
    try expect(!alerts.enabled && alerts.tiers == SnowTier.defaults, "preview keeps automatic alerts and saved settings unchanged")
    alerts.save(levels)
    try expect(SnowAlerts(defaults:prefs).tiers == levels, "custom levels survive relaunch")
    levels[1].cm = levels[0].cm
    try expect(!SnowTier.valid(levels), "equal limits rejected")
    levels[1] = SnowTier(cm:5,message:"  ")
    try expect(!SnowTier.valid(levels), "empty titles rejected")
}

@main struct Tests {
 static func main() async throws {
    try alertChecks()
    try await releaseChecks()
    try verificationChecks()
    try smartChecks()
    try snowModelChecks()
    try await syncChecks()
    try mapChecks()
    try await queueChecks()
    let us = Units(metric:false), metric = Units(metric:true)
    try expect(us.amount(2.54)=="1" && metric.amount(1)=="1","snow conversion")
    try expect(us.speed(16.09344) == "10 mph" && us.temp(0)=="32°" && metric.temp(-5)=="-5°","wind and temperature")
    try expect(us.snow(nil) == "—" && us.snow(0) == "0 in" && us.snow(0.02) == "<0.1 in","nil, zero and trace")
    try expect(Resort.catalog.allSatisfy(\.valid) && us.elevation(r.summit) == "3200 ft","catalog validation")
    try expect(["http://example.org","https://u:p@example.org","https://localhost","https://127.0.0.1","file:///tmp/x"].allSatisfy{Resort.web($0)==nil},"reject unsafe imports")
    var bad = r
    bad.latitude = 91
    try expect(!bad.valid,"reject bad latitude")
    var state = PanelState.closed
    state.enter()
    try expect(state == .hoverOpen,"hover")
    state.leave()
    try expect(state == .closed,"exit")
    state.enter(); state.click(); state.leave()
    try expect(state == .pinned,"pin survives pointer leaving")
    state.click()
    try expect(state == .closed,"click closes pinned")
    let f = fixture()
    try expect(close(f.next(now,24).centimeters,24) && close(f.next(now,72).centimeters,72),"rolling full coverage")
    var h = f.hours
    h[24].snow = 999
    h[25].snow = 2
    h[49].snow = 4
    func changed(_ rows:[Hour]) -> Forecast { Forecast(resort:r,top:true,fetched:now,hours:rows) }
    try expect(close(changed(h).next(now,24).centimeters,26),"exclude prior hour and prorate both boundaries")
    h[31].snow = nil
    let w = changed(h).next(now,24)
    try expect(w.centimeters == nil && close(w.coverage,23.0/24),"partial window unavailable")
    h.remove(at:31)
    try expect(changed(h).next(now,24).centimeters == nil,"time gap")
    try expect(close(f.night(now).centimeters,12),"6pm to 6am local")
    let early = iso("2026-12-12T09:30:00Z")
    try expect(close(f.night(early).centimeters,1.5),"remaining night")
    for (date,count) in [("2026-03-08T08:00:00Z",23.0),("2026-11-01T08:00:00Z",25.0)] {
        let t = iso(date), days = fixture(t).days(t)
        try expect(close(days[0].centimeters,count) && close(days[1].centimeters,24),"local DST day \(count)")
    }
    try expect(!f.stale(at:now.addingTimeInterval(7199)) && f.stale(at:now.addingTimeInterval(7200)),"stale threshold")
    try expect(f.current(now.addingTimeInterval(900000)) == nil && f.next(now.addingTimeInterval(900000),24).centimeters == nil,"expired cache never rolls forward")
    try expect(fixture(amount:nil).summary(now,metric).contains("unavailable") && fixture(amount:0).summary(now,metric).contains("No snowfall forecast"),"summary distinguishes unknown from zero")
    let data = try payload()
    let value = try OpenMeteo.parse(payload("missing"),resort:r,top:true,now:now)
    try expect(value.hours[1].snow == nil && value.hours[0].snow == 0,"null hourly value")
    for type in ["unit","negative","short","duplicate","invalid JSON"] {
        do {
            _ = try OpenMeteo.parse(type == "invalid JSON" ? Data() : payload(type),resort:r,top:true,now:now)
            throw TestFailure(message:type)
        } catch FetchError.invalid { print("PASS reject",type) }
    }
    let stub = Stub(200,data), service = ForecastService(transport:stub,clock:{now})
    async let a = service.fetch(r,top:true)
    async let b = service.fetch(r,top:true)
    _ = try await (a,b)
    try expect(await stub.calls == 1,"coalesce concurrent requests")
    do { _ = try await service.fetch(r,top:true); throw TestFailure(message:"cooldown") }
    catch FetchError.cooldown { print("PASS cooldown") }
    for status in [304,429,500,-1] {
        let bad = Stub(status,data), srv = ForecastService(transport:bad,clock:{now})
        do { _ = try await srv.fetch(r,top:true); throw TestFailure(message:"error expected") }
        catch FetchError.response(let code) { try expect(status==code,"fail closed HTTP \(status)") }
        catch let err as URLError { try expect(err.code == .timedOut,"timeout") }
        do { _ = try await srv.fetch(r,top:status != 429); throw TestFailure(message:"no backoff") }
        catch FetchError.cooldown { print("PASS backoff",status) }
    }
    let cancelled = Task { try await Task.sleep(for:.milliseconds(100)); return try await service.fetch(r,top:false) }
    cancelled.cancel()
    do { _ = try await cancelled.value; throw TestFailure(message:"cancellation") } catch is CancellationError { print("PASS cancellation") }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:url) }
    let cache = DiskCache(file:url)
    try await cache.write([f.key:f],revision:2)
    try await cache.write([:],revision:1)
    try expect(await cache.read()[f.key]?.hours.count == f.hours.count,"disk round trip and stale-write protection")
    try Data("corrupt".utf8).write(to:url)
    try expect(await cache.read().isEmpty,"corrupt cache")
    let model = Store(isolated:true)
    model.add(r); model.add(Resort.catalog[0]); model.makeHome(r)
    try expect(model.favorites.count == 2 && model.home == r,"set home")
    model.snapshots[f.key] = f
    model.now = now
    model.snapshots[f.key] = fixture(amount:0)
    try expect(model.status.0 == "+0 in" && model.status.1.contains("next 24 hours"),"zero snowfall menu and forecast tooltip")
    model.snapshots[f.key] = f
    try expect(model.status.0 == "+" + model.units.snow(24),"positive snow menu without prefix")
    model.options.metric = true
    try expect(model.status.0 == "+24 cm","metric snowfall menu")
    model.snapshots.removeAll()
    try expect(model.status.0 == "—","missing snow menu has no plus")
    model.snapshots[f.key] = f
    model.options.metric = false
    model.options.label = .temperature
    try expect(model.status.0=="32°F","temperature menu labels Fahrenheit")
    model.options.metric=true
    try expect(model.status.0=="0°C","temperature menu labels Celsius")
    model.options.metric=false
    model.settingsTab=3
    model.manageResorts()
    try expect(model.settingsTab==0,"plus returns to Mountains after trail settings")
    model.move(r,by:1)
    model.move(r,by:1)
    try expect(model.favorites.last==r && model.home==r,"reorder uses current position without moving past end")
    let decoded = try JSONDecoder().decode(Options.self,from:JSONEncoder().encode(model.options))
    try expect(decoded.favorites == model.favorites && decoded.home==r.id,"preferences round trip")
    model.remove(r)
    try expect(model.home == Resort.catalog[0] && model.resort == model.home,"remove and reassign")
 }
}

func snowModelChecks() throws {
    let original=fixture()
    var latest=fixture(now.addingTimeInterval(86400),amount:2)
    latest.record(after:original)
    let date=latest.days(latest.fetched)[0].start
    try expect(latest.history?.count==2 && latest.history?.first?.totals[date]==24 && latest.history?.last?.totals[date]==48,"compare identical resort dates across midnight and bootstrap prior cache")
    let times=original.hours.map{$0.end.timeIntervalSince1970}
    var hourly=["time":times.map(Optional.some)]
    var units=["time":"unixtime"]
    for id in OpenMeteo.modelIDs {
        hourly["snowfall_"+id]=times.map{_ in 1.0}
        units["snowfall_"+id]="cm"
    }
    hourly["snowfall_icon_global"]![24]=nil
    let data=try JSONEncoder().encode(hourly)
    let raw=try JSONSerialization.data(withJSONObject:["hourly":try JSONSerialization.jsonObject(with:data),"hourly_units":units,"utc_offset_seconds":0])
    let models=try OpenMeteo.parseModels(raw,resort:r,top:true,now:now)
    let today=original.days(now)[0].start
    try expect(models.totals[today]?.count==2 && models.totals[today]?["ICON"]==nil && models.totals[today]?["ECMWF"]==24,"exclude incomplete model only for affected date")
    try expect(models.totals[date]?.count==3 && !models.usable(now.addingTimeInterval(14400)),"three complete models and model expiry")
    try expect(SnowModels.confidence([0],best:1,lead:0)=="Unavailable" && SnowModels.confidence([0,0],best:1,lead:1)=="Moderate","no single-model confidence or high partial confidence")
    try expect(SnowModels.confidence([1,1,1],best:1,lead:1)=="High" && SnowModels.confidence([0,0,15],best:1,lead:1)=="Low" && SnowModels.confidence([0,0,0],best:1,lead:5)=="Low","agreement and lead caps")
    latest.models=models
    let saved=try JSONDecoder().decode(Forecast.self,from:JSONEncoder().encode(latest))
    try expect(saved.history?.count==2 && saved.models?.totals==models.totals,"persist model totals and history")
    var next=fixture(now.addingTimeInterval(10*86400))
    next.record(after:saved)
    try expect(next.history?.count==1,"expire old history")
    let url=OpenMeteo.modelURL(r,true).absoluteString
    try expect(url.contains("api.open-meteo.com/v1/forecast?") && url.contains("models=best_match") && !url.contains("apikey"),"free synchronized model request")
}

func verificationChecks() throws {
    let hunter=Resort.catalog.first{$0.id=="hunter"}!
    let first=iso("2026-12-01T05:00:00Z")
    let input=Data("""
    {"data":[{"meta":{"name":"A","uid":71,"elev":1800,"ll":[-74.21,42.21]},"data":[[["1.0",7," "]],[["M",0,"M"]],[["0.0",7,"T"]],[["3.0",7,"Q"]],[["0.0",7," "]]]}]}
    """.utf8)
    guard let reports=try SnowCheck.reports(input,hunter,first:first,preferred:nil) else {throw TestFailure(message:"missing test station")}
    let end=first.addingTimeInterval(7*3600)
    let alert = SnowAlert(reports,resort:hunter,tiers:SnowTier.defaults,units:Units(metric:false),now:end,lastSent:nil)
    try expect(alert?.title == "Little sprinkles near Hunter Mountain" && alert?.body.contains("1 in · 24h ending Dec 1, 7 AM") == true, "station reading generates a dated notification")
    try expect(reports.amounts.count==3 && reports.amounts[end]==2.54,"ACIS matches local cutoff, converts inches and excludes missing and flagged days")
    let none=try SnowCheck.reports(input,Resort.catalog.first{$0.id=="stowe"}!,first:first,preferred:nil)
    try expect(none==nil,"reject distant measurements")
    let bc=Data("""
    {"features":[{"properties":{"CLIMATE_IDENTIFIER":"1108906","TOTAL_SNOW":14,"SNOW_ON_GROUND":200,"LOCAL_YEAR":2026,"LOCAL_MONTH":12,"LOCAL_DAY":2}},{"properties":{"CLIMATE_IDENTIFIER":"1108906","TOTAL_SNOW":null,"SNOW_ON_GROUND":210,"LOCAL_YEAR":2026,"LOCAL_MONTH":12,"LOCAL_DAY":3}}]}
    """.utf8)
    let whistler=Resort.catalog.first{$0.id=="whistler"}!
    let canadian=try SnowCheck.reports(bc,whistler,first:first,preferred:nil)
    try expect(canadian?.amounts.count==1 && canadian?.amounts.values.first==14,"Roundhouse new snowfall only, never snow depth")
    if let canadian, let cutoff = canadian.amounts.keys.first {
        let daily = SnowAlert(canadian,resort:whistler,tiers:SnowTier.defaults,units:Units(metric:true),now:cutoff,lastSent:nil)
        try expect(daily?.body.contains("14 cm · Daily total · Dec 2") == true, "Roundhouse shows the report day without inventing an observation time")
    }
    let times=(0...24).map{end.timeIntervalSince1970-Double(24-$0)*3600}
    var cm=[Double?](repeating:1,count:25)
    cm[0]=100
    var partial=cm
    partial[10]=nil
    let body:[String:Any]=["utc_offset_seconds":0,"hourly_units":["time":"unixtime","snowfall_gfs_global":"cm","snowfall_icon_global":"cm"],"hourly":["time":times,"snowfall_gfs_global":cm,"snowfall_icon_global":partial] as [String:Any]]
    let totals=try SnowCheck.totals(JSONSerialization.data(withJSONObject:body),ends:[end],archive:false)
    try expect(totals[end]==["GFS":24],"exclude first boundary, include last, reject partial hours")
    var record=SnowVerification(station:reports.station,checked:now)
    record.actual=reports.amounts
    for (day,_) in reports.amounts {
        record.archived[day]=["Best Match":0,"GFS":1,"ICON":2]
    }
    record.saved=record.archived
    try expect(record.scores(live:true,snowOnly:false).days.isEmpty,"never rank incomplete four-model days")
    record.saved[end]?["ECMWF"]=2.54
    let scores=record.scores(live:true,snowOnly:false)
    try expect(scores.days==[end] && scores.errors.first?.name=="ECMWF" && scores.errors.first?.cm==0,"four models ranked over identical measured periods")
    let archive=record.scores(live:false,snowOnly:false)
    try expect(archive.days.count==3 && close(archive.errors.first?.cm,2.54/3),"archive mean absolute error includes dry days")
    try expect(record.scores(live:false,snowOnly:true).errors.first?.name=="ICON","snowy days filter reranks against the same subset")
    var old=fixture()
    old.verification=record
    var updated=fixture(now.addingTimeInterval(3600))
    updated.record(after:old)
    let decoded=try JSONDecoder().decode(Forecast.self,from:JSONEncoder().encode(updated))
    try expect(decoded.verification?.actual==reports.amounts && decoded.verification?.saved==record.saved,"retain measured days and predictions across refresh and disk cache")
}

func smartChecks() throws {
    let station=SnowStation(id:"one",name:"Test",lat:42,lon:-74,meters:500,km:2,hour:7)
    var record=SnowVerification(station:station,checked:now)
    let row=["Best Match":0.0,"ICON":3.0,"GFS":6.0]
    let day=86400.0
    let end=now.addingTimeInterval(1.5*day)
    record.saveTrial(end:end,issued:now,lead:1,row:row)
    let first=record.trials!.first!
    try expect(first.smart==3 && first.equal==3 && first.samples==0,"smart starts equal with no local observations")
    record.saveTrial(end:end,issued:now,lead:1,row:["Best Match":100,"GFS":100,"ICON":100])
    record.saveTrial(end:end,issued:end,lead:1,row:row)
    try expect(record.trials?.count==1 && record.trials?.first?.baseline==0,"freeze each issued forecast once")
    record.actual[end]=0
    let soon=now.addingTimeInterval(2*day)
    record.saveTrial(end:end.addingTimeInterval(2*day),issued:soon,lead:1,row:row)
    try expect(record.trials?.last?.samples==0,"hold back recent measurements for publication delay")
    let later=now.addingTimeInterval(4*day)
    record.saveTrial(end:end.addingTimeInterval(4*day),issued:later,lead:1,row:row)
    let trained=record.trials!.last!
    try expect(trained.samples==1 && trained.smart<3 && trained.smart>0,"lower past error earns greater weight")
    record.saveTrial(end:end.addingTimeInterval(6*day),issued:later,lead:3,row:row)
    try expect(record.trials?.last?.samples==0,"training isolated by lead")
    record.saveTrial(end:end.addingTimeInterval(8*day),issued:later,lead:5,row:["Best Match":1,"GEM":1])
    try expect(record.trials?.count==4,"insufficient models do not create a trial")
    record.actual[trained.end]=1
    let scores=record.smartScores(lead:1,snowOnly:true)
    try expect(scores.days==[trained.end] && scores.errors.map(\.name)==["Best Match","Equal","Smart"] && scores.errors.first?.cm==1,"same observed days for all three scores")
    let cached=try JSONDecoder().decode(SnowVerification.self,from:JSONEncoder().encode(record))
    try expect(cached.trials?.count==4 && cached.trials?[2].smart==trained.smart,"persist original predictions without retraining")
    let url=SnowCheck.forecastURL(station,archive:false,first:now,last:end).absoluteString
    try expect(url.contains("gem_global") && url.contains("api.open-meteo.com") && !url.contains("apikey"),"additional model uses free station request")
}

func syncChecks() async throws {
    let estimates=[0.7,0.7,0.4].map{$0*2.54}
    try expect(close(SnowModels.mean(estimates),0.6*2.54) && SnowModels.confidence(estimates,best:1.5*2.54,lead:1)=="Low","Mon 21 example shows 0.6 inches and low confidence against 1.5")
    try expect(SnowModels.confidence(estimates,best:0.6*2.54,lead:1)=="High","closely matching Best Match retains high agreement")
    try expect(SnowModels.confidence(estimates,best:nil,lead:1)=="Unavailable" && SnowModels.mean([0])==nil,"missing comparison inputs hide rating and single-model mean")
    try expect(SnowModels.confidence([0,0,0],best:0.1,lead:0)=="High","trace versus zero does not create a large disagreement")
    let source=fixture()
    let times=source.hours.map{$0.end.timeIntervalSince1970}
    var hourly=["time":times]
    var units=["time":"unixtime"]
    for (field,unit) in zip(OpenMeteo.fields,OpenMeteo.units) {
        hourly[field+"_best_match"]=times.map{_ in 1.0}
        units[field+"_best_match"]=unit
    }
    for key in OpenMeteo.modelIDs {
        hourly["snowfall_"+key]=times.map{_ in 0.5}
        units["snowfall_"+key]="cm"
    }
    let raw=try JSONSerialization.data(withJSONObject:["hourly":hourly,"hourly_units":units,"utc_offset_seconds":0])
    let stub=Stub(200,raw)
    let svc=ForecastService(transport:stub,clock:{now})
    var snapshot=try await svc.fetch(r,top:true,withModels:true)
    snapshot.record(after:fixture(now.addingTimeInterval(-3600)))
    let day=snapshot.days(now)[1]
    try expect(await stub.calls==1 && snapshot.pairedModels(at:now)?.totals[day.start]?["GFS"]==12 && day.centimeters==24,"one response pairs both independent totals and survives history update")
    var fresh=fixture(now.addingTimeInterval(60))
    fresh.models=snapshot.models
    try expect(fresh.pairedModels(at:fresh.fetched)==nil,"older cached models cannot appear beside a newer chart")
    fresh.record(after:snapshot)
    var background=fixture()
    background.record(after:snapshot)
    try expect(background.models==nil,"background refresh cannot carry a previous comparison")
    let budget=ForecastBudget(persistent:false)
    let url=OpenMeteo.modelURL(r,true)
    try expect(ForecastBudget.units(url)==4 && ForecastBudget.units(OpenMeteo.url(r,true))==1,"charge for combined weather fields")
    for _ in 0..<112 {try await budget.reserve(url,at:now)}
    do {try await budget.reserve(url,at:now);throw TestFailure(message:"minute cap")} catch FetchError.cooldown {}
    try await budget.reserve(url,at:now.addingTimeInterval(120))
    try expect(true,"minute guard pauses early and recovers")
    let hourGuard=ForecastBudget(persistent:false)
    for i in 0..<2000 {
        let t=now.addingTimeInterval(Double(i/1000)*7200 + Double(i%1000/100)*120)
        try await hourGuard.reserve(url,at:t)
        if i==999 {
            do {try await hourGuard.reserve(url,at:t.addingTimeInterval(120));throw TestFailure(message:"hour cap")} catch FetchError.cooldown {}
        }
    }
    do {try await hourGuard.reserve(url,at:now.addingTimeInterval(16000));throw TestFailure(message:"day cap")} catch FetchError.cooldown {}
    try await hourGuard.reserve(url,at:now.addingTimeInterval(86520))
    try expect(true,"hourly and daily caps stop manual bursts and recover after expiry")
}
