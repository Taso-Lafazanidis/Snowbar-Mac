import SwiftUI
import ServiceManagement

enum BarLabel:String, CaseIterable, Codable {
    case forecast = "Forecast · next 24h", temperature = "Summit temperature", name = "Home resort", icon = "Icon only"
}
enum Theme:String, CaseIterable, Codable {
    case system = "System", light = "Light", dark = "Dark"
    var scheme:ColorScheme? { self == .system ? nil : self == .dark ? .dark:.light }
}
struct Options:Codable {
    var favorites = [Resort]()
    var custom = [Resort]()
    var home:String?
    var last:String?
    var remember = false
    var hover = true
    var delay = 300
    var label = BarLabel.forecast
    var theme = Theme.system
    var metric = false
    var interval = 45
}

// One unreadable entry in a saved list must not discard the others.
private struct Lossy<Value:Decodable>:Decodable {
    let value:Value?
    init(from decoder:Decoder) { value = try? Value(from:decoder) }
}

extension Options {
    // Read each setting on its own. A version that adds, removes or renames one
    // setting keeps the rest, including favorites.
    init(from decoder:Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy:CodingKeys.self)
        func read<T:Decodable>(_ key:CodingKeys,_ fallback:T) -> T {
            (try? c.decodeIfPresent(T.self,forKey:key)) ?? fallback
        }
        favorites = read(.favorites,[Lossy<Resort>]()).compactMap(\.value)
        custom = read(.custom,[Lossy<Resort>]()).compactMap(\.value)
        home = try? c.decodeIfPresent(String.self,forKey:.home)
        last = try? c.decodeIfPresent(String.self,forKey:.last)
        remember = read(.remember,remember)
        hover = read(.hover,hover)
        delay = read(.delay,delay)
        label = read(.label,label)
        theme = read(.theme,theme)
        metric = read(.metric,metric)
        interval = read(.interval,interval)
    }

    // Built-in resorts always come from the current catalog. Saved copies only
    // supply the order, so corrected links and elevations reach existing users.
    mutating func refreshResorts(catalog:[Resort] = Resort.catalog) {
        let builtIn = Dictionary(uniqueKeysWithValues:catalog.map{($0.id,$0)})
        func current(_ list:[Resort]) -> [Resort] {
            var seen = Set<String>()
            return list.map{ builtIn[$0.id] ?? $0 }.filter{ $0.valid && seen.insert($0.id).inserted }
        }
        favorites = current(favorites)
        custom = current(custom).filter{ builtIn[$0.id] == nil }
    }
}

@Observable @MainActor
final class Store {
    var settings:(()->Void)?
    var changed:(()->Void)?
    var pin:(()->Void)?
    private let support = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Snowbar")
    @ObservationIgnored private lazy var disk = DiskCache(file:support.appendingPathComponent("forecasts.json"))
    private let service:ForecastService?
    private var refreshQueue=Set<String>()
    private var retryAfter=[String:Date]()
    private var providerResume=Date.distantPast
    private let isolated:Bool
    let alerts: SnowAlerts
    let trails:TrailAccess
    var options: Options {
        didSet {
            if !isolated, let data = try? JSONEncoder().encode(options) { UserDefaults.standard.set(data,forKey:"preferences.v1") }
            changed?()
        }
    }
    var top = true
    var selected:String?
    private(set) var openCount=0
    var now = Date()
    var loaded = false
    var snapshots = [String:Forecast]()
    var busy = Set<String>()
    var errors = [String:String]()
    var cacheError = false
    var loginMessage:String?
    var login = SMAppService.mainApp.status == .enabled
    var compare = false
    private var revision = 0
    private var epoch = 0
    var demo = false
    var settingsTab = 0
    #if DEBUG
    var inspectMap = false
    var inspectView = 0
    var previewTrail = false
    #endif
    var hover:Bool { options.hover }
    var delay:Int { options.delay }
    var favorites:[Resort] { options.favorites }
    var catalog:[Resort] { Resort.catalog + options.custom }
    var home:Resort? { favorites.first{$0.id == options.home} ?? favorites.first }
    var resort:Resort? { favorites.first{$0.id == selected} ?? home }
    var units:Units { Units(metric:options.metric) }
    var currentKey:String { resort.map { Forecast.key($0,top) } ?? "" }
    var snapshot:Forecast? { snapshots[currentKey] }
    var refreshing:Bool {
        if compare {return favorites.contains{
            let key=Forecast.key($0,true)
            return busy.contains(key) || refreshQueue.contains(key)
        }}
        return busy.contains(currentKey) || refreshQueue.contains(currentKey)
    }
    func manageResorts() {
        settingsTab=0
        settings?()
    }
    func move(_ r:Resort,by offset:Int) {
        guard let i=favorites.firstIndex(where:{$0.id==r.id}),
              favorites.indices.contains(i+offset) else {return}
        options.favorites.swapAt(i,i+offset)
    }
    init(isolated:Bool = false,service:ForecastService? = nil) {
        self.service=service ?? (isolated ? nil:ForecastService())
        self.isolated = isolated
        alerts = SnowAlerts(defaults: isolated ? nil : .standard)
        trails = TrailAccess(isolated:isolated)
        var o = Options()
        if !isolated, let data = UserDefaults.standard.data(forKey:"preferences.v1"),
           let saved = try? JSONDecoder().decode(Options.self,from:data) { o = saved }
        o.refreshResorts()
        options = o
        selected = o.remember ? o.last:o.home
        if isolated { loaded = true; return }
        let token=epoch
        Task {
            let cached = await disk.read()
            if token==epoch { snapshots = Self.usable(cached,for:favorites) }
            loaded = true
            refreshDue()
        }
    }
    var status:(String,String) {
        guard let r = home else { return ("","Choose your home mountain") }
        let forecast = snapshots[Forecast.key(r,true)]
        let age = forecast?.stale(at:now) == true || errors[Forecast.key(r,true)] != nil ? " !":""
        switch options.label {
        case .icon: return ("",r.name)
        case .name: return (r.name, r.name)
        case .forecast:
            let amount = units.snow(forecast?.next(now,24).centimeters)
            return ((amount == "—" ? "" : "+")+amount+age,r.name+" · Summit forecast, next 24 hours: "+amount+(age.isEmpty ? "":", stale"))
        case .temperature:
            let t = units.temp(forecast?.current(now)?.temp)
            let value=t=="—" ? t:t+(units.metric ? "C":"F")
            return (value+age,r.name+" · Modeled summit temperature "+value+(age.isEmpty ? "":", stale"))
        }
    }
    func onOpen() {
        openCount+=1
        if !options.remember { selected = home?.id }
        compare = false
        refreshDue()
    }
    func isFavorite(_ r:Resort) -> Bool { favorites.contains{$0.id==r.id} }
    // Keep a cached forecast when only a name or link changed. A moved resort
    // point or a new elevation needs a new forecast.
    static func usable(_ cached:[String:Forecast],for favorites:[Resort]) -> [String:Forecast] {
        cached.compactMapValues { forecast in
            guard let r=favorites.first(where:{$0.samePoint(as:forecast.resort)}) else {return nil}
            var f=forecast
            f.resort=r
            return f
        }
    }
    func select(_ r:Resort) {
        selected = r.id
        options.last = r.id
        compare = false
        refreshDue()
    }
    func add(_ r:Resort) {
        guard r.valid, !isFavorite(r) else { return }
        if !catalog.contains(where:{$0.id==r.id}) { options.custom.append(r) }
        options.favorites.append(r)
        if options.home == nil { options.home = r.id }
        select(r)
    }
    func remove(_ r:Resort) {
        checkAfter[r.id]=nil
        checkNotes[r.id]=nil
        options.favorites.removeAll { $0.id == r.id }
        if options.home == r.id { options.home = favorites.first?.id }
        if selected == r.id { selected = home?.id; options.last = selected }
        for top in [true,false] {
            let key=Forecast.key(r,top)
            snapshots[key]=nil
            modelAttempts[key]=nil
            errors[key]=nil
            retryAfter[key]=nil
            refreshQueue.remove(key)
        }
        persist()
        compare = false
        changed?()
    }
    func makeHome(_ r:Resort) { options.home = r.id; select(r) }
    func clear() {
        epoch += 1
        modelAttempts.removeAll()
        checkAfter.removeAll()
        checkNotes.removeAll()
        snapshots.removeAll()
        errors.removeAll()
        busy.removeAll()
        retryAfter.removeAll()
        refreshQueue.removeAll()
        if !isolated { URLCache.shared.removeAllCachedResponses() }
        persist()
        changed?()
    }
    func setLogin(_ enable:Bool) {
        Task {
            do {
                if enable { try SMAppService.mainApp.register() } else { try await SMAppService.mainApp.unregister() }
                loginMessage = SMAppService.mainApp.status == .requiresApproval ? "Allow Snowbar in System Settings → Login Items." : nil
            } catch { loginMessage = "Check Login Items in System Settings. Install in Applications first." }
            login = SMAppService.mainApp.status == .enabled
        }
    }
    private var modelAttempts=[String:Date]()

    private func persist() {
        guard !isolated else { return }
        revision += 1
        let v = revision, copy = snapshots
        Task {
            do {
                try await disk.write(copy,revision:v)
                if v==revision {cacheError=false}
            } catch {
                if v==revision {cacheError=true}
            }
        }
    }
    func retryDate(for key:String)->Date? {
        let deadline=max(providerResume,retryAfter[key] ?? .distantPast)
        return deadline>now ? deadline:nil
    }
    func forecastError(for key:String)->String? {
        if let message=errors[key] { return message }
        if now < providerResume && snapshots[key]==nil { return FetchError.cooldown.errorDescription }
        return nil
    }
    func reload() {
        guard let r=resort, service != nil, Date()>=providerResume else {return}
        let keys=compare ? favorites.map{Forecast.key($0,true)} : [Forecast.key(r,top)]
        refreshQueue.formUnion(keys.filter{!busy.contains($0)})
        refreshDue()
    }
    func refreshDue() {
        now=Date()
        changed?()
        fillSlots()
        checkSnow()
        if loaded, !isolated, let service { alerts.poll(self, service: service) }
    }

    private var checking=false
    private var checkAfter=[String:Date]()
    var checkNotes=[String:String]()
    private func checkSnow() {
        guard !isolated,loaded,!checking,busy.isEmpty,now>=providerResume,let service else {return}
        for r in favorites where now>=checkAfter[r.id,default:.distantPast] {
            let key=Forecast.key(r,true)
            guard let snapshot=snapshots[key] else {continue}
            let previous=snapshot.verification
            if let record=previous, record.trials != nil, !record.delayed, (0..<43200).contains(now.timeIntervalSince(record.checked)) {continue}
            let token=epoch
            checking=true
            checkAfter[r.id]=now.addingTimeInterval(3600)
            checkNotes[r.id]="Checking station reports…"
            Task {
                defer {checking=false; checkSnow()}
                do {
                    let result=try await service.verifySnow(r,previous:previous)
                    guard token==epoch,snapshots[key]?.resort==r else {return}
                    if let result {
                        snapshots[key]?.verification=result
                        checkNotes[r.id]=result.delayed ? "Some forecasts unavailable · retrying later":nil
                        persist()
                    } else {
                        checkNotes[r.id]="No recent usable snowfall station within 10 miles."
                        checkAfter[r.id]=Date().addingTimeInterval(43200)
                    }
                } catch {
                    guard token==epoch, favorites.contains(r) else {return}
                    checkNotes[r.id]="Station check unavailable · retrying later"
                    let retry=await service.retryDates(for:key)
                    providerResume=max(providerResume,retry.provider)
                }
            }
            break
        }
    }
    private func fillSlots() {
        guard loaded, let service, let selected=resort, now>=providerResume, busy.count<2 else {return}
        var seen=Set<String>()
        let list=([selected]+[home].compactMap{$0}+favorites).filter{seen.insert($0.id).inserted}
        let firstLevel=compare || top
        // Process explicit refreshes first. Both paths obey the same two-request limit.
        for manual in [true,false] {
            if manual && refreshQueue.isEmpty {continue}
            for r in list {
                for summit in [firstLevel,!firstLevel] {
                    if busy.count>=2 {return}
                    let key=Forecast.key(r,summit)
                    guard !busy.contains(key),refreshQueue.contains(key)==manual else {continue}
                    if manual {refreshQueue.remove(key)}
                    if let retry=retryAfter[key],retry>now {continue}
                    if let f=snapshots[key] {
                        let age=now.timeIntervalSince(f.fetched)
                        if age >= 0 && age < 30 {continue}
                        let needsPair = key==currentKey && !compare && f.pairedModels(at:now)==nil &&
                            now>=modelAttempts[key,default:.distantPast]
                        if !manual && !needsPair && age<Double(options.interval)*60 && !f.stale(at:now) {continue}
                    }
                    request(r,top:summit,service:service)
                }
            }
        }
    }
    private func request(_ r:Resort,top:Bool,service:ForecastService) {
        let key=Forecast.key(r,top)
        let paired = key==currentKey && !compare
        if paired {modelAttempts[key]=now.addingTimeInterval(900)}
        busy.insert(key)
        let token=epoch
        Task {
            // Refill on every outcome, including failures and removed favorites.
            defer {
                if token==epoch {
                    busy.remove(key)
                    refreshDue()
                }
            }
            do {
                var f=try await service.fetch(r,top:top,withModels:paired)
                guard token==epoch, favorites.contains(r) else {return}
                f.record(after:snapshots[key])
                snapshots[key]=f
                errors[key]=nil
                retryAfter[key]=nil
                persist()
            } catch {
                let retry=await service.retryDates(for:key)
                guard token==epoch else {return}
                if retry.provider>Date() {
                    providerResume=max(providerResume,retry.provider)
                    refreshQueue.removeAll()
                }
                guard favorites.contains(r) else {return}
                retryAfter[key]=max(retry.key,Date().addingTimeInterval(1))
                let problem=(error as? FetchError) ?? .offline
                if problem != .cooldown || errors[key]==nil { errors[key]=problem.errorDescription }
            }
        }
    }
}
