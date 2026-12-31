import Foundation

// Regressions that would hurt people updating from an earlier version.
actor HostStub:Transport {
    private var seen=[String]()
    let weather:Data
    init(weather:Data) { self.weather=weather }
    func load(_ url:URL) async throws -> Response {
        seen.append(url.host ?? "")
        return url.host == "api.open-meteo.com" ? Response(data:weather,status:200) : Response(data:Data(),status:429,delay:3600)
    }
    func count(_ host:String) -> Int { seen.filter{$0==host}.count }
}

actor TrailStub:Transport {
    private(set) var urls=[URL]()
    private var replies:[Response]
    init(_ replies:[Response]) { self.replies=replies }
    func load(_ url:URL) async throws -> Response { urls.append(url);return replies.removeFirst() }
}

@MainActor private func trailServerChecks() async throws {
    let hunter=Resort.catalog.first{$0.id=="hunter"}!
    let custom=Resort.catalog[0].id=="hunter" ? Resort.catalog[1]:Resort.catalog[0]
    func body(_ resort:String,_ trails:String="[{\"name\":\"Belt Parkway\",\"open\":true,\"groomed\":null,\"last_observed_at\":null}]") -> Data {
        Data("{\"resort\":\"\(resort)\",\"checked_at\":\"2026-12-31T15:00:00.000Z\",\"trails\":\(trails)}".utf8)
    }
    let good=TrailStub([Response(data:body("hunter"),status:200)])
    let status=try await TrailFeed.load(hunter,transport:good)
    try expect(await good.urls==[URL(string:"https://trails.tasobuilds.com/v1/trails/hunter")!],"trail request carries only the mountain name")
    try expect(status.rows.count==1 && status.rows[0].open==true && status.rows[0].groomed==nil && status.rows[0].mountain=="hunter","server rows keep unknown flags")
    for data in [body(custom.id),Data("<html>".utf8),Data("{}".utf8)] {
        var rejected=false
        do { _=try await TrailFeed.load(hunter,transport:TrailStub([Response(data:data,status:200)])) } catch { rejected=true }
        try expect(rejected,"wrong mountain or malformed trail reply rejected")
    }
    let open=Resort.catalog
    let a=open[0],b=open[1]
    let stub=TrailStub([Response(data:body(a.id),status:200),Response(data:Data(),status:503)])
    let access=TrailAccess(isolated:true,transport:stub)
    await access.update(a)
    await access.update(a)
    try expect(await stub.urls.count==1 && access.reports[a.id]?.count==1,"reopening a map does not ask again within five minutes")
    await access.update(b)
    try expect(access.reports[b.id]==nil && access.messages[b.id]?.contains("paused")==true && access.loading.isEmpty,"paused server explains itself")
    access.enabled=false
    await access.update(a)
    try expect(await stub.urls.count==2 && access.reports.isEmpty,"turning trail status off clears it and stops requests")
}

@MainActor func releaseChecks() async throws {
    try await trailServerChecks()
    func decode(_ object:[String:Any]) throws -> Options {
        try JSONDecoder().decode(Options.self,from:JSONSerialization.data(withJSONObject:object))
    }
    var options=Options()
    options.favorites=[r,Resort.catalog[0]]
    options.home=r.id
    options.metric=true
    let saved=try JSONSerialization.jsonObject(with:JSONEncoder().encode(options)) as! [String:Any]
    for field in saved.keys.sorted() where field != "favorites" {
        var older=saved
        older[field]=nil
        try expect(try decode(older).favorites.map(\.id)==options.favorites.map(\.id),"favorites survive settings without "+field)
    }
    var changed=saved
    changed["label"]="Reported · last 24h"
    changed["theme"]="Midnight"
    changed["futureSetting"]=["a":1]
    let read=try decode(changed)
    try expect(read.label == .forecast && read.theme == .system && read.metric && read.home==r.id && read.favorites.count==2,
               "removed and unknown choices fall back alone")
    var damaged=saved
    damaged["favorites"]=[["id":"broken"],(saved["favorites"] as! [Any])[0]]
    try expect(try decode(damaged).favorites.map(\.id)==[r.id],"one damaged favorite does not remove the others")

    var old=r
    old.report="https://example.org/old"
    var custom=r
    custom.id="my-hill"
    options.favorites=[old,custom,r]
    options.custom=[custom,old]
    options.refreshResorts()
    try expect(options.favorites==[r,custom] && options.custom==[custom],"saved favorites pick up catalog corrections without duplicates")
    let store=Store(isolated:true)
    store.add(r)
    store.add(old)
    try expect(store.favorites==[r] && store.options.custom.isEmpty,"the same mountain cannot be added twice")

    var cached=fixture()
    cached.resort=old
    let kept=Store.usable([cached.key:cached],for:[r])
    try expect(kept[cached.key]?.resort==r,"a corrected link keeps the forecast and its history")
    var moved=r
    moved.summit+=100
    try expect(Store.usable([cached.key:cached],for:[moved]).isEmpty,"a corrected elevation drops the old forecast")

    let domain="SnowbarTests."+UUID().uuidString
    let prefs=UserDefaults(suiteName:domain)!
    defer { prefs.removePersistentDomain(forName:domain) }
    prefs.set(Data(#"{"enabled":true,"tiers":[]}"#.utf8),forKey:"snowAlerts.v1")
    let alerts=SnowAlerts(defaults:prefs)
    try expect(alerts.enabled && alerts.tiers==SnowTier.defaults,"unreadable alert levels keep alerts switched on")

    // A busy station service must not pause forecasts, and must not be retried early.
    let stub=HostStub(weather:try payload())
    let service=ForecastService(transport:stub,clock:{Date(timeIntervalSince1970:1797085800)})
    for _ in 0..<2 {
        do { _=try await service.stationReports(r,preferred:nil); throw TestFailure(message:"station limit") } catch is FetchError {}
    }
    try expect(await stub.count("data.rcc-acis.org")==1,"station rate limit is respected")
    _=try await service.fetch(r,top:true)
    let pause=await service.retryDates(for:"other").provider
    try expect(await stub.count("api.open-meteo.com")==1 && pause == .distantPast,"station rate limit leaves forecasts running")
}
