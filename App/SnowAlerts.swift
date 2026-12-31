import Foundation
import Observation
import UserNotifications

struct SnowTier: Codable, Equatable {
    var cm: Double
    var message: String

    static let defaults = [
        SnowTier(cm: 2.54, message: "Little sprinkles near {resort}"),
        SnowTier(cm: 7.62, message: "Fresh snow near {resort}"),
        SnowTier(cm: 15.24, message: "POW DAY · {resort}"),
        SnowTier(cm: 30.48, message: "IT’S DUMPING · {resort}")
    ]

    static func valid(_ tiers: [SnowTier]) -> Bool {
        tiers.count == defaults.count && tiers.allSatisfy {
            $0.cm.isFinite && $0.cm > 0 && !$0.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } && zip(tiers, tiers.dropFirst()).allSatisfy { $0.cm < $1.cm }
    }

    func testRequest(resort: String, units: Units) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "Test · " + title(resort)
        content.body = units.snow(cm) + " · Sample 24h snowfall\nPreview only · No station reading"
        content.sound = .default
        return UNNotificationRequest(identifier: "snowbar.preview." + UUID().uuidString, content: content, trigger: nil)
    }

    func title(_ resort: String) -> String {
        message.contains("{resort}") ? message.replacingOccurrences(of: "{resort}", with: resort) : message + " · " + resort
    }
}

struct SnowAlert {
    let end: Date
    let title, body: String

    init?(_ reports: SnowCheck.Reports, resort: Resort, tiers: [SnowTier], units: Units,
          now: Date, lastSent: Date?) {
        guard let end = reports.amounts.keys.filter({ $0 <= now }).max(),
              now.timeIntervalSince(end) < 86400, end > (lastSent ?? .distantPast),
              let cm = reports.amounts[end], cm.isFinite, cm > 0, SnowTier.valid(tiers),
              let tier = tiers.last(where: { cm + 1e-9 >= $0.cm }) else { return nil }
        self.end = end
        title = tier.title(resort.name)
        let station = reports.station
        let distance = units.metric ? station.km : station.km / 1.609344
        let away = distance.formatted(.number.precision(.fractionLength(1))) + (units.metric ? " km" : " mi")
        let period = station.canada ? "Daily total · " + end.addingTimeInterval(-1).local("MMM d",resort)
            : "24h ending " + end.local("MMM d, h a z",resort)
        body = units.snow(cm) + " · " + period + "\n" + station.name + " · " + away + " from resort"
    }
}

private final class BannerDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }
}

@Observable @MainActor
final class SnowAlerts {
    private struct State: Codable {
        var enabled = false
        var tiers = SnowTier.defaults
        var sent = [String:Date]()
        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
            sent = (try? c.decodeIfPresent([String:Date].self, forKey: .sent)) ?? [:]
            let saved = (try? c.decodeIfPresent([SnowTier].self, forKey: .tiers)) ?? []
            tiers = SnowTier.valid(saved) ? saved : SnowTier.defaults
        }
    }
    private let defaults: UserDefaults?
    private let delegate = BannerDelegate()
    private var state: State {
        didSet {
            if let data = try? JSONEncoder().encode(state) { defaults?.set(data, forKey: "snowAlerts.v1") }
        }
    }
    private var nextCheck = [String:Date]()
    private var checking = false
    private(set) var requesting = false
    private(set) var notice: String?
    var enabled: Bool { state.enabled }
    var tiers: [SnowTier] { state.tiers }

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        state = defaults?.data(forKey: "snowAlerts.v1").flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
    }

    func save(_ tiers: [SnowTier]) {
        if SnowTier.valid(tiers) { state.tiers = tiers }
    }

    func enable(_ value: Bool, store: Store) {
        guard defaults != nil, !requesting else { return }
        notice = nil
        if !value { state.enabled = false; return }
        requesting = true
        Task {
            defer { requesting = false }
            do {
                state.enabled = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert,.sound])
                if enabled { nextCheck.removeAll(); store.refreshDue() }
                else { notice = "Allow Snowbar in System Settings → Notifications, then try again." }
            } catch { notice = "Couldn’t request notification access. Try again." }
        }
    }

    func sendTest(_ tier: SnowTier, resort: String, units: Units) {
        guard defaults != nil, !requesting else { return }
        notice = nil
        requesting = true
        Task {
            defer { requesting = false }
            let center = UNUserNotificationCenter.current()
            center.delegate = delegate
            do {
                guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                    notice = "Allow Snowbar in System Settings → Notifications, then try again."
                    return
                }
                try await center.add(tier.testRequest(resort: resort, units: units))
            } catch {
                notice = "Couldn’t send the test. Check System Settings → Notifications."
            }
        }
    }

    func poll(_ store: Store, service: ForecastService) {
        guard defaults != nil, enabled, !checking,
              let resort = store.favorites.first(where: { nextCheck[$0.id,default:.distantPast] <= Date() }) else { return }
        checking = true
        Task {
            defer { checking = false; poll(store, service: service) }
            let center = UNUserNotificationCenter.current()
            center.delegate = delegate
            let permission = await center.notificationSettings().authorizationStatus
            guard permission == .authorized || permission == .provisional else {
                state.enabled = false
                notice = "Allow Snowbar in System Settings → Notifications, then try again."
                return
            }
            nextCheck[resort.id] = Date().addingTimeInterval(7200)
            let preferred = store.snapshots[Forecast.key(resort,true)]?.verification?.station.id
            guard enabled, store.favorites.contains(resort),
                  let reports = try? await service.stationReports(resort, preferred: preferred),
                  enabled, store.favorites.contains(resort),
                  let alert = SnowAlert(reports, resort: resort, tiers: tiers, units: store.units,
                                        now: Date(), lastSent: state.sent[resort.id]) else { return }
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.body = alert.body
            content.sound = .default
            let id = "snow.\(resort.id).\(Int(alert.end.timeIntervalSince1970))"
            do {
                try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
                state.sent[resort.id] = alert.end
                notice = nil
            } catch { notice = "Couldn’t deliver a snow alert. Check Notification settings." }
        }
    }
}
