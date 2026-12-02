import SwiftUI

/// Classic 1.0 Settings screen, including the toggle to return to the 1.1 design and the local-only
/// feedback card. Reuses the shared `PCDiscoveryView`, `PCDetailSettingsView`, `OrbitProPaywallView`,
/// `LiveActivitySettingsView`, `NotificationsSettingsView`, `OrbitPrivacyPolicyView`, and
/// `OrbitAcknowledgementsView`.
struct ClassicSettingsView: View {
    @ObservedObject var vm: OrbitViewModel
    @ObservedObject private var proStore = OrbitProStore.shared
    var isPresentedAsSheet = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitTheme) private var theme
    @State private var isConnecting = false
    @State private var isShowingDashboardCustomization = false
    @State private var isShowingDiscovery = false
    @State private var isShowingProPaywall = false
    @State private var isShowingPrivacy = false
    @State private var isShowingAcknowledgements = false
    @State private var editingConnectionPCID: ClassicEditedPC?
    @AppStorage(OrbitCloudSyncSwitch.key) private var iCloudSyncOn = true
    @FocusState private var focusedField: Bool

    private struct ClassicEditedPC: Identifiable {
        let id: String
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        ClassicMark(size: 50)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(vm.isConfigured ? vm.selectedPCName : "Orbit Companion")
                                .font(.headline.weight(.bold))
                                .lineLimit(1)
                            HStack(spacing: 6) {
                                ClassicStatusPill(
                                    text: vm.isDemoMode ? "Demo" : (vm.metrics.isOnline ? (vm.metrics.sessionLocked == true ? "Locked" : "Online") : "Offline"),
                                    tint: vm.metrics.isOnline && !vm.isDemoMode ? (vm.metrics.sessionLocked == true ? .yellow : .mint) : .orange,
                                    pulsing: vm.metrics.isOnline && !vm.isDemoMode
                                )
                                if vm.metrics.isOnline, let version = vm.metrics.agentVersion {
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
                            .buttonStyle(ClassicGlassButtonStyle(tint: theme.classicAccent, cornerRadius: 20))
                            .font(.caption.weight(.bold))
                    }
                    .padding(.vertical, 4)

                    NavigationLink { ClassicPCProfilesView(vm: vm) } label: {
                        settingsRow("Saved PCs & Profiles", icon: "desktopcomputer", tint: theme.classicAccent, detail: "\(vm.savedPCs.count)")
                    }
                    if !vm.isDemoMode, let profile = vm.savedPCs.first(where: { $0.id == vm.selectedPCID }) {
                        Button { editingConnectionPCID = ClassicEditedPC(id: profile.id) } label: {
                            settingsRow(
                                "Secondary IP",
                                icon: "point.3.connected.trianglepath.dotted",
                                tint: theme.classicAccent,
                                detail: profile.secondaryHost.isEmpty ? "Not set" : (vm.usingSecondaryAddress ? "\(profile.secondaryHost) · in use" : profile.secondaryHost)
                            )
                        }
                        .accessibilityHint("Your PC's Tailscale or other remote address, used when the main address doesn't answer")
                    }
                }
                .classicRow(tint: theme.classicAccent)

                Section {
                    Button {
                        isShowingProPaywall = true
                    } label: {
                        HStack {
                            settingsRow("Orbit Pro", icon: "crown.fill", tint: .yellow)
                            Spacer()
                            Text(proStore.isProUnlocked ? "ACTIVE" : (proStore.displayPrice ?? "PRO"))
                                .font(.caption2.weight(.bold))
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
                .classicRow(tint: .yellow)

                ClassicDesignToggleSection(style: .classic)
                ClassicDesignFeedbackSection(style: .classic)

                pcCompanionUpdateSection

                Section("Personalization & iOS") {
                    NavigationLink { ClassicAppearanceSettingsView() } label: {
                        settingsRow("Themes & Home Screen Icons", icon: "paintpalette.fill", tint: .pink, detail: theme.classicTitle)
                    }
                    Button { isShowingDashboardCustomization = true } label: {
                        settingsRow("Customize Overview Cards", icon: "slider.horizontal.3", tint: theme.classicAccent)
                    }
                    NavigationLink { LiveActivitySettingsView(vm: vm) } label: {
                        settingsRow("Dynamic Island & Live Activity", icon: "capsule.portrait.tophalf.filled", tint: .mint, detail: vm.isDynamicIslandActive ? "Active" : "Off")
                    }
                    NavigationLink { NotificationsSettingsView(vm: vm) } label: {
                        settingsRow(
                            "Notifications & PC Alerts",
                            icon: "bell.badge.fill",
                            tint: .red,
                            detail: UserDefaults.standard.bool(forKey: OrbitNotificationPreferences.enabledKey) ? "On" : "Off"
                        )
                    }
                    NavigationLink { ClassicWidgetHelpView(vm: vm) } label: {
                        settingsRow("Widgets, Control Center & Siri", icon: "square.grid.2x2.fill", tint: .orange)
                    }
                    NavigationLink { ClassicAppleWatchHelpView(vm: vm) } label: {
                        settingsRow("Apple Watch", icon: "applewatch.radiowaves.left.and.right", tint: .green)
                    }
                }
                .classicRow()

                Section {
                    Toggle(isOn: Binding(get: { iCloudSyncOn }, set: { vm.setCloudSync($0) })) {
                        settingsRow("Sync with iCloud", icon: "icloud.fill", tint: .cyan)
                    }
                } header: {
                    Text("iCloud")
                } footer: {
                    Text("Keeps your saved PCs, theme, overview cards and Live Activity settings the same on your devices signed in to your Apple Account. Button Deck, electricity cost, monthly summaries and session history are stored on the PC, so every device already sees the same ones. Each device still pairs with Sunshine on its own for streaming. When this is off, Orbit keeps everything on this device.")
                }
                .classicRow()

                Section("Hardware & Diagnostics") {
                    NavigationLink { ClassicFullSpecsView(vm: vm) } label: {
                        settingsRow("Hardware Specifications", icon: "cpu", tint: .indigo)
                    }
                    NavigationLink { MonitoringSourcesView(vm: vm) } label: {
                        settingsRow("Sensor Sources", icon: "waveform.path.ecg", tint: .teal)
                    }
                    NavigationLink { FPSSetupView(vm: vm) } label: {
                        settingsRow("FPS Counter Setup", icon: "speedometer", tint: .mint)
                    }
                }
                .classicRow()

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
                        settingsRow("Run Setup Walkthrough", icon: "wand.and.stars", tint: theme.classicAccent)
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
                .classicRow()
            }
            .classicListChrome(isOnline: vm.metrics.isOnline)
            .navigationTitle("Settings")
            .sheet(isPresented: $isShowingDashboardCustomization) {
                ClassicDashboardCustomizationView(vm: vm)
            }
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
                OrbitAcknowledgementsView(accent: theme.classicAccent)
            }
            .sheet(item: $editingConnectionPCID) { target in
                NavigationStack {
                    PCDetailSettingsView(vm: vm, pcID: target.id)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Done") { editingConnectionPCID = nil }
                            }
                        }
                }
                .classicAppearance()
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
        .classicAppearance()
        .preferredColorScheme(.dark)
    }

    private func settingsRow(_ title: String, icon: String, tint: Color, detail: String? = nil) -> some View {
        HStack(spacing: 12) {
            ClassicIconBadge(systemName: icon, tint: tint, size: 30)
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
                LabeledContent("Updates on PC", value: OrbitCompanionVersion.isBetaChannel(channel) ? "Beta" : "Stable")
            }
            if let latest = vm.agentLatestVersion {
                LabeledContent("Latest on GitHub", value: OrbitCompanionVersion.display(latest) ?? latest)
            }
            Button {
                Task { await vm.checkPCCompanionUpdate() }
            } label: {
                HStack {
                    settingsRow(vm.isCheckingAgentUpdate ? "Checking GitHub…" : "Check for PC Companion Update", icon: "arrow.triangle.2.circlepath", tint: theme.classicAccent)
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
        .classicRow()
    }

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
        .classicRow()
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
        .classicRow()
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
