import Foundation

// The Summary page's data: `GET /api/summary?range=day|week|month[&date=YYYY-MM-DD]` (agent feature `summaryRange`,
// orbit_insights.py), the link that opens it, and Demo Mode's sample days.

enum OrbitSummaryRange: String, CaseIterable, Identifiable, Sendable {
    case day, week, month

    var id: String { rawValue }

    var title: String {
        switch self {
        case .day: "Day"
        case .week: "Week"
        case .month: "Month"
        }
    }

    /// Monthly summaries are part of Orbit Pro; Day and Week are free.
    var isPro: Bool { self == .month }
}

struct OrbitRangeSummary: Decodable, Equatable, Sendable {
    struct Game: Decodable, Equatable, Identifiable, Sendable {
        var game: String
        var name: String
        var playSeconds: Int
        var id: String { game }
    }

    struct Energy: Decodable, Equatable, Sendable {
        var kWh: Double
        var cost: Double?
        var currency: String?
    }

    struct Temperature: Decodable, Equatable, Sendable {
        var peak: Double?
        var average: Double?
    }

    struct Temperatures: Decodable, Equatable, Sendable {
        var cpu: Temperature
        var gpu: Temperature
    }

    struct Day: Decodable, Equatable, Identifiable, Sendable {
        var day: String
        var onSeconds: Int
        var gamingSeconds: Int
        var id: String { day }
    }

    struct Span: Decodable, Equatable, Identifiable, Sendable {
        var kind: String
        var start: String
        var end: String
        var name: String?
        var id: String { "\(kind)|\(start)|\(name ?? "")" }
        var startDate: Date? { OrbitEventFeed.parseTimestamp(start) }
        var endDate: Date? { OrbitEventFeed.parseTimestamp(end) }
    }

    struct Previous: Decodable, Equatable, Sendable {
        var timeOnSeconds: Int
        var gamingSeconds: Int
        var kWh: Double
    }

    var range: String
    var start: String
    var end: String
    var isCurrent: Bool
    var hasData: Bool
    var timeOnSeconds: Int
    var gamingSeconds: Int
    var sessions: Int
    var games: [Game]
    var energy: Energy
    var temperatures: Temperatures
    var alerts: Int
    var days: [Day]
    var timeline: [Span]
    var previous: Previous?

    /// Seconds in the period so far (today stops at now), for the "time on" ring.
    func elapsedSeconds(now: Date = Date()) -> Double {
        guard let first = OrbitEventFeed.parseDay(start), let last = OrbitEventFeed.parseDay(end),
              let after = Calendar.current.date(byAdding: .day, value: 1, to: last) else { return 86_400 }
        let stop = isCurrent ? min(now, after) : after
        return max(60, stop.timeIntervalSince(first))
    }
}

enum OrbitSummaryAPI {
    static let feature = "summaryRange"
    static let path = "/api/summary"

    static func query(range: OrbitSummaryRange, date: Date?) -> [URLQueryItem] {
        var items = [URLQueryItem(name: "range", value: range.rawValue)]
        if let date { items.append(URLQueryItem(name: "date", value: dayText(date))) }
        return items
    }

    static func dayText(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 2000, parts.month ?? 1, parts.day ?? 1)
    }

    /// `orbit://digest?range=week&date=2026-11-23&pc=<id>`.
    static func link(range: OrbitSummaryRange, date: Date?, pcID: String?) -> String {
        var components = URLComponents()
        components.scheme = "orbit"
        components.host = "digest"
        components.queryItems = query(range: range, date: date) + (pcID.map { [URLQueryItem(name: "pc", value: $0)] } ?? [])
        return components.string ?? "orbit://digest"
    }
}

/// "Open the Summary page": a tapped first-day or weekly digest, or an `orbit://digest` link.
struct OrbitDigestRequest: Identifiable, Equatable {
    let id = UUID()
    let range: OrbitSummaryRange
    let date: Date?
    /// The PC the digest came from (nil: the selected PC).
    let pcID: String?

    init(range: OrbitSummaryRange, date: Date?, pcID: String?) {
        self.range = range
        self.date = date
        self.pcID = pcID
    }

    init(url: URL, pcID: String? = nil) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        range = items.first { $0.name == "range" }?.value.flatMap(OrbitSummaryRange.init(rawValue:)) ?? .day
        date = items.first { $0.name == "date" }?.value.flatMap(OrbitEventFeed.parseDay)
        let linked = items.first { $0.name == "pc" }?.value.flatMap { $0.isEmpty ? nil : $0 }
        self.pcID = pcID ?? linked
    }
}

// MARK: - Demo Mode

enum OrbitSummaryDemo {
    static let games: [(key: String, name: String, share: Double)] = [
        ("cyberpunk2077", "Cyberpunk 2077", 0.46), ("eldenring", "ELDEN RING", 0.28),
        ("forzahorizon5", "Forza Horizon 5", 0.17), ("rocketleague", "Rocket League", 0.09)
    ]

    /// Plausible sample data for one period, the same every time for the same day.
    static func summary(range: OrbitSummaryRange, anchor: Date, now: Date = Date(), calendar: Calendar = .current) -> OrbitRangeSummary {
        let (first, last) = period(range, anchor: anchor, calendar: calendar)
        let today = calendar.startOfDay(for: now)
        var days: [OrbitRangeSummary.Day] = []
        var cursor = first
        while cursor <= last {
            let seed = Double(calendar.ordinality(of: .day, in: .era, for: cursor) ?? 1)
            let weekend = calendar.isDateInWeekend(cursor)
            var on = (weekend ? 7.5 : 4.5) * 3600 + sin(seed * 1.7) * 3600
            var gaming = on * (weekend ? 0.55 : 0.35) + cos(seed * 2.3) * 1200
            if cursor > today { on = 0; gaming = 0 }
            if cursor == today {
                let fraction = min(1, max(0, now.timeIntervalSince(today) / 86_400))
                on *= fraction; gaming *= fraction
            }
            days.append(.init(day: OrbitSummaryAPI.dayText(cursor, calendar: calendar), onSeconds: Int(max(0, on)),
                              gamingSeconds: Int(max(0, gaming))))
            cursor = calendar.date(byAdding: .day, value: 1, to: cursor) ?? last.addingTimeInterval(86_400)
        }
        let on = days.reduce(0) { $0 + $1.onSeconds }
        let gaming = days.reduce(0) { $0 + $1.gamingSeconds }
        let games = Self.games.map { OrbitRangeSummary.Game(game: $0.key, name: $0.name, playSeconds: Int(Double(gaming) * $0.share)) }
            .filter { $0.playSeconds >= 60 }
        let kWh = Double(on) / 3600 * 0.29
        var timeline: [OrbitRangeSummary.Span] = []
        if range == .day, on > 0 {
            let start = first.addingTimeInterval(17.5 * 3600)
            let end = start.addingTimeInterval(Double(on))
            timeline.append(.init(kind: "on", start: iso(first.addingTimeInterval(8 * 3600)), end: iso(first.addingTimeInterval(9.2 * 3600)), name: nil))
            timeline.append(.init(kind: "on", start: iso(start), end: iso(min(end, first.addingTimeInterval(86_399))), name: nil))
            let gameStart = start.addingTimeInterval(1800)
            timeline.append(.init(kind: "game", start: iso(gameStart), end: iso(gameStart.addingTimeInterval(Double(gaming) * 0.62)), name: "Cyberpunk 2077"))
            let second = gameStart.addingTimeInterval(Double(gaming) * 0.62 + 900)
            timeline.append(.init(kind: "game", start: iso(second), end: iso(second.addingTimeInterval(Double(gaming) * 0.38)), name: "ELDEN RING"))
        }
        let hasData = on > 0
        return OrbitRangeSummary(
            range: range.rawValue, start: OrbitSummaryAPI.dayText(first, calendar: calendar), end: OrbitSummaryAPI.dayText(last, calendar: calendar),
            isCurrent: first <= today && today <= last, hasData: hasData, timeOnSeconds: on, gamingSeconds: gaming,
            sessions: hasData ? max(1, gaming / 5400) : 0, games: games,
            energy: .init(kWh: (kWh * 100).rounded() / 100, cost: (kWh * 1.46 * 100).rounded() / 100, currency: "RON"),
            temperatures: .init(cpu: .init(peak: hasData ? 84 : nil, average: hasData ? 58.4 : nil),
                                gpu: .init(peak: hasData ? 77 : nil, average: hasData ? 55.1 : nil)),
            alerts: hasData ? (range == .day ? 1 : range == .week ? 3 : 9) : 0,
            days: days, timeline: timeline,
            previous: .init(timeOnSeconds: Int(Double(on) * 0.9), gamingSeconds: Int(Double(gaming) * 1.15), kWh: kWh * 0.9))
    }

    static func period(_ range: OrbitSummaryRange, anchor: Date, calendar: Calendar = .current) -> (Date, Date) {
        let day = calendar.startOfDay(for: anchor)
        switch range {
        case .day:
            return (day, day)
        case .week:
            // Monday-to-Sunday weeks, like the PC.
            let weekday = (calendar.component(.weekday, from: day) + 5) % 7
            let first = calendar.date(byAdding: .day, value: -weekday, to: day) ?? day
            return (first, calendar.date(byAdding: .day, value: 6, to: first) ?? first)
        case .month:
            let first = calendar.date(from: calendar.dateComponents([.year, .month], from: day)) ?? day
            let next = calendar.date(byAdding: .month, value: 1, to: first) ?? first
            return (first, calendar.date(byAdding: .day, value: -1, to: next) ?? first)
        }
    }

    private static func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
}
