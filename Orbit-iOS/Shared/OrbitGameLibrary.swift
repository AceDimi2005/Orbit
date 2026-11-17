import Combine
import Foundation

// The PC's game library, for the iPhone/iPad Play tab (and later the Mac and Apple TV).
// The PC side: `orbit_library.py` (PC Companion 4.7.0b1+, feature `library` in GET /api/capabilities):
//   GET  /api/library                 {"scannedAt", "sources": [{source, available, count}], "games": [...]}
//   POST /api/library/rescan          the same, after a fresh scan
//   GET  /api/library/cover/{coverID} the cover image (JPEG, PNG or WebP)
//   POST /api/library/launch {"id"}   202 {"status": "launch_requested", "id", "title"}
// All of them need the encrypted connection. An older PC Companion has no `library` feature: the Play tab then
// shows Sunshine's own app list, as before.

// MARK: - Launchers

/// Where a game comes from. Unknown values from a newer PC Companion are kept and shown by name.
struct OrbitGameSource: RawRepresentable, Hashable, Codable, Sendable, Identifiable, Comparable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    var id: String { rawValue }

    static let steam = OrbitGameSource(rawValue: "steam")
    static let epic = OrbitGameSource(rawValue: "epic")
    static let gog = OrbitGameSource(rawValue: "gog")
    static let xbox = OrbitGameSource(rawValue: "xbox")
    static let ea = OrbitGameSource(rawValue: "ea")
    static let ubisoft = OrbitGameSource(rawValue: "ubisoft")
    static let battlenet = OrbitGameSource(rawValue: "battlenet")
    static let sunshine = OrbitGameSource(rawValue: "sunshine")

    /// The order of the filter chips.
    static let known: [OrbitGameSource] = [.steam, .epic, .xbox, .gog, .ea, .ubisoft, .battlenet, .sunshine]

    var title: String {
        switch rawValue {
        case "steam": "Steam"
        case "epic": "Epic"
        case "gog": "GOG"
        case "xbox": "Xbox"
        case "ea": "EA"
        case "ubisoft": "Ubisoft"
        case "battlenet": "Battle.net"
        case "sunshine": "Sunshine"
        default: rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }

    /// A small, neutral glyph for the filter chip and the corner of a monogram cover (never cover art itself).
    var symbol: String {
        switch rawValue {
        case "steam": "cloud"
        case "epic": "bag"
        case "gog": "books.vertical"
        case "xbox": "xbox.logo"
        case "ea": "star"
        case "ubisoft": "circle.dashed"
        case "battlenet": "bolt"
        case "sunshine": "sun.max"
        default: "square.stack"
        }
    }

    static func < (lhs: OrbitGameSource, rhs: OrbitGameSource) -> Bool {
        let left = known.firstIndex(of: lhs) ?? known.count, right = known.firstIndex(of: rhs) ?? known.count
        return left != right ? left < right : lhs.rawValue < rhs.rawValue
    }
}

// MARK: - Games

/// One installed game, as `GET /api/library` lists it.
struct OrbitLibraryGame: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var source: OrbitGameSource
    var title: String
    var sizeBytes: Int64?
    /// ISO 8601 ("2026-11-17T10:20:00Z"); nil when the launcher doesn't record it.
    var lastPlayedAt: String?
    var isRunning: Bool
    /// Opaque, for `GET /api/library/cover/{coverID}` (a local cover on the PC).
    var coverID: String?
    /// A public cover (Steam's CDN).
    var coverURL: String?
    /// Opaque, for `GET /api/icons` (the game's exe icon).
    var iconID: String?
    /// The Sunshine app (by name) that starts this game, if one does.
    var sunshineApp: String?
    /// The PC can start it (`POST /api/library/launch`).
    var canLaunch: Bool

    init(id: String, source: OrbitGameSource, title: String, sizeBytes: Int64? = nil, lastPlayedAt: String? = nil,
         isRunning: Bool = false, coverID: String? = nil, coverURL: String? = nil, iconID: String? = nil,
         sunshineApp: String? = nil, canLaunch: Bool = true) {
        self.id = id; self.source = source; self.title = title; self.sizeBytes = sizeBytes; self.lastPlayedAt = lastPlayedAt
        self.isRunning = isRunning; self.coverID = coverID; self.coverURL = coverURL; self.iconID = iconID
        self.sunshineApp = sunshineApp; self.canLaunch = canLaunch
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        source = (try? c.decode(OrbitGameSource.self, forKey: .source)) ?? OrbitGameSource(rawValue: id.split(separator: ":").first.map(String.init) ?? "other")
        title = try c.decode(String.self, forKey: .title)
        sizeBytes = (try? c.decodeIfPresent(Int64.self, forKey: .sizeBytes)) ?? (try? c.decodeIfPresent(Double.self, forKey: .sizeBytes)).flatMap { Int64(exactly: $0.rounded()) }
        lastPlayedAt = try? c.decodeIfPresent(String.self, forKey: .lastPlayedAt)
        isRunning = (try? c.decodeIfPresent(Bool.self, forKey: .isRunning)) ?? false
        coverID = try? c.decodeIfPresent(String.self, forKey: .coverID)
        coverURL = try? c.decodeIfPresent(String.self, forKey: .coverURL)
        iconID = try? c.decodeIfPresent(String.self, forKey: .iconID)
        sunshineApp = try? c.decodeIfPresent(String.self, forKey: .sunshineApp)
        canLaunch = (try? c.decodeIfPresent(Bool.self, forKey: .canLaunch)) ?? false
    }

    var lastPlayed: Date? { lastPlayedAt.flatMap(OrbitLibraryDate.parse) }

    /// A public cover over HTTPS only.
    var publicCoverURL: URL? {
        guard let coverURL, let url = URL(string: coverURL), url.scheme?.lowercased() == "https", url.host != nil else { return nil }
        return url
    }

    /// Two initials for the monogram cover: "Neon Drift" → "ND", skipping small words ("The", "of").
    var monogram: String {
        let skip: Set<String> = ["the", "of", "a", "an", "and", "at", "to", "in", "for", "on", "&", "-", "–", ":"]
        let words = title.split(whereSeparator: { $0 == " " || $0 == ":" || $0 == "-" }).map(String.init)
        let significant = words.filter { !skip.contains($0.lowercased()) && ($0.first?.isLetter == true || $0.first?.isNumber == true) }
        let letters = (significant.isEmpty ? words : significant).prefix(2).compactMap(\.first)
        let result = String(letters).uppercased()
        return result.isEmpty ? "?" : result
    }
}

/// `sources` in `GET /api/library`.
struct OrbitLibrarySourceInfo: Codable, Hashable, Sendable {
    var source: OrbitGameSource
    var available: Bool
    var count: Int
}

/// `GET /api/library`.
struct OrbitGameLibrarySnapshot: Codable, Sendable {
    var scannedAt: String?
    var sources: [OrbitLibrarySourceInfo]
    var games: [OrbitLibraryGame]

    init(scannedAt: String? = nil, sources: [OrbitLibrarySourceInfo] = [], games: [OrbitLibraryGame]) {
        self.scannedAt = scannedAt; self.sources = sources; self.games = games
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        scannedAt = try? c.decodeIfPresent(String.self, forKey: .scannedAt)
        sources = (try? c.decodeIfPresent([OrbitLibrarySourceInfo].self, forKey: .sources)) ?? []
        // One malformed game never hides the others.
        games = ((try? c.decode([OrbitLossy<OrbitLibraryGame>].self, forKey: .games)) ?? []).compactMap(\.value)
    }
}

private struct OrbitLossy<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

enum OrbitLibraryDate {
    nonisolated(unsafe) private static let plain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
    nonisolated(unsafe) private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let lock = NSLock()

    static func parse(_ text: String) -> Date? {
        lock.lock(); defer { lock.unlock() }
        return plain.date(from: text) ?? fractional.date(from: text)
    }

    static func string(_ date: Date) -> String {
        lock.lock(); defer { lock.unlock() }
        return plain.string(from: date)
    }
}

// MARK: - Sorting

/// The Play tab's Sort menu. "Recently added" and "Most played" are left out until the PC reports that data.
enum OrbitGameSort: String, CaseIterable, Identifiable, Sendable {
    case recentlyPlayed, name, size

    var id: String { rawValue }
    static let storageKey = "orbit.play.sort"

    var title: String {
        switch self {
        case .recentlyPlayed: "Recently played"
        case .name: "Name"
        case .size: "Size"
        }
    }

    /// Running games first for "Recently played", then the newest; titles break every tie.
    func sorted(_ games: [OrbitLibraryGame]) -> [OrbitLibraryGame] {
        func byTitle(_ a: OrbitLibraryGame, _ b: OrbitLibraryGame) -> Bool {
            a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
        switch self {
        case .name:
            return games.sorted(by: byTitle)
        case .recentlyPlayed:
            return games.sorted { a, b in
                if a.isRunning != b.isRunning { return a.isRunning }
                let left = a.lastPlayed ?? .distantPast, right = b.lastPlayed ?? .distantPast
                return left != right ? left > right : byTitle(a, b)
            }
        case .size:
            return games.sorted { a, b in
                let left = a.sizeBytes ?? -1, right = b.sizeBytes ?? -1
                return left != right ? left > right : byTitle(a, b)
            }
        }
    }
}

// MARK: - Formatting

enum OrbitGameFormat {
    static func size(_ bytes: Int64?) -> String? {
        guard let bytes, bytes > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// "Played 2 hr. ago" (localized); "Played today" within the last minute.
    static func played(_ date: Date?, now: Date = Date()) -> String? {
        guard let date else { return nil }
        if now.timeIntervalSince(date) < 60 { return String(localized: "Played just now") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return String(localized: "Played \(formatter.localizedString(for: date, relativeTo: now))")
    }

    /// "Steam · Played 2 hr. ago · 64 GB".
    static func meta(_ game: OrbitLibraryGame, now: Date = Date()) -> String {
        [game.source.title, played(game.lastPlayed, now: now), size(game.sizeBytes)].compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: - Requests

enum OrbitGameLibraryAPI {
    static let feature = "library"
    static let libraryPath = "/api/library"
    static let rescanPath = "/api/library/rescan"
    static let launchPath = "/api/library/launch"

    /// `GET /api/capabilities`: the feature strings, or nil for an agent older than capabilities (404).
    static func features(_ client: OrbitAPIClient) async throws -> Set<String>? {
        struct Reply: Decodable { var features: [String]? }
        do {
            let reply: Reply = try await client.get("/api/capabilities")
            return Set(reply.features ?? [])
        } catch let error as OrbitError where error.statusCode == 404 {
            return nil
        }
    }

    static func library(_ client: OrbitAPIClient, rescan: Bool = false) async throws -> OrbitGameLibrarySnapshot {
        if rescan {
            // A full scan reads every launcher's manifests; give it time.
            return try JSONDecoder().decode(OrbitGameLibrarySnapshot.self, from: try await client.withTimeout(60).data(rescanPath, method: "POST"))
        }
        return try await client.get(libraryPath)
    }

    static func isValidCoverID(_ id: String) -> Bool {
        id.utf8.count == 32 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func cover(_ client: OrbitAPIClient, coverID: String) async throws -> Data {
        guard isValidCoverID(coverID) else { throw OrbitError(message: "Invalid cover.") }
        return try await client.data("\(libraryPath)/cover/\(coverID)")
    }

    private struct LaunchBody: Encodable { let id: String }
    struct LaunchReply: Decodable { var status: String?; var title: String? }

    static func launch(_ client: OrbitAPIClient, gameID: String) async throws -> LaunchReply {
        try await client.send(launchPath, body: LaunchBody(id: gameID))
    }
}

// MARK: - Last known library (per PC)

/// The last library each PC sent, so an asleep PC still shows its games (dimmed). Stored in Caches: losing it
/// only means the offline state shows no games until the PC answers again.
enum OrbitGameLibraryCache {
    private static var folder: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("OrbitGameLibrary", isDirectory: true)
    }

    private static func file(for pcID: String) -> URL? {
        let safe = pcID.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" ? String($0) : "_" }.joined()
        guard !safe.isEmpty else { return nil }
        return folder?.appendingPathComponent("\(safe.prefix(120)).json")
    }

    static func load(pcID: String) -> OrbitGameLibrarySnapshot? {
        guard let url = file(for: pcID), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(OrbitGameLibrarySnapshot.self, from: data)
    }

    static func save(_ snapshot: OrbitGameLibrarySnapshot, pcID: String) {
        guard let url = file(for: pcID), let folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var stored = snapshot
        // Running is a moment, not something to remember.
        stored.games = stored.games.map { var game = $0; game.isRunning = false; return game }
        if let data = try? JSONEncoder().encode(stored) { try? data.write(to: url, options: .atomic) }
    }
}

// MARK: - Screen state

/// The library of one PC at a time. `select(pcID:)` with another PC makes answers still on their way land nowhere.
@MainActor
final class OrbitGameLibraryController: ObservableObject {
    enum Support: Equatable {
        /// Not asked yet (or the PC didn't answer).
        case unknown
        /// The PC Companion lists games (`library` feature).
        case supported
        /// An older PC Companion: show Sunshine's apps instead.
        case olderAgent
    }

    @Published private(set) var games: [OrbitLibraryGame] = []
    @Published private(set) var sources: [OrbitLibrarySourceInfo] = []
    @Published private(set) var support: Support = .unknown
    @Published private(set) var isLoading = false
    @Published private(set) var isRescanning = false
    @Published private(set) var error: String?
    /// The games shown are the last ones this PC sent (it hasn't answered since).
    @Published private(set) var isFromCache = false
    @Published private(set) var showsDemo = false
    @Published private(set) var pcID = ""
    private var lifetime = 0
    private var featuresCheckedAt: Date?
    private var refreshedAt: Date?

    /// Points the controller at a PC; another PC starts from its cached library.
    func select(pcID: String) {
        guard pcID != self.pcID else { return }
        lifetime += 1
        self.pcID = pcID
        support = .unknown
        isLoading = false; isRescanning = false; error = nil; showsDemo = false
        featuresCheckedAt = nil; refreshedAt = nil
        if let cached = OrbitGameLibraryCache.load(pcID: pcID), !cached.games.isEmpty {
            games = cached.games; sources = cached.sources; isFromCache = true
        } else {
            games = []; sources = []; isFromCache = false
        }
    }

    /// `maxAge`: skip the request when the last answer is newer (for the running-state poll).
    func refresh(_ makeClient: () throws -> OrbitAPIClient, rescan: Bool = false, maxAge: TimeInterval = 0) async {
        guard !isLoading, !showsDemo else { return }
        if maxAge > 0, let refreshedAt, Date().timeIntervalSince(refreshedAt) < maxAge { return }
        let current = lifetime, pc = pcID
        isLoading = true
        isRescanning = rescan
        defer { if current == lifetime { isLoading = false; isRescanning = false } }
        do {
            let client = try makeClient()
            if support != .supported || featuresCheckedAt.map({ Date().timeIntervalSince($0) > 600 }) ?? true {
                let features = try await OrbitGameLibraryAPI.features(client)
                guard current == lifetime else { return }
                featuresCheckedAt = Date()
                guard features?.contains(OrbitGameLibraryAPI.feature) == true else {
                    support = .olderAgent
                    error = nil
                    return
                }
                support = .supported
            }
            let snapshot = try await OrbitGameLibraryAPI.library(client, rescan: rescan)
            guard current == lifetime else { return }
            games = snapshot.games
            sources = snapshot.sources
            isFromCache = false
            error = nil
            refreshedAt = Date()
            OrbitGameLibraryCache.save(snapshot, pcID: pc)
        } catch {
            guard current == lifetime else { return }
            if (error as? OrbitError)?.statusCode == 404 { support = .olderAgent; self.error = nil; return }
            self.error = error.localizedDescription
        }
    }

    /// Asks the PC to start a game (through its launcher). Throws the PC's reason when it can't.
    func launch(_ game: OrbitLibraryGame, _ makeClient: () throws -> OrbitAPIClient) async throws {
        if showsDemo { return }
        _ = try await OrbitGameLibraryAPI.launch(try makeClient(), gameID: game.id)
    }

    /// The PC stopped a game (Quit on PC): show it as not running until the next answer.
    func markStopped(_ gameID: String? = nil) {
        games = games.map { game in
            guard game.isRunning, gameID == nil || game.id == gameID else { return game }
            var stopped = game; stopped.isRunning = false; return stopped
        }
    }

    /// Demo mode: a running game started from Orbit.
    func markRunningDemo(_ gameID: String) {
        guard showsDemo else { return }
        games = games.map { game in
            var updated = game
            updated.isRunning = game.id == gameID
            if game.id == gameID { updated.lastPlayedAt = OrbitLibraryDate.string(Date()) }
            return updated
        }
    }

    func showDemo() {
        lifetime += 1
        if !showsDemo {
            let demo = Self.demoLibrary()
            games = demo.games; sources = demo.sources
        }
        showsDemo = true; support = .supported; isFromCache = false; error = nil; isLoading = false; isRescanning = false
        pcID = "demo"
    }

    /// A believable library across launchers (fictional titles, monogram art) for demo mode and screenshots.
    static func demoLibrary(now: Date = Date()) -> OrbitGameLibrarySnapshot {
        func ago(_ hours: Double) -> String { OrbitLibraryDate.string(now.addingTimeInterval(-hours * 3600)) }
        let gb: Int64 = 1_000_000_000
        let games = [
            OrbitLibraryGame(id: "steam:2400100", source: .steam, title: "Neon Drift", sizeBytes: 64 * gb, lastPlayedAt: ago(0.2), isRunning: true, sunshineApp: nil),
            OrbitLibraryGame(id: "epic:hollowcrown", source: .epic, title: "Hollow Crown", sizeBytes: 87 * gb, lastPlayedAt: ago(26)),
            OrbitLibraryGame(id: "steam:1880300", source: .steam, title: "Ashes of Meridian", sizeBytes: 112 * gb, lastPlayedAt: ago(50)),
            OrbitLibraryGame(id: "gog:1207664643", source: .gog, title: "The Lighthouse at the End of the World", sizeBytes: 9 * gb, lastPlayedAt: ago(96)),
            OrbitLibraryGame(id: "xbox:CircuitBreakers", source: .xbox, title: "Circuit Breakers", sizeBytes: 41 * gb, lastPlayedAt: ago(170), canLaunch: false),
            OrbitLibraryGame(id: "steam:990210", source: .steam, title: "Little Lantern", sizeBytes: 3 * gb, lastPlayedAt: ago(320)),
            OrbitLibraryGame(id: "ea:frostline", source: .ea, title: "Frostline Tactics", sizeBytes: 56 * gb, canLaunch: false),
            OrbitLibraryGame(id: "ubisoft:5521", source: .ubisoft, title: "Ember Vale", sizeBytes: 73 * gb, lastPlayedAt: ago(700)),
            OrbitLibraryGame(id: "battlenet:ironrequiem", source: .battlenet, title: "Iron Requiem", sizeBytes: 95 * gb, canLaunch: false),
            OrbitLibraryGame(id: "steam:1145360", source: .steam, title: "Paper Planets", sizeBytes: 2 * gb),
            OrbitLibraryGame(id: "epic:tidebound", source: .epic, title: "Tidebound", sizeBytes: 28 * gb, lastPlayedAt: ago(1300)),
            OrbitLibraryGame(id: "sunshine:Steam Big Picture", source: .sunshine, title: "Steam Big Picture", sunshineApp: "Steam Big Picture")
        ]
        var counts: [OrbitGameSource: Int] = [:]
        games.forEach { counts[$0.source, default: 0] += 1 }
        let sources = OrbitGameSource.known.map { OrbitLibrarySourceInfo(source: $0, available: counts[$0] != nil, count: counts[$0] ?? 0) }
        return OrbitGameLibrarySnapshot(scannedAt: OrbitLibraryDate.string(now), sources: sources, games: games)
    }
}
