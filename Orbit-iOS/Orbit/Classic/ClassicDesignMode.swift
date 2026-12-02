import SwiftUI

/// Controls the optional 1.0 "Classic design" for iPhone and iPad.
///
/// The stored preference (`orbit.ui.classic`, default `false`) is read once at launch so the active
/// root view does not mutate mid-session unless the user taps "Restart now", which cleanly rebuilds
/// the root view via an identity change rather than terminating the process.
@MainActor
final class ClassicDesignController: ObservableObject {
    static let storageKey = "orbit.ui.classic"
    static let shared = ClassicDesignController()

    /// Whether the currently mounted root hierarchy uses the classic 1.0 UI. Read once at launch.
    @Published private(set) var isClassicActive: Bool
    /// The persisted preference that will apply on next launch (or immediately on "Restart now").
    @Published private(set) var storedPreference: Bool
    /// Changing this identity cleanly tears down and rebuilds the app's root view hierarchy.
    @Published private(set) var rootID = UUID()

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let initial = defaults.bool(forKey: Self.storageKey)
        self.isClassicActive = initial
        self.storedPreference = initial
    }

    /// True when the user toggled the preference and chose "Later" instead of restarting immediately.
    var hasPendingSwitch: Bool {
        storedPreference != isClassicActive
    }

    func setPreference(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.storageKey)
        storedPreference = enabled
    }

    /// Rebuilds the root view hierarchy in the stored design mode without calling `exit()`.
    func restartNow() {
        isClassicActive = storedPreference
        rootID = UUID()
    }
}

/// Root wrapper mounted by `OrbitApp` on iPhone and iPad. Mac, Apple TV, Watch, widgets and the
/// Live Activity never pass through this host and always use the 1.1 design.
struct ClassicDesignRootHost: View {
    @ObservedObject private var design = ClassicDesignController.shared

    var body: some View {
        Group {
            if design.isClassicActive {
                ClassicRootView()
            } else {
                ContentView()
            }
        }
        .id(design.rootID)
    }
}

/// Visual presentation for the shared "Classic design (1.0 look)" toggle section.
enum ClassicDesignChromeStyle {
    case modern
    case classic
}

/// Reusable Settings section for switching between the 1.1 redesign and the 1.0 classic design.
/// Used in Settings › Appearance (1.1), Classic Settings, and Classic Appearance.
struct ClassicDesignToggleSection: View {
    var style: ClassicDesignChromeStyle
    @ObservedObject private var design = ClassicDesignController.shared
    @Environment(\.orbitPalette) private var palette
    @Environment(\.orbitTheme) private var theme
    @State private var showsRestartAlert = false
    @State private var alertTargetIsClassic = false

    private var toggleBinding: Binding<Bool> {
        Binding(
            get: { design.storedPreference },
            set: { newValue in
                OrbitHaptics.selection()
                design.setPreference(newValue)
                if design.hasPendingSwitch {
                    alertTargetIsClassic = newValue
                    showsRestartAlert = true
                }
            }
        )
    }

    private var alertTitle: String {
        alertTargetIsClassic
            ? String(localized: "Orbit restarts in the classic design")
            : String(localized: "Orbit restarts in the new design")
    }

    private var alertMessage: String {
        alertTargetIsClassic
            ? String(localized: "Switch now to reload Orbit with the 1.0 layout, Tools tab and tinted theme backgrounds, or wait until the next time you open Orbit.")
            : String(localized: "Switch now to reload Orbit with the new 1.1 layout, or wait until the next time you open Orbit.")
    }

    private var footerText: String {
        if design.hasPendingSwitch {
            return design.storedPreference
                ? String(localized: "Orbit will switch to the classic design the next time you open it.")
                : String(localized: "Orbit will switch back to the new design the next time you open it.")
        }
        return String(localized: "Brings back the 1.0 layout with the Tools tab, tinted theme backgrounds and ambient glow on iPhone and iPad.")
    }

    var body: some View {
        switch style {
        case .modern:
            modernSection
        case .classic:
            classicSection
        }
    }

    private var modernSection: some View {
        Section {
            OrbitSettingsToggleRow(
                title: String(localized: "Classic design (1.0 look)"),
                systemImage: "clock.arrow.circlepath",
                isOn: toggleBinding
            )
            if design.hasPendingSwitch {
                Button {
                    OrbitHaptics.press()
                    design.restartNow()
                } label: {
                    Text("Restart now")
                        .font(.orbitSubheadStrong)
                        .foregroundStyle(palette.accentText)
                        .frame(maxWidth: .infinity, minHeight: OrbitSpacing.minTapTarget, alignment: .leading)
                        .padding(.leading, 58)
                        .contentShape(Rectangle())
                }
                .listRowInsets(EdgeInsets())
                .alignmentGuide(.listRowSeparatorLeading) { _ in 58 }
            }
        } header: {
            OrbitSettingsHeader(String(localized: "Design"))
        } footer: {
            Text(footerText)
        }
        .orbitRow()
        .alert(alertTitle, isPresented: $showsRestartAlert) {
            Button("Restart now") {
                OrbitHaptics.press()
                design.restartNow()
            }
            Button("Later", role: .cancel) {}
        } message: {
            Text(alertMessage)
        }
    }

    private var classicSection: some View {
        Section {
            Toggle(isOn: toggleBinding) {
                HStack(spacing: 12) {
                    ClassicDesignToggleIconBadge(tint: theme.accent)
                    Text("Classic design (1.0 look)")
                        .foregroundStyle(.white)
                }
            }
            if design.hasPendingSwitch {
                Button {
                    OrbitHaptics.press()
                    design.restartNow()
                } label: {
                    HStack(spacing: 12) {
                        ClassicDesignToggleIconBadge(systemName: "arrow.clockwise", tint: theme.accent)
                        Text("Restart now")
                            .fontWeight(.semibold)
                            .foregroundStyle(theme.accent)
                    }
                }
            }
        } header: {
            Text("Design")
        } footer: {
            Text(footerText)
        }
        .modifier(ClassicDesignToggleRowBackground())
        .alert(alertTitle, isPresented: $showsRestartAlert) {
            Button("Restart now") {
                OrbitHaptics.press()
                design.restartNow()
            }
            Button("Later", role: .cancel) {}
        } message: {
            Text(alertMessage)
        }
    }
}

/// Lightweight 1.0-styled badge used inside `ClassicDesignToggleSection` when rendered in Classic chrome.
private struct ClassicDesignToggleIconBadge: View {
    var systemName: String = "clock.arrow.circlepath"
    var tint: Color

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(LinearGradient(colors: [tint.opacity(0.22), tint.opacity(0.10)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(.white.opacity(0.08), lineWidth: 1)
                )
            Image(systemName: systemName)
                .font(.system(size: 13.2, weight: .semibold))
                .foregroundStyle(tint)
        }
        .frame(width: 30, height: 30)
        .accessibilityHidden(true)
    }
}

private struct ClassicDesignToggleRowBackground: ViewModifier {
    @AppStorage("orbit.theme") private var theme: OrbitTheme = .noir
    @AppStorage("orbit.style") private var style: OrbitVisualStyle = .improved

    func body(content: Content) -> some View {
        content.listRowBackground(
            theme.surface.opacity(style == .improved ? 0.92 : 0.6)
        )
    }
}
