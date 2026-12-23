import MoonlightCore
import SwiftUI

/// Classic 1.0 five-tab root shell for iPhone and iPad: Overview · Stream · Files · Remote · Tools.
/// Adapts the 1.0 UI to the current `OrbitViewModel` and shared services (`PCFilesRoot`, `DeckView`,
/// `MoonlightStreamScreen`, `OnboardingView`, `OrbitProPaywallView`, `OrbitReviewPrompter`, and
/// `OrbitActivityAccessory`). Tab bar chrome stays scoped to this view so switching back to the 1.1
/// design never leaves global `UITabBar.appearance()` overrides behind.
struct ClassicRootView: View {
    @State private var isShowingProFromURL = false
    @State private var deckLink: OrbitDeckLink?
    @State private var linkedPowerAction: String?
    @State private var isShowingPresentation = false
    @State private var showsWebcamFromURL = false
    @StateObject private var vm = OrbitViewModel()
    @ObservedObject private var stream = MoonlightStreamController.shared
    @ObservedObject private var notificationRouter = OrbitNotificationRouter.shared
    @AppStorage("orbit.theme") private var rootTheme: OrbitTheme = .noir
    @State private var selectedTab = 0
    @Environment(\.scenePhase) private var scenePhase

    /// L1 and R1 on a game controller (Orbit/Controller), in the order of the tab bar.
    private func stepTab(_ step: Int) {
        let tabs = [0, 1, 4, 2, 3]
        guard let index = tabs.firstIndex(of: selectedTab) else { return }
        selectedTab = tabs[(index + step + tabs.count) % tabs.count]
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            ClassicDashboardView(vm: vm)
                .orbitActivityInset(vm: vm)
                .toolbarBackground(.ultraThinMaterial, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
                .tabItem { Label("Overview", systemImage: "square.grid.2x2.fill") }
                .tag(0)
            ClassicGameLibraryView(vm: vm)
                .orbitActivityInset(vm: vm)
                .toolbarBackground(.ultraThinMaterial, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
                .tabItem { Label("Stream", systemImage: "play.rectangle.fill") }
                .tag(1)
            PCFilesRoot(vm: vm)
                .orbitActivityInset(vm: vm)
                .toolbarBackground(.ultraThinMaterial, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
                .tabItem { Label("Files", systemImage: "folder.fill") }
                .tag(4)
            ClassicQuickRemoteView(vm: vm)
                .orbitActivityInset(vm: vm)
                .toolbarBackground(.ultraThinMaterial, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
                .tabItem { Label("Remote", systemImage: "computermouse.fill") }
                .tag(2)
            ClassicToolsView(vm: vm)
                .orbitActivityInset(vm: vm)
                .toolbarBackground(.ultraThinMaterial, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
                .tabItem { Label("Tools", systemImage: "square.stack.3d.up.fill") }
                .tag(3)
        }
        .orbitActivityAccessory(vm: vm)
        .onChange(of: selectedTab) { _, _ in OrbitHaptics.selection() }
        .onPadPress(.previousTab) { stepTab(-1) }
        .onPadPress(.nextTab) { stepTab(1) }
        .overlay {
            if vm.smartLaunchStep != .idle {
                SmartLaunchOverlay(vm: vm)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: vm.smartLaunchStep)
        .fullScreenCover(isPresented: $vm.isShowingStreamView) {
            MoonlightStreamView(vm: vm)
        }
        .fullScreenCover(isPresented: $stream.isPresented) {
            MoonlightStreamScreen(controller: stream, accent: rootTheme.classicAccent)
        }
        .onChange(of: vm.metrics.sessionLocked, initial: true) { _, locked in stream.pcLocked = locked == true }
        .sheet(isPresented: $vm.showOnboarding) {
            OnboardingView(vm: vm)
                .interactiveDismissDisabled(!vm.hasCompletedOnboarding)
        }
        .sheet(isPresented: $vm.isShowingIPConfigSheet) {
            ClassicSettingsView(vm: vm, isPresentedAsSheet: true)
        }
        .sheet(item: $deckLink) { link in
            NavigationStack { DeckView(vm: vm, focusButtonID: link.buttonID, showsDoneButton: true) }
        }
        .fullScreenCover(isPresented: $isShowingPresentation) {
            NavigationStack { PresentationView(vm: vm, showsDoneButton: true) }
        }
        .fullScreenCover(isPresented: $showsWebcamFromURL) {
            NavigationStack { WebcamScreen(vm: vm, showsDoneButton: true) }
        }
        .onAppear {
            PadNavigator.shared.start()
            OrbitAfterFirstFrame.rootViewDidAppear()
            vm.setAppActive(scenePhase == .active)
            if !vm.hasCompletedOnboarding { vm.showOnboarding = true }
            vm.connectStreamsToCompanion()
            OrbitProStore.shared.start()
        }
        .onChange(of: scenePhase) { _, phase in
            vm.setAppActive(phase == .active)
            if phase == .active { OrbitProStore.shared.refreshIfNeeded() }
        }
        .onReceive(OrbitProStore.shared.$isProUnlocked) { unlocked in
            OrbitProLockdown.enforce(unlocked: unlocked)
            OrbitSettingsSync.shared.scheduleSync()
        }
        .onReceive(OrbitProStore.shared.$hasVerifiedEntitlements) { verified in OrbitProLockdown.enforce(verified: verified) }
        .sheet(isPresented: $isShowingProFromURL) { OrbitProPaywallView() }
        .sheet(isPresented: $notificationRouter.showsNotifications) {
            NavigationStack { NotificationsSettingsView(vm: vm, showsDoneButton: true) }
        }
        .sheet(item: $notificationRouter.summaryRequest) { request in MonthlySummarySheet(vm: vm, request: request) }
        .sheet(isPresented: $notificationRouter.showsEnergyCost) { EnergyCostSheet(vm: vm) }
        // A tapped first-day or weekly digest, or `orbit://digest?range=&date=`: the Summary page.
        .sheet(item: $notificationRouter.digestRequest) { request in SummaryDashboardSheet(vm: vm, request: request) }
        // The Summary sheet's Alerts row asks for Notifications while that sheet is still up; close it first.
        .onChange(of: notificationRouter.showsNotifications) { _, shows in
            guard shows, notificationRouter.digestRequest != nil else { return }
            notificationRouter.showsNotifications = false
            notificationRouter.digestRequest = nil
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                notificationRouter.showsNotifications = true
            }
        }
        .onOpenURL { url in open(url) }
        .orbitAlert(linkedPowerTitle, isPresented: Binding(get: { linkedPowerAction != nil }, set: { if !$0 { linkedPowerAction = nil } })) {
            Button("Cancel", role: .cancel) { linkedPowerAction = nil }
            Button(linkedPowerButton, role: linkedPowerAction == "wake" ? nil : .destructive) {
                if linkedPowerAction == "wake" {
                    Task { await vm.wakePC() }
                } else if let action = linkedPowerAction {
                    Task { await vm.sendPowerAction(action) }
                }
                linkedPowerAction = nil
            }
        } message: {
            Text("A link asked Orbit to do this on \(vm.selectedPCName).")
        }
        .orbitReviewPromptHost { [weak vm] in
            var blockers = Set<OrbitReviewPromptBlocker>()
            // The prompter outlives this root (Classic design switch, a closed iPad window): never keep the model alive.
            guard let vm else { return [] }
            if vm.isDemoMode { blockers.insert(.demoMode) }
            if !vm.hasCompletedOnboarding || vm.showOnboarding { blockers.insert(.onboarding) }
            let stream = MoonlightStreamController.shared
            if stream.isPresented || stream.isLaunching || stream.session?.isActive == true || vm.isShowingStreamView
                || vm.smartLaunchStep != .idle || MoonlightIdleTimer.isHeld { blockers.insert(.stream) }
            if vm.powerCountdown.running() != nil { blockers.insert(.powerCountdown) }
            return blockers
        }
        .onChange(of: stream.launchError) { _, error in if error != nil { OrbitReviewPrompter.shared.noteError() } }
        .onChange(of: vm.streamError) { _, error in if error != nil { OrbitReviewPrompter.shared.noteError() } }
        .classicAppearance()
        .preferredColorScheme(.dark)
    }

    private func open(_ url: URL) {
        guard url.scheme?.lowercased() == "orbit" else { return }
        switch url.host?.lowercased() {
        case "pro": isShowingProFromURL = true
        case "deck", "buttons": deckLink = OrbitDeckLink(url: url, vm: vm)
        case "presentation", "slides": isShowingPresentation = true
        case "webcam": if !OrbitWebcamModel.isOnScreen { showsWebcamFromURL = true }
        case "remote": selectedTab = 2
        case "library", "play": selectedTab = 1
        case "settings":
            selectedTab = 3
            vm.isShowingIPConfigSheet = true
        case "tools", "audio", "mixer", "display", "apps", "tasks", "taskmanager", "clipboard", "sessions", "hardware", "specs":
            selectedTab = 3
        case "files": selectedTab = 4
        case "notifications": OrbitNotificationRouter.shared.showsNotifications = true
        case "summary", "energy", "digest", "insight": OrbitNotificationRouter.shared.open(link: url.absoluteString)
        case "wake":
            // Any app or web page can open an orbit:// link, so waking asks first, as in the new design.
            selectedTab = 0
            linkedPowerAction = "wake"
        case "shutdown", "sleep", "restart":
            selectedTab = 0
            linkedPowerAction = url.host?.lowercased()
        default: selectedTab = 0
        }
    }

    private var linkedPowerTitle: String {
        switch linkedPowerAction {
        case "wake": "Wake \(vm.selectedPCName)?"
        case "sleep": "Put the PC to sleep?"
        case "restart": "Restart the PC?"
        default: "Shut down the PC?"
        }
    }

    private var linkedPowerButton: String {
        switch linkedPowerAction {
        case "wake": "Wake"
        case "sleep": "Sleep"
        case "restart": "Restart"
        default: "Shut Down"
        }
    }
}
