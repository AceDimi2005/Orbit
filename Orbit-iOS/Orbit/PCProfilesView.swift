import SwiftUI
import Security
import Network

struct SavedPC: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var name: String
    var address: String
    var agentPort = 8765
    var securePort = 8766
    var certificateFingerprint = ""
    var macAddress = ""
    var subnetMask = "255.255.255.0"
    var broadcastAddress = ""
    var wolPort = 9
    var autoCalcBroadcast = true
    var lastKnownIPv4: String? = nil
    /// Bonjour `.local` name of the agent, used to find the PC again if its IPv4 changes.
    var bonjourHost: String? = nil
    /// Seconds since 1970 of the last edit; newer copies win when devices sync through iCloud.
    var updatedAt: Double? = nil
    /// Extra Wake-on-LAN target (`host` or `host:port`), for example a router reachable over Tailscale.
    var wolRelay: String = ""
    /// Second address of the PC (its Tailscale IPv4 or MagicDNS name), used while `address` does not answer.
    /// Optional so profiles saved before it existed still decode. Never a Wake-on-LAN target.
    var secondaryAddress: String? = nil

    var syncIdentity: String { OrbitPCCloudSync.identity(fingerprint: certificateFingerprint, id: id) }
    /// `secondaryAddress` when it is a usable host different from `address`, else "".
    var secondaryHost: String { OrbitAddressRoute.cleanedSecondary(secondaryAddress ?? "", primary: address) }

    func syncedItem(token: String, selected: Bool) -> OrbitSyncedPCItem {
        OrbitSyncedPCItem(id: id, name: name, address: address, agentPort: agentPort, securePort: securePort,
                          certificateFingerprint: certificateFingerprint, macAddress: macAddress, subnetMask: subnetMask,
                          broadcastAddress: broadcastAddress, wolPort: wolPort, lastKnownIPv4: lastKnownIPv4 ?? "",
                          apiToken: token, isSelected: selected, bonjourHost: bonjourHost, autoCalcBroadcast: autoCalcBroadcast,
                          updatedAt: updatedAt, origin: "iPhone", wolRelay: wolRelay.isEmpty ? nil : wolRelay,
                          secondaryAddress: secondaryAddress?.isEmpty == false ? secondaryAddress : nil)
    }

    init(from item: OrbitSyncedPCItem) {
        id = item.id; name = item.name; address = item.address; agentPort = item.agentPort; securePort = item.securePort
        certificateFingerprint = item.certificateFingerprint; macAddress = item.macAddress; subnetMask = item.subnetMask
        broadcastAddress = item.broadcastAddress; wolPort = item.wolPort; autoCalcBroadcast = item.autoCalcBroadcast ?? true
        lastKnownIPv4 = item.lastKnownIPv4.isEmpty ? nil : item.lastKnownIPv4; bonjourHost = item.bonjourHost; updatedAt = item.updatedAt
        wolRelay = item.wolRelay ?? ""
        secondaryAddress = item.secondaryAddress?.isEmpty == false ? item.secondaryAddress : nil
    }

    init(name: String, address: String, agentPort: Int = 8765, securePort: Int = 8766, certificateFingerprint: String = "", macAddress: String = "",
         subnetMask: String = "255.255.255.0", broadcastAddress: String = "", wolPort: Int = 9, autoCalcBroadcast: Bool = true,
         lastKnownIPv4: String? = nil, bonjourHost: String? = nil) {
        self.name = name; self.address = address; self.agentPort = agentPort; self.securePort = securePort
        self.certificateFingerprint = certificateFingerprint; self.macAddress = macAddress; self.subnetMask = subnetMask
        self.broadcastAddress = broadcastAddress; self.wolPort = wolPort; self.autoCalcBroadcast = autoCalcBroadcast
        self.lastKnownIPv4 = lastKnownIPv4; self.bonjourHost = bonjourHost
    }
}

/// Publishes the saved PCs to iCloud (when Sync with iCloud is on) after every change.
///
/// Security review, Dec 2026: this no longer runs an always-on `_orbit-iphone._tcp` listener that handed the PCs and
/// their tokens to anyone on the network, no longer copies them into the App Group, and no longer writes the simulator
/// dump in /tmp. A local copy to an Apple TV or Mac now goes through `SendPCsToAppleTVView` (code-confirmed, encrypted).
final class OrbitAppleTVSyncBroadcaster: @unchecked Sendable {
    static let shared = OrbitAppleTVSyncBroadcaster()

    /// The saved PCs with their tokens, as another device imports them.
    static func currentItems() -> [OrbitSyncedPCItem] {
        let selectedID = UserDefaults.standard.string(forKey: "selectedPCID") ?? ""
        return PCProfileStore.load().map { $0.syncedItem(token: PCProfileStore.token($0.id), selected: $0.id == selectedID) }
    }

    /// `removing` lists the sync identities of PCs the user just deleted here, so other devices drop them too.
    func publishCurrentProfiles(removing: [String] = []) {
        // iCloud Key-Value Store: merged with what the Mac and Apple TV published, written only on change.
        OrbitPCCloudSync.publish(local: Self.currentItems(), removing: removing)
        // Older builds kept a copy with tokens in the App Group; nothing reads it any more.
        UserDefaults(suiteName: "group.com.dimitrie.orbit")?.removeObject(forKey: "orbit.syncedPCs.v1")
    }
}

/// Settings › PCs › Send PCs to Apple TV: the only time the iPhone advertises `_orbit-iphone._tcp`.
@MainActor
final class OrbitPCTransferModel: ObservableObject {
    @Published private(set) var receivers: [OrbitPCTransferSender.Receiver] = []
    @Published private(set) var status: String?
    @Published private(set) var statusIsError = false
    @Published private(set) var isSending = false
    private var sender: OrbitPCTransferSender?

    func start() {
        guard sender == nil else { return }
        let sender = OrbitPCTransferSender(serviceName: "Orbit") { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
        self.sender = sender
        sender.start()
    }

    func stop() {
        sender?.stop()
        sender = nil
        receivers = []
        isSending = false
    }

    func send(code: String) {
        guard let sender, !isSending else { return }
        isSending = true
        status = nil
        sender.send(code: code, items: OrbitAppleTVSyncBroadcaster.currentItems())
    }

    private func handle(_ event: OrbitPCTransferSender.Event) {
        switch event {
        case .listening: break
        case .waiting(let list): receivers = list
        case .sent(let name, let count):
            isSending = false
            statusIsError = false
            status = count == 1 ? String(localized: "Sent 1 PC to \(name).") : String(localized: "Sent \(count) PCs to \(name).")
            OrbitHaptics.success()
        case .codeDidNotMatch:
            isSending = false
            statusIsError = true
            status = String(localized: "That code doesn't match. Check the code on your Apple TV and type it again.")
            OrbitHaptics.warning()
        case .failed(let message):
            isSending = false
            statusIsError = true
            status = message
        }
    }
}

struct SendPCsToAppleTVView: View {
    @StateObject private var model = OrbitPCTransferModel()
    @State private var code = ""
    @FocusState private var codeFocused: Bool
    @Environment(\.orbitPalette) private var palette
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            Section {
                Text("On your Apple TV or Mac, open Orbit and choose Import from iPhone in Settings. It shows a 6-digit code: type it here. Your PCs and their access are sent encrypted, only to the device showing that code.")
                    .font(.orbitSubhead)
                    .foregroundStyle(palette.text2)
            }
            .orbitRow()

            Section {
                TextField(String(localized: "6-digit code"), text: $code)
                    .keyboardType(.numberPad)
                    .font(.system(.title2, design: .rounded).monospacedDigit().weight(.semibold))
                    .focused($codeFocused)
                    .disabled(model.isSending)
                    .onChange(of: code) { _, typed in
                        let digits = String(OrbitPCTransfer.normalizedCode(typed).prefix(OrbitPCTransfer.codeLength))
                        if digits != typed { code = digits; return }
                        if digits.count == OrbitPCTransfer.codeLength { model.send(code: digits) }
                    }
                    .accessibilityLabel(Text("Code shown on your Apple TV"))
            } header: {
                OrbitSettingsHeader(String(localized: "Code"))
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if model.isSending {
                        Text("Sending…")
                    } else if let status = model.status {
                        Text(status).foregroundStyle(model.statusIsError ? palette.danger : palette.text2)
                    }
                    Text(waitingText)
                }
            }
            .orbitRow()
        }
        .listStyle(.insetGrouped)
        .orbitListChrome()
        .navigationTitle("Send PCs to Apple TV")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            model.start()
            codeFocused = true
        }
        .onDisappear { model.stop() }
        .onChange(of: scenePhase) { _, phase in
            // Advertise only while this screen is in front of the user.
            if phase == .active { model.start() } else { model.stop() }
        }
        .onChange(of: model.isSending) { _, sending in
            if !sending { code = "" }
        }
    }

    private var waitingText: String {
        switch model.receivers.count {
        case 0: return String(localized: "Looking for an Apple TV or Mac on this Wi-Fi…")
        case 1: return String(localized: "\(model.receivers[0].name) is showing a code.")
        default: return String(localized: "\(model.receivers.map(\.name).joined(separator: ", ")) are showing codes.")
        }
    }
}

enum PCProfileStore {
    static func load() -> [SavedPC] {
        guard let data = UserDefaults.standard.data(forKey: "savedPCs.v1"), let profiles = try? JSONDecoder().decode([SavedPC].self, from: data) else { return [] }
        let cleaned = normalized(profiles)
        if cleaned != profiles, let data = try? JSONEncoder().encode(cleaned) { UserDefaults.standard.set(data, forKey: "savedPCs.v1") }
        return cleaned
    }

    /// Numeric addresses first, and one profile per PC: a `.local` Bonjour name becomes the
    /// fallback once an IPv4 is known, and duplicates created for the same agent (same
    /// certificate, or the same address without a certificate) collapse into the copy that
    /// still has a token. Tokens of dropped copies move to the survivor.
    static func normalized(_ profiles: [SavedPC]) -> [SavedPC] {
        var result: [SavedPC] = []
        for var profile in profiles {
            let resolved = OrbitPCCloudSync.normalizedAddress(address: profile.address, lastKnownIPv4: profile.lastKnownIPv4 ?? "", bonjourHost: profile.bonjourHost)
            profile.address = resolved.address
            profile.bonjourHost = resolved.bonjourHost
            let fingerprint = OrbitPCCloudSync.normalizedFingerprint(profile.certificateFingerprint)
            let addresses = Set([profile.address, profile.lastKnownIPv4 ?? "", profile.bonjourHost ?? ""].filter { !$0.isEmpty })
            let twin = result.firstIndex { other in
                let otherFingerprint = OrbitPCCloudSync.normalizedFingerprint(other.certificateFingerprint)
                if !fingerprint.isEmpty, !otherFingerprint.isEmpty { return fingerprint == otherFingerprint }
                let otherAddresses = Set([other.address, other.lastKnownIPv4 ?? "", other.bonjourHost ?? ""].filter { !$0.isEmpty })
                return other.agentPort == profile.agentPort && !addresses.isDisjoint(with: otherAddresses)
            }
            guard let index = twin else { result.append(profile); continue }
            let existing = result[index]
            let existingToken = token(existing.id), newToken = token(profile.id)
            // Keep the copy with a token, else the one with a certificate, else the older entry.
            let keepNew = (existingToken.isEmpty && !newToken.isEmpty)
                || (existingToken.isEmpty == newToken.isEmpty && OrbitPCCloudSync.normalizedFingerprint(existing.certificateFingerprint).isEmpty && !fingerprint.isEmpty)
            var survivor = keepNew ? profile : existing
            let dropped = keepNew ? existing : profile
            if token(survivor.id).isEmpty, !token(dropped.id).isEmpty { saveToken(token(dropped.id), for: survivor.id, publish: false) }
            if OrbitPCCloudSync.normalizedFingerprint(survivor.certificateFingerprint).isEmpty { survivor.certificateFingerprint = dropped.certificateFingerprint }
            if survivor.macAddress.isEmpty { survivor.macAddress = dropped.macAddress }
            if survivor.bonjourHost == nil { survivor.bonjourHost = dropped.bonjourHost }
            if survivor.lastKnownIPv4 == nil { survivor.lastKnownIPv4 = dropped.lastKnownIPv4 }
            if survivor.secondaryAddress == nil { survivor.secondaryAddress = dropped.secondaryAddress }
            if survivor.name == "My PC", dropped.name != "My PC" { survivor.name = dropped.name }
            if UserDefaults.standard.string(forKey: "selectedPCID") == dropped.id { UserDefaults.standard.set(survivor.id, forKey: "selectedPCID") }
            result[index] = survivor
        }
        return result
    }
    static func save(_ profiles: [SavedPC]) {
        if let data = try? JSONEncoder().encode(profiles) { UserDefaults.standard.set(data, forKey: "savedPCs.v1") }
        OrbitAppleTVSyncBroadcaster.shared.publishCurrentProfiles()
    }
    private static func query(_ id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "OrbitSavedPC", kSecAttrAccount as String: id]
    }
    static func token(_ id: String) -> String {
        var query = query(id); query[kSecReturnData as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
    static func saveToken(_ value: String, for id: String, publish: Bool = true) {
        let query = query(id), data = Data(value.utf8)
        if SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecItemNotFound {
            var item = query; item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(item as CFDictionary, nil)
        }
        if publish { OrbitAppleTVSyncBroadcaster.shared.publishCurrentProfiles() }
    }
    static func removeToken(_ id: String) {
        SecItemDelete(query(id) as CFDictionary)
        OrbitAppleTVSyncBroadcaster.shared.publishCurrentProfiles()
    }
}

@MainActor
extension OrbitViewModel {
    func acceptPairing(_ credentials: PCPairingCredentials, discoveredHost: String, bonjourHost: String = "") throws {
        let fingerprint = OrbitAPIClient.normalizedFingerprint(credentials.certificateFingerprint)
        guard OrbitAPIClient.validFingerprint(fingerprint), !discoveredHost.isEmpty else { throw OrbitError(message: "Invalid PC pairing response.") }
        // Store the plain IPv4 address. The agent reports the adapter address the phone
        // actually connected through, which beats a `.local` name for Wake-on-LAN and VPNs.
        var profile = savedPCs.first(where: { OrbitAPIClient.normalizedFingerprint($0.certificateFingerprint) == fingerprint }) ?? SavedPC(name: credentials.hostname, address: discoveredHost)
        let address = [credentials.ipAddress, discoveredHost, profile.lastKnownIPv4 ?? ""].first { IPv4Address($0) != nil } ?? discoveredHost
        profile.name = credentials.hostname; profile.address = address
        profile.updatedAt = Date().timeIntervalSince1970
        let fallbackName = bonjourHost.isEmpty ? (discoveredHost.hasSuffix(".local") ? discoveredHost : "") : bonjourHost
        if !fallbackName.isEmpty { profile.bonjourHost = fallbackName }
        profile.agentPort = credentials.agentPort; profile.securePort = credentials.securePort
        profile.certificateFingerprint = fingerprint; profile.macAddress = credentials.macAddress
        profile.subnetMask = credentials.subnetMask; profile.broadcastAddress = credentials.broadcastAddress
        profile.lastKnownIPv4 = credentials.ipAddress
        profile.autoCalcBroadcast = true
        guard savedPCs.contains(where: { $0.id == profile.id }) || canAddNewPC else { throw OrbitProPCLimitError() }
        savePC(profile, token: credentials.apiToken)
        widgetToken = credentials.widgetToken
        do {
            try OrbitWidgetConnectionStore.save(
                id: profile.id,
                name: profile.name,
                host: profile.address,
                port: profile.securePort,
                readOnlyToken: credentials.widgetToken,
                certificateSHA256: fingerprint,
                controlToken: credentials.apiToken,
                macAddress: profile.macAddress,
                broadcastAddress: profile.broadcastAddress,
                subnetMask: profile.subnetMask,
                wolPort: profile.wolPort,
                lastKnownIPv4: profile.lastKnownIPv4
            )
            try OrbitWidgetConnectionStore.setDefault(id: profile.id)
        } catch { widgetSetupError = error.localizedDescription }
    }
    /// Applies what the Mac and Apple TV published to iCloud: new PCs appear with their token,
    /// newer edits replace older local copies, and PCs removed elsewhere disappear. Returns the
    /// number of profiles that changed.
    @discardableResult
    func importCloudProfiles() -> Int {
        guard !isDemoMode || savedPCs.isEmpty else { return 0 }
        let removed = OrbitPCCloudSync.removed()
        var changed = 0
        var profiles = savedPCs
        var cloudSelected: String?
        for item in OrbitPCCloudSync.importableItems() {
            let key = OrbitPCCloudSync.identity(of: item)
            if item.isSelected { cloudSelected = item.id }
            if let index = profiles.firstIndex(where: { $0.syncIdentity == key }) {
                let local = profiles[index]
                guard (item.updatedAt ?? 0) > (local.updatedAt ?? 0) else { continue }
                var updated = SavedPC(from: item)
                updated.id = local.id
                if OrbitPCCloudSync.normalizedFingerprint(updated.certificateFingerprint).isEmpty { updated.certificateFingerprint = local.certificateFingerprint }
                if updated.macAddress.isEmpty { updated.macAddress = local.macAddress }
                if !item.apiToken.isEmpty { PCProfileStore.saveToken(item.apiToken, for: local.id, publish: false) }
                guard updated != local else { continue }
                profiles[index] = updated
                changed += 1
            } else {
                guard !item.apiToken.isEmpty, !item.address.isEmpty else { continue }
                guard OrbitProEntitlement.canAddPC(existingCount: profiles.count, isUnlocked: OrbitProStore.shared.isProUnlocked) else { continue }
                let profile = SavedPC(from: item)
                PCProfileStore.saveToken(item.apiToken, for: profile.id, publish: false)
                profiles.append(profile)
                changed += 1
            }
        }
        for profile in profiles where (removed[profile.syncIdentity] ?? 0) > (profile.updatedAt ?? 0) {
            profiles.removeAll { $0.id == profile.id }
            PCProfileStore.removeToken(profile.id)
            try? OrbitWidgetConnectionStore.remove(id: profile.id)
            changed += 1
        }
        guard changed > 0 else { return 0 }
        savedPCs = PCProfileStore.normalized(profiles)
        PCProfileStore.save(savedPCs)
        if let current = savedPCs.first(where: { $0.id == selectedPCID }) {
            if current.address != cleanHost() || current.agentPort != agentPort || current.securePort != securePort { selectPC(current, persistCurrent: false) }
        } else if let next = savedPCs.first(where: { $0.id == cloudSelected }) ?? savedPCs.first {
            selectPC(next, persistCurrent: false)
        }
        statusLog = "Synced \(changed) PC\(changed == 1 ? "" : "s") from iCloud"
        return changed
    }
    var selectedPCStorageKey: String {
        if let profile = savedPCs.first(where: { $0.id == selectedPCID && $0.address == cleanHost() && $0.agentPort == agentPort }) { return profile.id }
        return "\(cleanHost().lowercased()):\(agentPort)"
    }
    var selectedPCName: String { savedPCs.first(where: { $0.id == selectedPCID })?.name ?? metrics.hostname }
    var hasSecureConnection: Bool { OrbitAPIClient.validFingerprint(certificateFingerprint) }
    /// Pinned client for the selected PC, on its LAN address or, while that does not answer, its secondary address.
    func companionClient() throws -> OrbitAPIClient {
        guard !isDemoMode else { throw OrbitError(message: "Connect a real PC to use Files, clipboard, mixer and session history.") }
        return try OrbitAPIClient(host: connectionHost(), port: securePort, token: apiToken, fingerprint: certificateFingerprint)
    }
    /// Lets streams reach PC Companion for the DualSense (`MoonlightStreamController.companionClient`).
    func connectStreamsToCompanion() {
        MoonlightStreamController.shared.companionClient = { [weak self] pcID in
            guard let self, !self.isDemoMode, let pc = self.savedPCs.first(where: { $0.id == pcID }) else { return nil }
            if pcID == self.selectedPCID { return try? self.companionClient() }
            return try? OrbitAPIClient(host: pc.address, port: pc.securePort, token: PCProfileStore.token(pc.id), fingerprint: pc.certificateFingerprint)
        }
    }
    /// Free users can keep one PC; Orbit Pro removes the limit. Only PCs that were paired or tested (they have a
    /// certificate) count: an unfinished entry left by older versions never takes the free PC.
    var canAddNewPC: Bool {
        OrbitProEntitlement.canAddPC(existingCount: countedPCs, isUnlocked: OrbitProStore.shared.isProUnlocked)
    }
    var countedPCs: Int { savedPCs.filter { OrbitAPIClient.validFingerprint($0.certificateFingerprint) }.count }

    @discardableResult
    func savePC(_ profile: SavedPC, token: String, select: Bool = true) -> Bool {
        guard savedPCs.contains(where: { $0.id == profile.id }) || canAddNewPC else {
            statusLog = OrbitProPCLimitError().errorDescription ?? ""
            return false
        }
        if select { persistSelectedPC() }
        var profile = profile
        profile.address = profile.address.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.certificateFingerprint = OrbitAPIClient.normalizedFingerprint(profile.certificateFingerprint)
        let secondary = profile.secondaryAddress?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        profile.secondaryAddress = secondary.isEmpty ? nil : secondary
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if let previous = savedPCs.first(where: { $0.id == profile.id }), previous != profile { profile.updatedAt = Date().timeIntervalSince1970 }
        if profile.updatedAt == nil { profile.updatedAt = Date().timeIntervalSince1970 }
        PCProfileStore.saveToken(cleanToken, for: profile.id, publish: false)
        if let index = savedPCs.firstIndex(where: { $0.id == profile.id }) { savedPCs[index] = profile } else { savedPCs.append(profile) }
        PCProfileStore.save(savedPCs)
        OrbitWidgetConnectionStore.syncPowerProfile(
            id: profile.id,
            name: profile.name,
            host: profile.address,
            port: profile.securePort,
            certificateSHA256: profile.certificateFingerprint,
            controlToken: cleanToken,
            macAddress: profile.macAddress,
            broadcastAddress: profile.broadcastAddress,
            subnetMask: profile.subnetMask,
            wolPort: profile.wolPort,
            lastKnownIPv4: profile.lastKnownIPv4,
            secondaryHost: profile.secondaryHost
        )
        if select { selectPC(profile, persistCurrent: false) }
        OrbitWatchBridge.shared.pushStateToWatch(force: true)
        return true
    }
    func persistSelectedPC() {
        guard let index = savedPCs.firstIndex(where: { $0.id == selectedPCID && $0.address == cleanHost() && $0.agentPort == agentPort }) else { return }
        savedPCs[index].macAddress = pcMAC; savedPCs[index].subnetMask = subnetMask
        savedPCs[index].broadcastAddress = wolTargetIP; savedPCs[index].wolPort = wolPort
        savedPCs[index].autoCalcBroadcast = autoCalcBroadcast
        savedPCs[index].lastKnownIPv4 = lastKnownPCIPv4
        savedPCs[index].securePort = securePort; savedPCs[index].certificateFingerprint = certificateFingerprint
        savedPCs[index].updatedAt = Date().timeIntervalSince1970
        PCProfileStore.saveToken(apiToken, for: savedPCs[index].id, publish: false)
        PCProfileStore.save(savedPCs)
        let p = savedPCs[index]
        OrbitWidgetConnectionStore.syncPowerProfile(
            id: p.id,
            name: p.name,
            host: p.address,
            port: p.securePort,
            certificateSHA256: p.certificateFingerprint,
            controlToken: apiToken,
            macAddress: p.macAddress,
            broadcastAddress: p.broadcastAddress,
            subnetMask: p.subnetMask,
            wolPort: p.wolPort,
            lastKnownIPv4: p.lastKnownIPv4,
            secondaryHost: p.secondaryHost
        )
    }
    func saveCurrentConnection() {
        guard isConfigured, !isDemoMode else { return }
        let host = cleanHost()
        let fingerprint = OrbitAPIClient.normalizedFingerprint(certificateFingerprint)
        var profile = savedPCs.first(where: { $0.id == selectedPCID })
            ?? savedPCs.first(where: { !fingerprint.isEmpty && OrbitAPIClient.normalizedFingerprint($0.certificateFingerprint) == fingerprint })
            ?? savedPCs.first(where: { $0.agentPort == agentPort && ($0.address == host || $0.lastKnownIPv4 == host || $0.bonjourHost == host) })
            ?? SavedPC(name: metrics.isOnline && !metrics.hostname.isEmpty ? metrics.hostname : "PC \(host)", address: host)
        profile.address = cleanHost(); profile.agentPort = agentPort; profile.securePort = securePort
        profile.certificateFingerprint = certificateFingerprint
        profile.macAddress = pcMAC; profile.subnetMask = subnetMask; profile.broadcastAddress = wolTargetIP
        profile.wolPort = wolPort; profile.autoCalcBroadcast = autoCalcBroadcast
        profile.lastKnownIPv4 = lastKnownPCIPv4
        savePC(profile, token: apiToken, select: false)
        selectedPCID = profile.id; UserDefaults.standard.set(profile.id, forKey: "selectedPCID")
    }
    func selectPC(_ profile: SavedPC, persistCurrent: Bool = true) {
        if persistCurrent { persistSelectedPC() }
        isDemoMode = false
        selectedPCID = profile.id
        UserDefaults.standard.set(profile.id, forKey: "selectedPCID")
        pcIP = profile.address; agentPort = profile.agentPort
        apiToken = PCProfileStore.token(profile.id)
        securePort = profile.securePort; certificateFingerprint = profile.certificateFingerprint
        pcMAC = profile.macAddress; subnetMask = profile.subnetMask
        wolTargetIP = profile.broadcastAddress; wolPort = profile.wolPort; autoCalcBroadcast = profile.autoCalcBroadcast
        lastKnownPCIPv4 = profile.lastKnownIPv4 ?? ""
        resetConnection()
        OrbitWatchBridge.shared.pushStateToWatch(force: true)
        try? OrbitWidgetConnectionStore.setDefault(id: profile.id)
        Task { await connect() }
    }
    func removePC(_ profile: SavedPC) {
        OrbitPushRegistrar.shared.forget(profile)
        try? OrbitWidgetConnectionStore.remove(id: profile.id)
        // Its cached buttons (titles, links, typed text) go too; the Buttons widget and control redraw.
        OrbitDeckCache.remove(pcID: profile.id)
        OrbitDeckSurfaces.reload()
        PCProfileStore.removeToken(profile.id)
        savedPCs.removeAll { $0.id == profile.id }; PCProfileStore.save(savedPCs)
        OrbitAppleTVSyncBroadcaster.shared.publishCurrentProfiles(removing: [profile.syncIdentity])
        if selectedPCID == profile.id {
            selectedPCID = ""; UserDefaults.standard.removeObject(forKey: "selectedPCID")
            pcIP = ""; apiToken = ""; certificateFingerprint = ""; pcMAC = ""; wolTargetIP = ""
            if let next = savedPCs.first { selectPC(next) }
        }
    }
}

// The PCs list and each PC's connection page are in Settings › PCs (Orbit/Settings/SettingsView.swift and
// PCDetailSettingsView.swift).
