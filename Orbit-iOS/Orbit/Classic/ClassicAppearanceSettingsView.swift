import SwiftUI
import UIKit

/// Classic 1.0 Appearance settings: live glass/crisp preview, free and Pro theme strips with tinted
/// backgrounds, Surface Style (Crisp/Glass), Home Screen icons, Display & Feel toggles, and the
/// toggle to return to the 1.1 design.
struct ClassicAppearanceSettingsView: View {
    @AppStorage("orbit.theme") private var theme: OrbitTheme = .noir
    @AppStorage("orbit.style") private var style: OrbitVisualStyle = .improved
    @AppStorage("orbit.monochromeMetrics") private var monochromeMetrics = false
    @AppStorage("orbit.reduceGlow") private var reduceGlow = false
    @AppStorage("orbit.haptics") private var hapticsEnabled = true
    @AppStorage("orbit.appIcon") private var selectedIcon: OrbitAppIcon = .classic
    @ObservedObject private var proStore = OrbitProStore.shared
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

            ClassicDesignToggleSection(style: .classic)

            Section {
                themeStrip(OrbitTheme.freeThemes)
                    .listRowInsets(EdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 8))
            } header: {
                Text("Themes")
            } footer: {
                Text("Noir keeps a black background and a single accent colour. Other themes add tinted backgrounds and ambient glow. Widgets and the Live Activity keep the new design.")
            }
            .classicRow()

            Section {
                themeStrip(OrbitTheme.proThemes)
                    .listRowInsets(EdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 8))
            } header: {
                Text("More themes")
            }
            .classicRow(tint: .yellow)

            Section {
                Picker("Surface", selection: $style) {
                    ForEach(OrbitVisualStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: style) { _, _ in OrbitHaptics.selection() }
                Text(style.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Surface Style")
            }
            .classicRow()

            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], spacing: 10) {
                    ForEach(OrbitAppIcon.allCases) { icon in
                        appIconTile(icon)
                    }
                }
                .padding(.vertical, 4)
                if let iconError {
                    Text(iconError)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Home Screen Icon")
            }
            .classicRow()

            Section {
                settingToggle("Single Accent Colour", icon: "paintbrush.pointed.fill", tint: theme.classicAccent, isOn: $monochromeMetrics)
                settingToggle("Ambient Background Glow", icon: "sun.haze.fill", tint: .orange, isOn: Binding(get: { !reduceGlow }, set: { reduceGlow = !$0 }))
                settingToggle("Haptic Feedback", icon: "hand.tap.fill", tint: .mint, isOn: $hapticsEnabled)
            } header: {
                Text("Display & Feel")
            } footer: {
                Text("Single accent colours every metric with the theme tint instead of per-component colours.")
            }
            .classicRow()

            Section {
                Button {
                    showPaywall = true
                } label: {
                    HStack(spacing: 12) {
                        ClassicIconBadge(systemName: "crown.fill", tint: .yellow, size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Orbit Pro")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                            Text(proStore.isProUnlocked
                                 ? "Unlocked on all your devices"
                                 : "Exclusive themes, app icons, widgets & session graphs")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(proStore.isProUnlocked ? "ACTIVE" : (proStore.displayPrice ?? "PRO"))
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.yellow.opacity(0.2), in: Capsule())
                            .foregroundStyle(.yellow)
                    }
                    .padding(.vertical, 2)
                }
            }
            .classicRow(tint: .yellow)
        }
        .classicListChrome()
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
        .classicAppearance()
    }

    private var livePreview: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    ClassicRingGauge(progress: 0.68, lineWidth: 5, tint: theme.classicAccent)
                        .frame(width: 48, height: 48)
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(theme.classicHeroGradient)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Example PC")
                        .font(.headline.weight(.bold))
                    HStack(spacing: 6) {
                        ClassicStatusPill(text: "Preview", tint: theme.classicAccent, pulsing: false)
                        ClassicStatChip(label: "Ping", value: "4 ms")
                    }
                }
                Spacer()
            }
            .padding(14)
            .classicLiquidGlass(cornerRadius: 20, tint: theme.classicAccent, elevated: true)

            HStack(spacing: 10) {
                ClassicHardwareMetricCard(
                    title: "Processor", subtitle: "Ryzen 7 7800X3D", valueText: "24%", progress: 0.24,
                    icon: "cpu", accent: .cyan, detail: "48°C · 4.85 GHz",
                    history: [18, 22, 31, 27, 24, 29, 35, 26, 22, 24]
                )
                ClassicHardwareMetricCard(
                    title: "Graphics", subtitle: "RTX 4080 SUPER", valueText: "71%", progress: 0.71,
                    icon: "square.stack.3d.up", accent: .mint, detail: "63°C · 245 W",
                    history: [55, 62, 70, 74, 69, 72, 78, 75, 70, 71]
                )
            }
        }
        .padding(.horizontal, 2)
        .animation(.snappy, value: theme)
        .animation(.snappy, value: style)
        .animation(.snappy, value: monochromeMetrics)
    }

    private func themeStrip(_ themes: [OrbitTheme]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(themes) { item in themeSwatch(item) }
            }
            .padding(.horizontal, 6)
        }
    }

    private func settingToggle(_ title: String, icon: String, tint: Color, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 12) {
                ClassicIconBadge(systemName: icon, tint: tint, size: 30)
                Text(title)
            }
        }
        .onChange(of: isOn.wrappedValue) { _, _ in OrbitHaptics.selection() }
    }

    private func themeSwatch(_ item: OrbitTheme) -> some View {
        let locked = item.isPro && !proStore.isProUnlocked
        let selected = theme == item
        return Button {
            if locked {
                showPaywall = true
            } else {
                OrbitHaptics.selection()
                withAnimation(.snappy) { theme = item }
            }
        } label: {
            VStack(spacing: 7) {
                ZStack(alignment: .topTrailing) {
                    ZStack {
                        Circle()
                            .fill(item.classicBackground)
                            .frame(width: 50, height: 50)
                        Circle()
                            .fill(LinearGradient(colors: [item.classicAccent, item.classicSecondary], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 32, height: 32)
                            .shadow(color: item.classicAccent.opacity(0.5), radius: selected ? 10 : 4)
                        Circle()
                            .strokeBorder(selected ? item.classicAccent : .white.opacity(0.14), lineWidth: selected ? 2.5 : 1)
                            .frame(width: 50, height: 50)
                    }
                    if locked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(3.5)
                            .background(Color.yellow, in: Circle())
                            .offset(x: 2, y: -2)
                    } else if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(.black)
                            .padding(4)
                            .background(item.classicAccent, in: Circle())
                            .offset(x: 2, y: -2)
                    }
                }
                Text(item.classicTitle)
                    .font(.caption2.weight(selected ? .bold : .medium))
                    .foregroundStyle(selected ? .white : .secondary)
                    .lineLimit(1)
            }
            .frame(width: 66)
            .scaleEffect(selected ? 1.04 : 1)
            .animation(.snappy, value: selected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.classicTitle) theme")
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
                                .strokeBorder(isSelected ? icon.primaryColor : .white.opacity(0.14), lineWidth: isSelected ? 2.2 : 1)
                        )
                        .shadow(color: isSelected ? icon.primaryColor.opacity(0.45) : .clear, radius: 10)
                    if locked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(4)
                            .background(Color.yellow, in: Circle())
                            .offset(x: 4, y: -4)
                    } else if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(icon.primaryColor)
                            .background(Circle().fill(.black))
                            .offset(x: 4, y: -4)
                    }
                }
                Text(icon.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(.white.opacity(isSelected ? 0.08 : 0.03), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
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
