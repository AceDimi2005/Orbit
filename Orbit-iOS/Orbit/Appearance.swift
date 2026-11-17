import StoreKit
import SwiftUI
import UIKit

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
    case classic = "default"
    case neon = "AppIcon-Neon"
    case gold = "AppIcon-Gold"
    case crimson = "AppIcon-Crimson"
    case matrix = "AppIcon-Matrix"
    case minimal = "AppIcon-Minimal"

    var id: String { rawValue }

    var iconName: String? {
        self == .classic ? nil : rawValue
    }

    var title: String {
        switch self {
        case .classic: "Orbit Cyan"
        case .neon: "Cyber Neon"
        case .gold: "Solar Gold"
        case .crimson: "Crimson"
        case .matrix: "Matrix"
        case .minimal: "Titanium"
        }
    }

    var subtitle: String {
        switch self {
        case .classic: "Default"
        case .neon: "Pro · Magenta & Cyan"
        case .gold: "Pro · Obsidian Gold"
        case .crimson: "Pro · Carbon Ruby"
        case .matrix: "Pro · Phosphor Green"
        case .minimal: "Pro · Monochrome"
        }
    }

    var isPro: Bool { self != .classic }

    var primaryColor: Color {
        switch self {
        case .classic: Color(red: 0.30, green: 0.85, blue: 0.97)
        case .neon: Color(red: 1.0, green: 0.18, blue: 0.72)
        case .gold: Color(red: 0.99, green: 0.82, blue: 0.32)
        case .crimson: Color(red: 1.0, green: 0.26, blue: 0.36)
        case .matrix: Color(red: 0.18, green: 0.98, blue: 0.44)
        case .minimal: Color(red: 0.88, green: 0.92, blue: 0.98)
        }
    }

    var secondaryColor: Color {
        switch self {
        case .classic: Color(red: 0.14, green: 0.50, blue: 0.92)
        case .neon: Color(red: 0.18, green: 0.92, blue: 1.0)
        case .gold: Color(red: 0.78, green: 0.54, blue: 0.14)
        case .crimson: Color(red: 1.0, green: 0.52, blue: 0.30)
        case .matrix: Color(red: 0.08, green: 0.68, blue: 0.42)
        case .minimal: Color(red: 0.45, green: 0.50, blue: 0.60)
        }
    }

    var backgroundColor: Color {
        switch self {
        case .classic: Color(red: 0.04, green: 0.07, blue: 0.13)
        case .neon: Color(red: 0.08, green: 0.02, blue: 0.14)
        case .gold: Color(red: 0.09, green: 0.07, blue: 0.03)
        case .crimson: Color(red: 0.11, green: 0.025, blue: 0.04)
        case .matrix: Color(red: 0.02, green: 0.08, blue: 0.035)
        case .minimal: Color(red: 0.09, green: 0.10, blue: 0.12)
        }
    }
}

// MARK: - StoreKit 2 Manager for Orbit Pro (One-Time Lifetime Unlock)

// Orbit Pro purchase logic lives in Shared/OrbitProStore.swift (shared with tvOS and macOS).

/// Puts free-tier choices back when Orbit Pro is not (or no longer) owned, e.g. after a refund.
enum OrbitProLockdown {
    @MainActor static func enforce() {
        let store = OrbitProStore.shared
        guard store.hasVerifiedEntitlements, !store.isProUnlocked else { return }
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
            defaults.set(OrbitAppIcon.classic.rawValue, forKey: "orbit.appIcon")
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

/// Shows `content` with Orbit Pro, otherwise an explanation and an unlock button.
struct OrbitProGate<Content: View>: View {
    let title: String
    let message: String
    @ViewBuilder var content: () -> Content
    @ObservedObject private var store = OrbitProStore.shared
    @Environment(\.orbitPalette) private var palette
    @State private var showsPaywall = false

    var body: some View {
        if store.isProUnlocked {
            content()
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

// MARK: - Appearance settings

struct AppearanceSettingsView: View {
    @AppStorage("orbit.theme") private var theme: OrbitTheme = .noir
    @AppStorage(OrbitBackgroundStyle.storageKey) private var background: OrbitBackgroundStyle = .nearBlack
    @AppStorage("orbit.haptics") private var hapticsEnabled = true
    @AppStorage("orbit.appIcon") private var selectedIcon: OrbitAppIcon = .classic
    @ObservedObject private var proStore = OrbitProStore.shared
    @Environment(\.orbitPalette) private var palette
    @State private var showPaywall = false
    @State private var iconError: String?

    var body: some View {
        Form {
            Section {
                livePreview
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 10, trailing: 0))
                    .listRowBackground(Color.clear)
            } header: {
                Text("Preview · example data")
            }

            Section {
                themeStrip(OrbitTheme.freeThemes)
                    .listRowInsets(EdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 8))
            } header: {
                Text("Themes")
            } footer: {
                Text("A theme picks the one accent colour used for rings, bars, switches and the selected tab. Widgets and the Live Activity have their own colour pickers.")
            }
            .orbitRow()

            Section {
                themeStrip(OrbitTheme.proThemes)
                    .listRowInsets(EdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 8))
            } header: {
                Text("Orbit Pro themes")
            }
            .orbitRow()

            Section {
                Picker("Background", selection: $background) {
                    ForEach(OrbitBackgroundStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: background) { _, _ in OrbitHaptics.selection() }
            } header: {
                Text("Background")
            } footer: {
                Text("Black switches off the pixels behind every page on OLED screens, for use at night.")
            }
            .orbitRow()

            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], spacing: 10) {
                    ForEach(OrbitAppIcon.allCases) { icon in
                        appIconTile(icon)
                    }
                }
                .padding(.vertical, 4)
                if let iconError {
                    Text(iconError)
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.danger)
                }
            } header: {
                Text("Home Screen Icon")
            }
            .orbitRow()

            Section {
                Toggle(isOn: $hapticsEnabled) {
                    Label("Haptic Feedback", systemImage: "hand.tap")
                }
                .onChange(of: hapticsEnabled) { _, _ in OrbitHaptics.selection() }
            } header: {
                Text("Feel")
            }
            .orbitRow()

            Section {
                Button {
                    showPaywall = true
                } label: {
                    OrbitListRow(
                        "Orbit Pro",
                        systemImage: "crown.fill",
                        subtitle: proStore.isProUnlocked
                            ? "Unlocked on all your devices"
                            : "Exclusive themes, app icons, widgets and session graphs",
                        showsChevron: false,
                        glyphStyle: .pro
                    ) {
                        OrbitBadge(text: proStore.isProUnlocked ? "Active" : (proStore.displayPrice ?? "Pro"), isPro: true)
                    }
                }
                .buttonStyle(OrbitRowButtonStyle())
                .listRowInsets(EdgeInsets())
            }
            .orbitRow()
        }
        .orbitListChrome()
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPaywall) {
            OrbitProPaywallView()
        }
        .onAppear {
            let current = UIApplication.shared.alternateIconName ?? "default"
            if let match = OrbitAppIcon(rawValue: current) {
                selectedIcon = match
            }
        }
        .orbitAppearance()
    }

    /// Example rings and two tiles drawn with the chosen theme and background.
    private var livePreview: some View {
        VStack(spacing: 12) {
            OrbitRingCluster(items: [
                OrbitRingItem(id: "cpu", value: "24", unit: "%", label: "CPU", caption: "48°", progress: 0.24),
                OrbitRingItem(id: "gpu", value: "71", unit: "%", label: "GPU", caption: "63°", progress: 0.71),
                OrbitRingItem(id: "memory", value: "46", unit: "%", label: "Memory", caption: "14.7 of 32 GB", progress: 0.46),
            ])
            .padding(.vertical, 16)
            .padding(.horizontal, 8)
            .orbitCard()

            HStack(spacing: 12) {
                HardwareMetricCard(
                    title: "Processor", subtitle: "Ryzen 7 7800X3D", valueText: "24%", progress: 0.24,
                    icon: "cpu", accent: theme.accent, detail: "48°C · 4.85 GHz"
                )
                HardwareMetricCard(
                    title: "Network", subtitle: "Ethernet", valueText: "12.4 MB/s", progress: nil,
                    icon: "network", accent: theme.accent, detail: "↑ 1.2 MB/s",
                    history: [8, 11, 9, 14, 12, 10, 13, 15, 12, 12.4]
                )
            }
        }
        .padding(.horizontal, 2)
        .animation(OrbitMotion.state, value: theme)
        .animation(OrbitMotion.state, value: background)
    }

    private func themeStrip(_ themes: [OrbitTheme]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(themes) { item in themeSwatch(item) }
            }
            .padding(.horizontal, 6)
        }
    }

    private func select(_ item: OrbitTheme) {
        OrbitHaptics.selection()
        // Deep Field picks the Black background the first time, unless a background was already chosen.
        if item.prefersBlackBackground, UserDefaults.standard.object(forKey: OrbitBackgroundStyle.storageKey) == nil {
            background = .black
        }
        withAnimation(OrbitMotion.state) { theme = item }
    }

    /// A 32 pt ring sample in the theme's accent on a neutral disc; a white outline marks the current theme.
    private func themeSwatch(_ item: OrbitTheme) -> some View {
        let locked = item.isPro && !proStore.isProUnlocked
        let selected = theme == item
        return Button {
            if locked {
                showPaywall = true
            } else {
                select(item)
            }
        } label: {
            VStack(spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    ZStack {
                        Circle()
                            .fill(palette.surface3)
                            .frame(width: 52, height: 52)
                        OrbitRing(progress: 0.68, tint: item.accent, lineWidth: 4)
                            .frame(width: 32, height: 32)
                        Circle()
                            .strokeBorder(selected ? palette.text1 : Color.clear, lineWidth: 2)
                            .frame(width: 52, height: 52)
                    }
                    if locked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.text2)
                            .frame(width: 20, height: 20)
                            .background(palette.surface2, in: Circle())
                            .offset(x: 4, y: -4)
                    }
                }
                Text(item.title)
                    .font(.orbitCaption.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? palette.text1 : palette.text2)
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(minWidth: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(OrbitPlainPressStyle())
        .accessibilityLabel("\(item.title) theme\(locked ? ", Orbit Pro" : "")")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func appIconTile(_ icon: OrbitAppIcon) -> some View {
        let locked = icon.isPro && !proStore.isProUnlocked
        let isSelected = selectedIcon == icon
        return Button {
            if locked {
                showPaywall = true
                return
            }
            applyAppIcon(icon)
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(icon.backgroundColor)
                        .frame(width: 54, height: 54)
                        .overlay(
                            ZStack {
                                Circle()
                                    .strokeBorder(icon.secondaryColor.opacity(0.45), lineWidth: 3.5)
                                    .frame(width: 36, height: 36)
                                Circle()
                                    .trim(from: 0.08, to: 0.82)
                                    .stroke(icon.primaryColor, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                                    .frame(width: 36, height: 36)
                                    .rotationEffect(.degrees(-35))
                                Circle()
                                    .fill(LinearGradient(colors: [icon.primaryColor, icon.secondaryColor], startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .frame(width: 14, height: 14)
                            }
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(isSelected ? palette.text1 : palette.hairline, lineWidth: isSelected ? 2 : 1)
                        )
                    if locked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.text2)
                            .frame(width: 20, height: 20)
                            .background(palette.surface2, in: Circle())
                            .offset(x: 4, y: -4)
                    } else if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(palette.onPrimary, palette.primaryFill)
                            .offset(x: 4, y: -4)
                    }
                }
                Text(icon.title)
                    .font(.orbitCaption.weight(.semibold))
                    .foregroundStyle(isSelected ? palette.text1 : palette.text2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(isSelected ? palette.surface3 : Color.clear, in: RoundedRectangle(cornerRadius: OrbitRadius.control, style: .continuous))
        }
        .buttonStyle(OrbitPlainPressStyle())
    }

    private func applyAppIcon(_ icon: OrbitAppIcon) {
        iconError = nil
        guard UIApplication.shared.supportsAlternateIcons else {
            iconError = "Alternate app icons are not supported on this device."
            return
        }
        UIApplication.shared.setAlternateIconName(icon.iconName) { error in
            Task { @MainActor in
                if let error {
                    iconError = error.localizedDescription
                } else {
                    OrbitHaptics.success()
                    selectedIcon = icon
                }
            }
        }
    }
}

// MARK: - Orbit Pro Paywall & Legal Views (App Store Guideline 3.1.1 Compliant)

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
                        }

                        VStack(alignment: .leading, spacing: 14) {
                            proFeatureRow(
                                icon: "paintpalette.fill",
                                tint: Color(red: 1.0, green: 0.22, blue: 0.70),
                                title: "8 Exclusive Themes",
                                subtitle: "Cyberpunk, Solar Gold, Crimson, Matrix, Arctic, Sakura, Titanium and Deep Field, in the app, widgets and the Live Activity."
                            )
                            proFeatureRow(
                                icon: "app.badge.checkmark",
                                tint: Color(red: 0.99, green: 0.82, blue: 0.32),
                                title: "5 Custom Home Screen App Icons",
                                subtitle: "Switch your iPhone Home Screen icon between Neon, Gold, Crimson, Matrix, and Titanium."
                            )
                            proFeatureRow(
                                icon: "power.circle.fill",
                                tint: Color(red: 0.38, green: 0.96, blue: 0.68),
                                title: "Interactive Power & Control Center Widgets",
                                subtitle: "Power On (Wake-on-LAN), Sleep, and Shut Down directly from Home Screen, Control Center, and Siri."
                            )
                            proFeatureRow(
                                icon: "chart.xyaxis.line",
                                tint: accent,
                                title: "Multi-PC Profiles & Session Graphs",
                                subtitle: "Save unlimited PCs and inspect historical FPS, temperature, and power telemetry graphs."
                            )
                            proFeatureRow(
                                icon: "square.grid.3x2.fill",
                                tint: .pink,
                                title: "Unlimited Buttons",
                                subtitle: "Go past the 6 free buttons: up to 64 one-tap shortcuts, OBS controls and app launchers per PC."
                            )
                            proFeatureRow(
                                icon: "bolt.fill",
                                tint: .yellow,
                                title: "Electricity Cost",
                                subtitle: "See what your PC costs to run each month, per day and per game, at your local electricity price."
                            )
                            proFeatureRow(
                                icon: "calendar",
                                tint: .orange,
                                title: "Monthly Summary",
                                subtitle: "Your month in games: play time, top games, records, temperatures and energy, ready to share."
                            )
                            proFeatureRow(
                                icon: "web.camera.fill",
                                tint: .green,
                                title: "iPhone as a Webcam",
                                subtitle: "Use your iPhone or iPad camera in Zoom, Teams, Discord, OBS and browsers on your PC."
                            )
                            proFeatureRow(
                                icon: "rectangle.on.rectangle",
                                tint: .blue,
                                title: "Second Screen",
                                subtitle: "Use your iPad, iPhone, Mac or Apple TV as an extra display for your PC, with touch on iPad and iPhone."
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

    private func proFeatureRow(icon: String, tint: Color, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            OrbitIconBadge(systemName: icon, tint: tint, size: 36)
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
                Section("100% Local Network & Zero Tracking") {
                    Label("No Third-Party Analytics or Ads", systemImage: "hand.raised.fill")
                        .font(.subheadline.weight(.semibold))
                    Text("Orbit communicates directly between your iPhone and your own Windows PC over your local network (LAN) using TLS 1.3 and SHA-256 certificate pinning. No telemetry, files, clipboard text, or personal data are ever uploaded to external servers.")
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
                    Text("Orbit Pro is a one-time purchase processed by Apple via StoreKit 2. You can restore your purchase on any iPhone or iPad signed in to your Apple Account using Restore Purchases.")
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

struct LiveActivitySettingsView: View {
    @ObservedObject var vm: OrbitViewModel
    @AppStorage("orbit.activity.style") private var style = "standard"
    @AppStorage("orbit.activity.primaryMetric") private var primaryMetric = "automatic"
    @AppStorage("orbit.activity.accent") private var accent = "noir"
    @AppStorage("orbit.activity.interval") private var interval = 5
    @AppStorage("orbit.activity.showGame") private var showGame = true
    @AppStorage("orbit.activity.showTimestamp") private var showTimestamp = true
    @Environment(\.orbitTheme) private var theme

    private var activityTheme: OrbitTheme { OrbitTheme(rawValue: accent) ?? .noir }

    var body: some View {
        Form {
            Section {
                islandPreview
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
                    .listRowBackground(Color.clear)
            } header: {
                Text("Preview · example data")
            }

            Section {
                HStack(spacing: 14) {
                    ZStack {
                        OrbitRingGauge(progress: vm.isDynamicIslandActive ? 1 : 0, lineWidth: 4, tint: .mint)
                            .frame(width: 44, height: 44)
                        Image(systemName: vm.isDynamicIslandActive ? "capsule.portrait.tophalf.filled" : "pause.circle")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(vm.isDynamicIslandActive ? .mint : .secondary)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(vm.isDynamicIslandActive ? "Active on Lock Screen & Island" : "Live Activity Inactive")
                            .font(.subheadline.weight(.semibold))
                        Text(vm.metrics.isOnline ? vm.selectedPCName : "Connect to a PC to start")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        OrbitHaptics.press()
                        vm.toggleDynamicIsland()
                    } label: {
                        Text(vm.isDynamicIslandActive ? "Stop" : "Start")
                    }
                    .buttonStyle(OrbitGlassButtonStyle(tint: vm.isDynamicIslandActive ? .red : .mint, cornerRadius: 20))
                    .disabled(!vm.isDynamicIslandActive && !vm.metrics.isOnline)
                }
                .padding(.vertical, 4)

                if let error = vm.liveActivityError {
                    Text(error).font(.caption).foregroundStyle(.orange)
                }
            }
            .orbitRow(tint: .mint)

            Section("Appearance & Metrics") {
                Picker("Layout Style", selection: $style) {
                    Text("Standard").tag("standard")
                    Text("Minimal").tag("minimal")
                    Text("Detailed").tag("detailed")
                }
                .pickerStyle(.segmented)

                Picker("Panel Focus", selection: $vm.dashboardConfiguration.activityFocus) {
                    ForEach(LiveActivityFocus.allCases) { Text($0.title).tag($0) }
                }

                Picker("Compact Island Badge", selection: $primaryMetric) {
                    Text("Auto (by Focus)").tag("automatic")
                    Text("CPU Load").tag("cpu")
                    Text("GPU Load").tag("gpu")
                    Text("RAM Usage").tag("ram")
                    Text("Game FPS").tag("fps")
                    Text("CPU Power").tag("cpuPower")
                    Text("GPU Power").tag("gpuPower")
                    Text("VRAM Used").tag("vram")
                }

                Picker("Theme Accent", selection: $accent) {
                    ForEach(OrbitProStore.shared.isProUnlocked ? OrbitTheme.allCases : OrbitTheme.freeThemes) { item in
                        HStack {
                            Circle().fill(item.accent).frame(width: 10, height: 10)
                            Text(item.title)
                        }
                        .tag(item.rawValue)
                    }
                }
                Button("Match App Theme (\(theme.title))") {
                    OrbitHaptics.selection()
                    accent = theme.rawValue
                }
                .font(.subheadline)
                .disabled(accent == theme.rawValue)
            }
            .orbitRow()

            Section("Details & Refresh") {
                Toggle("Show Active Game", isOn: $showGame)
                Toggle("Show Timestamp", isOn: $showTimestamp)
                Picker("Refresh Interval", selection: $interval) {
                    Text("5s").tag(5)
                    Text("10s").tag(10)
                    Text("15s").tag(15)
                }
                .pickerStyle(.segmented)
            }
            .orbitRow()
        }
        .orbitListChrome(isOnline: vm.metrics.isOnline)
        .navigationTitle("Live Activity")
        .navigationBarTitleDisplayMode(.inline)
        .orbitAppearance()
    }

    /// A static mock of the Dynamic Island so the chosen accent and badge are
    /// visible without starting an activity.
    private var islandPreview: some View {
        let tint = activityTheme.accent
        let badge: (value: String, unit: String) = {
            switch primaryMetric {
            case "gpu": return ("71", "%")
            case "ram": return ("46", "%")
            case "fps": return ("118", "fps")
            case "cpuPower": return ("58", "W")
            case "gpuPower": return ("245", "W")
            case "vram": return ("4.0", "GB")
            default: return ("24", "%")
            }
        }()
        return VStack(spacing: 12) {
            // Compact Dynamic Island: the Orbit mark on the left, the chosen reading on the right.
            HStack(spacing: 10) {
                OrbitBrandMark(tint: tint)
                    .frame(width: 22, height: 22)
                Capsule().fill(.black).frame(width: 74, height: 24)
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(badge.value)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                    Text(badge.unit)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .opacity(0.75)
                }
                .monospacedDigit()
                .foregroundStyle(tint)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.black, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1))

            // Lock Screen banner.
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 10) {
                    OrbitBrandMark(tint: tint)
                        .frame(width: 30, height: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Example PC")
                            .font(.system(size: 15, weight: .semibold))
                        Text(showGame ? "Example game" : "Live monitor")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(showGame ? tint : .white.opacity(0.6))
                    }
                    Spacer(minLength: 6)
                    HStack(spacing: 5) {
                        Circle().fill(Color(red: 0.30, green: 0.92, blue: 0.62)).frame(width: 6, height: 6)
                        Text("LIVE")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundStyle(Color(red: 0.30, green: 0.92, blue: 0.62))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color(red: 0.30, green: 0.92, blue: 0.62).opacity(0.14), in: Capsule())
                }
                if style == "minimal" {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(badge.value)
                            .font(.system(size: 40, weight: .semibold, design: .rounded))
                        Text(badge.unit)
                            .font(.system(size: 17, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    .foregroundStyle(tint)
                } else {
                    HStack(spacing: 8) {
                        previewCell("CPU", value: "24", unit: "%", progress: 0.24, tint: tint)
                        previewCell("GPU", value: "71", unit: "%", progress: 0.71, tint: tint)
                        previewCell("RAM", value: "46", unit: "%", progress: 0.46, tint: tint)
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(14)
            .background {
                ZStack {
                    activityTheme.background
                    RadialGradient(colors: [tint.opacity(0.22), .clear], center: UnitPoint(x: 0.08, y: 0.1), startRadius: 2, endRadius: 190)
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 1))
        }
        .padding(.horizontal, 2)
        .animation(.snappy, value: accent)
        .animation(.snappy, value: primaryMetric)
        .animation(.snappy, value: style)
    }

    private func previewCell(_ title: String, value: String, unit: String, progress: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.58))
            HStack(alignment: .firstTextBaseline, spacing: 1.5) {
                Text(value)
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                Text(unit)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .monospacedDigit()
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.1))
                    Capsule().fill(tint).frame(width: proxy.size.width * progress)
                }
            }
            .frame(height: 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

