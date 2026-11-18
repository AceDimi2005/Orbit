import SwiftUI
import WatchKit

@main
struct OrbitWatchApp: App {
    @StateObject private var viewModel = OrbitWatchViewModel()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Before launch finishes: "Stop Reminders" on a presentation reminder can start Orbit in the background.
        WatchPresentationReminders.shared.activate()
    }

    var body: some Scene {
        WindowGroup {
            OrbitWatchRootView(vm: viewModel)
                .onChange(of: scenePhase) { _, newPhase in
                    viewModel.setAppActive(newPhase == .active)
                }
                .onOpenURL { url in
                    viewModel.handleDeepLink(url)
                }
                #if DEBUG
                .onAppear {
                    // A PC reached directly over plain HTTP, for testing without a paired iPhone:
                    // `SIMCTL_CHILD_ORBIT_WATCH_TEST_PC='192.168.1.20|<token>|8765' xcrun simctl launch <device> com.dimitrie.orbit.watchkitapp`
                    if let spec = ProcessInfo.processInfo.environment["ORBIT_WATCH_TEST_PC"] {
                        viewModel.useTestPC(spec)
                    }
                    // Screenshots without an iPhone or a PC: sample data on every page, nothing is sent.
                    // `SIMCTL_CHILD_ORBIT_WATCH_DEMO=1` (a game runs) · `idle` · `countdown` · `offline` · `locked`;
                    // `SIMCTL_CHILD_ORBIT_WATCH_THEME=ember` picks a theme accent (the iPhone's `orbit.theme` names).
                    if let theme = ProcessInfo.processInfo.environment["ORBIT_WATCH_THEME"], !theme.isEmpty {
                        viewModel.applyTheme(theme)
                    }
                    if let mode = ProcessInfo.processInfo.environment["ORBIT_WATCH_DEMO"], !mode.isEmpty, mode != "0" {
                        viewModel.startDemo(mode: mode.lowercased())
                    }
                    // The watchOS Simulator cannot open URLs; for screenshots:
                    // `SIMCTL_CHILD_ORBIT_WATCH_LINK=orbitwatch://buttons xcrun simctl launch <device> com.dimitrie.orbit.watchkitapp`
                    if let link = ProcessInfo.processInfo.environment["ORBIT_WATCH_LINK"].flatMap(URL.init(string:)) {
                        viewModel.handleDeepLink(link)
                    }
                }
                #endif
        }
    }
}
