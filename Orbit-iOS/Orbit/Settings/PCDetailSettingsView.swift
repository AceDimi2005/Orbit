import SwiftUI

/// One PC in Settings › PCs (design spec §4.4): Name · Connection (address, Secondary IP, ports, token, certificate) ·
/// Wake-on-LAN · PC Companion (version and update) · Sensors & FPS · Remove PC. With `pcID == nil` it adds a PC by
/// its address. Edits stay a draft until Save; switching PCs is the PC tab's header menu, waking is the PC tab and the
/// Power sheet, so neither is repeated here.
struct PCDetailSettingsView: View {
    @ObservedObject var vm: OrbitViewModel
    let pcID: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitPalette) private var palette
    @State private var original = SavedPC(name: "", address: "")
    @State private var draft = SavedPC(name: "", address: "")
    @State private var originalToken = ""
    @State private var token = ""
    @State private var loaded = false
    @State private var confirmsRemove = false
    @State private var showsSensors = false
    @State private var isCopyingNetwork = false
    @State private var isTesting = false
    @State private var saveError: String?
    @FocusState private var focused: Bool

    private var isNew: Bool { pcID == nil }
    private var exists: Bool { isNew || vm.savedPCs.contains { $0.id == pcID } }
    /// The PC Orbit is connected to (its live status, PC Companion and sensors are only known for that one).
    private var isSelected: Bool { !isNew && pcID == vm.selectedPCID && !vm.isDemoMode }
    private var isLive: Bool { isSelected && vm.metrics.isOnline }
    private var isDirty: Bool { loaded && (draft != original || token != originalToken) }

    private var title: String {
        if isNew { return String(localized: "Add a PC") }
        return original.name.isEmpty ? String(localized: "PC") : original.name
    }

    var body: some View {
        Group {
            if exists {
                form
            } else {
                OrbitEmptyState(icon: "desktopcomputer", title: String(localized: "PC removed"),
                                message: String(localized: "This PC is no longer saved on this device."), fillsSpace: true)
            }
        }
        .orbitCanvas()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isDirty || isNew)
        .toolbar { toolbar }
        .navigationDestination(isPresented: $showsSensors) { MonitoringSourcesView(vm: vm) }
        .confirmationDialog(String(localized: "Remove \(original.name)?"), isPresented: $confirmsRemove, titleVisibility: .visible) {
            Button("Remove PC", role: .destructive, action: remove)
        } message: {
            Text("This removes its saved connection from this device. Nothing changes on the PC.")
        }
        .onAppear { if !loaded { load() } }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if isDirty || isNew {
            ToolbarItem(placement: .topBarLeading) {
                Button("Cancel") {
                    focused = false
                    if isNew { dismiss() } else { draft = original; token = originalToken }
                }
                .orbitToolbarIcon()
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(isNew ? (isTesting ? String(localized: "Testing…") : String(localized: "Test & Save")) : String(localized: "Save"), action: save)
                    .fontWeight(.semibold)
                    .disabled(!valid || isTesting)
                    .orbitToolbarIcon()
            }
        }
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button("Done") { focused = false }
        }
    }

    // MARK: Form

    private var form: some View {
        List {
            Section {
                TextField("Name, for example Gaming PC", text: $draft.name)
                    .font(.orbitBody)
                    .foregroundStyle(palette.text1)
                    .focused($focused)
            } header: {
                OrbitSettingsHeader(String(localized: "Name"))
            }
            .orbitRow()

            connectionSection
            if let saveError {
                Section { note(saveError, isError: true) }.orbitRow()
            }
            wakeSection
            if !isNew {
                companionSection
                if isSelected { sensorsSection }
                Section {
                    Button("Remove PC", role: .destructive) { confirmsRemove = true }
                        .foregroundStyle(palette.danger)
                }
                .orbitRow()
            }
        }
        .listStyle(.insetGrouped)
        .orbitListChrome()
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: Connection

    private var connectionSection: some View {
        Section {
            textField(String(localized: "Address"), text: $draft.address, prompt: "192.168.1.100", keyboard: .URL)
            textField(String(localized: "Secondary IP"), text: secondaryBinding, prompt: "100.101.102.103", keyboard: .URL)
            if let suggestion = tailscaleSuggestion {
                Button(String(localized: "Use \(suggestion) (Tailscale)")) { draft.secondaryAddress = suggestion }
            }
            if isSelected, vm.usingSecondaryAddress {
                note(String(localized: "In use now instead of the address above."))
            }
            if !secondaryValid {
                note(String(localized: "Enter only a host name or an IPv4 address, without http:// or a port."), isError: true)
            }
            portField(String(localized: "Encrypted port"), value: $draft.securePort)
            portField(String(localized: "Legacy port"), value: $draft.agentPort)
            VStack(alignment: .leading, spacing: 4) {
                fieldLabel(String(localized: "Access token"))
                SecureField("Paste the token", text: $token)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused)
            }
            .padding(.vertical, 2)
            VStack(alignment: .leading, spacing: 4) {
                fieldLabel(String(localized: "Certificate fingerprint (SHA-256)"))
                TextField("64 hexadecimal characters", text: $draft.certificateFingerprint, axis: .vertical)
                    .font(.orbitFootnote.monospaced())
                    .lineLimit(2...5)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused)
            }
            .padding(.vertical, 2)
            if !fingerprintValid {
                note(String(localized: "The fingerprint has 64 hexadecimal characters; colons and spaces are fine."), isError: true)
            }
        } header: {
            OrbitSettingsHeader(String(localized: "Connection"))
        } footer: {
            Text("Find my PC fills these in. The Secondary IP is the PC's Tailscale or other remote address: Orbit uses it for everything, streaming included, when you're away from home or the address doesn't answer, and fills in the Tailscale one by itself when the PC has it. The fingerprint is shown in the PC Companion window; a different certificate is refused before anything is sent.")
        }
        .orbitRow()
    }

    private var secondaryBinding: Binding<String> {
        Binding(get: { draft.secondaryAddress ?? "" }, set: { draft.secondaryAddress = $0 })
    }

    private var secondaryText: String { (draft.secondaryAddress ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    private var secondaryValid: Bool { secondaryText.isEmpty || OrbitAddressRoute.isBareHost(secondaryText) }
    private var fingerprintValid: Bool {
        draft.certificateFingerprint.isEmpty || OrbitAPIClient.validFingerprint(draft.certificateFingerprint)
    }

    /// A Tailscale address the PC reported, offered with one tap while no Secondary IP is set.
    private var tailscaleSuggestion: String? {
        guard isSelected, secondaryText.isEmpty else { return nil }
        return vm.reportedTailscaleAddresses.first { $0 != draft.address.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private var valid: Bool {
        let address = draft.address.trimmingCharacters(in: .whitespacesAndNewlines)
        return !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !address.isEmpty && !address.contains("/") && !address.contains(":")
            && (1...65535).contains(draft.agentPort) && (1...65535).contains(draft.securePort) && (1...65535).contains(draft.wolPort)
            && !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && fingerprintValid && secondaryValid
            // A new PC needs its certificate: Orbit tests the encrypted connection before saving it.
            && (!isNew || OrbitAPIClient.validFingerprint(draft.certificateFingerprint))
    }

    // MARK: Wake-on-LAN

    private var wakeSection: some View {
        Section {
            textField(String(localized: "MAC address"), text: $draft.macAddress, prompt: "AA:BB:CC:DD:EE:FF")
            textField(String(localized: "Subnet mask"), text: $draft.subnetMask, prompt: "255.255.255.0", keyboard: .decimalPad)
            Toggle("Calculate the broadcast address", isOn: $draft.autoCalcBroadcast)
                .foregroundStyle(palette.text1)
            textField(String(localized: "Broadcast address"), text: $draft.broadcastAddress, prompt: "192.168.1.255", keyboard: .decimalPad)
                .disabled(draft.autoCalcBroadcast)
            portField(String(localized: "Wake port"), value: $draft.wolPort)
            textField(String(localized: "Wake relay"), text: $draft.wolRelay, prompt: String(localized: "host or host:port"), keyboard: .URL)
            if isLive {
                Button {
                    Task { await copyNetworkFromPC() }
                } label: {
                    HStack {
                        Text(isCopyingNetwork ? "Reading the PC…" : "Read these from the PC")
                        Spacer()
                        if isCopyingNetwork { ProgressView() }
                    }
                }
                .disabled(isCopyingNetwork)
            }
        } header: {
            OrbitSettingsHeader(String(localized: "Wake-on-LAN"))
        } footer: {
            Text(wakeFooter)
        }
        .orbitRow()
    }

    private var wakeFooter: String {
        let relay = String(localized: "Away from home the wake packet can't leave your Wi-Fi: as a relay, enter a router or always-on device at home that you can reach from outside, and Orbit sends the packet there too.")
        if draft.macAddress.isEmpty {
            return String(localized: "Orbit learns the MAC address once it has seen the PC on.") + " " + relay
        }
        return relay
    }

    private func copyNetworkFromPC() async {
        isCopyingNetwork = true
        defer { isCopyingNetwork = false }
        await vm.fetchNetworkConfigFromPC()
        guard let pcID, let saved = vm.savedPCs.first(where: { $0.id == pcID }) else { return }
        // What the PC reported is saved already, so it is not an unsaved edit.
        for target in [\SavedPC.macAddress, \SavedPC.subnetMask, \SavedPC.broadcastAddress] {
            draft[keyPath: target] = saved[keyPath: target]
            original[keyPath: target] = saved[keyPath: target]
        }
        OrbitHaptics.success()
    }

    // MARK: PC Companion

    private var companionSection: some View {
        Section {
            if isSelected {
                LabeledContent(String(localized: "Installed"), value: OrbitCompanionVersion.display(vm.metrics.agentVersion) ?? "—")
                if let channel = companionUpdateChannel {
                    // Set on the PC (tray menu › Beta updates); on Apple devices TestFlight is the beta channel.
                    LabeledContent(String(localized: "Updates on the PC"),
                                   value: OrbitCompanionVersion.isBetaChannel(channel) ? String(localized: "Beta") : String(localized: "Stable"))
                }
                if let latest = vm.agentLatestVersion {
                    LabeledContent(String(localized: "Latest"), value: OrbitCompanionVersion.display(latest) ?? latest)
                }
                Button {
                    Task { await vm.checkPCCompanionUpdate() }
                } label: {
                    HStack {
                        Text(vm.isCheckingAgentUpdate ? "Checking…" : "Check for an update")
                        Spacer()
                        if vm.isCheckingAgentUpdate { ProgressView() }
                    }
                }
                .disabled(vm.isCheckingAgentUpdate)
                if vm.agentUpdateAvailable {
                    Button("Install the update on the PC") {
                        Task { await vm.applyPCCompanionUpdate() }
                    }
                    .fontWeight(.semibold)
                    .disabled(vm.isCheckingAgentUpdate || !vm.metrics.isOnline)
                }
                if let message = vm.agentUpdateMessage {
                    note(message)
                }
            } else {
                note(String(localized: "Shown for the PC in use. Switch to this PC from the PC tab to see its version and updates."))
            }
        } header: {
            OrbitSettingsHeader(String(localized: "PC Companion"))
        } footer: {
            if companionUpdateChannel != nil {
                Text("For beta builds of the PC Companion, turn on Beta updates in the Orbit menu in the Windows taskbar. Turning it off keeps the PC on its build until a newer stable version is out.")
            }
        }
        .orbitRow()
    }

    /// "stable" or "beta" (agent 4.5.2+): from the PC's live status, else from the last update check.
    private var companionUpdateChannel: String? {
        guard isLive else { return nil }
        return vm.metrics.updateChannel ?? vm.agentUpdateChannel
    }

    // MARK: Sensors & FPS

    private var sensorsSection: some View {
        Section {
            Button { showsSensors = true } label: {
                OrbitListRow(String(localized: "Sensors & FPS"), systemImage: "sensor", value: sensorSummary, glyphStyle: .settings)
            }
            .orbitSettingsRow()
        }
        .orbitRow()
    }

    private var sensorSummary: String? {
        guard vm.metrics.isOnline else { return nil }
        return vm.metrics.sensorSource
    }

    // MARK: Pieces

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.orbitFootnote)
            .foregroundStyle(palette.text2)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// A label above its field, so long addresses and large text never squeeze each other.
    private func textField(_ label: String, text: Binding<String>, prompt: String, keyboard: UIKeyboardType = .asciiCapable) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            fieldLabel(label)
            TextField(prompt, text: text)
                .font(.orbitBody.monospacedDigit())
                .foregroundStyle(palette.text1)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focused)
        }
        .padding(.vertical, 2)
    }

    private func portField(_ label: String, value: Binding<Int>) -> some View {
        LabeledContent {
            TextField("Port", value: value, format: .number.grouping(.never))
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .focused($focused)
        } label: {
            Text(label).foregroundStyle(palette.text1)
        }
    }

    private func note(_ text: String, isError: Bool = false) -> some View {
        Text(text)
            .font(.orbitFootnote)
            .foregroundStyle(isError ? palette.danger : palette.text2)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Actions

    private func load() {
        if let pcID, let saved = vm.savedPCs.first(where: { $0.id == pcID }) {
            original = saved
            originalToken = PCProfileStore.token(pcID)
        } else {
            original = SavedPC(name: "", address: "")
            originalToken = ""
        }
        draft = original
        token = originalToken
        loaded = true
    }

    private func save() {
        focused = false
        if isNew {
            // A new PC is saved only once it answered with these details (never an untested draft).
            isTesting = true; saveError = nil
            Task {
                defer { isTesting = false }
                do {
                    try await vm.verifyAndSaveManualPC(draft, token: token)
                    OrbitHaptics.success()
                    dismiss()
                } catch {
                    OrbitHaptics.error()
                    saveError = error.localizedDescription
                }
            }
            return
        }
        if let pcID { OrbitTailscaleAddress.userSaved(draft.secondaryAddress, previous: original.secondaryAddress, for: pcID) }
        // The PC in use reconnects with the new details; another saved PC just keeps them.
        guard vm.savePC(draft, token: token, select: isSelected) else { return }
        OrbitHaptics.success()
        if isNew {
            dismiss()
        } else {
            load()
        }
    }

    private func remove() {
        guard let pcID, let profile = vm.savedPCs.first(where: { $0.id == pcID }) else { return }
        vm.removePC(profile)
        dismiss()
    }
}
