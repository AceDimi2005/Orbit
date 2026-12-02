import SwiftUI
import UIKit

/// Settings › Appearance (design spec §5.7): a live preview (three rings and the primary button in the chosen theme),
/// the theme grid (free first, then Orbit Pro, each a ring sample), the background, and the Home Screen icon.
/// Light mode joins later as a Mode picker; haptics live in General.
struct AppearanceSettingsView: View {
    @AppStorage("orbit.theme") private var theme: OrbitTheme = .noir
    @AppStorage(OrbitBackgroundStyle.storageKey) private var background: OrbitBackgroundStyle = .nearBlack
    @AppStorage("orbit.appIcon") private var selectedIcon: OrbitAppIcon = .classic
    @ObservedObject private var proStore = OrbitProStore.shared
    @Environment(\.orbitPalette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showPaywall = false
    @State private var iconError: String?

    var body: some View {
        List {
            Section {
                livePreview
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            Section {
                themeGrid
                    .padding(.vertical, 12)
            } header: {
                OrbitSettingsHeader(String(localized: "Theme"))
            } footer: {
                Text("A theme picks the one accent colour for rings, bars, switches and the selected tab. Widgets use it too, unless one is set to its own colour. The Live Activity has its own in Settings › Live Activity.")
            }
            .orbitRow()

            Section {
                Picker("Background", selection: $background) {
                    ForEach(OrbitBackgroundStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: background) { _, _ in OrbitHaptics.selection() }
            } header: {
                OrbitSettingsHeader(String(localized: "Background"))
            } footer: {
                Text("Black turns off the pixels behind every page on OLED screens, for use at night.")
            }
            .orbitRow()

            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 10)], spacing: 10) {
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
                OrbitSettingsHeader(String(localized: "App icon"))
            }
            .orbitRow()

            ClassicDesignToggleSection(style: .modern)
        }
        .listStyle(.insetGrouped)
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
    }

    // MARK: Preview

    /// Example rings and the primary button, drawn with the chosen theme and background. Not interactive.
    private var livePreview: some View {
        VStack(spacing: 16) {
            OrbitRingCluster(items: [
                OrbitRingItem(id: "cpu", value: "24", unit: "%", label: String(localized: "CPU"), caption: "48°", progress: 0.24),
                OrbitRingItem(id: "gpu", value: "71", unit: "%", label: String(localized: "GPU"), caption: "63°", progress: 0.71),
                OrbitRingItem(id: "memory", value: "46", unit: "%", label: String(localized: "Memory"), caption: "14.7 of 32 GB", progress: 0.46),
            ])
            Button {} label: {
                Label("Stream Neon Drift", systemImage: "play.fill")
            }
            .buttonStyle(OrbitPrimaryButtonStyle(haptic: false))
            .allowsHitTesting(false)
        }
        .padding(16)
        .background(palette.bg0, in: RoundedRectangle(cornerRadius: OrbitRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: OrbitRadius.card, style: .continuous).strokeBorder(palette.hairline, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the \(theme.title) theme")
        .animation(OrbitMotion.state, value: theme)
        .animation(OrbitMotion.state, value: background)
    }

    // MARK: Themes

    /// Free themes first, then Orbit Pro. A Pro theme carries the PRO badge until Pro is unlocked.
    private var themeGrid: some View {
        let columns = dynamicTypeSize.isAccessibilitySize ? [GridItem(.adaptive(minimum: 120), spacing: 8)] : [GridItem(.adaptive(minimum: 72), spacing: 8)]
        return LazyVGrid(columns: columns, alignment: .center, spacing: 16) {
            ForEach(OrbitTheme.freeThemes + OrbitTheme.proThemes) { item in
                themeSwatch(item)
            }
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

    /// A 44 pt swatch with a 32 pt ring sample in the theme's accent; a `text1` outline marks the current theme.
    private func themeSwatch(_ item: OrbitTheme) -> some View {
        let locked = item.isPro && !proStore.isProUnlocked
        let selected = theme == item
        return Button {
            if locked { showPaywall = true } else { select(item) }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(palette.surface3)
                    OrbitRing(progress: 0.68, tint: item.accent, lineWidth: 4)
                        .frame(width: 32, height: 32)
                }
                .frame(width: 44, height: 44)
                .padding(3)
                .overlay(Circle().strokeBorder(selected ? palette.text1 : Color.clear, lineWidth: 2))
                Text(item.title)
                    .font(.orbitCaption.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? palette.text1 : palette.text2)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if locked {
                    OrbitBadge(text: "PRO", isPro: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(OrbitPlainPressStyle())
        .accessibilityLabel(locked ? String(localized: "\(item.title) theme, Orbit Pro") : String(localized: "\(item.title) theme"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: App icon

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
                                .fill(icon.primaryColor)
                                .frame(width: 14, height: 14)
                        }
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(isSelected ? palette.text1 : palette.hairline, lineWidth: isSelected ? 2 : 1)
                    )
                Text(icon.title)
                    .font(.orbitCaption.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? palette.text1 : palette.text2)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if locked {
                    OrbitBadge(text: "PRO", isPro: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .top)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(OrbitPlainPressStyle())
        .accessibilityLabel(locked ? String(localized: "\(icon.title) icon, Orbit Pro") : String(localized: "\(icon.title) icon"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func applyAppIcon(_ icon: OrbitAppIcon) {
        iconError = nil
        guard UIApplication.shared.supportsAlternateIcons else {
            iconError = String(localized: "This device can't change the app icon.")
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
