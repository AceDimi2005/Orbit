import AppKit
import SwiftUI

// The game library's pieces on the Mac (§3.10): art with honest fallbacks, the portrait cover card, the launcher
// filter chips and the Game detail sheet. Same words and rules as the iPhone's Play tab (Orbit/Play/), drawn with
// AppKit images. Data, sorting and demo games come from Shared/OrbitGameLibrary.swift and OrbitGameCovers.swift.

/// The launcher chip that is selected. Stored in `mac.play.filter` ("all" or a source such as "steam").
enum MacPlayFilter: Hashable {
    case all
    case source(OrbitGameSource)

    static let storageKey = "mac.play.filter"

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
struct MacPlayFilterOption: Identifiable, Hashable {
    var filter: MacPlayFilter
    var title: String
    var count: Int
    var id: String { filter.storage }
}

enum MacPlayLibrary {
    /// Sunshine's "Desktop" app has its own row, so it never shows as a game.
    static func isDesktop(_ title: String) -> Bool {
        title.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("Desktop") == .orderedSame
    }

    /// An older PC Companion: Sunshine's apps as games.
    static func sunshineGames(_ apps: [MacSunshineGame], runningTitle: String?) -> [OrbitLibraryGame] {
        var seen = Set<String>()
        return apps.compactMap { app in
            let title = app.title
            guard !isDesktop(title), !title.isEmpty, seen.insert(title.lowercased()).inserted else { return nil }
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

    /// "All" first, then every launcher that has games.
    static func filterOptions(_ games: [OrbitLibraryGame]) -> [MacPlayFilterOption] {
        var counts: [OrbitGameSource: Int] = [:]
        games.forEach { counts[$0.source, default: 0] += 1 }
        let launchers: [MacPlayFilterOption] = counts.keys.sorted().map { source in
            MacPlayFilterOption(filter: .source(source), title: source.title, count: counts[source] ?? 0)
        }
        return [MacPlayFilterOption(filter: .all, title: "All", count: games.count)] + launchers
    }

    /// Running games, then the most recently played (at most 8).
    static func continueGames(_ games: [OrbitLibraryGame]) -> [OrbitLibraryGame] {
        Array(OrbitGameSort.recentlyPlayed.sorted(games.filter { $0.isRunning || $0.lastPlayed != nil }).prefix(8))
    }
}

// MARK: - Art

/// Demo mode's cover art: a dark tonal gradient whose hue comes from the title, with the initials set large.
/// Never a gamepad symbol.
struct MacDemoCoverArt: View {
    let game: OrbitLibraryGame
    var portrait = true
    /// Off where the title is written over the art.
    var showsMonogram = true

    var body: some View {
        let hue = Self.hue(for: game.title)
        LinearGradient(colors: [Color(hue: hue, saturation: 0.45, brightness: 0.36),
                                Color(hue: (hue + 0.05).truncatingRemainder(dividingBy: 1), saturation: 0.6, brightness: 0.13)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                GeometryReader { proxy in
                    let side = min(proxy.size.width, proxy.size.height)
                    let small = proxy.size.width < 90
                    ZStack(alignment: .bottomTrailing) {
                        Text(verbatim: showsMonogram ? game.monogram : "")
                            .font(.system(size: max(14, side * (portrait ? 0.42 : 0.36)), weight: .bold, design: .rounded))
                            .foregroundStyle(Color(hue: hue, saturation: 0.18, brightness: 1).opacity(0.9))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .padding(small ? 4 : 10)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                        if !small {
                            Image(systemName: game.source.symbol)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.45))
                                .padding(10)
                        }
                    }
                }
            }
    }

    /// A hue from the title (FNV-1a over its UTF-8): stable across launches.
    static func hue(for title: String) -> Double {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in title.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return Double(hash % 360) / 360
    }
}

/// A game's art filling its frame: the cover, else Sunshine's box art, else the exe icon on a plain tile, else
/// generated demo art, else a monogram.
struct MacGameArtwork: View {
    let game: OrbitLibraryGame
    @ObservedObject var covers: OrbitGameCoverStore
    @ObservedObject var icons: OrbitAppIconStore
    var sunshineArt: NSImage?
    var portrait = true
    var showsMonogram = true
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        ZStack {
            if let image = covers.image(for: game) ?? sunshineArt {
                Rectangle().fill(palette.surface2)
                    .overlay { Image(nsImage: image).resizable().interpolation(.high).scaledToFill() }
                    .clipped()
                    .transition(.opacity)
            } else if let icon = icons.image(for: game.iconID) {
                monogram(showsInitials: false)
                    .overlay {
                        Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
                            .frame(width: 56, height: 56)
                    }
            } else if covers.showsGeneratedArt {
                MacDemoCoverArt(game: game, portrait: portrait, showsMonogram: showsMonogram)
            } else {
                monogram(showsInitials: showsMonogram)
            }
        }
        .animation(.easeOut(duration: 0.2), value: covers.image(for: game) != nil)
        .task(id: "\(game.id)|\(game.coverID ?? "")|\(icons.scopeVersion)") {
            icons.request(game.iconID)
            await covers.load(game)
        }
        .accessibilityHidden(true)
    }

    private func monogram(showsInitials: Bool) -> some View {
        Rectangle()
            .fill(palette.surface2)
            .overlay {
                if showsInitials {
                    Text(verbatim: game.monogram)
                        .font(.system(size: portrait ? 28 : 34, weight: .bold, design: .rounded))
                        .foregroundStyle(palette.text3)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(8)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: game.source.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.glyph)
                    .padding(10)
            }
    }
}

/// Only the colours of a game's art, for the surface behind it: a tiny blurred copy scaled up, so it costs nothing to
/// redraw. Falls back to the demo art's gradient, then to nothing.
struct MacArtBackdrop: View {
    let game: OrbitLibraryGame
    @ObservedObject var covers: OrbitGameCoverStore
    @ObservedObject var icons: OrbitAppIconStore
    var sunshineArt: NSImage?

    var body: some View {
        if let image = covers.image(for: game) ?? sunshineArt ?? icons.image(for: game.iconID),
           let melted = MacArtBlur.image(image, key: "\(game.id)|\(Int(image.size.width))x\(Int(image.size.height))") {
            Color.clear.overlay { Image(nsImage: melted).resizable().interpolation(.high).scaledToFill() }.clipped()
        } else if covers.showsGeneratedArt {
            let hue = MacDemoCoverArt.hue(for: game.title)
            LinearGradient(colors: [Color(hue: hue, saturation: 0.55, brightness: 0.52),
                                    Color(hue: (hue + 0.06).truncatingRemainder(dividingBy: 1), saturation: 0.6, brightness: 0.22)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

/// Makes `MacArtBackdrop`'s picture: the art at 48 px, blurred.
enum MacArtBlur {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 24
        return cache
    }()

    static func image(_ source: NSImage, key: String) -> NSImage? {
        if let done = cache.object(forKey: key as NSString) { return done }
        let side = 48
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let art = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        context.interpolationQuality = .medium
        context.draw(art, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let small = context.makeImage() else { return nil }
        let input = CIImage(cgImage: small)
        let blurred = input.clampedToExtent().applyingGaussianBlur(sigma: 6).cropped(to: input.extent)
        guard let output = CIContext(options: [.useSoftwareRenderer: true]).createCGImage(blurred, from: input.extent) else { return nil }
        let result = NSImage(cgImage: output, size: NSSize(width: side, height: side))
        cache.setObject(result, forKey: key as NSString)
        return result
    }
}

/// "● Running" with the `positive` dot, else the launcher's name.
struct MacGameStatusLine: View {
    let game: OrbitLibraryGame
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(spacing: 5) {
            if game.isRunning {
                Circle().fill(palette.positive).frame(width: 7, height: 7)
                Text("Running")
            } else {
                Text(game.source.title)
            }
        }
        .font(.orbitFootnote)
        .foregroundStyle(palette.text2)
        .lineLimit(1)
    }
}

/// The library's portrait cover: 2:3 art, a title of up to two lines, then the launcher or "Running".
struct MacGameCoverCard: View {
    let game: OrbitLibraryGame
    @ObservedObject var covers: OrbitGameCoverStore
    @ObservedObject var icons: OrbitAppIconStore
    var sunshineArt: NSImage?
    var action: () -> Void
    @State private var hovered = false
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Color.clear
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .overlay { MacGameArtwork(game: game, covers: covers, icons: icons, sunshineArt: sunshineArt) }
                    .clipShape(RoundedRectangle(cornerRadius: OrbitRadius.cover, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: OrbitRadius.cover, style: .continuous)
                        .strokeBorder(hovered ? palette.text3 : palette.hairline, lineWidth: 1))
                VStack(alignment: .leading, spacing: 2) {
                    Text(game.title)
                        .font(.orbitSubhead.weight(.medium))
                        .foregroundStyle(palette.text1)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    MacGameStatusLine(game: game)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(OrbitPlainPressStyle())
        .onHover { hovered = $0 }
        .help(game.title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(game.title)
        .accessibilityValue(game.isRunning ? "Running, \(game.source.title)" : game.source.title)
        .accessibilityAddTraits(.isButton)
    }
}

/// The Continue shelf's landscape card: 16:9 art with the title in white on a bottom scrim.
struct MacGameContinueCard: View {
    let game: OrbitLibraryGame
    @ObservedObject var covers: OrbitGameCoverStore
    @ObservedObject var icons: OrbitAppIconStore
    var sunshineArt: NSImage?
    var width: CGFloat = 248
    var action: () -> Void
    @State private var hovered = false
    @Environment(\.orbitPalette) private var palette

    private var subtitle: String {
        game.isRunning ? "Running" : (OrbitGameFormat.played(game.lastPlayed) ?? game.source.title)
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Spacer(minLength: 0)
                Text(game.title)
                    .font(.orbitHeadline)
                    .foregroundStyle(Color.white)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    if game.isRunning { Circle().fill(palette.positive).frame(width: 7, height: 7) }
                    Text(subtitle)
                }
                .font(.orbitFootnote)
                .foregroundStyle(Color.white.opacity(0.85))
                .lineLimit(1)
            }
            .padding(14)
            .frame(width: width, alignment: .leading)
            .frame(minHeight: width * 9 / 16, alignment: .bottomLeading)
            .background {
                MacGameArtwork(game: game, covers: covers, icons: icons, sunshineArt: sunshineArt, portrait: false, showsMonogram: false)
                    .overlay {
                        LinearGradient(stops: [.init(color: .black.opacity(0), location: 0.35), .init(color: .black.opacity(0.6), location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                    }
            }
            .clipShape(RoundedRectangle(cornerRadius: OrbitRadius.coverWide, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: OrbitRadius.coverWide, style: .continuous).strokeBorder(hovered ? palette.text3 : palette.hairline, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: OrbitRadius.coverWide, style: .continuous))
        }
        .buttonStyle(OrbitPlainPressStyle())
        .onHover { hovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(game.title)
        .accessibilityValue(subtitle)
        .accessibilityAddTraits(.isButton)
    }
}

/// A launcher chip (§3.6, filter variant): the selected one is inverted (`primaryFill`).
struct MacFilterChip: View {
    let title: String
    let count: Int?
    let isSelected: Bool
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).font(.orbitSubhead.weight(.medium))
                if let count {
                    Text(verbatim: "\(count)")
                        .font(.orbitFootnote.monospacedDigit())
                        .foregroundStyle(isSelected ? palette.onPrimary.opacity(0.7) : palette.text3)
                }
            }
            .foregroundStyle(isSelected ? palette.onPrimary : (hovered ? palette.text1 : palette.text2))
            .padding(.horizontal, 12)
            .frame(minHeight: 28)
            .background(isSelected ? palette.primaryFill : (hovered ? palette.surface2 : palette.surface1), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(OrbitPlainPressStyle())
        .onHover { hovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Game detail

/// Game detail (§5.2): the art across the top, the title, "Steam · Played 2 hr. ago · 64 GB", Stream (Primary),
/// Launch on PC (Secondary) and, while it runs, Quit on PC in red with a confirmation.
struct MacGameDetailSheet: View {
    let game: OrbitLibraryGame
    @ObservedObject var covers: OrbitGameCoverStore
    @ObservedObject var icons: OrbitAppIconStore
    var sunshineArt: NSImage?
    /// Nil hides the button.
    var streamReason: String?
    var streamsSunshineApp: Bool
    var onStream: () -> Void
    var onLaunch: (() -> Void)?
    var onQuit: (() -> Void)?
    @State private var confirmsQuit = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay { MacGameArtwork(game: game, covers: covers, icons: icons, sunshineArt: sunshineArt, portrait: false) }
                .clipped()
                .overlay(alignment: .topTrailing) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.text1)
                            .frame(width: 28, height: 28)
                            .orbitGlass(in: Circle(), interactive: true)
                    }
                    .buttonStyle(OrbitPlainPressStyle())
                    .keyboardShortcut(.cancelAction)
                    .padding(12)
                    .accessibilityLabel("Close")
                }
            VStack(alignment: .leading, spacing: 6) {
                Text(game.title)
                    .font(.orbitTitle)
                    .foregroundStyle(palette.text1)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    if game.isRunning {
                        Circle().fill(palette.positive).frame(width: 7, height: 7)
                        Text("Running ·").foregroundStyle(palette.text2)
                    }
                    Text(OrbitGameFormat.meta(game))
                }
                .font(.orbitFootnote)
                .foregroundStyle(palette.text2)
                VStack(spacing: 10) {
                    Button { dismiss(); onStream() } label: {
                        Label("Stream", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(OrbitPrimaryButtonStyle(size: .compact))
                    .keyboardShortcut(.defaultAction)
                    if let streamReason {
                        Text(streamReason)
                            .font(.orbitFootnote)
                            .foregroundStyle(palette.text2)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity)
                    }
                    if let onLaunch, game.canLaunch, !game.isRunning {
                        Button { dismiss(); onLaunch() } label: { Text("Launch on PC").frame(maxWidth: .infinity) }
                            .buttonStyle(OrbitSecondaryButtonStyle(size: .compact, fullWidth: true))
                    }
                    if game.isRunning, onQuit != nil {
                        if confirmsQuit {
                            Button(role: .destructive) { dismiss(); onQuit?() } label: { Text("Quit \(game.title)").frame(maxWidth: .infinity) }
                                .buttonStyle(OrbitDestructiveButtonStyle(size: .compact))
                            Button("Keep playing") { confirmsQuit = false }
                                .buttonStyle(OrbitTextButtonStyle())
                        } else {
                            Button("Quit on PC", role: .destructive) { confirmsQuit = true }
                                .buttonStyle(OrbitTextButtonStyle())
                                .foregroundStyle(palette.danger)
                        }
                    }
                }
                .padding(.top, 14)
                Text(streamsSunshineApp ? "Stream opens \(game.sunshineApp ?? game.title) through Sunshine."
                     : "Stream starts your desktop and opens the game through \(game.source.title).")
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
            .padding(20)
        }
        .frame(width: 440)
        .background(palette.bg0)
        .animation(OrbitMotion.state, value: confirmsQuit)
    }
}

/// Decoded Sunshine box art, so a scrolling grid doesn't decode the same image on every frame.
enum MacSunshineArtCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 200
        return cache
    }()

    static func image(_ data: Data?, key: String) -> NSImage? {
        guard let data, data.count > 64 else { return nil }
        let cacheKey = "\(key)#\(data.count)" as NSString
        if let image = cache.object(forKey: cacheKey) { return image }
        guard let image = NSImage(data: data) else { return nil }
        cache.setObject(image, forKey: cacheKey)
        return image
    }
}
