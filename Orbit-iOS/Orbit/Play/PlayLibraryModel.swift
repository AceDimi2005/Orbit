import SwiftUI
import UIKit

// What the Play tab shows, built from the PC's game library (Shared/OrbitGameLibrary.swift) or, for an older
// PC Companion, from Sunshine's app list.

/// The launcher chip that is selected. Stored in `orbit.play.filter` ("all" or a source such as "steam").
enum PlayLauncherFilter: Hashable {
    case all
    case source(OrbitGameSource)

    static let storageKey = "orbit.play.filter"

    init(storage: String) {
        self = storage.isEmpty || storage == "all" ? .all : .source(OrbitGameSource(rawValue: storage))
    }

    var storage: String {
        switch self {
        case .all: "all"
        case .source(let source): source.rawValue
        }
    }

    func matches(_ game: OrbitLibraryGame) -> Bool {
        switch self {
        case .all: true
        case .source(let source): game.source == source
        }
    }
}

/// One chip: a launcher that has games, with its count.
struct PlayFilterOption: Identifiable, Hashable {
    var filter: PlayLauncherFilter
    var title: String
    var symbol: String
    var count: Int
    var id: String { filter.storage }
}

enum PlayLibrary {
    /// Sunshine's "Desktop" app has its own row, so it never shows as a game.
    static func isDesktop(_ title: String) -> Bool {
        title.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("Desktop") == .orderedSame
    }

    /// An older PC Companion: Sunshine's apps (the agent's list, else the one Sunshine sent this device) as games.
    static func sunshineGames(agentApps: [SunshineGame], streamApps: [MoonlightApp], runningTitle: String?) -> [OrbitLibraryGame] {
        let titles = agentApps.isEmpty ? streamApps.map(\.title) : agentApps.map(\.title)
        var seen = Set<String>()
        return titles.compactMap { title in
            let key = title.lowercased()
            guard !isDesktop(title), !title.isEmpty, seen.insert(key).inserted else { return nil }
            return OrbitLibraryGame(id: "sunshine:\(title)", source: .sunshine, title: title,
                                    isRunning: runningTitle.map { $0.caseInsensitiveCompare(title) == .orderedSame } ?? false,
                                    sunshineApp: title, canLaunch: true)
        }
    }

    /// Library games without the Desktop entry; a game Sunshine reports as running counts as running.
    static func libraryGames(_ games: [OrbitLibraryGame], sunshineRunningTitle: String?) -> [OrbitLibraryGame] {
        games.compactMap { game in
            guard !(game.source == .sunshine && isDesktop(game.title)) else { return nil }
            guard !game.isRunning, let running = sunshineRunningTitle, let app = game.sunshineApp,
                  app.caseInsensitiveCompare(running) == .orderedSame else { return game }
            var updated = game
            updated.isRunning = true
            return updated
        }
    }

    /// "All" first, then every launcher that has games, in the usual order.
    static func filterOptions(_ games: [OrbitLibraryGame]) -> [PlayFilterOption] {
        var counts: [OrbitGameSource: Int] = [:]
        games.forEach { counts[$0.source, default: 0] += 1 }
        let launchers = counts.keys.sorted().map { source in
            PlayFilterOption(filter: .source(source), title: source.title, symbol: source.symbol, count: counts[source] ?? 0)
        }
        return [PlayFilterOption(filter: .all, title: String(localized: "All"), symbol: "square.grid.2x2", count: games.count)] + launchers
    }

    /// Running games, then the most recently played (at most 8).
    static func continueGames(_ games: [OrbitLibraryGame]) -> [OrbitLibraryGame] {
        let candidates = games.filter { $0.isRunning || $0.lastPlayed != nil }
        return Array(OrbitGameSort.recentlyPlayed.sorted(candidates).prefix(8))
    }

    /// A Sunshine app for a library row, for `OrbitViewModel.smartLaunch` (older PC Companion).
    static func sunshineLaunchItem(_ game: OrbitLibraryGame) -> SunshineGame {
        SunshineGame(id: game.id, title: game.sunshineApp ?? game.title, genre: "Sunshine", iconSymbol: "play.rectangle", accentHex: "64D2FF")
    }
}

/// Decoded Sunshine box art, so a scrolling grid doesn't decode the same JPEG on every frame.
enum PlaySunshineArtCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 200
        return cache
    }()

    static func image(_ data: Data?, key: String) -> UIImage? {
        guard let data, data.count > 64 else { return nil }
        let cacheKey = "\(key)#\(data.count)" as NSString
        if let image = cache.object(forKey: cacheKey) { return image }
        guard let image = UIImage(data: data) else { return nil }
        cache.setObject(image, forKey: cacheKey)
        return image
    }
}

/// Why the Stream button can or can't stream right now.
enum PlayStreamAvailability: Equatable {
    case ready
    /// Sunshine answers but this device isn't paired yet.
    case needsPairing
    /// Sunshine isn't answering (not installed, stopped, firewall).
    case sunshineUnavailable
    case offline
    case demo

    var reason: String? {
        switch self {
        case .ready: nil
        case .needsPairing: String(localized: "Pair with Sunshine once to stream here.")
        case .sunshineUnavailable: String(localized: "Sunshine isn't answering on the PC. Check that it's running.")
        case .offline: String(localized: "Wake the PC to stream.")
        case .demo: String(localized: "Demo mode shows sample games. Connect your PC to stream.")
        }
    }
}
