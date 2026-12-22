import MoonlightCore
import SwiftUI

/// Settings (§6.3), in the tvOS Settings style: PCs (each PC's page with Sunshine pairing and its Secondary IP, import
/// from iPhone, add a PC by Bonjour or by address with the 6-digit code, iCloud sync), Streaming (Stream quality),
/// and Orbit (Orbit Pro, demo mode, About with the acknowledgements).
struct TVSettingsTab: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    @EnvironmentObject var router: TVRouter
    @EnvironmentObject var sunshine: MoonlightHostCoordinator
    @ObservedObject private var streamSettings = MoonlightStreamSettingsStore.shared
    @ObservedObject private var store = OrbitProStore.shared
    @Environment(\.orbitPalette) private var palette
    @State private var path: [TVSettingsRoute] = []
    @State private var showsProPaywall = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                pcsSection
                Section {
                    Button { router.showsStreamSettings = true } label: {
                        TVSettingsRow(title: "Stream quality", value: streamSummary)
                    }
                } header: {
                    Text("Streaming")
                } footer: {
                    Text("For streams to this Apple TV. Game controllers paired with it work in every game.")
                }
                Section("Orbit") {
                    Button { showsProPaywall = true } label: {
                        TVSettingsRow(title: "Orbit Pro", value: store.isProUnlocked ? "Active" : nil)
                    }
                    Toggle("Demo mode", isOn: Binding(get: { vm.isDemoMode }, set: { vm.setDemoMode($0) }))
                    NavigationLink(value: TVSettingsRoute.about) {
                        TVSettingsRow(title: "About Orbit", value: TVAboutPage.version)
                    }
                }
            }
            .frame(maxWidth: 1300)
            .frame(maxWidth: .infinity)
            .navigationDestination(for: TVSettingsRoute.self) { route in
                switch route {
                case let .pc(id): TVPCDetailPage(pcID: id, path: $path)
                case .addPC: TVAddPCPage()
                case .importFromiPhone: TVImportFromiPhonePage()
                case let .secondaryIP(id):
                    if let pc = vm.savedPCs.first(where: { $0.id == id }) { TVSecondaryIPEditor(pc: pc) }
                case .about: TVAboutPage()
                }
            }
        }
        .fullScreenCover(isPresented: $showsProPaywall) {
            OrbitProUnlockView(accent: palette.accent) { showsProPaywall = false }
        }
        // A PC was just paired from Add a PC: back to the list.
        .onChange(of: vm.savedPCs.count) { _, _ in path.removeAll { $0 == .addPC } }
    }

    private var pcsSection: some View {
        Section {
            ForEach(vm.savedPCs) { pc in
                NavigationLink(value: TVSettingsRoute.pc(pc.id)) {
                    HStack(spacing: 24) {
                        Image(systemName: "desktopcomputer")
                            .foregroundStyle(palette.text2)
                            .frame(width: 56)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(pc.name).lineLimit(1)
                            Text(pcStatus(pc)).font(.callout).foregroundStyle(palette.text2).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if vm.selectedPCID == pc.id && !vm.isDemoMode {
                            Image(systemName: "checkmark").foregroundStyle(palette.accentText)
                        }
                    }
                }
            }
            NavigationLink(value: TVSettingsRoute.importFromiPhone) {
                TVSettingsRow(title: "Import from iPhone",
                              subtitle: vm.iPhoneSyncStatusMessage ?? "Copies the PCs paired in Orbit on your iPhone. This Apple TV shows a code to type on the iPhone.")
            }
            NavigationLink(value: TVSettingsRoute.addPC) {
                TVSettingsRow(title: "Add a PC", subtitle: "Find it on this network, or enter its address. The PC shows a 6-digit code.")
            }
            // Saved PCs follow the user's other devices through iCloud; off keeps them on this Apple TV only.
            Toggle("Sync with iCloud", isOn: Binding(get: { vm.isCloudSyncOn }, set: { _ in vm.setCloudSync(!vm.isCloudSyncOn) }))
        } header: {
            Text("PCs")
        }
    }

    private func pcStatus(_ pc: TVSavedPC) -> String {
        guard vm.selectedPCID == pc.id, !vm.isDemoMode else { return pc.address }
        if vm.metrics.isOnline { return vm.usingSecondaryAddress ? "Online · remote via \(pc.secondaryHost)" : "Online · \(pc.address)" }
        return "Offline · \(pc.address)"
    }

    private var streamSummary: String {
        let settings = streamSettings.settings
        let size = settings.pixelSize(hostSupportsHEVC: sunshine.hostSupportsHEVC)
        var parts = [size.shortTitle, "\(settings.frameRate) fps"]
        if settings.requestsHDR { parts.append("HDR") }
        return parts.joined(separator: " · ")
    }
}

enum TVSettingsRoute: Hashable {
    case pc(String)
    case addPC
    case importFromiPhone
    case secondaryIP(String)
    case about
}

/// Where Settings › Import from iPhone stands.
enum TVPCTransferState: Equatable {
    case idle, searching, interrupted
    case code(String)
    case done(String)
    case failed(String)
}

/// Settings › Import from iPhone: finds the iPhone's "Send PCs to Apple TV" screen and shows the 6-digit code to type
/// there. The PCs arrive encrypted with a key only this Apple TV and that iPhone know (`OrbitLocalPCTransfer.swift`).
struct TVImportFromiPhonePage: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        VStack(spacing: 40) {
            Image(systemName: "iphone.and.arrow.forward")
                .font(.system(size: 80, weight: .medium))
                .foregroundStyle(palette.text2)
            switch vm.pcTransferState {
            case .code(let code):
                Text("Type this code on your iPhone")
                    .font(.title3)
                Text(String(code.prefix(3)) + " " + String(code.suffix(3)))
                    .font(.system(size: 120, weight: .bold, design: .rounded).monospacedDigit())
                    .accessibilityLabel(Text(code.map(String.init).joined(separator: " ")))
            case .done(let message):
                Text(message).font(.title3)
            case .failed(let message):
                Text(message).font(.title3).foregroundStyle(palette.danger)
                Button("Try Again") { vm.startPCTransfer() }
            case .interrupted:
                ProgressView()
                Text("Your iPhone stopped sending. Open Send PCs to Apple TV on it again.")
                    .font(.title3)
            case .idle, .searching:
                ProgressView()
                Text("On your iPhone, open Orbit › Settings › Send PCs to Apple TV.")
                    .font(.title3)
            }
            Text("Keep both on the same Wi-Fi. Your PCs travel encrypted, only to the device showing the code.")
                .font(.callout)
                .foregroundStyle(palette.text2)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 1100)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Import from iPhone")
        .onAppear {
            vm.startPCTransfer()
            Task { await vm.syncFromiPhone(silent: true) }
        }
        .onDisappear { vm.stopPCTransfer() }
    }
}

/// A Settings row: the title, an optional line under it and a value on the right.
struct TVSettingsRow: View {
    var title: String
    var subtitle: String? = nil
    var value: String? = nil
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).lineLimit(2)
                if let subtitle {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(palette.text2)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 16)
            if let value {
                Text(value).foregroundStyle(palette.text2).lineLimit(1)
            }
        }
    }
}

// MARK: - One PC

/// Everything about one saved PC: use it, wake it, its addresses, Sunshine pairing for streams, and Remove.
struct TVPCDetailPage: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    @EnvironmentObject var router: TVRouter
    @EnvironmentObject var sunshine: MoonlightHostCoordinator
    @EnvironmentObject var library: OrbitGameLibraryController
    let pcID: String
    @Binding var path: [TVSettingsRoute]
    @Environment(\.orbitPalette) private var palette
    @State private var confirmRemove = false
    @State private var confirmForget = false

    private var pc: TVSavedPC? { vm.savedPCs.first { $0.id == pcID } }
    private var isCurrent: Bool { vm.selectedPCID == pcID && !vm.isDemoMode }

    var body: some View {
        if let pc {
            List {
                Section {
                    LabeledContent("Address", value: "\(pc.address):\(String(pc.securePort))")
                    LabeledContent("Secondary IP", value: pc.secondaryHost.isEmpty ? "None" : pc.secondaryHost)
                    LabeledContent("Wake-on-LAN", value: pc.macAddress.isEmpty ? "No MAC address yet" : pc.macAddress)
                    LabeledContent("Connection", value: pc.certificateFingerprint.isEmpty ? "Not encrypted" : "Encrypted, certificate pinned")
                    if !isCurrent {
                        Button("Use this PC") { vm.selectPC(pc) }
                    }
                    Button("Wake \(pc.name)") {
                        vm.selectPC(pc)
                        Task { await vm.wakePC(); router.show(vm.statusBanner) }
                    }
                    NavigationLink(value: TVSettingsRoute.secondaryIP(pc.id)) {
                        TVSettingsRow(title: "Secondary IP", subtitle: "A Tailscale or other remote address, used away from home or when the main one doesn't answer.")
                    }
                } header: {
                    Text(isCurrent ? (vm.metrics.isOnline ? "Online" : "Offline") : "Saved PC")
                }

                if isCurrent {
                    Section {
                        LabeledContent("Sunshine", value: sunshine.statusText)
                        if sunshine.isPaired {
                            Button("Check again") { Task { await sunshine.refresh() } }
                            if sunshine.isBusy, let running = sunshine.runningAppTitle {
                                Button("Quit \(running) in Sunshine") { Task { await sunshine.quitRunningApp() } }
                            }
                            Button("Forget pairing", role: .destructive) { confirmForget = true }
                        } else {
                            Button("Pair with Sunshine") { router.showsPairing = true }
                                .disabled(!sunshine.reachable || !vm.metrics.isOnline)
                        }
                        if library.support == .supported, vm.metrics.isOnline {
                            Button(library.isRescanning ? "Scanning for games…" : "Scan for games again") {
                                Task { await library.refresh({ try vm.client() }, rescan: true) }
                            }
                            .disabled(library.isLoading)
                        }
                    } header: {
                        Text("Streaming")
                    } footer: {
                        Text(sunshine.summary(pcName: pc.name))
                    }
                }

                Section {
                    Button("Remove \(pc.name)", role: .destructive) { confirmRemove = true }
                }
            }
            .navigationTitle(pc.name)
            .frame(maxWidth: 1300)
            .confirmationDialog("Remove \(pc.name)?", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    vm.deletePC(pc)
                    path.removeAll()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("It disappears from Orbit on your other devices too while iCloud sync is on. Pair it again to use it.")
            }
            .confirmationDialog("Forget the Sunshine pairing?", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("Forget", role: .destructive) { sunshine.forgetPairing() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This Apple TV can stream again after pairing once more.")
            }
        } else {
            TVEmptyState(symbol: "desktopcomputer", title: "This PC was removed", message: "Pick another PC in Settings.")
        }
    }
}

// MARK: - Add a PC

/// Bonjour discovery and pairing by address, both with the 6-digit code the PC shows (SRP-6a; no token is typed).
struct TVAddPCPage: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    @Environment(\.orbitPalette) private var palette
    @State private var manualHost = ""
    @State private var manualPort = "8765"
    @State private var showIPAlert = false
    @State private var showPortAlert = false
    @State private var showPINAlert = false

    var body: some View {
        List {
            if let error = vm.pairingErrorMessage {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(palette.danger)
                }
            }

            if let target = vm.activePairingTarget {
                Section {
                    Button { showPINAlert = true } label: {
                        TVSettingsRow(title: "Code", value: vm.pairingPIN.isEmpty ? "Enter" : vm.pairingPIN)
                    }
                    Button(vm.isPairingInProgress ? "Checking the code…" : "Pair \(target.name)") {
                        Task { await vm.finishPINPairing() }
                    }
                    .disabled(vm.isPairingInProgress || vm.pairingPIN.trimmingCharacters(in: .whitespaces).count < 4)
                } header: {
                    Text("Code shown on \(target.name)")
                }
            }

            Section {
                if vm.discoveredPCs.isEmpty {
                    Button { vm.startDiscovery() } label: {
                        HStack(spacing: 24) {
                            if vm.isScanningNetwork { ProgressView() }
                            Text(vm.isScanningNetwork ? "Looking for PCs running Orbit PC Companion…" : "Look again")
                        }
                    }
                } else {
                    ForEach(vm.discoveredPCs) { pc in
                        Button {
                            Task {
                                await vm.beginPINPairing(with: pc)
                                if vm.activePairingTarget != nil { showPINAlert = true }
                            }
                        } label: {
                            TVSettingsRow(title: pc.name, subtitle: "\(pc.host) · PC Companion \(pc.agentVersion)", value: "Pair")
                        }
                    }
                    Button("Look again") { vm.startDiscovery() }
                }
            } header: {
                Text("On this network")
            }

            Section {
                Button { showIPAlert = true } label: {
                    TVSettingsRow(title: "Address", value: manualHost.isEmpty ? "Enter" : manualHost)
                }
                Button { showPortAlert = true } label: {
                    TVSettingsRow(title: "Port", value: manualPort.isEmpty ? "8765" : manualPort)
                }
                Button(vm.isProbingManualHost ? "Connecting…" : "Connect") { probe() }
                    .disabled(vm.isProbingManualHost)
            } header: {
                Text("By address")
            } footer: {
                Text("The address is in the Orbit PC Companion menu on the PC (for example 192.168.1.50).")
            }
        }
        .navigationTitle("Add a PC")
        .frame(maxWidth: 1300)
        .onAppear { vm.startDiscovery() }
        .onDisappear { vm.stopDiscovery() }
        .alert("PC address", isPresented: $showIPAlert) {
            TextField("192.168.1.50", text: $manualHost)
            Button("Connect") { probe() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The local IPv4 address shown in the Orbit PC Companion on your Windows PC.")
        }
        .alert("Port", isPresented: $showPortAlert) {
            TextField("8765", text: $manualPort)
            Button("Done") {}
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Orbit PC Companion uses 8765 unless you changed it.")
        }
        .alert("Pairing code", isPresented: $showPINAlert) {
            TextField("6-digit code", text: $vm.pairingPIN)
            Button("Pair") { Task { await vm.finishPINPairing() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Enter the 6-digit code shown on \(vm.activePairingTarget?.name ?? "your PC").")
        }
    }

    private func probe() {
        guard !manualHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { showIPAlert = true; return }
        let port = Int(manualPort) ?? 8765
        Task {
            await vm.probeManualHost(manualHost, discoveryPort: port)
            if vm.activePairingTarget != nil { showPINAlert = true }
        }
    }
}

// MARK: - Secondary IP

/// The PC's Secondary IP on Apple TV: its Tailscale or other remote address, used for everything except Wake-on-LAN
/// while the main address doesn't answer. Saved like any edit, so it syncs to iPhone and Mac.
struct TVSecondaryIPEditor: View {
    @EnvironmentObject var vm: OrbitTVViewModel
    let pc: TVSavedPC
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitPalette) private var palette
    @State private var text = ""

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var valid: Bool { trimmed.isEmpty || OrbitAddressRoute.isBareHost(trimmed) }
    /// A Tailscale address the PC reported, offered with one click while nothing is entered.
    private var suggestion: String? {
        guard vm.currentPC?.id == pc.id, trimmed.isEmpty else { return nil }
        return vm.reportedTailscaleAddresses.first { $0 != pc.address }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            Text("Main address \(pc.address)\(vm.currentPC?.id == pc.id && vm.usingSecondaryAddress ? " · using the secondary IP now" : "")")
                .font(.callout)
                .foregroundStyle(palette.text2)
            TextField("100.101.102.103 or gaming-pc.tail1234.ts.net", text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(.headline, design: .monospaced))
            Text("Your PC's Tailscale or other remote address. Orbit uses it away from home or when the main address doesn't answer, for everything including streaming, and fills in the Tailscale address by itself when the PC has one. Wake-on-LAN always uses the local network.")
                .font(.callout)
                .foregroundStyle(palette.text2)
                .fixedSize(horizontal: false, vertical: true)
            if !valid {
                Text("Enter only a host name or an IPv4 address, without https:// or a port.")
                    .font(.callout)
                    .foregroundStyle(palette.danger)
            }
            HStack(spacing: 32) {
                if let suggestion {
                    Button("Use \(suggestion) (Tailscale)") { text = suggestion }
                        .buttonStyle(.bordered)
                }
                Button("Save") {
                    vm.setSecondaryAddress(trimmed, for: pc.id)
                    dismiss()
                }
                .tvPrimaryButton()
                .disabled(!valid)
                if !(pc.secondaryAddress ?? "").isEmpty {
                    Button("Remove", role: .destructive) {
                        vm.setSecondaryAddress("", for: pc.id)
                        dismiss()
                    }
                    .buttonStyle(.bordered)
                }
            }
            .focusSection()
        }
        .frame(maxWidth: 1300, alignment: .leading)
        .navigationTitle("Secondary IP")
        .onAppear { text = pc.secondaryAddress ?? "" }
    }
}

// MARK: - About

struct TVAboutPage: View {
    @Environment(\.orbitPalette) private var palette
    @State private var showsAcknowledgements = false

    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        VStack(spacing: 32) {
            Image(systemName: "circle.circle")
                .font(.system(size: 96, weight: .light))
                .foregroundStyle(palette.accent)
            Text("Orbit \(Self.version)")
                .font(.title3.bold())
                .foregroundStyle(palette.text1)
            Text("Your Windows PC on the big screen: stream its games, see how it's doing, and control its sound and power from the couch. Works with Orbit PC Companion on the PC.")
                .font(.callout)
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 1100)
                .fixedSize(horizontal: false, vertical: true)
            Button("Acknowledgements and licenses") { showsAcknowledgements = true }
                .buttonStyle(.bordered)
        }
        .navigationTitle("About Orbit")
        .fullScreenCover(isPresented: $showsAcknowledgements) {
            OrbitAcknowledgementsView(accent: palette.accent) { showsAcknowledgements = false }
        }
    }
}
