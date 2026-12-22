import AppKit
import SwiftUI

// MARK: - Page

/// My PCs: saved profiles, Bonjour discovery, PIN pairing, manual addresses,
/// iPhone import and demo mode. Pairing tokens stay in the Keychain; the page
/// only ever shows fields that `MacSavedPC` actually stores.
struct MacPCsView: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.macTheme) private var theme
    @Environment(\.orbitPalette) private var palette
    @State private var manualHost = ""
    @State private var manualPort = "\(MacPcsFormat.defaultDiscoveryPort)"
    @State private var showsRename = false
    @State private var renameTarget: MacSavedPC?
    @State private var renameDraft = ""
    @State private var showsForget = false
    @State private var forgetTarget: MacSavedPC?
    @State private var lastPairingTarget: MacDiscoveredPC?
    @State private var showsProPaywall = false
    /// Shown after the sections (Settings › PCs puts the PC Companion card here).
    var footer: AnyView? = nil

    init(footer: AnyView? = nil) { self.footer = footer }

    /// The sheet stays up through the success state: `finishPairing` clears
    /// `pairingTarget` but sets `justPaired`; closing calls `cancelPairing()`,
    /// which only resets pairing state and leaves the saved PC in place.
    private var pairingPresented: Binding<Bool> {
        Binding(get: { vm.pairingTarget != nil || vm.justPaired }, set: { if !$0 { vm.cancelPairing() } })
    }

    var body: some View {
        MacPage {
            VStack(alignment: .leading, spacing: MacLayout.section) {
                savedSection
                addSection
                if let footer { footer }
                demoSection
            }
        }
        .onAppear {
            vm.startDiscovery()
            if let target = vm.pairingTarget { lastPairingTarget = target }
        }
        .onDisappear { vm.stopDiscovery() }
        .onChange(of: vm.selectedPCID) { _, _ in vm.startDiscovery() }
        .onChange(of: vm.pairingTarget) { _, target in if let target { lastPairingTarget = target } }
        .sheet(isPresented: pairingPresented) {
            MacPcsPairingSheet(target: lastPairingTarget).environmentObject(vm)
        }
        .alert("Rename PC", isPresented: $showsRename, presenting: renameTarget) { pc in
            TextField("Name", text: $renameDraft)
            Button("Save") { commitRename(pc) }
            Button("Cancel", role: .cancel) { }
        } message: { pc in
            Text("Choose how “\(pc.name)” appears on this Mac. The PC itself is not renamed.")
        }
        .confirmationDialog("Forget this PC?", isPresented: $showsForget, titleVisibility: .visible, presenting: forgetTarget) { pc in
            Button("Forget \(pc.name)", role: .destructive) { vm.removePC(pc) }
            Button("Cancel", role: .cancel) { }
        } message: { pc in
            Text("Removes \(pc.name) and its pairing token from this Mac. Pair again or import from your iPhone to restore it.")
        }
    }

    // MARK: Orbit Pro limit

    private var proLimitBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.fill").font(.system(size: 13, weight: .medium)).foregroundStyle(palette.text2)
            Text("The free version keeps one PC. Orbit Pro saves as many as you like.")
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
            Spacer(minLength: 8)
            Button("See Orbit Pro") { showsProPaywall = true }
                .buttonStyle(MacHoverButtonStyle())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .orbitCard()
        .sheet(isPresented: $showsProPaywall) { OrbitProUnlockView(accent: theme.accent) { showsProPaywall = false } }
    }

    // MARK: Your PCs

    private var savedSection: some View {
        VStack(alignment: .leading, spacing: MacLayout.card) {
            MacSectionHeader("Your PCs")
            if vm.savedPCs.isEmpty {
                MacEmptyState(icon: "desktopcomputer",
                              title: "No PC paired yet",
                              message: "Pair one below, or bring over the PC you already use with Orbit on your iPhone.",
                              tint: theme.accent)
                    .frame(maxWidth: .infinity)
                    .orbitCard()
            } else {
                if let notice = connectionNotice { notice }
                ForEach(vm.savedPCs) { pc in
                    MacPcsSavedCard(pc: pc,
                                    onRename: { beginRename(pc) },
                                    onForget: { forgetTarget = pc; showsForget = true })
                }
            }
            if !vm.canAddNewPC { proLimitBanner }
        }
    }

    /// Offline / connecting banner for the selected PC. Demo mode has no real link to report on.
    private var connectionNotice: MacNotice? {
        guard let pc = vm.currentPC, !vm.isDemoMode, !vm.metrics.isOnline else { return nil }
        if vm.isWaking {
            return MacNotice(title: "Waking \(pc.name)…", message: vm.statusBanner, icon: "power", tint: .orange)
        }
        if let error = vm.connectionError {
            return MacNotice(title: "\(pc.name) is offline", message: error, icon: "wifi.exclamationmark", tint: .orange)
        }
        return MacNotice(title: "Connecting to \(pc.name)…", message: "Orbit retries every few seconds. If the PC is asleep, use Wake now under Wake-on-LAN.", icon: "antenna.radiowaves.left.and.right", tint: theme.accent)
    }

    private func beginRename(_ pc: MacSavedPC) {
        renameTarget = pc
        renameDraft = pc.name
        showsRename = true
    }

    private func commitRename(_ pc: MacSavedPC) {
        let name = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, var updated = vm.savedPCs.first(where: { $0.id == pc.id }) else { return }
        updated.name = name
        vm.savePC(updated, token: nil, select: false)
    }

    // MARK: Add a PC

    /// Three ways in, the easiest first: a PC Orbit found on the network, the one from the iPhone, an address.
    private var addSection: some View {
        VStack(alignment: .leading, spacing: MacLayout.card) {
            MacSectionHeader("Add a PC") {
                HStack(spacing: 8) {
                    if vm.isScanning { Text("Looking for PCs…").font(.orbitFootnote).foregroundStyle(palette.text2) }
                    Button { rescan() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(MacIconButtonStyle(size: 28))
                        .keyboardShortcut("r", modifiers: [.command, .shift])
                        .help("Look again (⇧⌘R)")
                        .accessibilityLabel("Look for nearby PCs again")
                }
            }
            OrbitListGroup {
                if vm.discoveredPCs.isEmpty {
                    nearbyEmpty
                } else {
                    ForEach(Array(vm.discoveredPCs.enumerated()), id: \.element.id) { index, pc in
                        if index > 0 { OrbitListDivider() }
                        MacPcsDiscoveredRow(pc: pc, saved: savedMatch(for: pc))
                    }
                }
            }
            if let error = vm.pairingError, vm.pairingTarget == nil, !vm.justPaired {
                pairingErrorNotice(error)
            }
            OrbitListGroup {
                iPhoneRow
                OrbitListDivider()
                manualRow
            }
            if let message = vm.iPhoneSyncMessage {
                MacNotice(title: syncNoticeTitle(message), message: message, icon: syncNoticeIcon(message), tint: syncNoticeTint(message))
            }
        }
    }

    private func rowGlyph(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(palette.text2)
            .frame(width: OrbitSpacing.rowIconColumn)
            .accessibilityHidden(true)
    }

    private var nearbyEmpty: some View {
        HStack(spacing: 12) {
            if vm.isScanning {
                ProgressView().controlSize(.small).frame(width: OrbitSpacing.rowIconColumn)
            } else {
                rowGlyph("wifi.slash")
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(vm.isScanning ? "No PC found on this network yet" : "Orbit isn't looking for PCs")
                    .font(.body)
                    .foregroundStyle(palette.text1)
                Text("Open Orbit PC Companion on the PC, on the same network as this Mac. If macOS asks, allow Local Network access.")
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func pairingErrorNotice(_ error: String) -> some View {
        HStack(spacing: 10) {
            MacNotice(title: "Pairing problem", message: error, icon: "exclamationmark.triangle.fill", tint: .orange)
            Button { vm.cancelPairing() } label: { Image(systemName: "xmark") }
                .buttonStyle(MacIconButtonStyle(size: 26))
                .help("Dismiss")
                .accessibilityLabel("Dismiss pairing error")
        }
    }

    private func savedMatch(for pc: MacDiscoveredPC) -> MacSavedPC? {
        let fingerprint = OrbitAPIClient.normalizedFingerprint(pc.fingerprint)
        guard !fingerprint.isEmpty else { return nil }
        return vm.savedPCs.first { OrbitAPIClient.normalizedFingerprint($0.certificateFingerprint) == fingerprint }
    }

    private func rescan() {
        vm.discoveredPCs = []
        vm.startDiscovery()
    }

    // MARK: By address

    private var manualRow: some View {
        HStack(spacing: 12) {
            rowGlyph("network")
            VStack(alignment: .leading, spacing: 1) {
                Text("By address").font(.body).foregroundStyle(palette.text1)
                Text("When the PC isn't found by itself: guest Wi-Fi, another network, a firewall.")
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            MacPcsPlainField(title: "Host or IPv4", placeholder: "192.168.1.50", text: $manualHost, width: 150) { probeManual() }
            MacPcsPlainField(title: "Port", placeholder: "\(MacPcsFormat.defaultDiscoveryPort)", text: $manualPort, width: 62) { probeManual() }
                .help("The PC Companion's port, \(MacPcsFormat.defaultDiscoveryPort) unless you changed it")
            Button { probeManual() } label: {
                HStack(spacing: 6) {
                    if vm.isProbing { ProgressView().controlSize(.small) }
                    Text(vm.isProbing ? "Finding…" : "Find")
                }
            }
            .buttonStyle(MacHoverButtonStyle())
            .disabled(vm.isProbing || manualHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func probeManual() {
        let host = manualHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, !vm.isProbing else { return }
        var port = MacPcsFormat.defaultDiscoveryPort
        if let parsed = Int(manualPort.trimmingCharacters(in: .whitespaces)), (1...65535).contains(parsed) { port = parsed }
        Task { await vm.probeManualHost(host, discoveryPort: port) }
    }

    // MARK: From iPhone

    private var iPhoneRow: some View {
        HStack(spacing: 12) {
            rowGlyph("iphone")
            VStack(alignment: .leading, spacing: 1) {
                Text("From your iPhone").font(.body).foregroundStyle(palette.text1)
                Text("Comes over iCloud with the same Apple Account. Without iCloud, open Settings › Send PCs to Apple TV in Orbit on the iPhone and type the code this Mac shows.")
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button {
                if vm.isSyncingFromiPhone { vm.stopPCTransfer() } else { Task { await vm.syncFromiPhone(silent: false) } }
            } label: {
                HStack(spacing: 6) {
                    if vm.isSyncingFromiPhone { ProgressView().controlSize(.small) }
                    Text(vm.isSyncingFromiPhone ? "Stop" : "Import")
                }
            }
            .buttonStyle(MacHoverButtonStyle())
            .keyboardShortcut("i", modifiers: [.command, .shift])
            .help("Import the PCs paired on your iPhone (⇧⌘I)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func syncNoticeTitle(_ message: String) -> String {
        if message.hasPrefix("Imported") || message.hasPrefix("These PCs") { return "Import complete" }
        if message.hasPrefix("No iPhone") { return "No iPhone found" }
        if message.hasPrefix("Type ") { return "Code for your iPhone" }
        return "Looking for your iPhone"
    }
    private func syncNoticeIcon(_ message: String) -> String {
        if message.hasPrefix("Imported") || message.hasPrefix("These PCs") { return "checkmark.circle.fill" }
        if message.hasPrefix("No iPhone") { return "exclamationmark.triangle.fill" }
        if message.hasPrefix("Type ") { return "number.circle.fill" }
        return "antenna.radiowaves.left.and.right"
    }
    private func syncNoticeTint(_ message: String) -> Color {
        if message.hasPrefix("Imported") || message.hasPrefix("These PCs") { return .mint }
        if message.hasPrefix("No iPhone") { return .orange }
        return theme.accent
    }

    // MARK: Demo

    private var demoSection: some View {
        HStack(spacing: 12) {
            rowGlyph("play.circle")
            VStack(alignment: .leading, spacing: 1) {
                Text("Demo mode").font(.body).foregroundStyle(palette.text1)
                Text("Every page with made-up readings. Nothing is sent to a PC and your PCs stay as they are.")
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: Binding(get: { vm.isDemoMode }, set: { vm.setDemoMode($0) }))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .accessibilityLabel("Demo mode")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .orbitCard()
    }
}

// MARK: - Saved PC card

private struct MacPcsSavedCard: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.orbitPalette) private var palette
    let pc: MacSavedPC
    var onRename: () -> Void
    var onForget: () -> Void
    @State private var macDraft = ""
    @State private var broadcastDraft = ""
    @State private var wolPortDraft = ""
    @State private var wolRelayDraft = ""
    @State private var wolExpanded = false
    @State private var secondaryDraft = ""
    @State private var remoteExpanded = false
    @State private var detailsExpanded = false

    private var isSelected: Bool { vm.currentPC?.id == pc.id }
    private var isLive: Bool { isSelected && !vm.isDemoMode && vm.metrics.isOnline }

    /// The selected PC's status and address; the others only show where they are.
    private var statusLine: String {
        let address = isLive && vm.usingSecondaryAddress ? "\(vm.connectionHost(for: pc)) (Secondary IP)" : pc.address
        guard isSelected else { return address }
        if vm.isDemoMode { return "Demo mode is on · \(address)" }
        if vm.isWaking { return "Waking… · \(address)" }
        if vm.metrics.isOnline { return "Online · \(vm.pingMs) ms · \(address)" }
        return "\(vm.connectionError == nil ? "Connecting…" : "Offline") · \(address)"
    }

    private var connectTitle: String {
        guard isSelected, !vm.isDemoMode else { return "Connect" }
        return vm.metrics.isOnline ? "Connected" : "Reconnect"
    }

    private var macDigits: String { macDraft.filter { !":-. ".contains($0) } }
    private var macValid: Bool { macDigits.isEmpty || (macDigits.count == 12 && macDigits.allSatisfy { $0.isASCII && $0.isHexDigit }) }
    private var portValid: Bool {
        guard let port = Int(wolPortDraft.trimmingCharacters(in: .whitespaces)) else { return false }
        return (1...65535).contains(port)
    }
    private var wakeDirty: Bool {
        macDraft.trimmingCharacters(in: .whitespacesAndNewlines) != pc.macAddress
            || broadcastDraft.trimmingCharacters(in: .whitespacesAndNewlines) != pc.broadcastAddress
            || wolPortDraft.trimmingCharacters(in: .whitespaces) != "\(pc.wolPort)"
            || wolRelayDraft.trimmingCharacters(in: .whitespacesAndNewlines) != pc.wolRelay
    }
    private var secondaryTrimmed: String { secondaryDraft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var secondaryValid: Bool { secondaryTrimmed.isEmpty || OrbitAddressRoute.isBareHost(secondaryTrimmed) }
    private var secondaryDirty: Bool { secondaryTrimmed != (pc.secondaryAddress ?? "") }
    /// A Tailscale address the agent reported for this PC, offered with one click while no secondary address is set.
    private var tailscaleSuggestion: String? {
        guard isSelected, secondaryTrimmed.isEmpty else { return nil }
        return vm.reportedTailscaleAddresses.first { $0 != pc.address }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if !pc.isSecure {
                Text("Paired with an old version. Pair again to turn on the encrypted connection.")
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.warning)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
            }
            OrbitListDivider(leadingInset: 16)
            section { wakeOnLan }
            OrbitListDivider(leadingInset: 16)
            section { remoteAccess }
            OrbitListDivider(leadingInset: 16)
            section { details }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .orbitCard()
        .overlay {
            RoundedRectangle(cornerRadius: OrbitRadius.card, style: .continuous)
                .strokeBorder(isSelected ? palette.accent : Color.clear, lineWidth: 1.5)
        }
        .onAppear { loadDrafts(); secondaryDraft = pc.secondaryAddress ?? "" }
        .onChange(of: pc) { _, _ in
            if !wolExpanded { loadDrafts() }
            if !remoteExpanded { secondaryDraft = pc.secondaryAddress ?? "" }
        }
    }

    private func section<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "desktopcomputer")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(isSelected ? palette.accent : palette.text2)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(pc.name.isEmpty ? "Unnamed PC" : pc.name).font(.orbitHeadline).foregroundStyle(palette.text1).lineLimit(1)
                Text(statusLine)
                    .font(.orbitSubhead.monospacedDigit())
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            if !isLive {
                Button(connectTitle) { vm.selectPC(pc) }
                    .buttonStyle(MacHoverButtonStyle())
                    .help("Make this the active PC")
            }
            Menu {
                Button("Rename…") { onRename() }
                if pc.isSecure { Button("Copy Certificate Fingerprint") { copyFingerprint() } }
                Divider()
                Button("Forget…", role: .destructive) { onForget() }
            } label: {
                Image(systemName: "ellipsis")
            }
            .macIconMenu()
            .help("More")
            .accessibilityLabel("More for \(pc.name)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private func copyFingerprint() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(pc.certificateFingerprint, forType: .string)
    }

    /// The technical facts, out of the way until someone needs them.
    private var details: some View {
        DisclosureGroup(isExpanded: $detailsExpanded) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 20, verticalSpacing: 7) {
                fact("Address", "\(pc.address):\(pc.securePort)")
                fact("IPv4", pc.lastKnownIPv4)
                fact("MAC address", pc.macAddress)
                fact("Connection", pc.isSecure ? "Encrypted" : "Not encrypted")
                fact("Certificate", pc.isSecure ? "\(MacPcsFormat.shortFingerprint(pc.certificateFingerprint)) …" : "")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 10)
        } label: {
            disclosureLabel("Details", value: nil)
        }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).font(.orbitSubhead).foregroundStyle(palette.text2)
            Text(value.isEmpty ? "—" : value).font(.orbitSubhead.monospacedDigit()).foregroundStyle(palette.text1).textSelection(.enabled)
        }
    }

    private func disclosureLabel(_ title: String, value: String?) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.body).foregroundStyle(palette.text1)
            Spacer(minLength: 8)
            if let value { Text(value).font(.orbitSubhead.monospacedDigit()).foregroundStyle(palette.text2).lineLimit(1).truncationMode(.middle) }
        }
        .contentShape(Rectangle())
    }

    private var wakeOnLan: some View {
        DisclosureGroup(isExpanded: $wolExpanded) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    MacPcsField(title: "MAC address", placeholder: "AA:BB:CC:11:22:33", text: $macDraft)
                    MacPcsField(title: "Broadcast", placeholder: pc.autoCalcBroadcast ? "Automatic" : "192.168.1.255", text: $broadcastDraft)
                    MacPcsField(title: "UDP port", placeholder: "9", text: $wolPortDraft, width: 84)
                }
                MacPcsField(title: "Wake relay for remote access (optional)", placeholder: "router.example.net or 100.64.0.1:9", text: $wolRelayDraft)
                Text(wakeHint)
                    .font(.orbitFootnote)
                    .foregroundStyle(macValid && portValid ? palette.text2 : palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Save") { saveWake() }
                        .buttonStyle(MacHoverButtonStyle())
                        .disabled(!wakeDirty || !macValid || !portValid)
                    Button("Wake now") { Task { await vm.wakePC() } }
                        .buttonStyle(MacHoverButtonStyle())
                        .disabled(!isSelected || vm.isDemoMode || vm.isWaking || vm.metrics.isOnline || pc.macAddress.isEmpty)
                        .help(isSelected ? "Send a Wake-on-LAN packet" : "Connect to this PC first to wake it from here")
                }
            }
            .padding(.top, 10)
        } label: {
            disclosureLabel("Wake-on-LAN", value: wolExpanded ? nil : (pc.macAddress.isEmpty ? "Not set up" : "Ready"))
        }
    }

    private var remoteAccess: some View {
        DisclosureGroup(isExpanded: $remoteExpanded) {
            VStack(alignment: .leading, spacing: 10) {
                MacPcsField(title: "Secondary IP (optional)", placeholder: "100.101.102.103 or gaming-pc.tail1234.ts.net", text: $secondaryDraft)
                if let suggestion = tailscaleSuggestion {
                    Button("Use \(suggestion) (Tailscale)") { secondaryDraft = suggestion }
                        .buttonStyle(MacHoverButtonStyle())
                        .help("The PC reported this Tailscale address")
                }
                Text(secondaryValid
                     ? "Your PC's Tailscale or other remote address (or its MagicDNS name). Orbit uses it for everything, streaming included, when you're away from home or \(pc.address.isEmpty ? "the main address" : pc.address) doesn't answer, and goes back to the main address at home. Orbit fills in the Tailscale address by itself when the PC has one. Wake-on-LAN always uses the local network."
                     : "Enter only a host name or an IPv4 address, without https:// or a port.")
                    .font(.orbitFootnote)
                    .foregroundStyle(secondaryValid ? palette.text2 : palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
                if !pc.isSecure {
                    Text("Pair again to enable the encrypted connection; the Secondary IP is only used with it.")
                        .font(.orbitFootnote)
                        .foregroundStyle(palette.warning)
                }
                HStack(spacing: 8) {
                    Button("Save") { saveSecondary() }
                        .buttonStyle(MacHoverButtonStyle())
                        .disabled(!secondaryDirty || !secondaryValid)
                    if isLive, vm.usingSecondaryAddress {
                        Text("In use now").font(.orbitFootnote).foregroundStyle(palette.accentText)
                    }
                }
            }
            .padding(.top, 10)
        } label: {
            disclosureLabel("Secondary IP", value: remoteExpanded ? nil : (pc.secondaryAddress?.isEmpty == false ? pc.secondaryAddress : "Not set"))
        }
    }

    private func saveSecondary() {
        guard var updated = vm.savedPCs.first(where: { $0.id == pc.id }) else { return }
        OrbitTailscaleAddress.userSaved(secondaryTrimmed, previous: updated.secondaryAddress, for: pc.id)
        updated.secondaryAddress = secondaryTrimmed.isEmpty ? nil : secondaryTrimmed
        vm.savePC(updated, token: nil, select: false)
        secondaryDraft = updated.secondaryAddress ?? ""
    }

    private var wakeHint: String {
        if !macValid { return "MAC addresses have 12 hex digits, for example AA:BB:CC:11:22:33." }
        if !portValid { return "The UDP port must be between 1 and 65535 (9 is standard)." }
        if pc.macAddress.isEmpty { return "Connect once while the PC is on and Orbit fills these in automatically. Leave Broadcast empty to keep it automatic." }
        return pc.autoCalcBroadcast ? "Broadcast is updated automatically from the PC's network. Enter one to override it." : "Broadcast is set manually. Clear it to let Orbit calculate it again."
    }

    private func loadDrafts() {
        macDraft = pc.macAddress
        broadcastDraft = pc.broadcastAddress
        wolPortDraft = "\(pc.wolPort)"
        wolRelayDraft = pc.wolRelay
    }

    private func saveWake() {
        guard var updated = vm.savedPCs.first(where: { $0.id == pc.id }) else { return }
        let mac = macDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let broadcast = broadcastDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.macAddress = mac
        if broadcast != updated.broadcastAddress {
            updated.broadcastAddress = broadcast
            updated.autoCalcBroadcast = broadcast.isEmpty
        }
        if let port = Int(wolPortDraft.trimmingCharacters(in: .whitespaces)), (1...65535).contains(port) {
            updated.wolPort = port
        }
        updated.wolRelay = wolRelayDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        vm.savePC(updated, token: nil, select: false)
        macDraft = updated.macAddress
        broadcastDraft = updated.broadcastAddress
        wolPortDraft = "\(updated.wolPort)"
        wolRelayDraft = updated.wolRelay
    }
}

// MARK: - Discovered PC row

private struct MacPcsDiscoveredRow: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.orbitPalette) private var palette
    let pc: MacDiscoveredPC
    let saved: MacSavedPC?

    private var version: String? { OrbitCompanionVersion.display(pc.agentVersion) ?? (pc.agentVersion.isEmpty ? nil : pc.agentVersion) }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "desktopcomputer")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(palette.accent)
                .frame(width: OrbitSpacing.rowIconColumn)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(pc.name.isEmpty ? pc.host : pc.name).font(.body.weight(.medium)).foregroundStyle(palette.text1).lineLimit(1)
                Text([pc.host, version.map { "PC Companion \($0)" }, saved == nil ? nil : "Already paired"].compactMap { $0 }.joined(separator: " · "))
                    .font(.orbitFootnote.monospacedDigit())
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            if let saved {
                Button("Connect") { vm.selectPC(saved) }
                    .buttonStyle(MacHoverButtonStyle())
                    .help("Connect to \(saved.name)")
            } else {
                Button("Pair…") { Task { await vm.beginPairing(with: pc) } }
                    .buttonStyle(MacHoverButtonStyle(prominent: true))
                    .disabled(vm.isPairing)
                    .help("Shows a code on this PC (certificate \(MacPcsFormat.shortFingerprint(pc.fingerprint, groups: 2)))")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

// MARK: - Pairing sheet

private struct MacPcsPairingSheet: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.orbitPalette) private var palette
    var target: MacDiscoveredPC?
    @State private var pin = ""
    @FocusState private var pinFocused: Bool

    private var targetName: String { vm.pairingTarget?.name ?? target?.name ?? vm.currentPC?.name ?? "your PC" }
    private var targetHost: String? { (vm.pairingTarget ?? target).map { "\($0.host):\($0.securePort)" } }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            if vm.justPaired {
                success
            } else {
                TimelineView(.periodic(from: Date(), by: 1)) { context in
                    pairingBody(now: context.date)
                }
            }
        }
        .padding(24)
        .frame(width: 460)
        .background(MacAmbientBackground())
        .onExitCommand { vm.cancelPairing() }
        .onAppear { pinFocused = true }
        .onChange(of: vm.pairingExpiresAt) { _, value in if value != nil { pinFocused = true } }
        .onChange(of: pin) { _, newValue in
            let filtered = String(newValue.filter { $0.isASCII && $0.isNumber }.prefix(8))
            if filtered != newValue { pin = filtered }
        }
    }

    @ViewBuilder
    private var header: some View {
        if !vm.justPaired {
            VStack(alignment: .leading, spacing: 4) {
                Text("Pair with \(targetName)").font(.orbitTitle).foregroundStyle(palette.text1).lineLimit(1)
                Text("Type the 6-digit code shown on the PC, in Orbit PC Companion or its notification.")
                    .font(.orbitSubhead)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(targetHost ?? "")
            }
        }
    }

    // MARK: Pairing

    private func pairingBody(now: Date) -> some View {
        let expired = vm.pairingExpiresAt.map { $0 <= now } ?? false
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) {
                pinField(expired: expired)
                countdown(now: now)
            }
            if let status = statusText(now: now) {
                Text(status).font(.orbitFootnote).foregroundStyle(expired ? palette.warning : palette.text2)
            }
            if let error = vm.pairingError {
                MacNotice(title: "Pairing failed", message: error, icon: "exclamationmark.triangle.fill", tint: .orange)
            }
            actionRow(expired: expired)
        }
    }

    private func pinField(expired: Bool) -> some View {
        TextField("000000", text: $pin)
            .textFieldStyle(.plain)
            .font(.system(size: 36, weight: .semibold, design: .rounded).monospacedDigit())
            .tracking(6)
            .foregroundStyle(palette.text1)
            .multilineTextAlignment(.center)
            .focused($pinFocused)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(palette.surface1, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(pinFocused ? palette.accent : Color.clear, lineWidth: 1.5))
            .onSubmit { submit(expired: expired) }
            .disabled(vm.isPairing || vm.pairingExpiresAt == nil || expired)
            .accessibilityLabel("Pairing PIN")
    }

    @ViewBuilder
    private func countdown(now: Date) -> some View {
        if let expiresAt = vm.pairingExpiresAt {
            let remaining = max(0, expiresAt.timeIntervalSince(now))
            let fraction = vm.pairingLifetime > 0 ? remaining / vm.pairingLifetime : 0
            ZStack {
                MacRing(progress: fraction, lineWidth: 5, tint: remaining <= 15 ? palette.warning : palette.accent)
                    .frame(width: 64, height: 64)
                VStack(spacing: 0) {
                    Text("\(Int(remaining.rounded()))").orbitNumberFont(.inline).foregroundStyle(palette.text1)
                    Text("sec").font(.orbitFootnote).foregroundStyle(palette.text2)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(Int(remaining.rounded())) seconds remaining")
        } else {
            ZStack {
                MacRing(progress: nil, lineWidth: 5, tint: palette.accent)
                    .frame(width: 64, height: 64)
                if vm.isPairing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "hourglass").foregroundStyle(.secondary)
                }
            }
        }
    }

    private func statusText(now: Date) -> String? {
        if let expiresAt = vm.pairingExpiresAt {
            if expiresAt <= now { return "The code expired. Request a new one to try again." }
            return vm.isPairing ? "Checking the PIN with \(targetName)…" : nil
        }
        if vm.isPairing { return "Asking \(targetName) for a pairing code…" }
        return vm.pairingError == nil ? "Request a code to start pairing." : nil
    }

    private func canSubmit(expired: Bool) -> Bool {
        vm.pairingExpiresAt != nil && !expired && !vm.isPairing && pin.count >= 4
    }

    private func submit(expired: Bool) {
        guard canSubmit(expired: expired) else { return }
        Task { await vm.finishPairing(pin: pin) }
    }

    private func actionRow(expired: Bool) -> some View {
        HStack(spacing: 10) {
            Button("Cancel") { vm.cancelPairing() }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(MacHoverButtonStyle())
            Spacer()
            if (vm.pairingExpiresAt == nil || expired) && !vm.isPairing, let target = vm.pairingTarget ?? target {
                Button { pin = ""; Task { await vm.beginPairing(with: target) } } label: { Text("New code") }
                    .buttonStyle(MacHoverButtonStyle())
            }
            Button { submit(expired: expired) } label: {
                HStack(spacing: 6) {
                    if vm.isPairing && vm.pairingExpiresAt != nil { ProgressView().controlSize(.small) }
                    Text(vm.isPairing && vm.pairingExpiresAt != nil ? "Pairing…" : "Pair")
                }
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(MacHoverButtonStyle(prominent: true))
            .disabled(!canSubmit(expired: expired))
        }
    }

    // MARK: Success

    private var success: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 52, weight: .regular))
                .symbolRenderingMode(.palette)
                .foregroundStyle(palette.onPrimary, palette.primaryFill)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("\(vm.currentPC?.name ?? targetName) is paired").font(.orbitTitle).foregroundStyle(palette.text1)
                Text("Orbit connects by itself from now on. The pairing stays in your Keychain.")
                    .font(.orbitSubhead)
                    .foregroundStyle(palette.text2)
                    .multilineTextAlignment(.center)
            }
            Button("Done") { vm.cancelPairing() }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(MacHoverButtonStyle(prominent: true))
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}

// MARK: - Field

/// The bare text field inside a card.
private struct MacPcsPlainField: View {
    var title: String
    var placeholder: String
    @Binding var text: String
    var width: CGFloat? = nil
    var submit: () -> Void = {}
    @FocusState private var focused: Bool
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(.body.monospacedDigit())
            .foregroundStyle(palette.text1)
            .focused($focused)
            .padding(.horizontal, 10)
            .frame(width: width, height: 28)
            .background(palette.surface3, in: RoundedRectangle(cornerRadius: OrbitRadius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: OrbitRadius.control, style: .continuous).strokeBorder(palette.accent.opacity(focused ? 0.7 : 0), lineWidth: 1))
            .onSubmit(submit)
            .accessibilityLabel(title)
    }
}

/// The same field under its name, for the Wake-on-LAN and secondary address forms.
private struct MacPcsField: View {
    var title: String
    var placeholder: String
    @Binding var text: String
    var width: CGFloat? = nil
    var submit: () -> Void = {}
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.orbitFootnote).foregroundStyle(palette.text2)
            MacPcsPlainField(title: title, placeholder: placeholder, text: $text, submit: submit)
        }
        .frame(width: width)
    }
}

// MARK: - Helpers

private enum MacPcsFormat {
    /// Public discovery port of Orbit Agent (`/api/discover`), the default `probeManualHost` expects.
    static let defaultDiscoveryPort = 8765

    /// First `groups × 4` hex characters of a fingerprint, grouped for reading; "—" when none is stored.
    static func shortFingerprint(_ value: String, groups: Int = 4) -> String {
        let normalized = OrbitAPIClient.normalizedFingerprint(value)
        guard !normalized.isEmpty else { return "—" }
        let head = Array(normalized.prefix(max(1, groups) * 4))
        var parts: [String] = []
        var index = 0
        while index < head.count {
            let end = min(index + 4, head.count)
            parts.append(String(head[index..<end]))
            index = end
        }
        return parts.joined(separator: " ")
    }
}
