import MoonlightCore
import SwiftUI
import UIKit

struct ContentView: View {
    @State private var isShowingProFromURL = false
    @State private var deckLink: OrbitDeckLink?
    @State private var isShowingPresentation = false
    @State private var showsWebcamFromURL = false
    @StateObject private var vm = OrbitViewModel()
    @ObservedObject private var stream = MoonlightStreamController.shared
    @ObservedObject private var notificationRouter = OrbitNotificationRouter.shared
    @AppStorage("orbit.theme") private var rootTheme: OrbitTheme = .noir
    @State private var selectedTab = 0
    @Environment(\.scenePhase) private var scenePhase

    // The tab bar is the system's own (Liquid Glass on iOS 26), tinted only by the theme accent from `.orbitAppearance()`.
    var body: some View {
        TabView(selection: $selectedTab) {
            PCView(vm: vm)
                .orbitActivityInset(vm: vm)
                .tabItem { Label("PC", systemImage: "desktopcomputer") }
                .tag(0)
            PlayView(vm: vm)
                .orbitActivityInset(vm: vm)
                .tabItem { Label("Play", systemImage: "play.rectangle.fill") }
                .tag(1)
            NavigationStack { PCFilesView(vm: vm) }
                .orbitActivityInset(vm: vm)
                .tabItem { Label("Files", systemImage: "folder.fill") }
                .tag(4)
            RemoteView(vm: vm)
                .orbitActivityInset(vm: vm)
                .tabItem { Label("Remote", systemImage: "computermouse.fill") }
                .tag(2)
            CompanionToolsView(vm: vm)
                .orbitActivityInset(vm: vm)
                .tabItem { Label("Tools", systemImage: "square.stack.3d.up.fill") }
                .tag(3)
        }
        // Windows' power countdown (and later file transfers) on every tab: Orbit/Power/ActivityAccessory.swift.
        .orbitActivityAccessory(vm: vm)
        .onChange(of: selectedTab) { _, _ in OrbitHaptics.selection() }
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
        .sheet(isPresented: $vm.isShowingIPConfigSheet) {
            SettingsView(vm: vm, isPresentedAsSheet: true)
        }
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
            OrbitProStore.shared.start()
        }
        .onChange(of: scenePhase) { _, phase in
            vm.setAppActive(phase == .active)
            if phase == .active { OrbitProStore.shared.refreshIfNeeded() }
        }
        .onReceive(OrbitProStore.shared.$isProUnlocked) { _ in
            OrbitProLockdown.enforce()
            // A Pro theme chosen on another device waits in iCloud until Pro is unlocked here.
            OrbitSettingsSync.shared.scheduleSync()
        }
        .onReceive(OrbitProStore.shared.$hasVerifiedEntitlements) { _ in OrbitProLockdown.enforce() }
        .sheet(isPresented: $isShowingProFromURL) { OrbitProPaywallView() }
        .sheet(isPresented: $notificationRouter.showsNotifications) {
            NavigationStack { NotificationsSettingsView(vm: vm, showsDoneButton: true) }
        }
        .sheet(item: $notificationRouter.summaryRequest) { request in MonthlySummarySheet(vm: vm, request: request) }
        .sheet(isPresented: $notificationRouter.showsEnergyCost) { EnergyCostSheet(vm: vm) }
        .onOpenURL { url in
            guard url.scheme?.lowercased() == "orbit" else { return }
            switch url.host?.lowercased() {
            case "pro": isShowingProFromURL = true
            case "deck": deckLink = OrbitDeckLink(url: url, vm: vm)
            case "presentation": isShowingPresentation = true
            case "webcam": if !OrbitWebcamModel.isOnScreen { showsWebcamFromURL = true }
            case "remote": selectedTab = 2
            case "library": selectedTab = 1
            case "settings": selectedTab = 3
            case "files": selectedTab = 4
            case "notifications": OrbitNotificationRouter.shared.showsNotifications = true
            case "summary", "energy": OrbitNotificationRouter.shared.open(link: url.absoluteString)
            case "wake":
                selectedTab = 0
                Task { await vm.wakePC() }
            case "shutdown", "sleep", "restart":
                // Any app or web page can open an orbit:// link, so these open the Power sheet on its confirmation step.
                selectedTab = 0
                vm.powerSheet = OrbitPowerSheetRequest(confirm: PCPowerAction(linkHost: url.host), fromLink: true)
            default: selectedTab = 0
            }
        }
        // The App Store rating prompt (OrbitReviewPrompt.swift): never over demo mode, onboarding, a stream or
        // live session (presentation remote, webcam, desktop preview) or Windows' countdown with its Cancel.
        // Alerts, the paywall and Orbit being in the background are checked by the prompter itself.
        .orbitReviewPromptHost { [vm] in
            var blockers = Set<OrbitReviewPromptBlocker>()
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

/// Desktop preview: JPEG frames from the agent's `/ws/stream` socket. Game video with
/// audio and controller input stays in Moonlight; this is for a quick look at the desktop.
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
                        .accessibilityLabel("Live desktop of \(vm.selectedPCName)")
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
                }
                ToolbarItem(placement: .bottomBar) {
                    Text("Snapshots only, no audio. For games open Moonlight.")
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

// MARK: - Settings

struct SettingsView: View {
    @ObservedObject var vm: OrbitViewModel
    @ObservedObject private var proStore = OrbitProStore.shared
    var isPresentedAsSheet = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitTheme) private var theme
    @State private var isConnecting = false
    @State private var isShowingDiscovery = false
    @State private var isShowingProPaywall = false
    @State private var isShowingPrivacy = false
    @State private var isShowingAcknowledgements = false
    @State private var editingConnection: SavedPC?
    @AppStorage(OrbitCloudSyncSwitch.key) private var iCloudSyncOn = true
    @FocusState private var focusedField: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        OrbitMark(size: 50)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(vm.isConfigured ? vm.selectedPCName : "Orbit Companion")
                                .font(.headline.weight(.bold))
                                .lineLimit(1)
                            HStack(spacing: 6) {
                                OrbitStatusPill(text: vm.isDemoMode ? "Demo" : (vm.metrics.isOnline ? (vm.metrics.sessionLocked == true ? "Locked" : "Online") : "Offline"),
                                                tint: vm.metrics.isOnline && !vm.isDemoMode ? (vm.metrics.sessionLocked == true ? .yellow : .mint) : .orange,
                                                pulsing: vm.metrics.isOnline && !vm.isDemoMode)
                                if vm.metrics.isOnline, let version = vm.metrics.agentVersion {
                                    // "Agent 4.6.0 beta 1" for a beta build of the companion.
                                    Text("Agent \(OrbitCompanionVersion.display(version) ?? version)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                            }
                        }
                        Spacer()
                        Button("Pair PC") { isShowingDiscovery = true }
                            .buttonStyle(OrbitGlassButtonStyle(tint: theme.accent, cornerRadius: 20))
                            .font(.caption.weight(.bold))
                    }
                    .padding(.vertical, 4)

                    NavigationLink { PCProfilesView(vm: vm) } label: {
                        settingsRow("Saved PCs & Profiles", icon: "desktopcomputer", tint: theme.accent, detail: "\(vm.savedPCs.count)")
                    }
                    // The selected PC's Secondary IP (Tailscale…), one tap away: it opens that PC's connection settings.
                    if !vm.isDemoMode, let profile = vm.savedPCs.first(where: { $0.id == vm.selectedPCID }) {
                        Button { editingConnection = profile } label: {
                            settingsRow("Secondary IP", icon: "point.3.connected.trianglepath.dotted", tint: theme.accent,
                                        detail: profile.secondaryHost.isEmpty ? "Not set" : (vm.usingSecondaryAddress ? "\(profile.secondaryHost) · in use" : profile.secondaryHost))
                        }
                        .accessibilityHint("Your PC's Tailscale or other remote address, used when the main address doesn't answer")
                    }
                }
                .orbitRow(tint: theme.accent)

                Section {
                    Button {
                        isShowingProPaywall = true
                    } label: {
                        HStack {
                            settingsRow("Orbit Pro", icon: "crown.fill", tint: .yellow)
                            Spacer()
                            Text(proStore.isProUnlocked ? "ACTIVE" : (proStore.displayPrice ?? "PRO"))
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.yellow.opacity(0.2), in: Capsule())
                                .foregroundStyle(.yellow)
                        }
                    }
                    if let status = proStore.statusMessage {
                        Text(status).font(.caption).foregroundStyle(.yellow)
                    }
                }
                .orbitRow(tint: .yellow)

                pcCompanionUpdateSection

                Section("Personalization & iOS") {
                    NavigationLink { AppearanceSettingsView() } label: {
                        settingsRow("Themes & Home Screen Icons", icon: "paintpalette.fill", tint: .pink, detail: theme.title)
                    }
                    NavigationLink { LiveActivitySettingsView(vm: vm) } label: {
                        settingsRow("Dynamic Island & Live Activity", icon: "capsule.portrait.tophalf.filled", tint: .mint, detail: vm.isDynamicIslandActive ? "Active" : "Off")
                    }
                    NavigationLink { NotificationsSettingsView(vm: vm) } label: {
                        settingsRow("Notifications & PC Alerts", icon: "bell.badge.fill", tint: .red,
                                    detail: UserDefaults.standard.bool(forKey: OrbitNotificationPreferences.enabledKey) ? "On" : "Off")
                    }
                    NavigationLink { WidgetHelpView(vm: vm) } label: {
                        settingsRow("Widgets, Control Center & Siri", icon: "square.grid.2x2.fill", tint: .orange)
                    }
                    NavigationLink { AppleWatchCompanionHelpView(vm: vm) } label: {
                        settingsRow("Apple Watch", icon: "applewatch.radiowaves.left.and.right", tint: .green)
                    }
                }
                .orbitRow()

                Section {
                    Toggle(isOn: Binding(get: { iCloudSyncOn }, set: { vm.setCloudSync($0) })) {
                        settingsRow("Sync with iCloud", icon: "icloud.fill", tint: .cyan)
                    }
                } header: {
                    Text("iCloud")
                } footer: {
                    Text("Keeps your saved PCs, theme, overview cards and Live Activity settings the same on your devices signed in to your Apple Account. Button Deck, electricity cost, monthly summaries and session history are stored on the PC, so every device already sees the same ones. Each device still pairs with Sunshine on its own for streaming. When this is off, Orbit keeps everything on this device.")
                }
                .orbitRow()

                Section("Hardware & Diagnostics") {
                    NavigationLink { FullSpecsView(vm: vm) } label: {
                        settingsRow("Hardware Specifications", icon: "cpu", tint: .indigo)
                    }
                    NavigationLink { MonitoringSourcesView(vm: vm) } label: {
                        settingsRow("Sensor Sources", icon: "waveform.path.ecg", tint: .teal)
                    }
                    NavigationLink { FPSSetupView(vm: vm) } label: {
                        settingsRow("FPS Counter Setup", icon: "speedometer", tint: .mint)
                    }
                }
                .orbitRow()

                connectionSection
                wakeSection

                Section("Preferences & Legal") {
                    Toggle(isOn: Binding(get: { vm.isDemoMode }, set: { vm.setDemoMode($0) })) {
                        settingsRow("Demo Mode (Sample Data)", icon: "sparkles", tint: .orange)
                    }
                    Toggle(isOn: $vm.autoOpenMoonlight) {
                        settingsRow("Auto-Open Moonlight on Launch", icon: "arrow.up.forward.app", tint: .purple)
                    }
                    Button {
                        if isPresentedAsSheet { dismiss() }
                        vm.showOnboarding = true
                    } label: {
                        settingsRow("Run Setup Walkthrough", icon: "wand.and.stars", tint: theme.accent)
                    }
                    Button {
                        isShowingPrivacy = true
                    } label: {
                        settingsRow("Privacy Policy & Terms", icon: "hand.raised.fill", tint: .gray)
                    }
                    Button {
                        isShowingAcknowledgements = true
                    } label: {
                        settingsRow("Acknowledgements & Licenses", icon: "doc.text.fill", tint: .gray)
                    }
                }
                .orbitRow()
            }
            .orbitListChrome(isOnline: vm.metrics.isOnline)
            .navigationTitle("Settings")
            .sheet(isPresented: $isShowingDiscovery) {
                PCDiscoveryView(vm: vm)
            }
            .sheet(isPresented: $isShowingProPaywall) {
                OrbitProPaywallView()
            }
            .sheet(isPresented: $isShowingPrivacy) {
                OrbitPrivacyPolicyView()
            }
            .sheet(isPresented: $isShowingAcknowledgements) {
                OrbitAcknowledgementsView(accent: theme.accent)
            }
            .sheet(item: $editingConnection) { profile in
                PCProfileEditor(vm: vm, profile: profile)
            }
            .alert("Live Activity unavailable", isPresented: Binding(get: { vm.liveActivityError != nil }, set: { if !$0 { vm.liveActivityError = nil } })) {
                Button("OK") { vm.liveActivityError = nil }
            } message: {
                Text(vm.liveActivityError ?? "Live Activities could not be started.")
            }
            .toolbar {
                if isPresentedAsSheet {
                    ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = false }
                }
            }
        }
        .orbitAppearance()
        .preferredColorScheme(.dark)
    }

    private func settingsRow(_ title: String, icon: String, tint: Color, detail: String? = nil) -> some View {
        HStack(spacing: 12) {
            OrbitIconBadge(systemName: icon, tint: tint, size: 30)
            Text(title)
                .foregroundStyle(.white)
            if let detail {
                Spacer()
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var pcCompanionUpdateSection: some View {
        Section {
            LabeledContent("Installed Agent", value: OrbitCompanionVersion.display(vm.metrics.agentVersion) ?? "—")
            if let channel = companionUpdateChannel {
                // Set on the PC (tray menu > Beta updates); on Apple devices TestFlight is the beta channel.
                LabeledContent("Updates on PC", value: OrbitCompanionVersion.isBetaChannel(channel) ? "Beta" : "Stable")
            }
            if let latest = vm.agentLatestVersion {
                LabeledContent("Latest on GitHub", value: OrbitCompanionVersion.display(latest) ?? latest)
            }
            Button {
                Task { await vm.checkPCCompanionUpdate() }
            } label: {
                HStack {
                    settingsRow(vm.isCheckingAgentUpdate ? "Checking GitHub…" : "Check for PC Companion Update", icon: "arrow.triangle.2.circlepath", tint: theme.accent)
                    Spacer()
                    if vm.isCheckingAgentUpdate { ProgressView() }
                }
            }
            .disabled(vm.isCheckingAgentUpdate)

            if vm.agentUpdateAvailable {
                Button {
                    Task { await vm.applyPCCompanionUpdate() }
                } label: {
                    settingsRow("Install Update on PC Now", icon: "arrow.down.circle.fill", tint: .mint)
                        .fontWeight(.semibold)
                }
                .disabled(vm.isCheckingAgentUpdate || !vm.metrics.isOnline)
            }

            if let message = vm.agentUpdateMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(vm.agentUpdateAvailable ? .mint : .secondary)
            }

            ShareLink(
                item: URL(string: "https://github.com/AceDimi2005/Orbit")!,
                subject: Text("Orbit PC Companion for Windows"),
                message: Text("Download the Orbit PC Companion for Windows: https://github.com/AceDimi2005/Orbit (Direct ZIP: https://github.com/AceDimi2005/Orbit/raw/main/Orbit-Windows-Agent.zip)")
            ) {
                settingsRow("Send PC Companion Link to PC", icon: "square.and.arrow.up", tint: .blue)
            }

            Link(destination: URL(string: "https://github.com/AceDimi2005/Orbit/raw/main/Orbit-Windows-Agent.zip")!) {
                settingsRow("Download Windows Companion (.zip)", icon: "arrow.down.doc.fill", tint: .blue)
            }

            Link(destination: URL(string: "https://github.com/AceDimi2005/Orbit")!) {
                settingsRow("Open GitHub Repository", icon: "arrow.up.right.square", tint: .gray)
            }
        } header: {
            Text("PC Companion Updates (GitHub)")
        } footer: {
            if companionUpdateChannel != nil {
                Text("To get PC Companion beta builds first, turn on Beta updates in the Orbit menu in the Windows taskbar. Turning it off keeps the PC on its build until a newer stable version is out.")
            }
        }
        .orbitRow()
    }

    /// "stable" or "beta" (agent 4.5.2+): from the PC's live status, else from the last update check.
    private var companionUpdateChannel: String? {
        guard vm.metrics.isOnline, !vm.isDemoMode else { return nil }
        return vm.metrics.updateChannel ?? vm.agentUpdateChannel
    }

    private var connectionSection: some View {
        Section("Manual Connection") {
            DisclosureGroup {
                labeledField("PC Address", placeholder: "192.168.1.100", text: $vm.pcIP)
                    .onChange(of: vm.pcIP) { _, _ in vm.recalculateBroadcastIfNeeded() }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Access Token").font(.caption).foregroundStyle(.secondary)
                    SecureField("Paste token", text: $vm.apiToken)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().focused($focusedField)
                }
                portField("HTTPS Port", value: $vm.securePort)
                portField("HTTP Port", value: $vm.agentPort)
                Button {
                    focusedField = false
                    isConnecting = true
                    vm.saveCurrentConnection()
                    Task { await vm.connect(); isConnecting = false }
                } label: {
                    HStack {
                        Label(isConnecting ? "Connecting…" : "Save & Connect", systemImage: "network")
                        Spacer()
                        if isConnecting { ProgressView() }
                    }
                }
                .disabled(isConnecting || !vm.isConfigured)
            } label: {
                settingsRow("Connection & Ports", icon: "network", tint: .blue)
            }
        }
        .orbitRow()
    }

    private var wakeSection: some View {
        Section("Wake-on-LAN") {
            DisclosureGroup {
                labeledField("MAC Address", placeholder: "AA:BB:CC:DD:EE:FF", text: $vm.pcMAC)
                labeledField("Subnet Mask", placeholder: "255.255.255.0", text: $vm.subnetMask)
                    .onChange(of: vm.subnetMask) { _, _ in vm.recalculateBroadcastIfNeeded() }
                Toggle("Auto Broadcast IP", isOn: $vm.autoCalcBroadcast)
                    .onChange(of: vm.autoCalcBroadcast) { _, _ in vm.recalculateBroadcastIfNeeded() }
                labeledField("Broadcast IP", placeholder: "192.168.1.255", text: $vm.wolTargetIP)
                    .disabled(vm.autoCalcBroadcast)
                portField("WoL Port", value: $vm.wolPort)
                Button("Sync Network Details from PC", systemImage: "arrow.down.circle") {
                    Task { await vm.fetchNetworkConfigFromPC() }
                }
                .disabled(!vm.metrics.isOnline || vm.isDemoMode)
            } label: {
                settingsRow("Wake-on-LAN Settings", icon: "power", tint: .green)
            }
            Button {
                OrbitHaptics.press()
                Task { await vm.wakePC() }
            } label: {
                settingsRow("Send Wake Packet Now", icon: "bolt.fill", tint: .green)
            }
            .disabled(!vm.isConfigured || vm.pcMAC.isEmpty || vm.isWakingUp)
        }
        .orbitRow()
    }

    private func labeledField(_ title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .font(.body.monospaced())
                .keyboardType(.asciiCapable)
                .textInputAutocapitalization(.never).autocorrectionDisabled().focused($focusedField)
        }
        .padding(.vertical, 2)
    }

    private func portField(_ title: String, value: Binding<Int>) -> some View {
        LabeledContent(title) {
            TextField("Port", value: value, format: .number.grouping(.never))
                .keyboardType(.numberPad).multilineTextAlignment(.trailing).focused($focusedField)
        }
    }
}

struct WidgetHelpView: View {
    @ObservedObject var vm: OrbitViewModel
    @State private var pairedPCs: [OrbitWidgetConnection] = []
    @Environment(\.orbitTheme) private var theme

    var body: some View {
        List {
            Section("Home & Lock Screen Widgets") {
                widgetRow("Power & Quick Controls", detail: "Interactive Power On (Wake), Sleep & Shut Down buttons directly on Home Screen", icon: "power.circle.fill", tint: .green)
                widgetRow("PC Overview & Gaming", detail: "CPU, GPU, RAM, VRAM, FPS & temps with On/Off buttons (Small, Medium, Large)", icon: "desktopcomputer", tint: theme.accent)
                widgetRow("Specialty Panels", detail: "Dedicated Power, Temperatures, Cooling, Storage & Network widgets", icon: "bolt.fill", tint: .orange)
                widgetRow("Single PC Metric", detail: "Pick any 1 of 18 sensors for Home or Lock Screen", icon: "waveform.path.ecg", tint: .purple)
                widgetRow("Buttons", detail: "Run 4 or 8 of your Orbit buttons from the Home Screen; on iOS 18 add the Orbit Button control to Control Center", icon: "square.grid.3x2.fill", tint: .pink)
            }
            .orbitRow()

            Section("Control Center & Siri (iOS 18+)") {
                widgetRow("Control Center Buttons", detail: "Swipe down Control Center → tap + → Add a Control → search Orbit to add Power On, Sleep, or Shut Down buttons", icon: "switch.2", tint: .mint)
                widgetRow("Siri & Shortcuts", detail: "Say \"Hey Siri, power on my PC with Orbit\", \"Lock my PC with Orbit\" or \"How is my PC doing in Orbit\"", icon: "mic.fill", tint: .pink)
            }
            .orbitRow()

            OrbitShortcutsHelpSections()

            Section("Paired PCs for Widgets") {
                ForEach(pairedPCs) { pc in
                    Label(pc.name, systemImage: "checkmark.shield.fill")
                        .foregroundStyle(.mint)
                }
                if pairedPCs.isEmpty {
                    Text("Pair a PC to enable automatic widget access.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button {
                    Task { await vm.prepareWidgetAccess(); pairedPCs = OrbitWidgetConnectionStore.connections() }
                } label: {
                    HStack {
                        Label(vm.isLoadingWidgetToken ? "Syncing…" : "Sync Widget Credentials", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if vm.isLoadingWidgetToken { ProgressView() }
                    }
                }
                .disabled(!vm.metrics.isOnline || vm.isDemoMode || vm.isLoadingWidgetToken)
                if let error = vm.widgetSetupError { Text(error).font(.caption).foregroundStyle(.orange) }
            }
            .orbitRow()

            Section("Quick Tip") {
                Text("Long-press any Orbit widget and tap Edit Widget to switch between paired PCs or change its colour theme.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .orbitRow()
        }
        .orbitListChrome(isOnline: vm.metrics.isOnline)
        .navigationTitle("Widgets & Siri")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { pairedPCs = OrbitWidgetConnectionStore.connections() }
        .orbitAppearance()
    }

    private func widgetRow(_ title: String, detail: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            OrbitIconBadge(systemName: icon, tint: tint, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - First-run setup

struct OnboardingView: View {
    @ObservedObject var vm: OrbitViewModel
    @State private var page = 0
    @State private var showsDiscovery = false
    @State private var isTesting = false
    @State private var connectionPassed = false
    @State private var didTest = false
    @FocusState private var focusedField: Bool
    @Environment(\.orbitTheme) private var theme

    private let introPages: [(icon: String, title: String, text: String, tint: Color)] = [
        ("gauge.with.dots.needle.67percent", "Your PC,\nwithin reach.", "Live CPU, GPU, memory, power and FPS telemetry on iPhone, iPad, Apple Watch, Apple TV and the Dynamic Island.", OrbitTheme.noir.accent),
        ("computermouse.fill", "Control the whole desk.", "Trackpad, keyboard, media keys, per-app audio mixer, file transfers and a remote task manager.", OrbitTheme.noir.accent),
        ("lock.shield.fill", "Private by design.", "Everything stays on your local network. Pairing uses a one-time 6-digit code, TLS 1.3 and certificate pinning. No cloud, no accounts.", OrbitTheme.noir.accent)
    ]

    private var lastIntroPage: Int { introPages.count - 1 }
    private var setupPage: Int { introPages.count }

    var body: some View {
        NavigationStack {
            ZStack {
                OrbitAmbientBackground(isOnline: true)
                VStack(spacing: 0) {
                    TabView(selection: $page) {
                        ForEach(Array(introPages.enumerated()), id: \.offset) { index, item in
                            introPage(item)
                                .tag(index)
                        }
                        setupStep
                            .tag(setupPage)
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .animation(.snappy, value: page)

                    footer
                        .padding(.horizontal, 24)
                        .padding(.bottom, 16)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if page < setupPage {
                        Button("Skip") { withAnimation(.snappy) { page = setupPage } }
                            .foregroundStyle(.secondary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if vm.hasCompletedOnboarding {
                        Button("Close") { vm.showOnboarding = false }
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = false }
                }
            }
        }
        .sheet(isPresented: $showsDiscovery) {
            PCDiscoveryView(vm: vm) {
                connectionPassed = vm.metrics.isOnline && !vm.isDemoMode; didTest = true
            }
        }
        .orbitAppearance()
        .preferredColorScheme(.dark)
    }

    private func introPage(_ item: (icon: String, title: String, text: String, tint: Color)) -> some View {
        VStack(spacing: 26) {
            Spacer(minLength: 10)
            ZStack {
                Circle()
                    .fill(item.tint.opacity(0.12))
                    .frame(width: 180, height: 180)
                    .blur(radius: 10)
                Circle()
                    .strokeBorder(LinearGradient(colors: [item.tint, item.tint.opacity(0.1)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5)
                    .frame(width: 150, height: 150)
                Image(systemName: item.icon)
                    .font(.system(size: 60, weight: .medium))
                    .foregroundStyle(LinearGradient(colors: [.white, item.tint], startPoint: .top, endPoint: .bottom))
            }
            VStack(spacing: 12) {
                Text(item.title)
                    .font(.system(size: 34, weight: .bold))
                    .multilineTextAlignment(.center)
                Text(item.text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
            Spacer(minLength: 10)
        }
        .padding(.horizontal, 28)
    }

    private var footer: some View {
        VStack(spacing: 14) {
            HStack(spacing: 6) {
                ForEach(0...setupPage, id: \.self) { index in
                    Capsule()
                        .fill(index == page ? theme.accent : .white.opacity(0.2))
                        .frame(width: index == page ? 22 : 7, height: 7)
                        .animation(.snappy, value: page)
                }
            }
            if page < setupPage {
                Button {
                    OrbitHaptics.selection()
                    withAnimation(.snappy) { page = min(setupPage, page + 1) }
                } label: {
                    HStack {
                        Text(page == lastIntroPage ? "Set up my PC" : "Continue")
                        Image(systemName: "arrow.right")
                    }
                }
                .buttonStyle(OrbitProminentButtonStyle(colors: theme.heroGradientColors))
                .frame(maxWidth: 420)
            }
        }
    }

    private var setupStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    OrbitMark(size: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Connect your PC")
                            .font(.system(size: 26, weight: .bold))
                        Text("Two steps, about a minute.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                connectionForm
                VStack(spacing: 10) {
                    Button {
                        focusedField = false
                        OrbitHaptics.success()
                        vm.hasCompletedOnboarding = true
                        vm.showOnboarding = false
                    } label: {
                        HStack { Text("Continue to Orbit"); Spacer(); Image(systemName: "arrow.right") }
                            .padding(.horizontal, 4)
                    }
                    .buttonStyle(OrbitProminentButtonStyle(colors: theme.heroGradientColors))
                    .disabled(!connectionPassed || !vm.metrics.isOnline)
                    .opacity(!connectionPassed || !vm.metrics.isOnline ? 0.5 : 1)

                    Button("Try Demo Mode") {
                        focusedField = false
                        vm.setDemoMode(true)
                        vm.hasCompletedOnboarding = true
                        vm.showOnboarding = false
                    }
                    .buttonStyle(OrbitGlassButtonStyle(tint: theme.accent, cornerRadius: 16))
                }
            }
            .frame(maxWidth: 520)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var connectionForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                stepLabel(1, "Install on your Windows PC", tint: theme.accent)
                Text("Download Orbit PC Companion on your Windows PC and run install_orbit.bat. It lives in the system tray.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    ShareLink(
                        item: URL(string: "https://github.com/AceDimi2005/Orbit")!,
                        subject: Text("Orbit PC Companion for Windows"),
                        message: Text("Download the Orbit PC Companion for Windows: https://github.com/AceDimi2005/Orbit (Direct ZIP: https://github.com/AceDimi2005/Orbit/raw/main/Orbit-Windows-Agent.zip)")
                    ) {
                        Label("Send Link to PC", systemImage: "square.and.arrow.up")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(OrbitGlassButtonStyle(tint: theme.accent, cornerRadius: 12))

                    Link(destination: URL(string: "https://github.com/AceDimi2005/Orbit")!) {
                        Label("GitHub Page", systemImage: "arrow.up.right.square")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(OrbitGlassButtonStyle(tint: .white, cornerRadius: 12))
                }
            }

            Divider().overlay(.white.opacity(0.12))

            stepLabel(2, "Pair with the 6-digit code", tint: theme.accent)
            Text("Keep Orbit Companion running on Windows, then tap Find my PC. The code appears on your PC screen.")
                .font(.caption).foregroundStyle(.secondary)

            Button {
                OrbitHaptics.press()
                showsDiscovery = true
            } label: {
                Label("Find my PC", systemImage: "dot.radiowaves.left.and.right")
            }
            .buttonStyle(OrbitProminentButtonStyle(colors: theme.heroGradientColors))

            if connectionPassed {
                Label("Paired securely · \(vm.selectedPCName)", systemImage: "checkmark.shield.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.mint)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            DisclosureGroup("Manual Setup") {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("PC IP (e.g. 192.168.1.100)", text: $vm.pcIP)
                        .keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().focused($focusedField)
                        .padding(11).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                        .onChange(of: vm.pcIP) { _, _ in connectionPassed = false; didTest = false; vm.recalculateBroadcastIfNeeded() }

                    SecureField("Pairing Token", text: $vm.apiToken)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().focused($focusedField)
                        .padding(11).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                        .onChange(of: vm.apiToken) { _, _ in connectionPassed = false; didTest = false }

                    TextField("Certificate SHA-256", text: $vm.certificateFingerprint, axis: .vertical)
                        .font(.caption.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled().focused($focusedField)
                        .lineLimit(2...3).padding(11).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                        .onChange(of: vm.certificateFingerprint) { _, _ in connectionPassed = false; didTest = false }

                    Button {
                        focusedField = false
                        isTesting = true
                        Task {
                            await vm.connect()
                            connectionPassed = vm.metrics.isOnline && !vm.isDemoMode
                            didTest = true
                            isTesting = false
                            if connectionPassed { OrbitHaptics.success() } else { OrbitHaptics.error() }
                        }
                    } label: {
                        HStack {
                            if isTesting { ProgressView().tint(theme.accent) }
                            Label(isTesting ? "Testing…" : "Test Connection", systemImage: "network")
                            Spacer()
                            if connectionPassed { Image(systemName: "checkmark.circle.fill").foregroundStyle(.mint) }
                        }
                        .font(.subheadline.weight(.semibold)).padding(.vertical, 4)
                    }
                    .disabled(isTesting || !vm.isConfigured || !vm.hasSecureConnection)
                }
                .padding(.top, 8)
            }
            .font(.subheadline)
        }
        .padding(18)
        .liquidGlass(tint: theme.accent, elevated: true)
        .animation(.snappy, value: connectionPassed)
    }

    private func stepLabel(_ number: Int, _ title: String, tint: Color) -> some View {
        HStack(spacing: 10) {
            Text("\(number)")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(.black.opacity(0.85))
                .frame(width: 22, height: 22)
                .background(tint, in: Circle())
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(tint)
        }
    }
}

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
