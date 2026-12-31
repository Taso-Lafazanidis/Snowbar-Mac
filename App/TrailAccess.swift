import SwiftUI

@MainActor @Observable final class TrailAccess {
    var enabled:Bool {
        didSet {
            guard enabled != oldValue else { return }
            if !isolated { UserDefaults.standard.set(enabled,forKey:"trailStatus") }
            reset()
        }
    }
    private(set) var loading=Set<String>()
    private(set) var messages=[String:String]()
    private(set) var reports=[String:[RunReport]]()
    private var next=[String:Date]()
    private var generation=0
    private let isolated:Bool
    private let transport:any Transport
    init(isolated:Bool,transport:any Transport = TrailHTTPS()) {
        self.isolated = isolated
        self.transport = transport
        let defaults = UserDefaults.standard
        enabled = isolated || (defaults.object(forKey:"trailStatus") as? Bool ?? true)
    }

    private func reset() {
        generation += 1
        reports = [:]
        messages = [:]
        loading = []
        next = [:]
    }

    // Runs when a map opens and from its Refresh button. The server shares one copy between everyone.
    func update(_ r:Resort) async {
        let id=r.id
        guard enabled,!loading.contains(id),TrailFeed.covers(id),
              Date()>=next[id,default:.distantPast] else {return}
        let token=generation
        loading.insert(id)
        defer { if token==generation {loading.remove(id)} }
        next[id]=Date().addingTimeInterval(300)
        do {
            let status=try await TrailFeed.load(r,transport:transport)
            guard token==generation else {return}
            reports[id]=status.rows
            messages[id]=status.rows.isEmpty ? "No reports for this mountain.":"Checked "+status.checked.local("h:mm a z",r)
        } catch {
            guard token==generation else {return}
            // Keep the last reports. Each one stops counting six hours after it was observed.
            if case FetchError.response(503)=error {messages[id]="Trail status is paused. Try again later."}
            else {messages[id]="Trail status unavailable. Try again later."}
        }
    }
    #if DEBUG
    func preview(_ resort:Resort,name:String) {
        guard TrailFeed.covers(resort.id) else {return}
        reports[resort.id]=[RunReport(mountain:resort.id,name:name,open:true,groomed:true,last_observed_at:ISO8601DateFormatter().string(from:Date().addingTimeInterval(-1)))]
    }
    #endif
}
