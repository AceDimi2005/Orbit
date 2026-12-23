import MoonlightCore
import SwiftUI
import UIKit

struct ContentView: View {
    @State private var isShowingProFromURL = false
    @State private var deckLink: OrbitDeckLink?
    /// `orbit://wake` waits for a tap: any app or web page can open the link (security review, Dec 2026).
    @State private var confirmsLinkedWake = false
    @State private var isShowingPresentation = false
    @State private var showsWebcamFromURL = false
    @StateObject private var vm = OrbitViewModel()
    @ObservedObject private var stream = MoonlightStreamController.shared
    @ObservedObject private var notificationRouter = OrbitNotificationRouter.shared
    @AppStorage("orbit.theme") private var rootTheme: OrbitTheme = .noir
    @State private var selectedTab: OrbitTab = .pc
    /// iPad sidebar (iOS 18+): one of the PC tab's pages chosen in the sidebar instead of a tab.
    @State private var sidebarPage: OrbitPCPage?
    /// A PC page pushed on the PC tab by a link, or carried over from the sidebar when the window turns compact.
    @State private var linkedPage: OrbitPCPage?
    @ObservedObject private var pro = OrbitProStore.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass

    // Four tabs (design spec §4.1): PC · Play · Remote · Files. The tab bar is the system's own (Liquid Glass on iOS 26)
    // with no appearance override; only the selected tab takes the theme accent, from `.orbitAppearance()`.
    // Settings is a sheet from the PC tab's gear (and `orbit://settings`), not a tab.
    var body: some View {
        tabs
        // Windows' power countdown (and later file transfers) on every tab: Orbit/Power/ActivityAccessory.swift.
        .orbitActivityAccessory(vm: vm)
        .modifier(OrbitTabBarMinimizesOnScroll())
        .onChange(of: selectedTab) { _, _ in OrbitHaptics.selection() }
        // A game controller moves around the app (Orbit/Controller); L1 and R1 change the tab.
        .onPadPress(.previousTab) { stepTab(-1) }
        .onPadPress(.nextTab) { stepTab(1) }
        // A narrow Stage Manager window or Slide Over shows the tab bar, which has no room for the PC pages:
        // the page moves onto the PC tab's stack.
        .onChange(of: sizeClass) { _, size in
            guard size == .compact, let page = sidebarPage else { return }
            select(.pc)
            linkedPage = page
        }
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
            MoonlightStreamScreen(controller: stream, accent: rootTheme.accent)
        }
        .onChange(of: vm.metrics.sessionLocked, initial: true) { _, locked in stream.pcLocked = locked == true }
        .sheet(isPresented: $vm.showOnboarding) {
            OnboardingView(vm: vm)
                .interactiveDismissDisabled(!vm.hasCompletedOnboarding)
        }
        // Settings (Orbit/Settings): opened from the PC tab's gear, `orbit://settings` and a few links in other sheets.
        .sheet(isPresented: $vm.isShowingIPConfigSheet) { SettingsView(vm: vm) }
        // Sleep, Restart and Shut down start only here (Orbit/Power/PowerSheet.swift).
        .sheet(item: $vm.powerSheet) { request in PowerSheet(vm: vm, request: request) }
        .sheet(item: $deckLink) { link in
            NavigationStack { DeckView(vm: vm, focusButtonID: link.buttonID, showsDoneButton: true) }
        }
        // Full screen: a swipe on the remote mid-talk can't close it, and iPad gets its own layout.
        .fullScreenCover(isPresented: $isShowingPresentation) {
            NavigationStack { PresentationView(vm: vm, showsDoneButton: true) }
        }
        // Full screen like a camera app: no swipe-down while streaming, and the dimmed screen covers everything.
        .fullScreenCover(isPresented: $showsWebcamFromURL) {
            NavigationStack { WebcamScreen(vm: vm, showsDoneButton: true) }
        }
        .onAppear {
            OrbitAfterFirstFrame.rootViewDidAppear()
            vm.setAppActive(scenePhase == .active)
            if !vm.hasCompletedOnboarding { vm.showOnboarding = true }
            vm.connectStreamsToCompanion()
            OrbitProStore.shared.start()
            PadNavigator.shared.start()
        }
        .onChange(of: scenePhase) { _, phase in
            vm.setAppActive(phase == .active)
            if phase == .active { OrbitProStore.shared.refreshIfNeeded() }
        }
        .onReceive(OrbitProStore.shared.$isProUnlocked) { unlocked in
            OrbitProLockdown.enforce(unlocked: unlocked)
            // A Pro theme chosen on another device waits in iCloud until Pro is unlocked here.
            OrbitSettingsSync.shared.scheduleSync()
        }
        .onReceive(OrbitProStore.shared.$hasVerifiedEntitlements) { verified in OrbitProLockdown.enforce(verified: verified) }
        .sheet(isPresented: $isShowingProFromURL) { OrbitProPaywallView() }
        // A tapped alert or `orbit://notifications` opens Settings › Notifications, the screen's one home.
        .onChange(of: notificationRouter.showsNotifications, initial: true) { _, shows in
            guard shows else { return }
            notificationRouter.showsNotifications = false
            // The Summary sheet's Alerts row lands here while that sheet is still up; SwiftUI won't present
            // Settings over it, so close the router's sheets first and open Settings once they're gone.
            let coveringSheet = notificationRouter.digestRequest != nil || notificationRouter.summaryRequest != nil
                || notificationRouter.showsEnergyCost
            notificationRouter.digestRequest = nil
            notificationRouter.summaryRequest = nil
            notificationRouter.showsEnergyCost = false
            if coveringSheet {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(450))
                    openSettings(.notifications)
                }
            } else {
                openSettings(.notifications)
            }
        }
        .sheet(item: $notificationRouter.summaryRequest) { request in MonthlySummarySheet(vm: vm, request: request) }
        .sheet(isPresented: $notificationRouter.showsEnergyCost) { EnergyCostSheet(vm: vm) }
        // A tapped first-day or weekly digest, or `orbit://digest?range=&date=`: the Summary page.
        .sheet(item: $notificationRouter.digestRequest) { request in SummaryDashboardSheet(vm: vm, request: request) }
        .onOpenURL { url in open(url) }
        .orbitAlert("Wake \(vm.selectedPCName)?", isPresented: $confirmsLinkedWake) {
            Button("Cancel", role: .cancel) {}
            Button("Wake") { Task { await vm.wakePC() } }
        } message: {
            Text("A link asked Orbit to turn on this PC with Wake-on-LAN.")
        }
        // The App Store rating prompt (OrbitReviewPrompt.swift): never over demo mode, onboarding, a stream or
        // live session (presentation remote, webcam, desktop preview) or Windows' countdown with its Cancel.
        // Alerts, the paywall and Orbit being in the background are checked by the prompter itself.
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
        // Applied last so presented sheets, covers and overlays inherit the theme environment.
        .orbitAppearance()
        .preferredColorScheme(.dark)
    }

    // MARK: Tabs

    /// iPad: a sidebar that adapts to a tab bar (§6.1). iPhone keeps the plain tab bar.
    private var usesSidebar: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    @ViewBuilder
    private var tabs: some View {
        if #available(iOS 18, *), usesSidebar {
            sidebarTabs
        } else if #available(iOS 18, *) {
            TabView(selection: $selectedTab) {
                Tab("PC", systemImage: "desktopcomputer", value: OrbitTab.pc) { pcTab }
                Tab("Play", systemImage: "play.rectangle.fill", value: OrbitTab.play) { playTab }
                Tab("Remote", systemImage: "computermouse.fill", value: OrbitTab.remote) { remoteTab }
                Tab("Files", systemImage: "folder.fill", value: OrbitTab.files) { filesTab }
            }
        } else {
            TabView(selection: $selectedTab) {
                pcTab
                    .tabItem { Label("PC", systemImage: "desktopcomputer") }
                    .tag(OrbitTab.pc)
                playTab
                    .tabItem { Label("Play", systemImage: "play.rectangle.fill") }
                    .tag(OrbitTab.play)
                remoteTab
                    .tabItem { Label("Remote", systemImage: "computermouse.fill") }
                    .tag(OrbitTab.remote)
                filesTab
                    .tabItem { Label("Files", systemImage: "folder.fill") }
                    .tag(OrbitTab.files)
            }
        }
    }

    /// The four tabs, then the PC tab's two lists as sidebar sections. The sections stay out of the tab bar the
    /// sidebar turns into, so that bar always shows the same four tabs as on iPhone.
    @available(iOS 18, *)
    private var sidebarTabs: some View {
        TabView(selection: sidebarSelection) {
            Tab("PC", systemImage: "desktopcomputer", value: OrbitSidebarItem.tab(.pc)) { pcTab }
            Tab("Play", systemImage: "play.rectangle.fill", value: OrbitSidebarItem.tab(.play)) { playTab }
            Tab("Remote", systemImage: "computermouse.fill", value: OrbitSidebarItem.tab(.remote)) { remoteTab }
            Tab("Files", systemImage: "folder.fill", value: OrbitSidebarItem.tab(.files)) { filesTab }
            TabSection("PC") {
                ForEach(OrbitPCPage.pcSection) { page in pageTab(page) }
            }
            // Sidebar only: in the top tab bar a section showed as an extra "PC" / "Insights" tab.
            .tabPlacement(.sidebarOnly)
            TabSection("Insights") {
                ForEach(OrbitPCPage.insightsSection) { page in pageTab(page) }
            }
            // Sidebar only: in the top tab bar a section showed as an extra "PC" / "Insights" tab.
            .tabPlacement(.sidebarOnly)
        }
        .tabViewStyle(.sidebarAdaptable)
    }

    @available(iOS 18, *)
    private func pageTab(_ page: OrbitPCPage) -> some TabContent<OrbitSidebarItem> {
        Tab(page.title, systemImage: page.systemImage, value: OrbitSidebarItem.page(page)) {
            NavigationStack { PCPageView(vm: vm, page: page) }
                .orbitActivityInset(vm: vm)
        }
        .badge(page.isPro && !pro.isProUnlocked ? Text("PRO") : nil)
    }

    private var sidebarSelection: Binding<OrbitSidebarItem> {
        Binding(
            get: { sidebarPage.map { .page($0) } ?? .tab(selectedTab) },
            set: { item in
                switch item {
                case .tab(let tab): select(tab)
                case .page(let page): sidebarPage = page
                }
            }
        )
    }

    private func stepTab(_ step: Int) {
        let tabs: [OrbitTab] = [.pc, .play, .remote, .files]
        guard let index = tabs.firstIndex(of: selectedTab) else { return }
        select(tabs[(index + step + tabs.count) % tabs.count])
    }

    /// Selects a tab, leaving any PC page chosen in the sidebar.
    private func select(_ tab: OrbitTab) {
        sidebarPage = nil
        selectedTab = tab
    }

    // Each tab root carries the countdown/transfer bar below iOS 26.1, and always on iPad (Orbit/Power/ActivityAccessory.swift).
    private var pcTab: some View { PCView(vm: vm, linkedPage: $linkedPage).orbitActivityInset(vm: vm) }
    private var playTab: some View { PlayView(vm: vm).orbitActivityInset(vm: vm) }
    private var remoteTab: some View { RemoteView(vm: vm).orbitActivityInset(vm: vm) }
    private var filesTab: some View { PCFilesRoot(vm: vm).orbitActivityInset(vm: vm) }

    // MARK: Links

    /// `orbit://` links from widgets, the Live Activity, Siri and Shortcuts, notifications and other apps (OrbitLinks.swift).
    private func open(_ url: URL) {
        guard let link = OrbitLink(url: url) else { return }
        switch link {
        case .tab(let tab): select(tab)
        case .page(let page):
            // The sidebar's own destination on a regular-width iPad; elsewhere pushed on the PC tab.
            if #available(iOS 18, *), usesSidebar, sizeClass == .regular {
                sidebarPage = page
            } else {
                select(.pc)
                linkedPage = page
            }
        case .settings(let page):
            openSettings(OrbitSettingsRoute(linkPage: page, selectedPCID: vm.isDemoMode ? nil : vm.selectedPCID))
        case .pro: isShowingProFromURL = true
        case .deck: deckLink = OrbitDeckLink(url: url, vm: vm)
        case .presentation: isShowingPresentation = true
        case .webcam: if !OrbitWebcamModel.isOnScreen { showsWebcamFromURL = true }
        case .notifications: openSettings(.notifications)
        case .insight: OrbitNotificationRouter.shared.open(link: url.absoluteString)
        case .wake:
            select(.pc)
            confirmsLinkedWake = true
        case .power(let host):
            // Any app or web page can open an orbit:// link, so these open the Power sheet on its confirmation step.
            select(.pc)
            vm.powerSheet = OrbitPowerSheetRequest(confirm: PCPowerAction(linkHost: host), fromLink: true)
        }
    }

    /// Settings sits over the PC tab, the tab its gear is on; `route` opens one of its pages.
    private func openSettings(_ route: OrbitSettingsRoute?) {
        select(.pc)
        if let route { OrbitSettingsRouter.shared.pending = route }
        vm.isShowingIPConfigSheet = true
    }
}

/// iOS 26: the tab bar shrinks while a page scrolls down (PC, Play, Files) and comes back on the way up.
private struct OrbitTabBarMinimizesOnScroll: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            content
        }
    }
}

// MARK: - Launch overlay & stream placeholder

struct SmartLaunchOverlay: View {
    @ObservedObject var vm: OrbitViewModel
    @Environment(\.orbitTheme) private var theme

    var body: some View {
        ZStack {
            Color.black.opacity(0.65).ignoresSafeArea()
            VStack(spacing: 16) {
                ZStack {
                    OrbitRingGauge(progress: stepProgress, lineWidth: 5, tint: theme.accent)
                        .frame(width: 72, height: 72)
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(theme.heroGradient)
                }
                Text(vm.activeStreamingGame?.title ?? "Connecting to PC").font(.headline)
                Text(vm.smartLaunchStep.rawValue)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .contentTransition(.opacity)
            }
            .padding(26)
            .frame(maxWidth: 300)
            .liquidGlass(tint: theme.accent, elevated: true)
        }
    }

    private var stepProgress: Double {
        switch vm.smartLaunchStep {
        case .idle: return 0
        case .checkingPC: return 0.15
        case .sendingWoL: return 0.3
        case .waitingBoot: return 0.45
        case .handshaking: return 0.65
        case .launchingGame: return 0.85
        case .streaming: return 1
        }
    }
}

/// Desktop preview: JPEG frames from the agent's `/ws/stream` socket, for a quick look at the desktop. Games with
/// sound and controls use Stream (built into Orbit). In demo mode it shows one sample frame.
struct MoonlightStreamView: View {
    @ObservedObject var vm: OrbitViewModel
    @Environment(\.orbitTheme) private var theme

    var body: some View {
        NavigationStack {
            ZStack {
                theme.background.ignoresSafeArea()
                if let frame = vm.liveFrameImage {
                    Image(uiImage: frame)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityLabel(vm.isDemoMode ? "Sample desktop of the demo PC" : "Live desktop of \(vm.selectedPCName)")
                } else if let error = vm.streamError {
                    OrbitEmptyState(icon: "exclamationmark.triangle", title: "Preview interrupted", message: error, tint: .orange,
                                    actionTitle: "Retry") { vm.startLiveScreenFeed() }
                } else {
                    VStack(spacing: 12) {
                        ProgressView().tint(theme.accent)
                        Text("Connecting to \(vm.selectedPCName)…").font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Desktop Preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close", systemImage: "xmark") { vm.stopStreaming(putPCToSleep: false) }
                        .orbitToolbarIcon()
                }
                ToolbarItem(placement: .bottomBar) {
                    Text(vm.isDemoMode ? "Demo · a sample frame. With your PC, this shows its screen live."
                         : "Snapshots only, no sound. To play, use Stream on the Play tab.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .onAppear { vm.startLiveScreenFeed() }
        }
        .orbitAppearance()
        .preferredColorScheme(.dark)
    }
}

// MARK: - First-run setup

// OnboardingView lives in Orbit/Onboarding/OnboardingView.swift.

// MARK: - Hardware inventory

struct FullSpecsView: View {
    @ObservedObject var vm: OrbitViewModel
    @State private var showNames = false
    @Environment(\.orbitTheme) private var theme

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    OrbitIconBadge(systemName: vm.metrics.isOnline ? "checkmark.seal.fill" : "clock", tint: vm.metrics.isOnline ? .mint : .secondary, size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(vm.isDemoMode ? "Demo Hardware" : (vm.metrics.isOnline ? "Detected Hardware" : "Cached Hardware"))
                            .font(.subheadline.weight(.semibold))
                        if let source = vm.specs?.source {
                            Text(source).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Rename") { showNames = true }
                        .buttonStyle(OrbitGlassButtonStyle(tint: theme.accent, cornerRadius: 20))
                        .font(.caption.weight(.bold))
                }
            }
            .orbitRow(tint: theme.accent)
            if let specs = vm.specs {
                inventory(specs)
            } else if vm.isLoadingSpecs {
                Section { HStack { ProgressView(); Text("Reading hardware…").padding(.leading, 8) } }
                    .orbitRow()
            } else {
                Section {
                    OrbitEmptyState(icon: "cpu", title: "No Specs Loaded", message: vm.specsError ?? "Connect to your PC to read hardware specifications.", tint: theme.accent)
                }
                .orbitRow()
            }
        }
        .orbitListChrome(isOnline: vm.metrics.isOnline)
        .navigationTitle("Specifications")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await vm.fetchSpecs() } } label: {
                    if vm.isLoadingSpecs { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                }
                .orbitToolbarIcon()
                .disabled(vm.isLoadingSpecs || !vm.metrics.isOnline)
                .accessibilityLabel("Refresh PC specifications")
            }
        }
        .sheet(isPresented: $showNames) { ComponentNamesView(vm: vm) }
        .task { if vm.specs == nil && vm.metrics.isOnline { await vm.fetchSpecs() } }
        .refreshable { if vm.metrics.isOnline { await vm.fetchSpecs() } }
    }

    @ViewBuilder
    private func inventory(_ specs: PCSpecs) -> some View {
        Section {
            specRow("Computer", specs.hostname)
            specRow("OS", specs.osName)
            specRow("Version", specs.osVersion)
            specRow("Architecture", specs.architecture)
        } header: { sectionHeader("System", icon: "desktopcomputer", tint: theme.accent) }
        .orbitRow()
        Section {
            displayName("cpu")
            specRow("Model", specs.cpu.name)
            specRow("Cores / Threads", specs.cpu.physicalCores.map { "\($0)C / \(specs.cpu.logicalCores ?? $0)T" })
            specRow("Max Clock", specs.cpu.maxClockMHz.map { "\(decimal($0 / 1000, digits: 2)) GHz" })
            specRow("Temperature", vm.metrics.cpuTemp.map { "\(decimal($0))°C" })
        } header: { sectionHeader("Processor", icon: "cpu", tint: .cyan) }
        .orbitRow()
        Section {
            displayName("gpu")
            if specs.gpus.isEmpty { specRow("GPU", nil) }
            ForEach(Array(specs.gpus.enumerated()), id: \.offset) { index, gpu in
                if index > 0 { Divider() }
                specRow("Model", gpu.name)
                specRow("VRAM", gpu.vramGB.map { "\(decimal($0)) GB" })
                specRow("Driver", gpu.driverVersion)
            }
        } header: { sectionHeader("Graphics", icon: "square.stack.3d.up", tint: .mint) }
        .orbitRow()
        Section {
            displayName("memory")
            specRow("Installed", specs.memory.totalGB.map { "\(decimal($0)) GB" })
            ForEach(Array(specs.memory.modules.enumerated()), id: \.offset) { index, module in
                DisclosureGroup(module.slot ?? "Slot \(index + 1)") {
                    specRow("Part", module.partNumber)
                    specRow("Capacity", module.capacityGB.map { "\(decimal($0)) GB" })
                    specRow("Speed", module.speedMHz.map { "\(decimal($0, digits: 0)) MHz" })
                }
            }
        } header: { sectionHeader("Memory", icon: "memorychip", tint: Color(red: 0.68, green: 0.65, blue: 0.98)) }
        .orbitRow()
        Section {
            displayName("motherboard")
            specRow("Board", [specs.motherboard.manufacturer, specs.motherboard.model].compactMap { $0 }.joined(separator: " "))
            specRow("BIOS", specs.motherboard.biosVersion)
            displayName("cooler")
            specRow("Cooler", specs.coolerName)
        } header: { sectionHeader("Motherboard & Cooling", icon: "fanblades", tint: .blue) }
        .orbitRow()
        Section {
            displayName("storage")
            ForEach(Array(specs.disks.enumerated()), id: \.offset) { index, disk in
                DisclosureGroup(disk.name ?? "Drive \(index + 1)") {
                    specRow("Capacity", disk.sizeGB.map { "\(decimal($0)) GB" })
                    specRow("Type", [disk.interfaceType, disk.mediaType].compactMap { $0 }.joined(separator: " · "))
                }
            }
            ForEach(Array(specs.volumes.enumerated()), id: \.offset) { _, volume in
                if let mount = volume.mountpoint {
                    specRow(mount, volumeDescription(volume))
                }
            }
        } header: { sectionHeader("Storage", icon: "internaldrive", tint: .orange) }
        .orbitRow()
        if !specs.networkAdapters.isEmpty {
            Section {
                ForEach(Array(specs.networkAdapters.enumerated()), id: \.offset) { index, adapter in
                    DisclosureGroup(adapter.name ?? "Adapter \(index + 1)") {
                        specRow("MAC", adapter.macAddress)
                        specRow("IPv4", adapter.ipv4Addresses.isEmpty ? nil : adapter.ipv4Addresses.joined(separator: ", "))
                    }
                }
            } header: { sectionHeader("Network", icon: "network", tint: .teal) }
            .orbitRow()
        }
    }

    private func volumeDescription(_ volume: PCSpecs.Volume) -> String? {
        var parts: [String] = []
        if let used = volume.usedGB, let total = volume.totalGB, total > 0 {
            parts.append("\(decimal(used, digits: 0)) / \(decimal(total, digits: 0)) GB")
        } else if let total = volume.totalGB {
            parts.append("\(decimal(total, digits: 0)) GB")
        }
        if let fs = volume.fileSystem { parts.append(fs) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func sectionHeader(_ title: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.caption.weight(.bold)).foregroundStyle(tint)
            Text(title)
        }
    }

    @ViewBuilder
    private func displayName(_ key: String) -> some View {
        if let name = vm.componentOverrides[key], !name.isEmpty {
            specRow("Custom Label", name)
        }
    }

    private func specRow(_ label: String, _ value: String?) -> some View {
        LabeledContent(label) {
            Text(value.flatMap { $0.isEmpty ? nil : $0 } ?? "—")
                .font(.subheadline)
                .foregroundStyle(value == nil || value?.isEmpty == true ? .secondary : .primary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}

struct ComponentNamesView: View {
    @ObservedObject var vm: OrbitViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var names: [String: String] = [:]
    private let components = [("cpu", "Processor"), ("gpu", "Graphics card"), ("memory", "Memory"), ("motherboard", "Motherboard"), ("cooler", "Cooler"), ("storage", "Storage")]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(components, id: \.0) { key, title in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title).font(.caption).foregroundStyle(.secondary)
                            TextField(detectedName(key), text: Binding(get: { names[key] ?? "" }, set: { names[key] = $0 }))
                                .autocorrectionDisabled()
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("Custom Labels")
                } footer: {
                    Text("Labels replace detected component names on the PC tab for this PC only.")
                }
                .orbitRow()
                Section {
                    Button("Reset to Detected Names", role: .destructive) { names = [:] }
                }
                .orbitRow()
            }
            .orbitListChrome()
            .navigationTitle("Custom Labels")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        for (key, _) in components { vm.setComponentOverride(key, value: names[key] ?? "") }
                        OrbitHaptics.success()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .orbitAppearance().preferredColorScheme(.dark)
        .onAppear { names = vm.componentOverrides }
    }

    private func detectedName(_ key: String) -> String {
        switch key {
        case "cpu": return vm.specs?.cpu.name ?? "Detected processor"
        case "gpu": return vm.specs?.gpus.first?.name ?? "Detected graphics card"
        case "memory": return vm.specs?.memory.totalGB.map { "\(decimal($0)) GB installed" } ?? "Detected memory"
        case "motherboard": return vm.specs?.motherboard.model ?? "Detected motherboard"
        case "cooler": return vm.specs?.coolerName ?? "Detected cooler"
        case "storage": return vm.specs?.disks.first?.name ?? "Detected storage"
        default: return "Use detected name"
        }
    }
}

private func decimal(_ value: Double, digits: Int = 1) -> String {
    guard value.isFinite else { return "—" }
    return value.formatted(.number.precision(.fractionLength(digits)))
}

private func percent(_ value: Double) -> String {
    guard value.isFinite else { return "—" }
    return "\(Int(value.rounded()))%"
}
