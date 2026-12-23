import SwiftUI

// Orbit's design system: one file of tokens and components shared by every target (iPhone/iPad, Mac,
// Apple TV, Apple Watch, widgets and Watch complications). The values follow the premium redesign spec:
// calm solid surfaces, black and white doing the work, one accent per theme used for data and selection,
// SF Pro Rounded with monospaced digits for every number, Liquid Glass only for chrome that floats.
//
// The resolved palette travels through the environment (`@Environment(\.orbitPalette)`); on iPhone and iPad
// `.orbitAppearance()` builds it from the stored theme and background. Everything here is SwiftUI only (no UIKit
// or AppKit), so it compiles on every platform.

// MARK: - Colour helpers

extension Color {
    /// An sRGB colour from a `0xRRGGBB` literal, the way the design spec writes its tokens.
    init(orbitRGB rgb: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255,
            opacity: opacity
        )
    }
}

// MARK: - Theme accents

/// One theme's accent. `dark` fills rings, bars, sliders, toggles and the selected tab, and in dark mode it is also
/// the text accent; `light` is the darker text accent for light mode. Free themes change nothing but this; the Orbit
/// Pro themes also carry `surfaceHue`, a hue mixed very lightly into the background and surfaces (see `OrbitPalette`)
/// so each one keeps a look of its own, as the themes people bought did before the redesign.
struct OrbitThemeAccent: Equatable, Sendable {
    let dark: UInt32
    let light: UInt32
    /// The hue tinting `bg0` and the surfaces in dark mode; nil keeps the neutral near black (free themes, Deep Field).
    let surfaceHue: UInt32?

    init(dark: UInt32, light: UInt32, surfaceHue: UInt32? = nil) {
        self.dark = dark
        self.light = light
        self.surfaceHue = surfaceHue
    }

    var darkColor: Color { Color(orbitRGB: dark) }
    var lightColor: Color { Color(orbitRGB: light) }

    /// sRGB hex without `#` of the dark accent (Apple Watch and widgets take hex strings).
    var darkHex: String { String(format: "%06X", dark) }

    /// The accent for a stored theme name (`orbit.theme`, `mac.theme`, the Live Activity accent). Unknown names
    /// get the default Orbit cyan. The raw values never change, so purchases and iCloud sync keep working.
    static func forTheme(_ rawValue: String) -> OrbitThemeAccent {
        switch rawValue {
        case "ocean": OrbitThemeAccent(dark: 0x0A84FF, light: 0x0066CC)
        case "aurora": OrbitThemeAccent(dark: 0x63E6BE, light: 0x0B7A5C)
        case "violet": OrbitThemeAccent(dark: 0xBF9BFF, light: 0x6B46C9)
        case "ember": OrbitThemeAccent(dark: 0xFF9F5A, light: 0xB04F0F)
        case "graphite": OrbitThemeAccent(dark: 0xC7CBD1, light: 0x4A4F57)
        case "signal": OrbitThemeAccent(dark: 0xFF7A1A, light: 0xB84A00)
        case "cyberpunk": OrbitThemeAccent(dark: 0xFF3D9A, light: 0xC2136B, surfaceHue: 0xB8467F)
        case "solarGold": OrbitThemeAccent(dark: 0xFFCC4D, light: 0x8A6500, surfaceHue: 0xB08A3A)
        case "crimson": OrbitThemeAccent(dark: 0xFF5A5F, light: 0xC4262E, surfaceHue: 0xB04A4E)
        case "matrix": OrbitThemeAccent(dark: 0x4CE38A, light: 0x137A3E, surfaceHue: 0x3F9A66)
        case "arctic": OrbitThemeAccent(dark: 0xA9C7FF, light: 0x3D5FA8, surfaceHue: 0x5F7FB8)
        case "sakura": OrbitThemeAccent(dark: 0xFFA3C8, light: 0xB23A73, surfaceHue: 0xB86A8C)
        case "titanium": OrbitThemeAccent(dark: 0xD4CCBF, light: 0x6B6458, surfaceHue: 0x9A9080)
        case "deepField": OrbitThemeAccent(dark: 0x8C8AFF, light: 0x4E49D6)
        default: .orbit
        }
    }

    /// Orbit (stored as `noir`), the default: the brand cyan, used sparingly.
    static let orbit = OrbitThemeAccent(dark: 0x64D2FF, light: 0x0A7EA8)
}

// MARK: - Background

/// The canvas behind every page (`orbit.background`). Near black is the default; Black is for OLED screens at night.
enum OrbitBackgroundStyle: String, CaseIterable, Identifiable, Sendable {
    case nearBlack, black

    static let storageKey = "orbit.background"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .nearBlack: "Near black"
        case .black: "Black"
        }
    }

    /// The value stored on this device, or the default.
    static var current: OrbitBackgroundStyle {
        UserDefaults.standard.string(forKey: storageKey).flatMap(OrbitBackgroundStyle.init(rawValue:)) ?? .nearBlack
    }
}

// MARK: - Shared appearance (widgets)

/// The iPhone app's theme and background, mirrored into the App Group so the widgets (another process) follow
/// the app. The iPhone/iPad app writes it from `.orbitAppearance()`; everything else only reads it.
enum OrbitSharedAppearance {
    static let appGroupID = "group.com.dimitrie.orbit"
    static let themeKey = "orbit.shared.theme"
    static let backgroundKey = "orbit.shared.background"

    private static var defaults: UserDefaults? { UserDefaults(suiteName: appGroupID) }

    /// The app's theme name (`noir` until the app has written one).
    static var theme: String { defaults?.string(forKey: themeKey) ?? "noir" }

    static var background: OrbitBackgroundStyle {
        defaults?.string(forKey: backgroundKey).flatMap(OrbitBackgroundStyle.init(rawValue:)) ?? .nearBlack
    }

    /// Saves the app's choice. True when it changed, so the caller reloads the widgets.
    @discardableResult
    static func store(theme: String, background: OrbitBackgroundStyle) -> Bool {
        guard let defaults,
              defaults.string(forKey: themeKey) != theme || defaults.string(forKey: backgroundKey) != background.rawValue else { return false }
        defaults.set(theme, forKey: themeKey)
        defaults.set(background.rawValue, forKey: backgroundKey)
        return true
    }

    /// The app's palette, or `theme` instead of the app's theme. Dark, like the app until light mode lands.
    static func palette(theme override: String? = nil, isDark: Bool = true) -> OrbitPalette {
        OrbitPalette(accent: .forTheme(override ?? theme), background: background, isDark: isDark)
    }
}

// MARK: - Palette

/// Every colour a view needs, resolved for one theme accent, background and colour scheme.
/// Read it with `@Environment(\.orbitPalette)`; never hard-code `.white.opacity(…)` in new views.
struct OrbitPalette: Equatable, Sendable {
    let isDark: Bool

    /// Page background, every tab.
    let bg0: Color
    /// Cards, tiles, list rows, sheets on iOS 17.
    let surface1: Color
    /// Controls sitting on `bg0`: chips, icon buttons, secondary buttons, search field.
    let surface2: Color
    /// Controls inside a card: secondary button in a card, segmented track, text field.
    let surface3: Color
    /// Only around images and cover art (and the hairline badge).
    let hairline: Color
    /// List separators, inset to the text.
    let separator: Color
    /// Titles, values, body.
    let text1: Color
    /// Subtitles, units, metadata.
    let text2: Color
    /// Low-priority metadata ("last seen 22:14").
    let text3: Color
    /// Chevrons and decorative glyphs only, never text.
    let glyph: Color
    /// Disabled labels.
    let disabled: Color
    /// The primary button and the selected chip.
    let primaryFill: Color
    /// Label on `primaryFill`.
    let onPrimary: Color
    /// Under the stream overlay and under cover-art titles.
    let scrim: Color

    /// Data and selection: rings, bars, sliders, toggles, the selected tab.
    let accent: Color
    /// Text and glyphs in the accent colour on surfaces.
    let accentText: Color
    /// The empty part of a ring or bar.
    let track: Color

    /// The "Online" dot, the "Running" dot on a game. Never a fill.
    let positive: Color
    /// High load (≥ 85 %), the power countdown, "Waking…".
    let warning: Color
    /// Very high load (≥ 95 %), destructive confirmations, Shut down, errors.
    let danger: Color

    init(accent: OrbitThemeAccent = .orbit, background: OrbitBackgroundStyle = .nearBlack, isDark: Bool = true) {
        self.isDark = isDark
        if isDark {
            let oled = background == .black
            // Pro themes: a deep, low-saturation tint of the theme's hue mixed into the neutral base, a little more on
            // the surfaces than on the page. With the Black background the page stays black and the tint is minimal.
            let hue = accent.surfaceHue
            bg0 = Color(orbitRGB: OrbitPalette.tinted(oled ? 0x000000 : 0x0E0E10, hue, oled ? 0 : 0.06))
            surface1 = Color(orbitRGB: OrbitPalette.tinted(oled ? 0x121214 : 0x18181B, hue, oled ? 0.03 : 0.08))
            surface2 = Color(orbitRGB: OrbitPalette.tinted(oled ? 0x1C1C1F : 0x232327, hue, oled ? 0.035 : 0.09))
            surface3 = Color(orbitRGB: OrbitPalette.tinted(oled ? 0x26262A : 0x2C2C31, hue, oled ? 0.04 : 0.10))
            hairline = Color(orbitRGB: 0xFFFFFF, opacity: oled ? 0.10 : 0.08)
            separator = Color(orbitRGB: 0xFFFFFF, opacity: 0.10)
            text1 = Color(orbitRGB: 0xF5F5F7)
            text2 = Color(orbitRGB: 0xA1A1A6)
            text3 = Color(orbitRGB: 0x8A8A8F)
            glyph = Color(orbitRGB: 0x5A5A5F)
            disabled = Color(orbitRGB: 0x48484A)
            primaryFill = Color(orbitRGB: 0xF5F5F7)
            onPrimary = Color(orbitRGB: oled ? 0x000000 : 0x0E0E10)
            scrim = Color(orbitRGB: 0x000000, opacity: oled ? 0.60 : 0.55)
            self.accent = accent.darkColor
            accentText = accent.darkColor
            track = accent.darkColor.opacity(0.18)
            positive = Color(orbitRGB: 0x32D74B)
            warning = Color(orbitRGB: 0xFF9F0A)
            danger = Color(orbitRGB: 0xFF453A)
        } else {
            bg0 = Color(orbitRGB: 0xF2F2F7)
            surface1 = Color(orbitRGB: 0xFFFFFF)
            surface2 = Color(orbitRGB: 0xE5E5EA)
            surface3 = Color(orbitRGB: 0xF2F2F7)
            hairline = Color(orbitRGB: 0x000000, opacity: 0.08)
            separator = Color(orbitRGB: 0x3C3C43, opacity: 0.20)
            text1 = Color(orbitRGB: 0x111113)
            text2 = Color(orbitRGB: 0x6C6C70)
            text3 = Color(orbitRGB: 0x7C7C80)
            glyph = Color(orbitRGB: 0xAEAEB2)
            disabled = Color(orbitRGB: 0xC7C7CC)
            primaryFill = Color(orbitRGB: 0x111113)
            onPrimary = Color(orbitRGB: 0xFFFFFF)
            scrim = Color(orbitRGB: 0x000000, opacity: 0.25)
            self.accent = accent.darkColor
            accentText = accent.lightColor
            track = accent.darkColor.opacity(0.14)
            positive = Color(orbitRGB: 0x248A3D)
            warning = Color(orbitRGB: 0xB25000)
            danger = Color(orbitRGB: 0xD70015)
        }
    }

    /// Dark, near black, Orbit cyan: what a view sees before `.orbitAppearance()` sets the real one.
    static let standard = OrbitPalette()

    /// `base` with `amount` (0…1) of `hue` mixed in, per sRGB channel; `base` itself when there is no hue.
    static func tinted(_ base: UInt32, _ hue: UInt32?, _ amount: Double) -> UInt32 {
        guard let hue, amount > 0 else { return base }
        func channel(_ value: UInt32, _ shift: UInt32) -> Double { Double((value >> shift) & 0xFF) }
        var result: UInt32 = 0
        for shift: UInt32 in [16, 8, 0] {
            let mixed = channel(base, shift) * (1 - amount) + channel(hue, shift) * amount
            result |= UInt32(min(255, max(0, mixed.rounded()))) << shift
        }
        return result
    }

    /// The fill for a load reading: the accent (or the colour the user gave it), `warning` from 85 %, `danger`
    /// from 95 %. `nil` stays the accent.
    func loadTint(_ fraction: Double?, base: Color? = nil) -> Color {
        guard let fraction, fraction.isFinite else { return base ?? accent }
        if fraction >= 0.95 { return danger }
        if fraction >= 0.85 { return warning }
        return base ?? accent
    }

    /// The colour of a value's text: `text1`, or the heat colour when the reading is hot.
    func valueColor(_ fraction: Double?) -> Color {
        guard let fraction, fraction.isFinite, fraction >= 0.85 else { return text1 }
        return fraction >= 0.95 ? danger : warning
    }
}

private struct OrbitPaletteKey: EnvironmentKey {
    static let defaultValue = OrbitPalette.standard
}

/// How deep a view sits: 0 on the page canvas, 1 inside a card. Secondary and icon buttons read it to pick
/// `surface2` (on the canvas) or `surface3` (in a card) without every call site saying so.
private struct OrbitSurfaceLevelKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    var orbitPalette: OrbitPalette {
        get { self[OrbitPaletteKey.self] }
        set { self[OrbitPaletteKey.self] = newValue }
    }

    var orbitSurfaceLevel: Int {
        get { self[OrbitSurfaceLevelKey.self] }
        set { self[OrbitSurfaceLevelKey.self] = newValue }
    }
}

// MARK: - Platform density

/// The Mac app is used with a pointer at a desk, so it takes a denser cut of the same system: Mac text sizes, smaller
/// radii and shorter controls that also answer to hover. Colours, motion and button kinds are the same everywhere.
#if os(macOS)
let orbitIsMac = true
#else
let orbitIsMac = false
#endif

// MARK: - Typography

/// Text styles. Every one scales with Dynamic Type. No tracking and no uppercase labels anywhere. On the Mac, where
/// `subheadline` is 11 pt and `footnote` 10 pt, secondary text moves one step up so it stays comfortable to read.
extension Font {
    /// Tab titles, the PC name header (34 bold).
    static let orbitDisplay = Font.largeTitle.bold()
    /// Sheet titles: Power, Game detail (22 bold).
    static let orbitTitle = orbitIsMac ? Font.title2.weight(.semibold) : Font.title2.bold()
    /// Section headers on scrolling pages (20 bold).
    static let orbitSection = orbitIsMac ? Font.title3.weight(.semibold) : Font.title3.bold()
    /// Card titles, primary and secondary button labels (17 semibold).
    static let orbitHeadline = Font.headline
    /// List row titles (17).
    static let orbitBody = Font.body
    /// Ring labels, chips (15).
    static let orbitSubhead = orbitIsMac ? Font.callout : Font.subheadline
    /// Tile labels, compact button labels, text buttons (15 semibold).
    static let orbitSubheadStrong = orbitIsMac ? Font.callout.weight(.semibold) : Font.subheadline.weight(.semibold)
    /// Metadata, ring captions, quick-button labels (13).
    static let orbitFootnote = orbitIsMac ? Font.subheadline : Font.footnote
    /// The smallest text in the iPhone, iPad and Mac apps (12).
    static let orbitCaption = Font.caption
    /// Widgets, the Live Activity and Apple Watch only (11).
    static let orbitCaption2 = Font.caption2
    /// "GB", "W", "%" after a number, baseline aligned, in `text2` (15 semibold).
    static let orbitUnit = orbitIsMac ? Font.callout.weight(.medium) : Font.subheadline.weight(.semibold)
}

/// SF Pro Rounded with monospaced digits for every number, scaled with Dynamic Type.
enum OrbitNumberStyle: Sendable {
    /// 44 bold: the countdown, FPS in the stream card, the bitrate value.
    case hero
    /// 26 bold: the value inside a 104 pt ring.
    case ring
    /// 28 semibold: a metric tile's value.
    case stat
    /// 17 semibold: values on the right of list rows.
    case row
    /// 20 semibold: inline stat lines (FPS in a card).
    case inline

    var size: CGFloat {
        switch self {
        case .hero: orbitIsMac ? 40 : 44
        case .ring: orbitIsMac ? 21 : 26
        case .stat: orbitIsMac ? 24 : 28
        case .row: orbitIsMac ? 13 : 17
        case .inline: orbitIsMac ? 17 : 20
        }
    }

    var weight: Font.Weight {
        switch self {
        case .hero, .ring: .bold
        case .stat, .row, .inline: .semibold
        }
    }

    var textStyle: Font.TextStyle {
        switch self {
        case .hero: .largeTitle
        case .ring, .stat: .title
        case .row: .body
        case .inline: .title3
        }
    }
}

private struct OrbitNumberFontModifier: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight

    init(_ style: OrbitNumberStyle) {
        _size = ScaledMetric(wrappedValue: style.size, relativeTo: style.textStyle)
        weight = style.weight
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: .rounded).monospacedDigit())
    }
}

extension View {
    /// SF Pro Rounded, monospaced digits, scaled with Dynamic Type.
    func orbitNumberFont(_ style: OrbitNumberStyle) -> some View {
        modifier(OrbitNumberFontModifier(style))
    }
}

/// A number with its unit ("12.4" + "GB"), baseline aligned, shrinking as one piece (never below 60 %) instead
/// of clipping. `color` overrides `text1` for hot readings.
struct OrbitValueText: View {
    var value: String
    var unit: String? = nil
    var style: OrbitNumberStyle = .stat
    var color: Color? = nil
    @Environment(\.orbitPalette) private var palette
    @ScaledMetric private var size: CGFloat

    init(_ value: String, unit: String? = nil, style: OrbitNumberStyle = .stat, color: Color? = nil) {
        self.value = value
        self.unit = unit
        self.style = style
        self.color = color
        _size = ScaledMetric(wrappedValue: style.size, relativeTo: style.textStyle)
    }

    var body: some View {
        let number = Text(verbatim: value)
            .font(.system(size: size, weight: style.weight, design: .rounded).monospacedDigit())
            .foregroundStyle(color ?? palette.text1)
        Group {
            if let unit, !unit.isEmpty {
                let unitText = Text(verbatim: (unit.hasPrefix("°") || unit == "%" ? "" : " ") + unit)
                    .font(.orbitUnit)
                    .foregroundStyle(palette.text2)
                Text("\(number)\(unitText)")
            } else {
                number
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .allowsTightening(true)
        .contentTransition(.numericText())
    }

    /// Splits "12.4 GB", "24%", "48°C" or "115 FPS" into number and unit. Anything else ("3h 12m", "—") is all value.
    static func split(_ text: String) -> (value: String, unit: String?) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.first, first.isNumber || first == "-" || first == "−" else { return (trimmed, nil) }
        var numberEnd = trimmed.startIndex
        for index in trimmed.indices {
            let character = trimmed[index]
            if character.isNumber || character == "." || character == "," || (index == trimmed.startIndex && (character == "-" || character == "−")) {
                numberEnd = trimmed.index(after: index)
            } else {
                break
            }
        }
        let number = String(trimmed[..<numberEnd])
        let rest = trimmed[numberEnd...].trimmingCharacters(in: .whitespaces)
        guard !number.isEmpty, !rest.isEmpty, !rest.contains(" "), rest.count <= 5 else { return (trimmed, nil) }
        return (number, rest)
    }
}

// MARK: - Shape, spacing, motion

/// Corner radii, always used with `style: .continuous`. A shape inside a card with 16 pt padding gets 8 (24 − 16)
/// or becomes a capsule.
enum OrbitRadius {
    /// Cards and list groups on scrolling pages.
    static let card: CGFloat = orbitIsMac ? 16 : 24
    /// Metric tiles.
    static let tile: CGFloat = orbitIsMac ? 16 : 20
    /// Text fields, segmented tracks, the trackpad surface's inner corner.
    static let control: CGFloat = orbitIsMac ? 8 : 12
    /// Portrait game covers.
    static let cover: CGFloat = orbitIsMac ? 10 : 12
    /// Landscape game art, stream card art.
    static let coverWide: CGFloat = orbitIsMac ? 14 : 16
    /// The 30 pt glyph square in Settings rows.
    static let glyph: CGFloat = orbitIsMac ? 7 : 8
}

/// The 4 pt grid.
enum OrbitSpacing {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let s: CGFloat = 12
    static let m: CGFloat = 16
    static let l: CGFloat = 20
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    static let xxxl: CGFloat = 40

    /// Between sections.
    static let section: CGFloat = 32
    /// Section header to its content, and between cards or tiles.
    static let item: CGFloat = 12
    /// Inside a card.
    static let cardPadding: CGFloat = 16
    /// List rows.
    static let rowMinHeight: CGFloat = orbitIsMac ? 44 : 52
    static let rowVerticalPadding: CGFloat = orbitIsMac ? 9 : 12
    static let rowIconColumn: CGFloat = orbitIsMac ? 22 : 28
    /// The smallest tap target anywhere (a pointer needs less than a finger).
    static let minTapTarget: CGFloat = orbitIsMac ? 28 : 44

    /// Screen gutter: 20 at widths of 390 pt and more, 16 below (SE, mini).
    static func gutter(forWidth width: CGFloat) -> CGFloat { width >= 390 ? 20 : 16 }
}

/// Springs without bounce for everything but a flick. Under Reduce Motion use `resolved(_:reduceMotion:)`:
/// state changes cross-fade and rings jump to their value.
enum OrbitMotion {
    /// Button presses and toggles.
    static let quick = Animation.spring(duration: 0.25, bounce: 0)
    /// Layout and state changes.
    static let state = Animation.spring(duration: 0.35, bounce: 0)
    /// A ring or bar filling.
    static let ring = Animation.spring(duration: 0.6, bounce: 0)
    /// Only after a flick (trackpad momentum).
    static let fling = Animation.spring(duration: 0.4, bounce: 0.2)

    /// Press feedback, from touch-down.
    static let pressScale: CGFloat = 0.97
    static let pressOpacity: Double = 0.85
    /// A disabled button, as a whole.
    static let disabledOpacity: Double = 0.35

    /// The animation to use, honouring Reduce Motion: a short cross-fade instead of movement, none for rings.
    static func resolved(_ animation: Animation, reduceMotion: Bool) -> Animation? {
        guard reduceMotion else { return animation }
        return animation == ring ? nil : .easeInOut(duration: 0.2)
    }
}

/// Whether the app's "Haptic Feedback" switch is on (`orbit.haptics`, on by default).
enum OrbitHapticsPreference {
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: "orbit.haptics") as? Bool ?? true }
}

// MARK: - Surfaces

private struct OrbitCardModifier: ViewModifier {
    var radius: CGFloat
    @Environment(\.orbitPalette) private var palette

    func body(content: Content) -> some View {
        content
            .environment(\.orbitSurfaceLevel, 1)
            .background(palette.surface1, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

private struct OrbitCanvasModifier: ViewModifier {
    @Environment(\.orbitPalette) private var palette

    func body(content: Content) -> some View {
        content.background(palette.bg0.ignoresSafeArea())
    }
}

extension View {
    /// A solid content card: `surface1`, continuous corners, no border, no shadow. Controls inside it use `surface3`.
    func orbitCard(radius: CGFloat = OrbitRadius.card) -> some View {
        modifier(OrbitCardModifier(radius: radius))
    }

    /// The flat page background (`bg0`) behind everything, to the screen edges.
    func orbitCanvas() -> some View {
        modifier(OrbitCanvasModifier())
    }

    /// Liquid Glass for chrome that floats over content (accessories, overlay toolbars, buttons over art), never for
    /// cards. Before iOS 26 / macOS 26 / tvOS 26 / watchOS 26 it is a thin material with a hairline and a soft shadow.
    @ViewBuilder
    func orbitGlass<S: InsettableShape>(in shape: S, interactive: Bool = false) -> some View {
        if #available(iOS 26, macOS 26, tvOS 26, watchOS 26, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
        }
    }
}

// MARK: - Buttons

/// Sizes for capsule buttons. Heights are minimums, so larger text grows the button instead of clipping it.
/// The Mac's are 36, 30 and 26 pt.
enum OrbitButtonSize: Sendable {
    /// 52 pt, `headline`.
    case large
    /// 40 pt, `subhead.semibold`.
    case compact
    /// 32 pt, `subhead.semibold` (the accessory's Cancel).
    case mini

    var minHeight: CGFloat {
        switch self {
        case .large: orbitIsMac ? 36 : 52
        case .compact: orbitIsMac ? 30 : 40
        case .mini: orbitIsMac ? 26 : 32
        }
    }

    var font: Font {
        switch self {
        case .large: .orbitHeadline
        case .compact: orbitIsMac ? .orbitHeadline : .orbitSubheadStrong
        case .mini: .orbitSubheadStrong
        }
    }

    var horizontalPadding: CGFloat {
        switch self {
        case .large: orbitIsMac ? 20 : 22
        case .compact: orbitIsMac ? 14 : 16
        case .mini: orbitIsMac ? 11 : 12
        }
    }

    var verticalPadding: CGFloat { orbitIsMac ? 4 : 8 }
}

private enum OrbitButtonKind {
    case primary, secondary, destructive, text
}

/// Shared body of the capsule button styles, as a view so it can read the environment.
private struct OrbitButtonBody: View {
    let kind: OrbitButtonKind
    let size: OrbitButtonSize
    let fullWidth: Bool
    let labelColor: Color?
    let haptic: Bool
    let configuration: ButtonStyleConfiguration
    @Environment(\.orbitPalette) private var palette
    @Environment(\.orbitSurfaceLevel) private var surfaceLevel
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    /// Disabled buttons stay legible (WCAG AA): a neutral capsule with `text2`, not a faded white one.
    private var disabledForeground: Color { kind == .text ? palette.text3 : palette.text2 }

    private var fill: Color {
        if !isEnabled, kind != .text { return surfaceLevel > 0 ? palette.surface3 : palette.surface2 }
        switch kind {
        case .primary: return palette.primaryFill
        case .secondary: return surfaceLevel > 0 || hovered ? palette.surface3 : palette.surface2
        case .destructive: return palette.danger
        case .text: return .clear
        }
    }

    private var foreground: Color {
        if let labelColor { return labelColor }
        switch kind {
        case .primary: return palette.onPrimary
        case .secondary: return palette.text1
        case .destructive: return .white
        case .text: return palette.accentText
        }
    }

    var body: some View {
        let pressed = configuration.isPressed
        Group {
            if kind == .text {
                configuration.label
                    .font(.orbitSubheadStrong)
                    .frame(minHeight: OrbitSpacing.minTapTarget)
                    .contentShape(Rectangle())
            } else {
                configuration.label
                    .font(size.font)
                    .padding(.horizontal, size.horizontalPadding)
                    .padding(.vertical, size.verticalPadding)
                    .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: size.minHeight)
                    .background(fill, in: Capsule())
                    .overlay { OrbitHoverWash(isOn: hovered && isEnabled, shape: Capsule(), onLightFill: kind == .primary) }
                    .contentShape(Capsule())
            }
        }
        .foregroundStyle(isEnabled ? foreground : disabledForeground)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .allowsTightening(true)
        .scaleEffect(pressed && !reduceMotion ? OrbitMotion.pressScale : 1)
        .opacity(isEnabled ? (pressed ? OrbitMotion.pressOpacity : (hovered && kind == .text ? 0.8 : 1)) : 1)
        .orbitFocusShape(.capsule)
        .animation(OrbitMotion.quick, value: pressed)
        .orbitPointerHover($hovered)
        .sensoryFeedback(.impact(weight: .light), trigger: pressed) { _, isDown in
            haptic && isDown && OrbitHapticsPreference.isEnabled
        }
    }
}

/// The Mac's hover feedback on a filled control: a faint light wash, or a faint shade on the white primary button.
/// Nothing on touch platforms, where `orbitPointerHover` never reports a pointer.
private struct OrbitHoverWash<S: Shape>: View {
    var isOn: Bool
    var shape: S
    var onLightFill = false

    var body: some View {
        shape
            .fill(onLightFill ? Color.black.opacity(0.08) : Color.white.opacity(0.06))
            .opacity(isOn ? 1 : 0)
            .animation(.easeOut(duration: 0.12), value: isOn)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Follows the pointer on the Mac; does nothing on the other platforms.
    @ViewBuilder
    func orbitPointerHover(_ hovered: Binding<Bool>) -> some View {
        #if os(macOS)
        onHover { hovered.wrappedValue = $0 }
        #else
        self
        #endif
    }
}

/// How the ring of a game controller's choice sits on a control. Only the iPhone and iPad app draws one (Orbit/Controller).
struct OrbitFocusShape: Equatable {
    /// Nil is a capsule.
    var radius: CGFloat?
    /// How far outside the control the ring runs; negative is inside, for rows in a clipped group.
    var outset: CGFloat

    /// Concentric with the group's own corners.
    static let row = OrbitFocusShape(radius: OrbitRadius.card - 4, outset: -4)
    static let capsule = OrbitFocusShape(radius: nil, outset: 5)
    /// For the halves of a clipped capsule.
    static let innerCapsule = OrbitFocusShape(radius: nil, outset: -4)
    /// Around a bar that text sits close to.
    static let slider = OrbitFocusShape(radius: nil, outset: 1)
    /// Around a tile or a card.
    static let tile = OrbitFocusShape(radius: OrbitRadius.tile + 5, outset: 5)
}

enum OrbitFocusRing: Equatable {
    /// From the control's size and place.
    case automatic
    case shape(OrbitFocusShape)
    /// The label shows the choice itself.
    case none
}

struct OrbitFocusRingKey: PreferenceKey {
    static let defaultValue = OrbitFocusRing.automatic
    static func reduce(value: inout OrbitFocusRing, nextValue: () -> OrbitFocusRing) {
        let next = nextValue()
        if next != .automatic { value = next }
    }
}

extension View {
    /// The ring's shape on the control this is the label of; nil for a label that shows the choice itself.
    func orbitFocusShape(_ shape: OrbitFocusShape?) -> some View {
        preference(key: OrbitFocusRingKey.self, value: shape.map(OrbitFocusRing.shape) ?? .none)
    }
}

/// The one prominent action on a screen: a white capsule (black in light mode), 52 pt, full width.
struct OrbitPrimaryButtonStyle: ButtonStyle {
    var size: OrbitButtonSize = .large
    var fullWidth: Bool = true
    var haptic: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        OrbitButtonBody(kind: .primary, size: size, fullWidth: fullWidth, labelColor: nil, haptic: haptic, configuration: configuration)
    }
}

/// Everything else that is a button: a neutral capsule, `surface2` on the canvas, `surface3` inside a card.
struct OrbitSecondaryButtonStyle: ButtonStyle {
    var size: OrbitButtonSize = .large
    var fullWidth: Bool = false
    /// `danger` for an inline destructive action; nil is `text1`.
    var labelColor: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        OrbitButtonBody(kind: .secondary, size: size, fullWidth: fullWidth, labelColor: labelColor, haptic: false, configuration: configuration)
    }
}

/// Only on the confirmation step of something destructive (Shut down now, End task, Quit game).
struct OrbitDestructiveButtonStyle: ButtonStyle {
    var size: OrbitButtonSize = .large
    var fullWidth: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        OrbitButtonBody(kind: .destructive, size: size, fullWidth: fullWidth, labelColor: nil, haptic: false, configuration: configuration)
    }
}

/// A label-only button in `accentText` with a 44 pt hit area: Edit, See all, Retry connection.
struct OrbitTextButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        OrbitButtonBody(kind: .text, size: .compact, fullWidth: false, labelColor: nil, haptic: false, configuration: configuration)
    }
}

private struct OrbitIconButtonBody: View {
    let diameter: CGFloat
    let isActive: Bool
    let configuration: ButtonStyleConfiguration
    @Environment(\.orbitPalette) private var palette
    @Environment(\.orbitSurfaceLevel) private var surfaceLevel
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    private var glyphSize: CGFloat {
        if orbitIsMac { return max(12, (diameter * 0.42).rounded()) }
        return diameter >= 56 ? 20 : 17
    }

    var body: some View {
        let pressed = configuration.isPressed
        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: glyphSize, weight: .semibold))
            .foregroundStyle(isActive ? palette.onPrimary : palette.text1)
            .frame(width: diameter, height: diameter)
            .background(isActive ? palette.primaryFill : (surfaceLevel > 0 ? palette.surface3 : palette.surface2), in: Circle())
            .overlay { OrbitHoverWash(isOn: hovered && isEnabled, shape: Circle(), onLightFill: isActive) }
            .contentShape(Circle())
            .scaleEffect(pressed && !reduceMotion ? OrbitMotion.pressScale : 1)
            .opacity(!isEnabled ? OrbitMotion.disabledOpacity : (pressed ? OrbitMotion.pressOpacity : 1))
            .animation(OrbitMotion.quick, value: pressed)
            .orbitPointerHover($hovered)
            .orbitFocusShape(.capsule)
    }
}

/// A round glyph button: 44 pt (56 for the large quick buttons), neutral fill, `text1` glyph.
/// `isActive` inverts it (white circle, dark glyph) for an on/off state.
struct OrbitIconButtonStyle: ButtonStyle {
    var diameter: CGFloat = 44
    var isActive: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        OrbitIconButtonBody(diameter: diameter, isActive: isActive, configuration: configuration)
    }
}

/// A 56 pt round button with its name under it in `footnote` `text2`: the quick row (Lock, Preview, Power).
struct OrbitLargeIconButton: View {
    var title: String
    var systemImage: String
    var isActive: Bool = false
    var action: () -> Void
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(isActive ? palette.onPrimary : palette.text1)
                    .frame(width: 56, height: 56)
                    .background(isActive ? palette.primaryFill : palette.surface2, in: Circle())
                Text(title)
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minWidth: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(OrbitPlainPressStyle())
        .accessibilityLabel(title)
    }
}

/// Press feedback only (scale 0.97, opacity 0.85), no shape and no haptic: for whole cards, rows and tiles.
struct OrbitPlainPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        OrbitPlainPressBody(configuration: configuration)
    }
}

private struct OrbitPlainPressBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let pressed = configuration.isPressed
        configuration.label
            .scaleEffect(pressed && !reduceMotion ? OrbitMotion.pressScale : 1)
            .opacity(!isEnabled ? OrbitMotion.disabledOpacity : (pressed ? OrbitMotion.pressOpacity : 1))
            .animation(OrbitMotion.quick, value: pressed)
    }
}

// MARK: - Rings

/// A ring: a full-circle track in the tint at 18 % (14 % in light mode) and a round-capped fill from the top.
/// `nil` progress draws the track only; there is never a fake fill. The stroke is 10 pt, 8 pt under 100 pt.
struct OrbitRing: View {
    var progress: Double?
    var tint: Color? = nil
    var lineWidth: CGFloat? = nil
    @Environment(\.orbitPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clamped: Double? {
        guard let progress, progress.isFinite else { return nil }
        return min(1, max(0, progress))
    }

    var body: some View {
        GeometryReader { geometry in
            let diameter = min(geometry.size.width, geometry.size.height)
            let width = lineWidth ?? (diameter < 100 ? 8 : 10)
            let color = tint ?? palette.accent
            ZStack {
                Circle()
                    .stroke(color.opacity(palette.isDark ? 0.18 : 0.14), lineWidth: width)
                if let clamped {
                    Circle()
                        .trim(from: 0, to: clamped)
                        .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
            .padding(width / 2)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .animation(reduceMotion ? nil : OrbitMotion.ring, value: clamped)
        .accessibilityHidden(true)
    }
}

/// One reading of the ring cluster: the ring with the value inside, the label and a caption under it.
struct OrbitRingItem: Identifiable {
    var id: String
    var value: String
    var unit: String? = nil
    var label: String
    var caption: String? = nil
    var progress: Double?
    /// nil: the accent, turning `warning` at 85 % and `danger` at 95 %. A fixed tint never heats up.
    var tint: Color? = nil
    /// The user's colour for this ring, in place of the accent. Unlike `tint` it still heats up.
    var baseTint: Color? = nil
}

/// A ring with its value in the centre (`numRing` + unit), the label in `subhead.semibold` and the caption in
/// `footnote` `text2` under it. The ring is at most `maxDiameter` and shrinks to its column.
struct OrbitRingStat: View {
    var item: OrbitRingItem
    var maxDiameter: CGFloat = 104
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        VStack(spacing: 8) {
            OrbitRing(progress: item.progress, tint: item.tint ?? palette.loadTint(item.progress, base: item.baseTint))
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: maxDiameter, maxHeight: maxDiameter)
                .overlay {
                    OrbitValueText(item.value, unit: item.unit, style: .ring)
                        .padding(10)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                }
                .padding(.horizontal, 8)
            Text(item.label)
                .font(.orbitSubheadStrong)
                .foregroundStyle(palette.text1)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            if let caption = item.caption {
                Text(verbatim: caption)
                    .font(.orbitFootnote.monospacedDigit())
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.label)
        .accessibilityValue([item.value + (item.unit ?? ""), item.caption].compactMap { $0 }.joined(separator: ", "))
    }
}

/// Up to three rings side by side, each in an equal column (104 pt on a 393 pt phone, 96 on an SE).
/// At accessibility text sizes it becomes rows with a small ring, the label and the value.
struct OrbitRingCluster: View {
    var items: [OrbitRingItem]
    /// The largest ring; each ring still fits its third of the width.
    var maxDiameter: CGFloat = 104
    var onSelect: ((OrbitRingItem) -> Void)? = nil
    @Environment(\.orbitPalette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { OrbitListDivider(leadingInset: 56) }
                    selectable(item) {
                        HStack(spacing: 12) {
                            OrbitRing(progress: item.progress, tint: item.tint ?? palette.loadTint(item.progress, base: item.baseTint), lineWidth: 4)
                                .frame(width: 28, height: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.label)
                                    .font(.orbitBody)
                                    .foregroundStyle(palette.text1)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let caption = item.caption {
                                    Text(verbatim: caption)
                                        .font(.orbitFootnote)
                                        .foregroundStyle(palette.text2)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            OrbitValueText(item.value, unit: item.unit, style: .row, color: item.tint == nil ? palette.valueColor(item.progress) : nil)
                        }
                        .padding(.vertical, 12)
                    }
                }
            }
        } else {
            HStack(alignment: .top, spacing: 0) {
                ForEach(items) { item in
                    selectable(item) { OrbitRingStat(item: item, maxDiameter: maxDiameter) }
                }
            }
        }
    }

    @ViewBuilder
    private func selectable<Content: View>(_ item: OrbitRingItem, @ViewBuilder content: () -> Content) -> some View {
        if let onSelect {
            Button { onSelect(item) } label: { content().contentShape(Rectangle()) }
                .buttonStyle(OrbitPlainPressStyle())
                .frame(maxWidth: .infinity)
        } else {
            content().frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Lists

/// How a row's glyph is drawn. Content pages use the bare glyph; Settings puts it on a monochrome square.
enum OrbitRowGlyphStyle: Sendable {
    /// A 17 pt glyph in `text2` in a 28 pt column.
    case plain
    /// Settings only: a `text1` glyph on a 30 pt `surface3` square.
    case settings
    /// The Orbit Pro row: like `settings`, in `accentText`.
    case pro
}

/// A row that leads somewhere: glyph · title (and subtitle) · value · accessory · chevron.
/// The value disappears before the title would have to shorten; titles and subtitles wrap to two lines.
struct OrbitListRow<Accessory: View>: View {
    var systemImage: String?
    var title: String
    var subtitle: String?
    var value: String?
    var numericValue: Bool
    var showsChevron: Bool
    var glyphStyle: OrbitRowGlyphStyle
    var titleColor: Color?
    var accessory: Accessory
    @Environment(\.orbitPalette) private var palette

    init(_ title: String, systemImage: String? = nil, subtitle: String? = nil, value: String? = nil,
         numericValue: Bool = false, showsChevron: Bool = true, glyphStyle: OrbitRowGlyphStyle = .plain,
         titleColor: Color? = nil, @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.systemImage = systemImage
        self.subtitle = subtitle
        self.value = value
        self.numericValue = numericValue
        self.showsChevron = showsChevron
        self.glyphStyle = glyphStyle
        self.titleColor = titleColor
        self.accessory = accessory()
    }

    var body: some View {
        HStack(spacing: 12) {
            if let systemImage { glyph(systemImage) }
            VStack(alignment: .leading, spacing: 2) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        titleText.lineLimit(1)
                        Spacer(minLength: 8)
                        if let value { valueText(value) }
                    }
                    titleText
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let subtitle {
                    Text(subtitle)
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.text2)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            accessory
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: orbitIsMac ? 11 : 13, weight: .semibold))
                    .foregroundStyle(palette.glyph)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, OrbitSpacing.rowVerticalPadding)
        .frame(maxWidth: .infinity, minHeight: OrbitSpacing.rowMinHeight, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var titleText: Text {
        Text(title).font(.orbitBody).foregroundStyle(titleColor ?? palette.text1)
    }

    @ViewBuilder
    private func valueText(_ value: String) -> some View {
        if numericValue {
            Text(verbatim: value)
                .orbitNumberFont(.row)
                .foregroundStyle(palette.text2)
                .lineLimit(1)
        } else {
            Text(value)
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private func glyph(_ name: String) -> some View {
        switch glyphStyle {
        case .plain:
            Image(systemName: name)
                .font(.system(size: orbitIsMac ? 14 : 17, weight: .medium))
                .foregroundStyle(palette.text2)
                .frame(width: OrbitSpacing.rowIconColumn)
                .accessibilityHidden(true)
        case .settings, .pro:
            Image(systemName: name)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(glyphStyle == .pro ? palette.accentText : palette.text1)
                .frame(width: 30, height: 30)
                .background(palette.surface3, in: RoundedRectangle(cornerRadius: OrbitRadius.glyph, style: .continuous))
                .accessibilityHidden(true)
        }
    }
}

extension OrbitListRow where Accessory == EmptyView {
    init(_ title: String, systemImage: String? = nil, subtitle: String? = nil, value: String? = nil,
         numericValue: Bool = false, showsChevron: Bool = true, glyphStyle: OrbitRowGlyphStyle = .plain,
         titleColor: Color? = nil) {
        self.init(title, systemImage: systemImage, subtitle: subtitle, value: value, numericValue: numericValue,
                  showsChevron: showsChevron, glyphStyle: glyphStyle, titleColor: titleColor) { EmptyView() }
    }
}

/// For a `Button` or `NavigationLink` wrapping an `OrbitListRow`: the whole row turns `surface3` while pressed.
struct OrbitRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        OrbitRowButtonBody(configuration: configuration)
    }
}

private struct OrbitRowButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.orbitPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    var body: some View {
        configuration.label
            .background(configuration.isPressed ? palette.surface3 : (hovered && isEnabled ? palette.surface2 : Color.clear))
            .opacity(isEnabled ? 1 : OrbitMotion.disabledOpacity)
            .animation(OrbitMotion.quick, value: configuration.isPressed)
            .orbitPointerHover($hovered)
            .orbitFocusShape(.row)
    }
}

/// A list separator inset to the title's leading edge (56 with a glyph column, 50 on the Mac; 16 without).
struct OrbitListDivider: View {
    var leadingInset: CGFloat = 16 + OrbitSpacing.rowIconColumn + 12
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Rectangle()
            .fill(palette.separator)
            .frame(height: 1)
            .padding(.leading, leadingInset)
            .accessibilityHidden(true)
    }
}

/// Rows in one `surface1` card (radius 24). Put `OrbitListDivider()` between rows.
struct OrbitListGroup<Content: View>: View {
    var content: Content
    @Environment(\.orbitPalette) private var palette

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) { content }
            .environment(\.orbitSurfaceLevel, 1)
            .background(palette.surface1)
            .clipShape(RoundedRectangle(cornerRadius: OrbitRadius.card, style: .continuous))
    }
}

// MARK: - Section header

/// A section title in `title3` bold `text1`, aligned to the card edge, with an optional trailing control (use
/// `OrbitTextButtonStyle`). The control drops under the title when both don't fit. No icon, no uppercase, no tracking.
/// `icon` and `tint` are accepted for older call sites and not drawn.
struct OrbitSectionHeader<Trailing: View>: View {
    var title: String
    var topPadding: CGFloat
    var trailing: Trailing
    @Environment(\.orbitPalette) private var palette

    init(_ title: String, icon: String? = nil, tint: Color? = nil, topPadding: CGFloat = 12, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.topPadding = topPadding
        self.trailing = trailing()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                titleText.lineLimit(1)
                Spacer(minLength: 8)
                trailing
            }
            VStack(alignment: .leading, spacing: 4) {
                titleText
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                trailing
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, topPadding)
    }

    private var titleText: some View {
        Text(title)
            .font(.orbitSection)
            .foregroundStyle(palette.text1)
            .accessibilityAddTraits(.isHeader)
    }
}

extension OrbitSectionHeader where Trailing == EmptyView {
    init(_ title: String, icon: String? = nil, tint: Color? = nil, topPadding: CGFloat = 12) {
        self.init(title, icon: icon, tint: tint, topPadding: topPadding) { EmptyView() }
    }
}

// MARK: - Status and badges

/// What a status line says, which picks its dot.
enum OrbitStatusKind: Equatable, Sendable {
    case online, offline, waking, locked, demo
}

/// A status: an 8 pt dot (or a small glyph) and a `footnote` label in `text2`, with no capsule behind it.
/// Waking… is the only status that pulses. The `tint:` initialiser keeps older call sites working: green and mint
/// read as `positive`, orange and yellow as `warning`, red as `danger`, grey as `text3`.
struct OrbitStatusPill: View {
    var text: String
    var tint: Color?
    var kind: OrbitStatusKind?
    var pulsing: Bool
    var icon: String?
    @Environment(\.orbitPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    init(text: String, tint: Color, pulsing: Bool = false, icon: String? = nil) {
        self.text = text
        self.tint = tint
        self.kind = nil
        self.pulsing = pulsing
        self.icon = icon
    }

    init(_ kind: OrbitStatusKind, text: String) {
        self.text = text
        self.tint = nil
        self.kind = kind
        self.pulsing = kind == .waking
        self.icon = kind == .locked ? "lock.fill" : nil
    }

    private var dotColor: Color {
        if let kind {
            switch kind {
            case .online: return palette.positive
            case .offline, .demo: return palette.text3
            case .waking: return palette.warning
            case .locked: return palette.text2
            }
        }
        switch tint {
        case .some(.mint), .some(.green), .some(.teal): return palette.positive
        case .some(.orange), .some(.yellow): return palette.warning
        case .some(.red), .some(.pink): return palette.danger
        case .some(.secondary), .some(.gray), .none: return palette.text3
        case .some(let other): return other
        }
    }

    /// Only an in-progress (warning) state pulses.
    private var pulses: Bool { pulsing && !reduceMotion && dotColor == palette.warning }

    var body: some View {
        HStack(spacing: 6) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.text2)
            } else {
                ZStack {
                    if pulses {
                        Circle()
                            .fill(dotColor.opacity(0.5))
                            .frame(width: 8, height: 8)
                            .scaleEffect(pulse ? 2.2 : 1)
                            .opacity(pulse ? 0 : 0.8)
                    }
                    Circle().fill(dotColor).frame(width: 8, height: 8)
                }
                .frame(width: 10, height: 10)
            }
            Text(text)
                .font(.orbitFootnote.weight(.medium))
                .foregroundStyle(palette.text2)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .accessibilityElement(children: .combine)
        .onAppear { startPulse() }
        .onChange(of: pulses) { _, _ in startPulse() }
    }

    private func startPulse() {
        guard pulses else { pulse = false; return }
        withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { pulse = true }
    }
}

/// A small label in a hairline capsule with no fill (LABS, PRO, ON). Every LABS badge looks the same;
/// PRO uses `accentText`.
struct OrbitBadge: View {
    var text: String
    var isPro: Bool = false
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Text(text)
            .font(.orbitCaption.weight(.semibold))
            .foregroundStyle(isPro ? palette.accentText : palette.text2)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .frame(minHeight: 20)
            .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: 1))
    }
}

// MARK: - Empty state

/// What a screen shows when there is nothing yet: a 44 pt light glyph in `text3`, a title, one sentence that says
/// what to do, and at most one action (Secondary, or Primary when it is the screen's main task). No card behind it.
/// Set `fillsSpace` to centre it in the free space. `tint` is accepted for older call sites and not drawn.
struct OrbitEmptyState: View {
    var icon: String
    var title: String
    var message: String
    var tint: Color? = nil
    var actionTitle: String? = nil
    var actionIsPrimary: Bool = false
    var fillsSpace: Bool = false
    var action: (() -> Void)? = nil
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: icon)
                .font(.system(size: orbitIsMac ? 34 : 44, weight: .light))
                .foregroundStyle(palette.text3)
                .accessibilityHidden(true)
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(palette.text1)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            Text(message)
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: orbitIsMac ? 380 : 300)
                .padding(.top, 6)
            if let actionTitle, let action {
                Group {
                    if actionIsPrimary {
                        Button(actionTitle, action: action)
                            .buttonStyle(OrbitPrimaryButtonStyle(size: orbitIsMac ? .compact : .large, fullWidth: false))
                    } else {
                        Button(actionTitle, action: action).buttonStyle(OrbitSecondaryButtonStyle(size: .compact))
                    }
                }
                .padding(.top, orbitIsMac ? 16 : 20)
            }
        }
        .padding(.vertical, 24)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: fillsSpace ? .infinity : nil)
    }
}
