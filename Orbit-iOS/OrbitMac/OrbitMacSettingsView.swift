import AppKit
import MoonlightCore
import ServiceManagement
import SwiftUI
import UserNotifications

// MARK: - Settings scene (⌘,)

/// The one place for settings on the Mac (§6.2): General · PCs · Streaming · Appearance · Notifications.
/// Controls stay native. `vm.showSettings(_:)` opens it on a tab.
struct MacSettingsView: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.macTheme) private var theme

    var body: some View {
        TabView(selection: $vm.settingsTab) {
            MacSettingsGeneralTab()
                .frame(width: 600, height: 560)
                .macSettingsCanvas()
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(MacSettingsTab.general)
            MacSettingsPCsTab()
                .frame(width: 760, height: 640)
                .macSettingsCanvas()
                .tabItem { Label("PCs", systemImage: "desktopcomputer") }
                .tag(MacSettingsTab.pcs)
            MacSettingsStreamingTab()
                .frame(width: 600, height: 640)
                .macSettingsCanvas()
                .tabItem { Label("Streaming", systemImage: "play.rectangle") }
                .tag(MacSettingsTab.streaming)
            MacSettingsAppearanceTab()
                .frame(width: 600, height: 560)
                .macSettingsCanvas()
                .tabItem { Label("Appearance", systemImage: "paintpalette") }
                .tag(MacSettingsTab.appearance)
            MacSettingsNotificationsTab()
                .frame(width: 600, height: 560)
                .macSettingsCanvas()
                .tabItem { Label("Notifications", systemImage: "bell") }
                .tag(MacSettingsTab.notifications)
        }
        .tint(theme.accent)
        .onAppear { MacSettingsDefaults.register() }
    }
}

private extension View {
    /// Settings on the app's own canvas instead of the system's grey.
    func macSettingsCanvas() -> some View { modifier(MacSettingsCanvas()) }
}

private struct MacSettingsCanvas: ViewModifier {
    @Environment(\.orbitPalette) private var palette
    func body(content: Content) -> some View { content.scrollContentBackground(.hidden).background(palette.bg0) }
}

/// Registration-domain defaults so the view model's raw `UserDefaults` reads
/// (`mac.notifyOnline`, `mac.refreshInterval`) agree with the toggles shown here.
private enum MacSettingsDefaults {
    static func register() {
        UserDefaults.standard.register(defaults: [
            "mac.menuBarEnabled": true,
            "mac.menuBarMetric": "cpu",
            "mac.refreshInterval": 2.0,
            "mac.notifyOnline": true,
            "mac.previewAutoStart": true,
            "mac.pointerSpeed": 1.4,
            MacStreamWindowController.fullScreenKey: true
        ])
    }
}

private enum MacSettingsMenuBarMetric: String, CaseIterable, Identifiable {
    case cpu, gpu, ram, fps, temp, none
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cpu: return "CPU load"
        case .gpu: return "GPU load"
        case .ram: return "Memory"
        case .fps: return "FPS"
        case .temp: return "CPU temperature"
        case .none: return "Icon only"
        }
    }
}

// MARK: - General

private struct MacSettingsGeneralTab: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.macTheme) private var theme
    @AppStorage("mac.refreshInterval") private var refreshInterval: Double = 2
    @AppStorage("mac.notifyOnline") private var notifyOnline = true
    @AppStorage("mac.previewAutoStart") private var previewAutoStart = true
    @AppStorage("mac.pointerSpeed") private var pointerSpeed: Double = 1.4
    @AppStorage(OrbitCloudSyncSwitch.key) private var iCloudSyncOn = true
    @State private var launchAtLogin = false
    @State private var loginStatus: SMAppService.Status = .notRegistered
    @State private var loginError: String?

    private static let intervals: [Double] = [1, 2, 3, 5, 10]

    var body: some View {
        Form {
            startupSection
            menuBarSection
            telemetrySection
            controlSection
            iCloudSection
            dataSection
            MacSettingsAboutSections()
        }
        .formStyle(.grouped)
        .onAppear { readLoginStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            readLoginStatus()
        }
        .onChange(of: refreshInterval) { _, _ in vm.startPolling() }
    }

    // MARK: Sections

    private var startupSection: some View {
        Section {
            Toggle("Launch Orbit at login", isOn: Binding(get: { launchAtLogin }, set: { setLaunchAtLogin($0) }))
            if loginStatus == .requiresApproval {
                HStack {
                    Text("Waiting for approval in System Settings › General › Login Items.")
                        .font(.orbitFootnote)
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                        .controlSize(.small)
                }
            }
        } header: {
            Text("Startup")
        } footer: {
            if let loginError {
                Text(loginError).foregroundStyle(.orange)
            } else {
                Text("Orbit keeps polling your PC in the background so the menu bar readout stays current.")
            }
        }
    }

    private var menuBarSection: some View {
        Section {
            Toggle("Show Orbit in the menu bar", isOn: $vm.menuBarEnabled)
            Picker("Menu bar readout", selection: $vm.menuBarMetric) {
                ForEach(MacSettingsMenuBarMetric.allCases) { option in
                    Text(option.title).tag(option.rawValue)
                }
            }
            .disabled(!vm.menuBarEnabled)
        } header: {
            Text("Menu bar")
        } footer: {
            Text("The readout is hidden while the PC is offline or does not report that sensor. Nothing is estimated.")
        }
    }

    private var telemetrySection: some View {
        Section {
            Picker("Refresh interval", selection: $refreshInterval) {
                ForEach(Self.intervals, id: \.self) { seconds in
                    Text(Self.intervalTitle(seconds)).tag(seconds)
                }
            }
            LabeledContent("Last update", value: vm.lastUpdated.map { $0.formatted(date: .omitted, time: .standard) } ?? "—")
        } header: {
            Text("Telemetry")
        } footer: {
            Text("Shorter intervals give smoother sparklines and cost a little more network and CPU on both machines. Changes apply immediately.")
        }
    }

    private var controlSection: some View {
        Section {
            Toggle("Start the desktop preview automatically", isOn: $previewAutoStart)
            LabeledContent("Pointer speed") {
                HStack(spacing: 10) {
                    Image(systemName: "tortoise").foregroundStyle(.secondary).accessibilityHidden(true)
                    Slider(value: $pointerSpeed, in: 0.5...3, step: 0.1)
                        .frame(maxWidth: 200)
                        .accessibilityLabel("Pointer speed")
                    Image(systemName: "hare").foregroundStyle(.secondary).accessibilityHidden(true)
                    Text("\(MacFormat.decimal(pointerSpeed, digits: 1))×")
                        .font(.callout.monospacedDigit())
                        .frame(width: 40, alignment: .trailing)
                }
            }
        } header: {
            Text("Remote and preview")
        } footer: {
            Text("Pointer speed scales trackpad movement sent to the PC from Remote.")
        }
    }

    private var iCloudSection: some View {
        Section {
            Toggle("Sync with iCloud", isOn: Binding(get: { iCloudSyncOn }, set: { vm.setCloudSync($0) }))
        } header: {
            Text("iCloud")
        } footer: {
            Text("Keeps your saved PCs, theme, background and these preferences the same on your devices signed in to your Apple Account; the theme is shared with Orbit on iPhone and iPad. Button Deck, electricity cost, monthly summaries and session history are stored on the PC, so every device already sees the same ones. Each Mac still pairs with Sunshine on its own for streaming. When this is off, Orbit keeps everything on this Mac.")
        }
    }

    private var dataSection: some View {
        Section {
            Toggle("Demo mode", isOn: Binding(get: { vm.isDemoMode }, set: { vm.setDemoMode($0) }))
        } header: {
            Text("Data")
        } footer: {
            Text("Demo mode shows clearly labelled simulated readings and never contacts a PC. Turn it off to reconnect to your paired PC.")
        }
    }

    // MARK: Helpers

    private static func intervalTitle(_ seconds: Double) -> String {
        seconds == 1 ? "Every second" : "Every \(Int(seconds.rounded())) seconds"
    }

    private func readLoginStatus() {
        loginStatus = SMAppService.mainApp.status
        launchAtLogin = loginStatus == .enabled
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "Could not \(enabled ? "enable" : "disable") launch at login: \(error.localizedDescription)"
        }
        readLoginStatus()
    }

}

// MARK: - PCs

/// Settings › PCs: saved PCs (connection, Wake-on-LAN, secondary IP), nearby PCs, pairing, iPhone import, demo mode,
/// and the PC Companion on the selected PC.
private struct MacSettingsPCsTab: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.orbitPalette) private var palette
    @State private var confirmInstall = false

    /// Live value only; the last reading lingers in `metrics` after the PC goes offline.
    private var installedAgentVersion: String {
        guard vm.metrics.isOnline, let version = vm.metrics.agentVersion, !version.isEmpty else { return "—" }
        return OrbitCompanionVersion.display(version) ?? version
    }
    /// "stable" or "beta" (agent 4.5.2+): from the PC's live status, else from the last update check.
    private var companionUpdateChannel: String? {
        guard vm.metrics.isOnline, !vm.isDemoMode else { return nil }
        return vm.metrics.updateChannel ?? vm.agentUpdateChannel
    }

    var body: some View {
        MacPCsView(footer: AnyView(companionCard))
            .confirmationDialog("Install the agent update on \(vm.currentPC?.name ?? "your PC")?", isPresented: $confirmInstall, titleVisibility: .visible) {
                Button("Install Update") { Task { await vm.applyAgentUpdate() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Orbit PC Companion downloads its latest release from GitHub and replaces itself. You may need to restart it from the Windows tray afterwards.")
            }
    }

    /// The PC Companion on the selected PC: its version, the update channel and the update.
    private var companionCard: some View {
        VStack(alignment: .leading, spacing: MacLayout.card) {
            MacSectionHeader("PC Companion")
            OrbitListGroup {
                companionRow(vm.currentPC.map { "On \($0.name)" } ?? "On your PC", installedAgentVersion)
                if let channel = companionUpdateChannel {
                    OrbitListDivider(leadingInset: 16)
                    // Set on the PC (tray menu > Beta updates); on Apple devices TestFlight is the beta channel.
                    companionRow("Updates", OrbitCompanionVersion.isBetaChannel(channel) ? "Beta" : "Stable")
                }
                OrbitListDivider(leadingInset: 16)
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Latest release").font(.body).foregroundStyle(palette.text1)
                        if vm.agentUpdateAvailable {
                            Text("Update available").font(.orbitFootnote).foregroundStyle(palette.accentText)
                        } else if vm.agentLatestVersion != nil {
                            Text("Up to date").font(.orbitFootnote).foregroundStyle(palette.text2)
                        }
                    }
                    Spacer(minLength: 8)
                    if let latest = OrbitCompanionVersion.display(vm.agentLatestVersion) {
                        Text(latest).font(.orbitSubhead.monospacedDigit()).foregroundStyle(palette.text2)
                    }
                    if vm.isCheckingUpdate { ProgressView().controlSize(.small) }
                    Button("Check now") { Task { await vm.checkAgentUpdate() } }
                        .buttonStyle(MacHoverButtonStyle())
                        .keyboardShortcut("u", modifiers: .command)
                        .disabled(vm.isCheckingUpdate)
                    if vm.agentUpdateAvailable {
                        Button("Install on PC…") { confirmInstall = true }
                            .buttonStyle(MacHoverButtonStyle())
                            .disabled(vm.isCheckingUpdate || !vm.metrics.isOnline || vm.isDemoMode)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(minHeight: 44)
            }
            Text(vm.agentUpdateMessage.flatMap { $0.isEmpty ? nil : $0 }
                 ?? "Nothing is downloaded until you confirm. For beta versions, turn on Beta updates in the Orbit menu in the Windows taskbar.")
                .font(.orbitFootnote)
                .foregroundStyle(palette.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func companionRow(_ title: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.body).foregroundStyle(palette.text1).lineLimit(1)
            Spacer(minLength: 8)
            Text(value).font(.orbitSubhead.monospacedDigit()).foregroundStyle(palette.text2)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
    }
}

// MARK: - Streaming

/// Settings › Streaming: how this Mac streams (Orbit's window or the Moonlight app), then the stream quality view
/// shared with the iPhone (`MoonlightStreamSettingsView`). Play's ⋯ menu opens this same tab.
private struct MacSettingsStreamingTab: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.macTheme) private var theme
    @AppStorage(MacStreamBackend.storageKey) private var streamBackendRaw = MacStreamBackend.orbit.rawValue
    @AppStorage(MacStreamWindowController.fullScreenKey) private var streamFullScreen = true
    @AppStorage("mac.autoOpenMoonlight") private var autoOpenMoonlight = false
    @ObservedObject private var streamSettings = MoonlightStreamSettingsStore.shared

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Picker("Stream with", selection: $streamBackendRaw) {
                        ForEach(MacStreamBackend.allCases) { backend in Text(backend.title).tag(backend.rawValue) }
                    }
                    Toggle("Open streams in full screen", isOn: $streamFullScreen)
                        .disabled(streamBackendRaw == MacStreamBackend.moonlight.rawValue)
                    Toggle("Open Moonlight after launching a game", isOn: $autoOpenMoonlight)
                } footer: {
                    Text("Control-Option-Shift-F switches a stream between full screen and a window; the Mac stays awake while it plays.")
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(height: 190)
            if streamBackendRaw == MacStreamBackend.moonlight.rawValue {
                Text("Resolution, bitrate and codec are set inside the Moonlight app.")
                    .font(.orbitSubhead)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                MoonlightStreamSettingsView(store: streamSettings, accent: theme.accent, hostSupportsHEVC: nil,
                                            displaySetup: vm.isDemoMode ? nil : vm.streamDisplayContext, showsDone: false) {}
            }
        }
    }
}

// MARK: - Appearance

/// Settings › Appearance: the theme (accent only, shared with the iPhone through iCloud) and the background.
private struct MacSettingsAppearanceTab: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @AppStorage("mac.theme") private var selectedTheme: MacTheme = .noir
    @AppStorage(MacBackground.storageKey) private var background = OrbitBackgroundStyle.nearBlack.rawValue
    @ObservedObject private var proStore = OrbitProStore.shared
    @State private var showsProPaywall = false
    @Environment(\.orbitPalette) private var palette

    /// Eager rows: a lazy grid inside a grouped `Form` row can measure a zero height on macOS.
    private static let swatchColumns = 5
    private func rows(_ themes: [MacTheme]) -> [[MacTheme]] {
        stride(from: 0, to: themes.count, by: Self.swatchColumns).map { Array(themes[$0..<min($0 + Self.swatchColumns, themes.count)]) }
    }

    var body: some View {
        Form {
            Section {
                preview
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            }
            Section {
                swatches(MacTheme.allCases.filter { !$0.isPro })
            } header: {
                Text("Theme")
            }
            Section {
                swatches(MacTheme.allCases.filter(\.isPro))
            } header: {
                Text("Orbit Pro themes")
            } footer: {
                Text("A theme changes the accent: rings, bars, sliders and selection. It follows you to Orbit on iPhone and iPad.")
            }
            Section {
                Picker("Background", selection: $background) {
                    ForEach(OrbitBackgroundStyle.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("Black suits OLED displays at night.")
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showsProPaywall) { OrbitProUnlockView(accent: selectedTheme.accent) { showsProPaywall = false } }
    }

    private func swatches(_ themes: [MacTheme]) -> some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 12) {
            ForEach(rows(themes).indices, id: \.self) { index in
                GridRow {
                    ForEach(rows(themes)[index]) { option in
                        MacSettingsThemeSwatch(option: option, isSelected: option == selectedTheme,
                                               isLocked: option.isPro && !proStore.isProUnlocked) { choose(option) }
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }

    private func choose(_ option: MacTheme) {
        if option.isPro && !proStore.isProUnlocked {
            showsProPaywall = true
            return
        }
        withAnimation(OrbitMotion.quick) { selectedTheme = option }
        // Deep Field is for night use: the first time it's picked, the background goes black too.
        let key = "mac.theme.deepFieldPicked"
        if option == .deepField, !UserDefaults.standard.bool(forKey: key) {
            UserDefaults.standard.set(true, forKey: key)
            background = OrbitBackgroundStyle.black.rawValue
        }
    }

    /// A live sample: three small rings and the primary button in the chosen look.
    private var preview: some View {
        let sample = OrbitPalette(accent: selectedTheme.themeAccent, background: OrbitBackgroundStyle(rawValue: background) ?? .nearBlack)
        return HStack(spacing: 20) {
            ForEach([("CPU", 0.26), ("GPU", 0.62), ("Memory", 0.39)], id: \.0) { item in
                VStack(spacing: 6) {
                    OrbitRing(progress: item.1, tint: sample.accent, lineWidth: 6)
                        .frame(width: 54, height: 54)
                        .overlay { Text(verbatim: "\(Int(item.1 * 100))").orbitNumberFont(.row).foregroundStyle(sample.text1) }
                    Text(item.0).font(.orbitFootnote).foregroundStyle(sample.text2)
                }
            }
            Spacer(minLength: 8)
            Button("Stream desktop") {}
                .buttonStyle(OrbitPrimaryButtonStyle(size: .compact, fullWidth: false))
                .allowsHitTesting(false)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 4)
        .environment(\.orbitPalette, sample)
        .accessibilityHidden(true)
    }
}

/// One theme: a 32 pt ring sample in its accent, the name, and a ring around the selected one.
private struct MacSettingsThemeSwatch: View {
    let option: MacTheme
    let isSelected: Bool
    let isLocked: Bool
    let action: () -> Void
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                OrbitRing(progress: 0.7, tint: option.accent, lineWidth: 5)
                    .frame(width: 32, height: 32)
                    .padding(5)
                    .overlay(Circle().strokeBorder(isSelected ? palette.text1 : Color.clear, lineWidth: 2))
                HStack(spacing: 3) {
                    if isLocked { Image(systemName: "lock.fill").font(.system(size: 8, weight: .semibold)) }
                    Text(option.title).lineLimit(1).minimumScaleFactor(0.85)
                }
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? palette.text1 : palette.text2)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isLocked ? "\(option.title) · Orbit Pro" : option.title)
        .accessibilityLabel(option.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Notifications

/// Settings › Notifications: "PC is online", the macOS permission, and which PC alerts this Mac shows.
private struct MacSettingsNotificationsTab: View {
    @AppStorage("mac.notifyOnline") private var notifyOnline = true
    @State private var notificationStatus: UNAuthorizationStatus?
    @State private var permissionPoll: Task<Void, Never>?

    var body: some View {
        Form {
            Section {
                Toggle("Notify when the PC comes online", isOn: $notifyOnline)
                LabeledContent("Permission") {
                    HStack(spacing: 10) {
                        Text(notificationStatusText).foregroundStyle(.secondary)
                        if notificationStatus == .denied {
                            Button("Open System Settings") { openNotificationSettings() }
                                .controlSize(.small)
                        } else {
                            Button("Allow Notifications…") { requestNotifications() }
                                .controlSize(.small)
                                .disabled(notificationStatus == .authorized)
                        }
                    }
                }
            } footer: {
                Text("macOS asks for permission the first time.")
            }
            MacPCAlertsSettingsSection()
        }
        .formStyle(.grouped)
        .task { await refreshNotificationStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshNotificationStatus() }
        }
        .onDisappear { permissionPoll?.cancel(); permissionPoll = nil }
    }

    private var notificationStatusText: String {
        switch notificationStatus {
        case .authorized?, .provisional?: return "Allowed"
        case .denied?: return "Denied"
        case .notDetermined?: return "Not requested yet"
        default: return "—"
        }
    }

    @MainActor
    private func refreshNotificationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationStatus = settings.authorizationStatus
    }

    /// The request has no completion callback, so poll the status for up to 30 s while the system prompt is open.
    private func requestNotifications() {
        OrbitMacViewModel.requestNotificationPermission()
        permissionPoll?.cancel()
        permissionPoll = Task {
            for _ in 0..<15 {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                await refreshNotificationStatus()
                if notificationStatus != .notDetermined { return }
            }
        }
    }

    private func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - About

private struct MacSettingsAboutSections: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.macTheme) private var theme
    @State private var showsAcknowledgements = false
    @State private var showsProPaywall = false

    private static let repositoryURL = "https://github.com/AceDimi2005/Orbit"
    private static let companionURL = "https://github.com/AceDimi2005/Orbit/raw/main/Orbit-Windows-Agent.zip"

    private var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—" }
    private var buildNumber: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—" }
    private var copyright: String { Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? "© Orbit" }
    var body: some View {
        Group {
            identitySection
            linksSection
            Section {
                Text(copyright)
                    .font(.orbitFootnote)
                    .foregroundStyle(.secondary)
            }
        }
        .sheet(isPresented: $showsAcknowledgements) {
            OrbitAcknowledgementsView(accent: theme.accent) { showsAcknowledgements = false }
        }
        .sheet(isPresented: $showsProPaywall) { OrbitProUnlockView(accent: theme.accent) { showsProPaywall = false } }
    }

    private var identitySection: some View {
        Section {
            HStack(spacing: 14) {
                Image(nsImage: NSApplication.shared.applicationIconImage ?? NSImage())
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 64, height: 64)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Orbit")
                        .font(.orbitSection)
                    Text("Version \(appVersion) (\(buildNumber))")
                        .font(.orbitSubhead)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text("Your Windows PC from this Mac: readings, games, remote control, files and power, over an encrypted link.")
                        .font(.orbitFootnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
        }
    }

    private var linksSection: some View {
        Section {
            Button { open(Self.repositoryURL) } label: { Label("Orbit on GitHub", systemImage: "link") }
            Button { open(Self.companionURL) } label: { Label("Download Windows Companion (.zip)", systemImage: "arrow.down.doc") }
            Button { open(OrbitThirdPartyNotices.sunshineDownloadURL.absoluteString) } label: { Label("Download Sunshine for Windows (game streaming)", systemImage: "sun.max") }
            Button { showsProPaywall = true } label: { Label(OrbitProStore.shared.isProUnlocked ? "Orbit Pro · Active" : "Orbit Pro…", systemImage: "crown.fill") }
            Button { showsAcknowledgements = true } label: { Label("Acknowledgements & Licenses", systemImage: "doc.text") }
        } header: {
            Text("Links")
        }
    }

    private func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }
}
