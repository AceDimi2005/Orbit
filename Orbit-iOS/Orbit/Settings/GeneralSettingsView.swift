import SwiftUI

/// Settings › General: Sync with iCloud, haptics, demo mode and the setup walkthrough.
struct GeneralSettingsView: View {
    @ObservedObject var vm: OrbitViewModel
    @AppStorage(OrbitCloudSyncSwitch.key) private var iCloudSyncOn = true
    @AppStorage("orbit.haptics") private var hapticsEnabled = true
    @AppStorage(PadNavigator.settingKey) private var controllerNavigation = true
    @State private var tipsReset = false
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        List {
            Section {
                OrbitSettingsToggleRow(title: String(localized: "Sync with iCloud"), systemImage: "icloud",
                                       isOn: Binding(get: { iCloudSyncOn }, set: { vm.setCloudSync($0) }))
            } footer: {
                Text("Keeps your saved PCs, theme, PC tab readings and Live Activity settings the same on your devices signed in to your Apple Account. Buttons, electricity cost, monthly summaries and session history are stored on the PC, so every device already sees the same ones. Each device still pairs with Sunshine on its own for streaming. When this is off, Orbit keeps everything on this device.")
            }
            .orbitRow()

            Section {
                OrbitSettingsToggleRow(title: String(localized: "Haptic feedback"), systemImage: "hand.tap", isOn: $hapticsEnabled)
                    .onChange(of: hapticsEnabled) { _, _ in OrbitHaptics.selection() }
                OrbitSettingsToggleRow(title: String(localized: "Use a controller in Orbit"), systemImage: "gamecontroller",
                                       subtitle: String(localized: "D-pad or left stick to move, Cross or A to open, Circle or B to go back, L1 and R1 for tabs. During a stream the controller belongs to the PC."),
                                       isOn: $controllerNavigation)
                OrbitSettingsToggleRow(title: String(localized: "Demo mode"), systemImage: "desktopcomputer",
                                       subtitle: String(localized: "A sample PC with made-up readings, to try Orbit without a PC."),
                                       isOn: Binding(get: { vm.isDemoMode }, set: { vm.setDemoMode($0) }))
            }
            .orbitRow()

            Section {
                Button {
                    // One sheet at a time: the walkthrough opens once Settings has gone.
                    vm.isShowingIPConfigSheet = false
                    Task {
                        try? await Task.sleep(for: .milliseconds(450))
                        vm.showOnboarding = true
                    }
                } label: {
                    OrbitListRow(String(localized: "Run the setup again"), systemImage: "arrow.counterclockwise", showsChevron: false, glyphStyle: .settings)
                }
                .orbitSettingsRow()
                Button {
                    OrbitTips.showAgain()
                    OrbitHaptics.success()
                    tipsReset = true
                } label: {
                    OrbitListRow(String(localized: "Show tips again"), systemImage: "lightbulb", showsChevron: false, glyphStyle: .settings) {
                        if tipsReset {
                            Image(systemName: "checkmark").foregroundStyle(palette.positive).accessibilityLabel("Done")
                        }
                    }
                }
                .orbitSettingsRow()
            } footer: {
                Text("Tips explain each tab once, the first time you open it.")
            }
            .orbitRow()
        }
        .listStyle(.insetGrouped)
        .orbitListChrome()
        .navigationTitle("General")
        .navigationBarTitleDisplayMode(.inline)
    }
}
