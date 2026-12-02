import StoreKit
import SwiftUI
import UIKit
import WidgetKit

/// The old "Crisp"/"Glass" surface switch. Surfaces are always solid now; the value is still read and synced
/// (`orbit.style`) so older versions on the user's other devices keep working, but no screen shows the switch.
enum OrbitVisualStyle: String, CaseIterable, Identifiable {
    case improved, classic
    var id: String { rawValue }
    var title: String { self == .improved ? "Crisp" : "Glass" }
    var detail: String { self == .improved ? "Opaque surfaces with high contrast and a soft specular edge." : "Translucent cards that let the ambient glow bleed through." }
}

/// A theme changes one thing: the accent (Shared/OrbitDesignSystem.swift, `OrbitThemeAccent`). The background stays
/// neutral (`orbit.background`). Raw values never change, so purchases and iCloud sync keep working.
enum OrbitTheme: String, CaseIterable, Identifiable {
    // Free themes. `noir` is the default, shown as "Orbit".
    case noir, ocean, aurora, violet, ember, graphite, signal
    // Orbit Pro themes
    case cyberpunk, solarGold, crimson, matrix, arctic, sakura, titanium, deepField

    var id: String { rawValue }

    var title: String {
        switch self {
        case .noir: "Orbit"
        case .ocean: "Ocean"
        case .aurora: "Aurora"
        case .violet: "Violet"
        case .ember: "Ember"
        case .graphite: "Graphite"
        case .signal: "Signal"
        case .cyberpunk: "Cyberpunk"
        case .solarGold: "Solar Gold"
        case .crimson: "Crimson"
        case .matrix: "Matrix"
        case .arctic: "Arctic"
        case .sakura: "Sakura"
        case .titanium: "Titanium"
        case .deepField: "Deep Field"
        }
    }

    var isPro: Bool {
        switch self {
        case .noir, .ocean, .aurora, .violet, .ember, .graphite, .signal: false
        case .cyberpunk, .solarGold, .crimson, .matrix, .arctic, .sakura, .titanium, .deepField: true
        }
    }

    static var freeThemes: [OrbitTheme] { allCases.filter { !$0.isPro } }
    static var proThemes: [OrbitTheme] { allCases.filter { $0.isPro } }

    /// The theme's accent pair: `dark` for fills (and text in dark mode), `light` for text in light mode.
    var themeAccent: OrbitThemeAccent { .forTheme(rawValue) }

    /// Rings, bars, sliders, toggles and the selected tab.
    var accent: Color { themeAccent.darkColor }
    /// The darker text accent for light mode.
    var accentTextLight: Color { themeAccent.lightColor }

    /// Deep Field is meant for OLED night use: picking it the first time also picks the Black background.
    var prefersBlackBackground: Bool { self == .deepField }

    /// The palette for this theme with this device's background setting.
    var palette: OrbitPalette { OrbitPalette(accent: themeAccent, background: .current) }

    /// The page background (`bg0`), the same for every theme.
    var background: Color { palette.bg0 }
    /// The card surface (`surface1`), the same for every theme.
    var surface: Color { palette.surface1 }
    /// Every theme is flat now: solid surfaces, no glow, one accent. Kept for older call sites.
    var isFlat: Bool { true }
    var hairline: Color { palette.hairline }

    /// sRGB hex (without #) of the accent, shared with Apple Watch so the wrist
    /// app can follow the iPhone theme.
    var accentHex: String { themeAccent.darkHex }
    var secondaryHex: String { accentHex }
}

enum OrbitAppIcon: String, CaseIterable, Identifiable {
    /// The Orbit icon (ring and satellite) in cyan. `rawValue` stays "default": it is what older versions stored.
    case orbit = "default"
    case neon = "AppIcon-Neon"
    case gold = "AppIcon-Gold"
    case crimson = "AppIcon-Crimson"
    case matrix = "AppIcon-Matrix"
    case minimal = "AppIcon-Minimal"
    /// The Classic group: the planet-and-ring icons from before the 2026 brand. The default one is free, the rest are Pro.
    case classicOrbit = "AppIcon-Classic"
    case classicNeon = "AppIcon-ClassicNeon"
    case classicGold = "AppIcon-ClassicGold"
    case classicCrimson = "AppIcon-ClassicCrimson"
    case classicMatrix = "AppIcon-ClassicMatrix"
    case classicMinimal = "AppIcon-ClassicMinimal"

    var id: String { rawValue }

    var iconName: String? {
        self == .orbit ? nil : rawValue
    }

    /// The group of the icon picker this icon sits in.
    enum Group: String, CaseIterable, Identifiable {
        case current, classic
        var id: String { rawValue }
    }

    var group: Group {
        switch self {
        case .classicOrbit, .classicNeon, .classicGold, .classicCrimson, .classicMatrix, .classicMinimal: .classic
        default: .current
        }
    }

    static var currentIcons: [OrbitAppIcon] { allCases.filter { $0.group == .current } }
    static var classicIcons: [OrbitAppIcon] { allCases.filter { $0.group == .classic } }

    /// The image set in Assets.xcassets (IconPreviews) that the picker shows; an app icon set can't be loaded by name.
    var previewImageName: String { "IconPreview-\(rawValue)" }

    var title: String {
        switch self {
        case .orbit: "Orbit Cyan"
        case .neon: "Cyber Neon"
        case .gold: "Solar Gold"
        case .crimson: "Crimson"
        case .matrix: "Matrix"
        case .minimal: "Titanium"
        case .classicOrbit: "Classic Orbit"
        case .classicNeon: "Classic Neon"
        case .classicGold: "Classic Gold"
        case .classicCrimson: "Classic Crimson"
        case .classicMatrix: "Classic Matrix"
        case .classicMinimal: "Classic Titanium"
        }
    }

    var subtitle: String {
        switch self {
        case .orbit: "Default"
        case .neon: "Pro · Magenta & Cyan"
        case .gold: "Pro · Obsidian Gold"
        case .crimson: "Pro · Carbon Ruby"
        case .matrix: "Pro · Phosphor Green"
        case .minimal: "Pro · Light Titanium"
        case .classicOrbit: "Classic · Planet & ring"
        case .classicNeon: "Classic · Pro · Magenta & Cyan"
        case .classicGold: "Classic · Pro · Obsidian Gold"
        case .classicCrimson: "Classic · Pro · Carbon Ruby"
        case .classicMatrix: "Classic · Pro · Phosphor Green"
        case .classicMinimal: "Classic · Pro · Monochrome"
        }
    }

    /// Only the default icon and the Classic Orbit icon are free.
    var isPro: Bool { self != .orbit && self != .classicOrbit }
}

// MARK: - StoreKit 2 Manager for Orbit Pro (One-Time Lifetime Unlock)

// Orbit Pro purchase logic lives in Shared/OrbitProStore.swift (shared with tvOS and macOS).

/// Puts free-tier choices back when Orbit Pro is not (or no longer) owned, e.g. after a refund.
enum OrbitProLockdown {
    /// `verified` and `unlocked` override the store's values. Pass what a `$hasVerifiedEntitlements` or
    /// `$isProUnlocked` publisher just emitted: `@Published` emits in `willSet`, so the store still holds the old value.
    @MainActor static func enforce(verified: Bool? = nil, unlocked: Bool? = nil) {
        let store = OrbitProStore.shared
        guard verified ?? store.hasVerifiedEntitlements, !(unlocked ?? store.isProUnlocked) else { return }
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: "orbit.theme"), OrbitTheme(rawValue: raw)?.isPro == true {
            defaults.set(OrbitTheme.noir.rawValue, forKey: "orbit.theme")
        }
        if let raw = defaults.string(forKey: "orbit.activity.accent"), OrbitTheme(rawValue: raw)?.isPro == true {
            defaults.set(OrbitTheme.noir.rawValue, forKey: "orbit.activity.accent")
        }
        // Only this device lost Pro: its fallback to Noir must not reach the user's other devices through iCloud.
        OrbitSettingsSync.shared.adoptLocalValues(forKeys: ["orbit.theme", "orbit.activity.accent"])
        if let raw = defaults.string(forKey: "orbit.appIcon"), OrbitAppIcon(rawValue: raw)?.isPro == true {
            defaults.set(OrbitAppIcon.orbit.rawValue, forKey: "orbit.appIcon")
        }
        if UIApplication.shared.supportsAlternateIcons,
           let current = UIApplication.shared.alternateIconName,
           OrbitAppIcon(rawValue: current)?.isPro == true {
            UIApplication.shared.setAlternateIconName(nil)
        }
    }
}

// MARK: - iCloud settings sync (Shared/OrbitSettingsSync.swift)

extension OrbitSettingsSync {
    /// A theme name this app knows, and Orbit Pro on this device for the Pro themes.
    nonisolated static func isUsableTheme(_ value: Any) -> Bool {
        guard let raw = value as? String, let theme = OrbitTheme(rawValue: raw) else { return false }
        return !theme.isPro || OrbitProEntitlement.cachedIsUnlocked
    }

    /// What the iPhone and iPad apps sync between each other. "theme", "reduceGlow" and "monochromeMetrics"
    /// are shared with the Mac app, which keeps them under its own keys; "background" uses the shared name too so
    /// the Mac can join it later. Overview cards and renamed components are stored per PC (by the PC's MAC address
    /// or name), so each PC keeps its own layout on every device. "ios.style", "monochromeMetrics" and "reduceGlow"
    /// no longer have a switch on iPhone and iPad but keep syncing so other devices and older versions stay in step.
    static var iOSSettings: [OrbitSyncedSetting] {
        [
            OrbitSyncedSetting("theme", local: "orbit.theme", .string, isUsable: { isUsableTheme($0) }),
            OrbitSyncedSetting("background", local: OrbitBackgroundStyle.storageKey, .string,
                               isUsable: { OrbitBackgroundStyle(rawValue: $0 as? String ?? "") != nil }),
            OrbitSyncedSetting("ios.style", local: "orbit.style", .string, isUsable: { OrbitVisualStyle(rawValue: $0 as? String ?? "") != nil }),
            OrbitSyncedSetting("monochromeMetrics", local: "orbit.monochromeMetrics", .bool),
            OrbitSyncedSetting("reduceGlow", local: "orbit.reduceGlow", .bool),
            OrbitSyncedSetting("ios.haptics", local: "orbit.haptics", .bool),
            OrbitSyncedSetting("ios.activity.style", local: "orbit.activity.style", .string,
                               isUsable: { ["standard", "minimal", "detailed"].contains($0 as? String ?? "") }),
            OrbitSyncedSetting("ios.activity.primaryMetric", local: "orbit.activity.primaryMetric", .string,
                               isUsable: { ["automatic", "cpu", "gpu", "ram", "fps", "cpuPower", "gpuPower", "vram"].contains($0 as? String ?? "") }),
            OrbitSyncedSetting("ios.activity.accent", local: "orbit.activity.accent", .string, isUsable: { isUsableTheme($0) }),
            OrbitSyncedSetting("ios.activity.interval", local: "orbit.activity.interval", .int, isUsable: { [5, 10, 15].contains($0 as? Int ?? 0) }),
            OrbitSyncedSetting("ios.activity.showGame", local: "orbit.activity.showGame", .bool),
            OrbitSyncedSetting("ios.activity.showTimestamp", local: "orbit.activity.showTimestamp", .bool),
            OrbitSyncedSetting("ios.files.keepOriginalPhotos", local: "orbit.files.keepOriginalPhotos", .bool),
        ]
    }

    static var iOSFamilies: [OrbitSyncedSettingFamily] {
        [
            // `dashboardLayout.v1.<MAC, PC name or host:port>`: DashboardConfiguration JSON. Demo mode's stays here.
            OrbitSyncedSettingFamily(cloud: "ios.dashboard.", local: "dashboardLayout.v1.", .data, excluding: ["preview"]),
            // `hardwareOverrides.<MAC, PC name or host>`: component names typed in Hardware Specifications.
            OrbitSyncedSettingFamily(cloud: "ios.componentNames.", local: "hardwareOverrides.", .stringDictionary, excluding: ["preview"]),
        ]
    }

    func startOnIPhoneOrIPad() {
        start(settings: Self.iOSSettings, families: Self.iOSFamilies,
              origin: UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")
    }
}

/// Shows `content` with Orbit Pro, otherwise an explanation and an unlock button. In demo mode it shows `content`
/// with its sample data as a read-only preview, under a bar that opens the paywall, so people see what Pro adds.
struct OrbitProGate<Content: View>: View {
    let title: String
    let message: String
    @ViewBuilder var content: () -> Content
    @ObservedObject private var store = OrbitProStore.shared
    @AppStorage("demoMode") private var isDemoMode = false
    @Environment(\.orbitPalette) private var palette
    @State private var showsPaywall = false

    var body: some View {
        if store.isProUnlocked {
            content()
        } else if isDemoMode {
            content()
                .safeAreaInset(edge: .bottom, spacing: 0) { previewBar }
                .sheet(isPresented: $showsPaywall) { OrbitProPaywallView() }
        } else {
            ZStack {
                OrbitAmbientBackground(isOnline: true)
                VStack(spacing: 16) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 44, weight: .light))
                        .foregroundStyle(palette.text3)
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.orbitSection)
                        .foregroundStyle(palette.text1)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(message)
                        .font(.orbitSubhead)
                        .foregroundStyle(palette.text2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        showsPaywall = true
                    } label: {
                        Label("Unlock with Orbit Pro", systemImage: "crown.fill")
                    }
                    .buttonStyle(OrbitPrimaryButtonStyle())
                    .padding(.top, 4)
                }
                .frame(maxWidth: 420)
                .padding(28)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showsPaywall) { OrbitProPaywallView() }
        }
    }

    /// "Orbit Pro preview · sample data" with Unlock, floating over the demo's sample screen.
    private var previewBar: some View {
        HStack(spacing: OrbitSpacing.s) {
            Image(systemName: "crown.fill")
                .foregroundStyle(palette.accentText)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Orbit Pro preview")
                    .font(.orbitSubheadStrong)
                    .foregroundStyle(palette.text1)
                Text("Sample data. Nothing here reaches a PC.")
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Unlock") {
                OrbitHaptics.press()
                showsPaywall = true
            }
            .buttonStyle(OrbitPrimaryButtonStyle(size: .compact, fullWidth: false))
            .accessibilityHint("Shows Orbit Pro")
        }
        .padding(.horizontal, OrbitSpacing.m)
        .padding(.vertical, OrbitSpacing.s)
        .background(palette.surface2, in: RoundedRectangle(cornerRadius: OrbitRadius.tile, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: OrbitRadius.tile, style: .continuous).strokeBorder(palette.hairline, lineWidth: 1))
        .padding(.horizontal, OrbitSpacing.m)
        .padding(.bottom, OrbitSpacing.xs)
    }
}

// MARK: - Appearance environment

struct OrbitAppearanceModifier: ViewModifier {
    @AppStorage("orbit.theme") private var theme: OrbitTheme = .noir
    @AppStorage(OrbitBackgroundStyle.storageKey) private var background: OrbitBackgroundStyle = .nearBlack

    func body(content: Content) -> some View {
        // Dark only until light mode lands; the palette already has light values.
        let palette = OrbitPalette(accent: theme.themeAccent, background: background, isDark: true)
        content.tint(palette.accent).preferredColorScheme(.dark)
            .environment(\.orbitPalette, palette)
            .environment(\.orbitAccent, palette.accent)
            .environment(\.orbitTheme, theme)
            .environment(\.orbitImprovedStyle, true)
            // Widgets run in another process: they read the theme and background from the App Group.
            .task(id: "\(theme.rawValue)|\(background.rawValue)") {
                if OrbitSharedAppearance.store(theme: theme.rawValue, background: background) {
                    WidgetCenter.shared.reloadAllTimelines()
                }
            }
    }
}
private struct OrbitAccentKey: EnvironmentKey { static let defaultValue = OrbitTheme.noir.accent }
private struct OrbitThemeKey: EnvironmentKey { static let defaultValue = OrbitTheme.noir }
private struct OrbitImprovedKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    var orbitAccent: Color { get { self[OrbitAccentKey.self] } set { self[OrbitAccentKey.self] = newValue } }
    var orbitTheme: OrbitTheme { get { self[OrbitThemeKey.self] } set { self[OrbitThemeKey.self] = newValue } }
    var orbitImprovedStyle: Bool { get { self[OrbitImprovedKey.self] } set { self[OrbitImprovedKey.self] = newValue } }
}
extension View { func orbitAppearance() -> some View { modifier(OrbitAppearanceModifier()) } }

// Settings › Appearance lives in Orbit/Settings/AppearanceSettingsView.swift.

// MARK: - Orbit Pro Paywall & Legal Views (App Store Guideline 3.1.1 Compliant)

/// A label whose icon is decoration: VoiceOver reads only the title.
struct OrbitDecorativeIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.accessibilityHidden(true)
            configuration.title
        }
    }
}

struct OrbitProPaywallView: View {
    @ObservedObject private var store = OrbitProStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitAccent) private var accent
    @Environment(\.orbitPalette) private var palette
    @State private var showPrivacy = false

    var body: some View {
        NavigationStack {
            ZStack {
                OrbitAmbientBackground(isOnline: true)
                ScrollView {
                    VStack(spacing: 22) {
                        VStack(spacing: 10) {
                            Image(systemName: "crown.fill")
                                .font(.system(size: 34, weight: .semibold))
                                .foregroundStyle(palette.accentText)
                                .frame(width: 84, height: 84)
                                .background(palette.surface2, in: Circle())
                                .padding(.top, 8)
                                .accessibilityHidden(true)

                            Text("Orbit Pro")
                                .font(.orbitDisplay)
                                .foregroundStyle(palette.text1)

                            Text("One-time purchase · iPhone, iPad, Apple TV and Mac")
                                .font(.orbitSubhead)
                                .foregroundStyle(palette.text2)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                            Label("Share Orbit Pro with up to 5 family members", systemImage: "person.2.fill")
                                .font(.orbitFootnote.weight(.semibold))
                                .foregroundStyle(palette.text2)
                                .labelStyle(OrbitDecorativeIconLabelStyle())
                        }

                        // Biggest features first, looks last. Matches the gates: Second Screen and Webcam (Play),
                        // Electricity, Monthly summary and Sessions (PC tab), more than one PC, more than 6 buttons,
                        // power widgets/controls/Siri/Watch complications, Pro themes and app icons.
                        VStack(alignment: .leading, spacing: 14) {
                            proFeatureRow(
                                icon: "rectangle.on.rectangle",
                                title: "Second Screen",
                                subtitle: "Use your iPad, iPhone, Mac or Apple TV as an extra display for your PC, with touch on iPad and iPhone."
                            )
                            proFeatureRow(
                                icon: "web.camera.fill",
                                title: "iPhone as a Webcam",
                                subtitle: "Use your iPhone or iPad camera in Zoom, Teams, Discord, OBS and browsers on your PC."
                            )
                            proFeatureRow(
                                icon: "bolt.fill",
                                title: "Electricity Cost",
                                subtitle: "See what your PC costs to run each month, per day and per game, at your local electricity price."
                            )
                            proFeatureRow(
                                icon: "calendar",
                                title: "Monthly Summary",
                                subtitle: "Your month in games: play time, top games, records, temperatures and energy, ready to share."
                            )
                            proFeatureRow(
                                icon: "desktopcomputer",
                                title: "All Your PCs",
                                subtitle: "Save and switch between as many PCs as you like. The free version keeps one."
                            )
                            proFeatureRow(
                                icon: "chart.xyaxis.line",
                                title: "Session Graphs",
                                subtitle: "Every gaming session recorded: FPS, temperatures and power over time."
                            )
                            proFeatureRow(
                                icon: "square.grid.3x2.fill",
                                title: "Unlimited Buttons",
                                subtitle: "Go past the 6 free buttons: up to 64 one-tap shortcuts, OBS controls and app launchers per PC."
                            )
                            proFeatureRow(
                                icon: "power.circle.fill",
                                title: "Power from Widgets, Siri and Apple Watch",
                                subtitle: "Wake, sleep and shut down from the Home Screen, Control Center, Siri and watch face complications."
                            )
                            proFeatureRow(
                                icon: "paintpalette.fill",
                                title: "8 Pro Themes and 10 App Icons",
                                subtitle: "Cyberpunk, Solar Gold, Crimson, Matrix, Arctic, Sakura, Titanium and Deep Field, each with its own tinted look in the app, widgets and Live Activity, plus 10 Home Screen icons: five new and five Classic."
                            )
                        }
                        .padding(18)
                        .liquidGlass(cornerRadius: 22, tint: .yellow)

                        if store.isProUnlocked {
                            Label("Orbit Pro is active on this Apple Account", systemImage: "checkmark.seal.fill")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(palette.text1)
                        }
                        if let error = store.errorMessage {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(palette.danger)
                                .multilineTextAlignment(.center)
                        } else if let status = store.statusMessage {
                            Label(status, systemImage: "info.circle")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(palette.text2)
                                .multilineTextAlignment(.center)
                        }

                        VStack(spacing: 12) {
                            if !store.isProUnlocked {
                                Button {
                                    OrbitHaptics.press()
                                    Task { await store.purchase() }
                                } label: {
                                    if store.isPurchasing {
                                        HStack(spacing: 8) { ProgressView().tint(palette.onPrimary); Text("Purchasing…") }
                                    } else {
                                        Label(purchaseTitle, systemImage: "crown.fill")
                                    }
                                }
                                .buttonStyle(OrbitPrimaryButtonStyle(haptic: false))
                                .disabled(store.isPurchasing || store.product == nil)
                            }

                            Button {
                                Task { await store.restorePurchases() }
                            } label: {
                                Label("Restore Purchases", systemImage: "arrow.clockwise")
                            }
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .disabled(store.isPurchasing)

                            Button("Privacy & Terms") {
                                showPrivacy = true
                            }
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)

                            #if DEBUG
                            // Development builds only: TestFlight and App Store builds are Release and don't have it.
                            Toggle(isOn: Binding(get: { store.isDebugUnlockOn },
                                                 set: { on in Task { await store.setDebugUnlock(on) } })) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Unlock Orbit Pro on this device")
                                        .font(.footnote.weight(.semibold))
                                    Text("Development build only, for testing. TestFlight and App Store builds don't have this switch.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(12)
                            .background(palette.surface1, in: RoundedRectangle(cornerRadius: OrbitRadius.control, style: .continuous))
                            #endif
                        }
                    }
                    .frame(maxWidth: 560)
                    .padding(20)
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showPrivacy) {
                OrbitPrivacyPolicyView()
            }
            .task {
                if store.product == nil { await store.loadProducts() }
            }
        }
        .orbitAppearance()
        .orbitPausesReviewPrompt(.paywall)
    }

    private var purchaseTitle: String {
        switch store.productState {
        case .loaded: return "Unlock Orbit Pro · \(store.displayPrice ?? "")"
        case .unavailable: return "Orbit Pro is unavailable right now"
        case .idle, .loading: return "Loading price…"
        }
    }

    private func proFeatureRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            OrbitIconBadge(systemName: icon, tint: accent, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.orbitHeadline)
                    .foregroundStyle(palette.text1)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct OrbitPrivacyPolicyView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Your Network, No Tracking") {
                    Label("No Third-Party Analytics or Ads", systemImage: "hand.raised.fill")
                        .font(.subheadline.weight(.semibold))
                    Text("Orbit talks directly to your own Windows PC over your network, encrypted (TLS 1.3 with a pinned certificate). Readings, files, clipboard text and commands are never uploaded to Orbit or anyone else. No account, no analytics, no ads.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .orbitRow()
                Section("Optional Notifications Relay") {
                    Label("End-to-End Encrypted", systemImage: "bell.badge.fill")
                        .font(.subheadline.weight(.semibold))
                    Text("If you turn on notifications, your PC sends alerts through the Orbit push relay (hosted on Cloudflare) to Apple's push service. Each alert is encrypted on your PC with a key only your devices and your PC hold, so the relay, Cloudflare and Apple can't read it. The relay keeps only your device's push token, a random channel ID and delivery times, and deletes them when you turn notifications off. Nothing is sent while notifications are off.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .orbitRow()
                Section("Electricity Prices") {
                    Label("Public Prices from Eurostat", systemImage: "bolt.fill")
                        .font(.subheadline.weight(.semibold))
                    Text("For Electricity Cost, the Orbit PC Companion on your PC downloads public household electricity prices for its country from Eurostat. Only the country is part of the request. You can enter your own price instead.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .orbitRow()
                Section("Credentials & Keychain Security") {
                    Label("Encrypted iOS Keychain Storage", systemImage: "lock.shield.fill")
                        .font(.subheadline.weight(.semibold))
                    Text("Pairing tokens are negotiated using SRP-6a (Secure Remote Password) and AES-GCM encryption, and are stored in your device's hardware-backed Keychain. With Sync with iCloud on (Settings), your saved PCs, including each PC's access token, and your Orbit settings are also kept in your private iCloud storage so your other devices signed in to your Apple Account can use them. Sunshine streaming identities never leave the device.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .orbitRow()
                Section("Purchases & Family Sharing") {
                    Label("One-Time Non-Consumable Purchase", systemImage: "crown.fill")
                        .font(.subheadline.weight(.semibold))
                    Text("Orbit Pro is a one-time purchase processed by Apple via StoreKit 2. You can restore it on any iPhone, iPad, Mac or Apple TV signed in to your Apple Account with Restore Purchases, and share it with up to 5 family members through Family Sharing.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .orbitRow()
                Section("Support & Open Source Companion") {
                    Link("GitHub Repository & Support", destination: URL(string: "https://github.com/AceDimi2005/Orbit")!)
                }
                .orbitRow()
            }
            .orbitListChrome()
            .navigationTitle("Privacy & Terms")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .orbitAppearance()
    }
}

// MARK: - Live Activity settings

/// Settings › Live Activity: a preview of the Dynamic Island and the Lock Screen in the chosen layout and colour,
/// then the layout (Rings / Number / Rings + bars, stored as standard / minimal / detailed), what the rings and the
/// island's number show, the colour, and the refresh interval. Start and stop live on the PC tab.
struct LiveActivitySettingsView: View {
    @ObservedObject var vm: OrbitViewModel
    @AppStorage("orbit.activity.style") private var style = "standard"
    @AppStorage("orbit.activity.primaryMetric") private var primaryMetric = "automatic"
    @AppStorage("orbit.activity.accent") private var accent = "noir"
    @AppStorage("orbit.activity.interval") private var interval = 5
    @AppStorage("orbit.activity.showGame") private var showGame = true
    @AppStorage("orbit.activity.showTimestamp") private var showTimestamp = true
    @Environment(\.orbitTheme) private var theme
    @Environment(\.orbitPalette) private var palette

    private var activityTheme: OrbitTheme { OrbitTheme(rawValue: accent) ?? .noir }
    /// The palette the Live Activity draws with: its own accent on the app's background, always dark.
    private var activityPalette: OrbitPalette { OrbitPalette(accent: activityTheme.themeAccent, background: .current, isDark: true) }

    var body: some View {
        List {
            Section {
                OrbitLiveActivityPreview(style: style, primaryMetric: primaryMetric, showGame: showGame, showTimestamp: showTimestamp)
                    .environment(\.orbitPalette, activityPalette)
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                    .listRowBackground(Color.clear)
            } footer: {
                Text("Example data.")
            }

            // Start and stop live on the PC tab's toolbar (one place); this page only says whether it runs.
            Section {
                OrbitListRow(vm.isDynamicIslandActive ? String(localized: "On the Lock Screen and Dynamic Island") : String(localized: "Off"),
                             systemImage: "platter.filled.top.iphone",
                             subtitle: vm.isDynamicIslandActive ? vm.selectedPCName : String(localized: "Start it with the Live Activity button on the PC tab."),
                             showsChevron: false, glyphStyle: .settings)
                    .listRowInsets(EdgeInsets())
                if let error = vm.liveActivityError {
                    Text(error).font(.orbitFootnote).foregroundStyle(palette.warning)
                }
            }
            .orbitRow()

            Section {
                Picker("Layout", selection: $style) {
                    Text("Rings").tag("standard")
                    Text("Number").tag("minimal")
                    Text("Rings + bars").tag("detailed")
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Picker("Rings show", selection: $vm.dashboardConfiguration.activityFocus) {
                    ForEach(LiveActivityFocus.allCases) { focus in
                        Text(focus.ringsTitle).tag(focus)
                    }
                }

                Picker("Number in the island", selection: $primaryMetric) {
                    Text("Automatic").tag("automatic")
                    Text("CPU load").tag("cpu")
                    Text("GPU load").tag("gpu")
                    Text("Memory").tag("ram")
                    Text("Game FPS").tag("fps")
                    Text("CPU power").tag("cpuPower")
                    Text("GPU power").tag("gpuPower")
                    Text("Video memory").tag("vram")
                }
            } header: {
                OrbitSettingsHeader(String(localized: "Layout"))
            } footer: {
                Text("Automatic shows the game's FPS while one runs and the CPU temperature when none does.")
            }
            .orbitRow()

            Section {
                Picker("Colour", selection: $accent) {
                    ForEach(OrbitProStore.shared.isProUnlocked ? OrbitTheme.allCases : OrbitTheme.freeThemes) { item in
                        Label {
                            Text(item.title)
                        } icon: {
                            Image(systemName: "circle.fill").foregroundStyle(item.accent)
                        }
                        .tag(item.rawValue)
                    }
                }
                if accent != theme.rawValue {
                    Button("Use the app's colour (\(theme.title))") {
                        OrbitHaptics.selection()
                        accent = theme.rawValue
                    }
                    .font(.orbitSubheadStrong)
                    .foregroundStyle(palette.accentText)
                }
            } header: {
                OrbitSettingsHeader(String(localized: "Colour"))
            }
            .orbitRow()

            Section {
                Toggle("Show the game", isOn: $showGame)
                Toggle("Show the reading's time", isOn: $showTimestamp)
                Picker("Refresh every", selection: $interval) {
                    Text(verbatim: "5 s").tag(5)
                    Text(verbatim: "10 s").tag(10)
                    Text(verbatim: "15 s").tag(15)
                }
            } header: {
                OrbitSettingsHeader(String(localized: "Details"))
            } footer: {
                Text("iOS updates the Live Activity only while Orbit runs. When the phone is locked for a while, the last reading stays, dimmed, with its time.")
            }
            .orbitRow()
        }
        .listStyle(.insetGrouped)
        .orbitListChrome(isOnline: vm.metrics.isOnline)
        .navigationTitle("Live Activity")
        .navigationBarTitleDisplayMode(.inline)
        .orbitAppearance()
    }
}

private extension LiveActivityFocus {
    var ringsTitle: String {
        switch self {
        case .overview: String(localized: "CPU, GPU, Memory")
        case .gaming: String(localized: "FPS, GPU, Video memory")
        case .power: String(localized: "CPU and GPU power")
        }
    }
}

/// A static picture of the compact Dynamic Island and the Lock Screen banner (the widget extension draws the
/// real ones in OrbitWidgets/OrbitActivityViews.swift with the same tokens), so the layout and colour are visible
/// without starting an activity.
private struct OrbitLiveActivityPreview: View {
    var style: String
    var primaryMetric: String
    var showGame: Bool
    var showTimestamp: Bool
    @Environment(\.orbitPalette) private var palette

    /// The island's number for the chosen reading ("Automatic": the FPS, since the example runs a game), and its
    /// small unit (% and ° stay with the number).
    private var islandValue: (value: String, unit: String) {
        switch primaryMetric {
        case "cpu": ("26%", "")
        case "gpu": ("88%", "")
        case "ram": ("58%", "")
        case "cpuPower": ("78", "W")
        case "gpuPower": ("286", "W")
        case "vram": ("9.4", "GB")
        default: ("115", "fps")
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            // Compact Dynamic Island: the CPU ring on the left, the number on the right.
            HStack(spacing: 0) {
                OrbitRing(progress: 0.26, lineWidth: 3)
                    .frame(width: 18, height: 18)
                Spacer(minLength: 80)
                Text("\(Text(verbatim: islandValue.value).font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit()).foregroundStyle(palette.text1))\(Text(verbatim: islandValue.unit.isEmpty ? "" : " " + islandValue.unit).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(palette.text2))")
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .frame(width: 210, height: 36)
            .background(Color.black, in: Capsule())

            // Lock Screen banner.
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Text(verbatim: "Gaming PC")
                        .font(.headline)
                        .foregroundStyle(palette.text1)
                    Circle().fill(palette.positive).frame(width: 8, height: 8)
                    if showTimestamp {
                        Text(Date(), style: .time)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(palette.text2)
                    }
                    Spacer(minLength: 8)
                    Text(verbatim: "Orbit")
                        .font(.caption2)
                        .foregroundStyle(palette.text3)
                }
                if style == "minimal" {
                    HStack(alignment: .lastTextBaseline) {
                        hero(size: 44, alignment: .leading, subtitle: String(localized: "Frames per second"))
                        Spacer(minLength: 8)
                        if showGame {
                            Text(verbatim: "Cyberpunk 2077")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.text1)
                        }
                    }
                } else {
                    HStack(spacing: 10) {
                        ring("CPU", value: "26", progress: 0.26)
                        ring("GPU", value: "88", progress: 0.88)
                        ring("RAM", value: "58", progress: 0.58)
                        Spacer(minLength: 8)
                        hero(size: 32, alignment: .trailing, subtitle: showGame ? "Cyberpunk 2077" : String(localized: "Frames per second"))
                    }
                    if style == "detailed" {
                        HStack(spacing: 12) {
                            bar("CPU", value: "47°", progress: 0.31)
                            bar("GPU", value: "68°", progress: 0.66)
                            ForEach(["moon.fill", "power", "xmark"], id: \.self) { glyph in
                                Image(systemName: glyph)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(glyph == "power" ? palette.danger : palette.text1)
                                    .frame(width: 32, height: 32)
                                    .background(palette.surface2, in: Circle())
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(palette.bg0, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(palette.hairline, lineWidth: 1))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Live Activity preview")
        .animation(OrbitMotion.state, value: style)
    }

    private func ring(_ label: String, value: String, progress: Double) -> some View {
        VStack(spacing: 4) {
            OrbitRing(progress: progress, tint: palette.loadTint(progress), lineWidth: 4)
                .frame(width: 44, height: 44)
                .overlay {
                    Text(verbatim: value)
                        .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(palette.text1)
                }
            Text(verbatim: label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.text2)
        }
    }

    private func hero(size: CGFloat, alignment: HorizontalAlignment, subtitle: String) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            Text(verbatim: subtitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(showGame && size < 40 ? palette.text1 : palette.text2)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(verbatim: "115")
                    .font(.system(size: size, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(palette.text1)
                Text(verbatim: "fps")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.text2)
            }
        }
    }

    private func bar(_ label: String, value: String, progress: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: label).font(.caption2.weight(.semibold)).foregroundStyle(palette.text2)
                Spacer(minLength: 2)
                Text(verbatim: value).font(.system(.caption2, design: .rounded).weight(.semibold).monospacedDigit()).foregroundStyle(palette.text1)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.track)
                    Capsule().fill(palette.accent).frame(width: proxy.size.width * progress)
                }
            }
            .frame(height: 3)
        }
        .frame(maxWidth: .infinity)
    }
}
