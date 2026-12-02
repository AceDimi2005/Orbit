import Foundation

// Compiled with Shared/OrbitEventFeed.swift and Shared/OrbitNotificationRules.swift by check_notification_rules.py.

@main
@MainActor
struct OrbitNotificationRulesTests {
    static var failures: [String] = []

    static func check(_ condition: Bool, _ message: String) {
        if !condition { failures.append(message) }
    }

    static func main() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func at(_ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: hour, minute: minute))!
        }

        // Quiet hours across midnight, and inside one day.
        var quiet = OrbitQuietHours(enabled: true, startMinute: 23 * 60, endMinute: 7 * 60, allowCritical: true)
        check(quiet.contains(at(23, 30), calendar: calendar), "23:30 is quiet")
        check(quiet.contains(at(3), calendar: calendar), "03:00 is quiet")
        check(!quiet.contains(at(7), calendar: calendar), "07:00 is no longer quiet")
        check(!quiet.contains(at(12), calendar: calendar), "noon is not quiet")
        quiet = OrbitQuietHours(enabled: true, startMinute: 13 * 60, endMinute: 14 * 60, allowCritical: false)
        check(quiet.contains(at(13, 30), calendar: calendar) && !quiet.contains(at(14, 1), calendar: calendar), "daytime range")
        quiet.enabled = false
        check(!quiet.contains(at(13, 30), calendar: calendar), "disabled quiet hours are never quiet")

        // Delivery decisions.
        var rules = OrbitNotificationRules()
        rules.quietHours = OrbitQuietHours(enabled: true, startMinute: 22 * 60, endMinute: 8 * 60, allowCritical: true)
        check(rules.delivery(kind: "download.finished", level: "active", pcID: "A", now: at(12), calendar: calendar) == .normal, "daytime normal")
        check(rules.delivery(kind: "download.finished", level: "active", pcID: "A", now: at(23), calendar: calendar) == .quiet, "night quiet")
        check(rules.delivery(kind: "temperature.sustained", level: "timeSensitive", pcID: "A", now: at(23), calendar: calendar) == .normal, "urgent breaks through")
        check(rules.delivery(kind: "pc.offline", level: "active", pcID: "A", now: at(23), calendar: calendar) == .normal, "offline breaks through")
        rules.quietHours.allowCritical = false
        check(rules.delivery(kind: "temperature.high", level: "timeSensitive", pcID: "A", now: at(23), calendar: calendar) == .quiet, "urgent hushed when not allowed")
        check(rules.delivery(kind: "power.scheduled", level: "timeSensitive", pcID: "A", now: at(23), calendar: calendar) == .normal, "power countdown never hushed")

        rules.snooze(pcID: "A", category: .temperature, until: Date().addingTimeInterval(3600))
        check(rules.delivery(kind: "temperature.high", level: "active", pcID: "A", now: Date(), calendar: calendar) == .hidden, "snoozed")
        check(rules.delivery(kind: "temperature.high", level: "active", pcID: "B", now: Date(), calendar: calendar) != .hidden, "other PC not snoozed")
        check(rules.delivery(kind: "download.finished", level: "active", pcID: "A", now: Date(), calendar: calendar) != .hidden, "other kind not snoozed")
        check(rules.delivery(kind: "temperature.high", level: "active", pcID: "A", now: Date().addingTimeInterval(3700), calendar: calendar) != .hidden, "snooze ends")
        rules.mutedPCs = ["B"]
        check(rules.delivery(kind: "power.scheduled", level: "timeSensitive", pcID: "B", now: at(12), calendar: calendar) == .hidden, "muted PC hidden")

        // Storage round trip, lenient decoding.
        let defaults = UserDefaults(suiteName: "orbit.rules.test.\(UUID().uuidString)")!
        rules.preset = "gamer"
        rules.save(to: defaults)
        check(OrbitNotificationRules.load(from: defaults) == rules, "round trip")
        defaults.set(Data(#"{"mutedPCs":["X"],"quietHours":"broken"}"#.utf8), forKey: OrbitNotificationRules.storageKey)
        let lenient = OrbitNotificationRules.load(from: defaults)
        check(lenient.mutedPCs == ["X"] && lenient.quietHours == OrbitQuietHours(), "one bad field keeps the others")
        check(OrbitNotificationRules.load(from: nil) == OrbitNotificationRules(), "no defaults: empty rules")

        // Categories, threads, links.
        check(OrbitEventFeed.category(of: "disk.low") == .health, "disk.low is health")
        check(OrbitEventFeed.category(of: "pc.unexpectedShutdown") == .health, "crash is health")
        check(OrbitEventFeed.category(of: "temperature.sustained") == .temperature, "sustained is temperature")
        check(OrbitEventFeed.category(of: "digest.weekly") == .digest, "weekly is digest")
        check(OrbitEventFeed.threadIdentifier(pcID: "P1", kind: "download.finished") == "P1.downloads", "thread id")
        check(OrbitEventFeed.notificationCategory(for: "digest.firstDay") == OrbitEventFeed.digestCategory, "digest category")
        check(OrbitEventFeed.notificationCategory(for: "disk.low") == OrbitEventFeed.eventCategory, "event category")
        check(OrbitEventFeed.notificationCategory(for: "power.scheduled") == OrbitEventFeed.powerScheduledCategory, "power category")
        check(OrbitEventFeed.digestLink(kind: "digest.weekly", range: "week", date: "2026-11-23") == "orbit://digest?range=week&date=2026-11-23", "digest link")
        check(OrbitEventFeed.digestLink(kind: "digest.weekly", range: "year", date: "2026-11-23") == nil, "bad range")
        check(OrbitEventFeed.digestLink(kind: "digest.weekly", range: "week", date: "2026-02-30") == nil, "bad day")
        check(OrbitEventFeed.digestLink(kind: "disk.low", range: "week", date: "2026-11-23") == nil, "only digests link")
        check(OrbitEventFeed.relevance(kind: "digest.weekly", level: "passive") < OrbitEventFeed.relevance(kind: "disk.low", level: "active"), "digests rank low")
        check(OrbitEventFeed.relevance(kind: "temperature.high", level: "timeSensitive") == 1, "urgent ranks first")
        let late = OrbitPCEvent(id: 1, ts: "2026-12-01T08:00:00Z", kind: "digest.firstDay", level: "passive", title: "t", body: "b")
        check(OrbitEventFeed.isFresh(late, now: OrbitEventFeed.parseTimestamp("2026-12-02T06:00:00Z")!), "a digest is still fresh the next morning")
        check(!OrbitEventFeed.isFresh(late, now: OrbitEventFeed.parseTimestamp("2026-12-03T06:00:00Z")!), "but not two days later")

        if failures.isEmpty {
            print("OK")
        } else {
            for failure in failures { print("FAIL: \(failure)") }
            exit(1)
        }
    }
}
