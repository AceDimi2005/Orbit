import Foundation

/// How one alert reaches this device after the phone-local rules (quiet hours, snooze, muted PCs).
enum OrbitAlertDelivery: String, Equatable, Sendable {
    /// As the PC sent it (sound and interruption level from the PC).
    case normal
    /// Quiet hours: delivered silently into Notification Center (passive, no sound).
    case quiet
    /// Muted PC or snoozed alert: the app's poller doesn't post it; a push (which an extension can't drop)
    /// arrives silently like `quiet`.
    case hidden
}

/// Quiet hours on this device: from `startMinute` to `endMinute` (minutes after midnight, local time; the
/// range may cross midnight). Critical alerts (the PC's `timeSensitive` level: a PC far over its temperature
/// limit, heat that lasted, "sleeping in 60 s", the relay's "PC offline") still come through when
/// `allowCritical` is on.
struct OrbitQuietHours: Codable, Equatable, Sendable {
    var enabled = false
    var startMinute = 23 * 60
    var endMinute = 7 * 60
    var allowCritical = true

    func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        guard enabled, startMinute != endMinute else { return false }
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return startMinute < endMinute
            ? minute >= startMinute && minute < endMinute
            : minute >= startMinute || minute < endMinute
    }
}

/// The phone-local notification rules, shared by the app (poller, settings, notification actions) and the
/// Notification Service Extension through the App Group defaults. The PC decides *which* alerts exist
/// (`/api/alerts`, shared by every device); these decide how they arrive on this one.
///
/// Foundation only: compiled on its own by `Tests/check_notification_rules.py`.
struct OrbitNotificationRules: Codable, Equatable, Sendable {
    static let storageKey = "orbit.notify.rules.v1"
    static let snoozeDuration: TimeInterval = 60 * 60

    var quietHours = OrbitQuietHours()
    /// Profile ids of PCs whose alerts this device doesn't show.
    var mutedPCs: Set<String> = []
    /// `"<pcID>|<category>"` → snoozed until (seconds since 1970).
    var snoozedUntil: [String: Double] = [:]
    /// The preset last applied from this device ("recommended", "gamer", "minimal"), for the settings screen.
    var preset: String?

    init() {}

    enum CodingKeys: String, CodingKey { case quietHours, mutedPCs, snoozedUntil, preset }

    /// Lenient: one odd field never loses the others.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        quietHours = (try? container.decodeIfPresent(OrbitQuietHours.self, forKey: .quietHours)) ?? OrbitQuietHours()
        mutedPCs = (try? container.decodeIfPresent(Set<String>.self, forKey: .mutedPCs)) ?? []
        snoozedUntil = (try? container.decodeIfPresent([String: Double].self, forKey: .snoozedUntil)) ?? [:]
        preset = try? container.decodeIfPresent(String.self, forKey: .preset)
    }

    static func snoozeKey(pcID: String, category: OrbitEventFeed.Category) -> String {
        "\(pcID)|\(category.rawValue)"
    }

    func isSnoozed(pcID: String, category: OrbitEventFeed.Category, now: Date) -> Bool {
        guard let until = snoozedUntil[Self.snoozeKey(pcID: pcID, category: category)] else { return false }
        return until > now.timeIntervalSince1970
    }

    /// Snoozes one kind of alert of one PC (an alert's "Snooze 1 h" button). Expired entries are dropped.
    mutating func snooze(pcID: String, category: OrbitEventFeed.Category, until: Date) {
        let now = Date().timeIntervalSince1970
        snoozedUntil = snoozedUntil.filter { $0.value > now }
        snoozedUntil[Self.snoozeKey(pcID: pcID, category: category)] = until.timeIntervalSince1970
    }

    /// What happens to an alert of `kind` at `level` from `pcID` at `now`.
    func delivery(kind: String, level: String, pcID: String?, now: Date, calendar: Calendar = .current) -> OrbitAlertDelivery {
        if let pcID, mutedPCs.contains(pcID) { return .hidden }
        // "Sleeping in 60 s" carries a Cancel button that only matters right now: never snoozed or hushed.
        if kind == "power.scheduled" { return .normal }
        if let pcID, isSnoozed(pcID: pcID, category: OrbitEventFeed.category(of: kind), now: now) { return .hidden }
        if quietHours.contains(now, calendar: calendar) {
            let critical = level == "timeSensitive" || level == "time-sensitive" || kind == "pc.offline"
            return critical && quietHours.allowCritical ? .normal : .quiet
        }
        return .normal
    }

    // MARK: Storage

    static func load(from defaults: UserDefaults?) -> OrbitNotificationRules {
        guard let data = defaults?.data(forKey: storageKey),
              let rules = try? JSONDecoder().decode(OrbitNotificationRules.self, from: data) else { return OrbitNotificationRules() }
        return rules
    }

    func save(to defaults: UserDefaults?) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults?.set(data, forKey: Self.storageKey)
    }
}
