import MoonlightCore
import SwiftUI
import UIKit

// The Apple TV's building blocks for a 10-foot UI, on the shared design tokens (Shared/OrbitDesignSystem.swift):
// solid surfaces, one accent for data and selection, system text styles (never smaller than .callout) and the
// system's own focus effects (`.card`, `.bordered`, `.borderedProminent`). Nothing here draws its own focus ring,
// glow or glass.

// MARK: - Sizes

enum TVLayout {
    /// Between the cards of a shelf.
    static let shelfSpacing: CGFloat = 48
    /// Between the sections of a page.
    static let sectionSpacing: CGFloat = 64
    /// A portrait poster (2:3).
    static let poster = CGSize(width: 250, height: 375)
    /// A landscape card (16:9).
    static let wide = CGSize(width: 410, height: 231)
    /// A readings tile.
    static let tile = CGSize(width: 400, height: 220)
    static let ringDiameter: CGFloat = 220
    static let ringStroke: CGFloat = 18
    /// Room above and below a shelf's cards so the focus lift and its shadow are never cut.
    static let liftRoom: CGFloat = 28
}

/// The four tabs, in order. Play is first and has the focus when the app opens.
enum TVTab: Int, CaseIterable {
    case play, pc, audio, settings
}

// MARK: - Buttons

extension View {
    /// The one prominent action of a screen: a white capsule with a dark label (black and white do the work).
    func tvPrimaryButton() -> some View {
        modifier(TVPrimaryButtonModifier())
    }

    /// The confirmation step of a destructive action (Shut down, End task, Quit game).
    func tvDestructiveButton() -> some View {
        modifier(TVDestructiveButtonModifier())
    }

    /// A solid, non-focusable surface for content (no border, no shadow).
    func tvSurface(radius: CGFloat = OrbitRadius.card, padding: CGFloat = 32) -> some View {
        modifier(TVSurfaceModifier(radius: radius, padding: padding))
    }
}

private struct TVPrimaryButtonModifier: ViewModifier {
    @Environment(\.orbitPalette) private var palette

    func body(content: Content) -> some View {
        content
            .buttonStyle(.borderedProminent)
            .tint(palette.primaryFill)
            .foregroundStyle(palette.onPrimary)
    }
}

private struct TVDestructiveButtonModifier: ViewModifier {
    @Environment(\.orbitPalette) private var palette

    func body(content: Content) -> some View {
        content
            .buttonStyle(.borderedProminent)
            .tint(palette.danger)
            .foregroundStyle(Color.white)
    }
}

private struct TVSurfaceModifier: ViewModifier {
    var radius: CGFloat
    var padding: CGFloat
    @Environment(\.orbitPalette) private var palette

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surface1, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

// MARK: - Text

/// A section's title in `.title3` bold, with an optional line under it. No icon, no uppercase, no tracking.
struct TVSectionTitle: View {
    var title: String
    var subtitle: String?
    @Environment(\.orbitPalette) private var palette

    init(_ title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.title3.bold())
                .foregroundStyle(palette.text1)
                .lineLimit(2)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(palette.text2)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A status with a dot ("● Online"), or a lock glyph for a locked PC. Never a filled capsule.
struct TVStatusLabel: View {
    var text: String
    var tint: Color
    var symbol: String? = nil
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            if let symbol {
                Image(systemName: symbol).foregroundStyle(palette.text2)
            } else {
                Circle().fill(tint).frame(width: 14, height: 14)
            }
            Text(text)
                .foregroundStyle(palette.text2)
                .lineLimit(1)
        }
        .font(.callout.weight(.medium))
        .accessibilityElement(children: .combine)
    }
}

/// "Labs", "Pro": a hairline capsule with no fill.
struct TVBadge: View {
    var text: String
    var tint: Color? = nil
    @Environment(\.orbitPalette) private var palette

    init(_ text: String, tint: Color? = nil) {
        self.text = text
        self.tint = tint
    }

    var body: some View {
        Text(text)
            .font(.callout.weight(.semibold))
            .foregroundStyle(tint ?? palette.text2)
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .overlay(Capsule().strokeBorder(palette.text3.opacity(0.6), lineWidth: 1.5))
            .fixedSize()
    }
}

/// Centred in the free space with no card behind it: a glyph, a title, what to do, and at most one action.
struct TVEmptyState<Action: View>: View {
    var symbol: String
    var title: String
    var message: String
    var action: Action
    @Environment(\.orbitPalette) private var palette

    init(symbol: String, title: String, message: String, @ViewBuilder action: () -> Action) {
        self.symbol = symbol
        self.title = title
        self.message = message
        self.action = action()
    }

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: symbol)
                .font(.system(size: 72, weight: .light))
                .foregroundStyle(palette.text3)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
                .foregroundStyle(palette.text1)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.callout)
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 900)
                .fixedSize(horizontal: false, vertical: true)
            action.padding(.top, 12)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .focusSection()
    }
}

extension TVEmptyState where Action == EmptyView {
    init(symbol: String, title: String, message: String) {
        self.init(symbol: symbol, title: title, message: message) { EmptyView() }
    }
}

// MARK: - Shelves

/// A titled row of cards: a horizontal scroll view that never clips the focus lift, one focus section per shelf.
struct TVShelf<Content: View>: View {
    var title: String
    var subtitle: String?
    var spacing: CGFloat = TVLayout.shelfSpacing
    var content: Content

    init(_ title: String, subtitle: String? = nil, spacing: CGFloat = TVLayout.shelfSpacing, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TVSectionTitle(title, subtitle: subtitle)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: spacing) {
                    content
                }
                .padding(.vertical, TVLayout.liftRoom)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }
}

// MARK: - Rings

/// One reading of the PC tab's hero: a 220 pt ring (stroke 18) with the value in rounded `.title2` inside, the label
/// and a caption under it, like the iPhone's ring cluster.
struct TVRingStat: View {
    var item: OrbitRingItem
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        VStack(spacing: 18) {
            OrbitRing(progress: item.progress, tint: item.tint ?? palette.loadTint(item.progress), lineWidth: TVLayout.ringStroke)
                .frame(width: TVLayout.ringDiameter, height: TVLayout.ringDiameter)
                .overlay {
                    TVValueText(value: item.value, unit: item.unit, font: .title2, color: palette.text1)
                        .padding(36)
                }
            Text(item.label)
                .font(.headline)
                .foregroundStyle(palette.text1)
                .lineLimit(1)
            Text(verbatim: item.caption ?? " ")
                .font(.callout.monospacedDigit())
                .foregroundStyle(palette.text2)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(width: TVLayout.ringDiameter + 40)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.label)
        .accessibilityValue([item.value + (item.unit ?? ""), item.caption].compactMap { $0 }.joined(separator: ", "))
    }
}

/// A number in SF Pro Rounded with monospaced digits and its unit after it in the secondary colour.
struct TVValueText: View {
    var value: String
    var unit: String?
    var font: Font.TextStyle = .title2
    var color: Color? = nil
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        let number = Text(verbatim: value)
            .font(.system(font, design: .rounded).weight(.bold).monospacedDigit())
            .foregroundStyle(color ?? palette.text1)
        Group {
            if let unit, !unit.isEmpty {
                let spaced = unit.hasPrefix("°") || unit == "%" ? unit : " " + unit
                Text("\(number)\(Text(verbatim: spaced).font(.callout.weight(.semibold)).foregroundStyle(palette.text2))")
            } else {
                number
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .allowsTightening(true)
        .contentTransition(.numericText())
    }
}

/// A horizontal bar: the accent (or `tint`) on its track.
struct TVLevelBar: View {
    var fraction: Double?
    var tint: Color? = nil
    var height: CGFloat = 16
    @Environment(\.orbitPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill((tint ?? palette.accent).opacity(0.18))
                if let fraction, fraction.isFinite {
                    Capsule()
                        .fill(tint ?? palette.accent)
                        .frame(width: max(height, geometry.size.width * min(1, max(0, fraction))))
                }
            }
        }
        .frame(height: height)
        .animation(reduceMotion ? nil : OrbitMotion.quick, value: fraction)
        .accessibilityHidden(true)
    }
}

// MARK: - Game art

/// Decoded Sunshine box art, so shelves don't decode the same JPEG on every frame.
enum TVSunshineArtCache {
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

/// A dark tonal gradient chosen from the title, so a game without art still gets its own calm colour
/// (the same one every time, on every device).
enum TVTonalArt {
    static func hue(for title: String) -> Double {
        var hash: UInt32 = 2_166_136_261
        for scalar in title.unicodeScalars {
            hash ^= scalar.value
            hash = hash &* 16_777_619
        }
        return Double(hash % 360) / 360
    }

    static func gradient(for title: String) -> LinearGradient {
        let hue = hue(for: title)
        return LinearGradient(colors: [Color(hue: hue, saturation: 0.42, brightness: 0.36),
                                       Color(hue: (hue + 0.07).truncatingRemainder(dividingBy: 1), saturation: 0.5, brightness: 0.13)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// A game's art filling the frame it is given: the cover (from the PC, else the public URL), else Sunshine's box art,
/// else the exe icon on its tonal tile, else large initials on the tile. Never a gamepad symbol pretending to be art.
struct TVGameArt: View {
    enum Shape { case portrait, landscape }

    let game: OrbitLibraryGame
    @ObservedObject var covers: OrbitGameCoverStore
    @ObservedObject var icons: OrbitAppIconStore
    var sunshineArt: UIImage?
    var shape: Shape = .portrait

    var body: some View {
        ZStack {
            if let image = covers.image(for: game) ?? sunshineArt {
                Color.black
                    .overlay {
                        Image(uiImage: image)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFill()
                    }
                    .clipped()
                    .transition(.opacity)
            } else if let icon = icons.image(for: game.iconID) {
                tonalTile(initials: false)
                    .overlay {
                        Image(uiImage: icon)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: 112, height: 112)
                    }
            } else {
                tonalTile(initials: true)
            }
        }
        .animation(.easeOut(duration: 0.25), value: covers.image(for: game) != nil)
        .task(id: "\(game.id)|\(game.coverID ?? "")|\(icons.scopeVersion)") {
            icons.request(game.iconID)
            await covers.load(game)
        }
        .accessibilityHidden(true)
    }

    private func tonalTile(initials: Bool) -> some View {
        Rectangle()
            .fill(TVTonalArt.gradient(for: game.title))
            // Landscape cards carry the title over their bottom edge, so the initials move to the top corner there.
            .overlay(alignment: shape == .portrait ? .center : .topLeading) {
                if initials {
                    Text(verbatim: game.monogram)
                        .font(.system(size: shape == .portrait ? 96 : 50, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.white.opacity(shape == .portrait ? 0.55 : 0.4))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(20)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: game.source.symbol)
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.4))
                    .padding(20)
            }
    }
}

/// "● Running" in `positive`, on art.
struct TVRunningBadge: View {
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(palette.positive).frame(width: 14, height: 14)
            Text("Running")
        }
        .font(.callout.weight(.semibold))
        .foregroundStyle(Color.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.6), in: Capsule())
    }
}

// MARK: - Small helpers

enum TVFormat {
    /// "—" for a missing reading, never 0.
    static func value(_ value: Double?, _ format: String) -> String? {
        guard let value, value.isFinite else { return nil }
        return String(format: format, value)
    }

    static func whole(_ value: Double) -> String { String(Int(value.rounded())) }

    static func gigabytes(_ value: Double) -> String { String(format: value >= 100 ? "%.0f" : "%.1f", value) }
}
