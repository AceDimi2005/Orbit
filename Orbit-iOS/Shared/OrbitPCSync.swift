import Foundation
import Network
import Security

/// One saved PC as exchanged between Orbit on iPhone, Apple TV and Mac through iCloud
/// Key-Value Storage (without `apiToken` since Dec 2026: see `OrbitPCTokenVault`) and the code-confirmed
/// local transfer (`OrbitLocalPCTransfer.swift`). The first thirteen fields are
/// exactly what the 4.x apps wrote; the optional ones arrived in 4.3 and decode as nil before.
struct OrbitSyncedPCItem: Codable, Equatable {
    var id: String
    var name: String
    var address: String
    var agentPort: Int
    var securePort: Int
    var certificateFingerprint: String
    var macAddress: String
    var subnetMask: String
    var broadcastAddress: String
    var wolPort: Int
    var lastKnownIPv4: String
    var apiToken: String
    var isSelected: Bool
    /// Bonjour `.local` name of the agent, kept beside the numeric address.
    var bonjourHost: String? = nil
    var autoCalcBroadcast: Bool? = nil
    /// Seconds since 1970 of the last edit on the device that published it; nil for legacy items.
    var updatedAt: Double? = nil
    /// Device that last edited the item ("iPhone", "Apple TV", "Mac").
    var origin: String? = nil
    /// Extra Wake-on-LAN target (`host` or `host:port`), e.g. a router reachable over Tailscale.
    var wolRelay: String? = nil
    /// Second address of the PC (its Tailscale IPv4 or MagicDNS name), tried when `address` does not answer.
    /// Optional, so items from older apps decode as nil.
    var secondaryAddress: String? = nil
}

/// Minimal surface of `NSUbiquitousKeyValueStore`, so the merge logic can run against an
/// in-memory store in tests.
protocol OrbitSyncedKeyValueStore: AnyObject {
    func data(forKey key: String) -> Data?
    func set(_ value: Any?, forKey key: String)
    @discardableResult func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: OrbitSyncedKeyValueStore {}

/// "Sync with iCloud" in Settings on iPhone/iPad, Mac and Apple TV; on unless the user turns it off. While it is
/// off this device neither reads nor writes Orbit's iCloud key-value storage: saved PCs (OrbitPCCloudSync) and
/// settings (OrbitSettingsSync.swift) stay on the device. It is a setting of this device and never syncs itself.
/// Without an iCloud account nothing changes for the user: the key-value store then simply keeps its data locally.
enum OrbitCloudSyncSwitch {
    static let key = "orbit.iCloudSync.enabled"
    /// Posted (on the caller's thread) after `set(_:)` changed the switch.
    static let changedNotification = Notification.Name("OrbitCloudSyncSwitchChanged")
    nonisolated(unsafe) static var defaults: UserDefaults = .standard

    static var isOn: Bool { (defaults.object(forKey: key) as? Bool) ?? true }

    static func set(_ on: Bool) {
        guard on != isOn else { return }
        defaults.set(on, forKey: key)
        NotificationCenter.default.post(name: changedNotification, object: nil)
    }
}

/// Where the synced copy of each PC's access token lives: iCloud Keychain, end-to-end encrypted, instead of
/// iCloud key-value storage, which is not (security review, Dec 2026). Keyed by the PC's sync identity.
protocol OrbitPCTokenVault: AnyObject {
    func token(for identity: String) -> String?
    /// False when the keychain refused (for example an unsigned build); the token then stays in iCloud KVS.
    @discardableResult func store(_ token: String, for identity: String) -> Bool
    func remove(for identity: String)
}

/// Synchronizable generic passwords in the app's default access group, which Orbit on iPhone, iPad, Apple TV
/// and Mac share (same bundle identifier and team).
final class OrbitICloudKeychainTokenVault: OrbitPCTokenVault, @unchecked Sendable {
    static let service = "OrbitSyncedPCToken.v1"

    private func query(_ identity: String) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: Self.service,
                                    kSecAttrAccount as String: identity,
                                    kSecAttrSynchronizable as String: kCFBooleanTrue as Any]
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }

    func token(for identity: String) -> String? {
        var query = query(identity)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data,
              let token = String(data: data, encoding: .utf8), !token.isEmpty else { return nil }
        return token
    }

    func store(_ token: String, for identity: String) -> Bool {
        guard !token.isEmpty else { return false }
        if self.token(for: identity) == token { return true }
        let data = Data(token.utf8)
        let status = SecItemUpdate(query(identity) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var item = query(identity)
        item[kSecValueData as String] = data
        // Synchronizable items cannot be ThisDeviceOnly; after first unlock lets widgets and background refresh read it.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    func remove(for identity: String) {
        SecItemDelete(query(identity) as CFDictionary)
    }
}

/// iCloud sync of saved PCs. Every device publishes the union of what iCloud holds and what it
/// has locally: the same PC (same agent certificate, or the same id) keeps the newer copy, a PC
/// removed on one device disappears everywhere once the removal is newer than the last edit,
/// and nothing is written when the merged result already matches iCloud, so devices never
/// bounce updates back and forth.
///
/// Only the PC's own access token travels with it (the agent's API token, as since Orbit 1.0), and since Dec 2026
/// through iCloud Keychain (`tokens`), not inside the key-value items. A token an older app still writes into
/// the items keeps working and moves to the keychain the next time this device publishes. The
/// Sunshine client identities and pairings (`MoonlightIdentityStore`, `MoonlightHostStore`) are made per
/// device and per PC and never leave the device's Keychain: a PC that arrives from iCloud still pairs
/// for streaming on each device, and one that arrives without a token is not imported (pair it there).
enum OrbitPCCloudSync {
    static let itemsKey = "orbit.syncedPCs.v1"
    static let removedKey = "orbit.syncedPCs.removed.v1"
    /// Local defaults key: PCs removed while the iCloud switch was off (identity → time), published once it's on.
    static let pendingRemovalsKey = "orbit.syncedPCs.pendingRemovals.v1"
    nonisolated(unsafe) static var store: OrbitSyncedKeyValueStore = NSUbiquitousKeyValueStore.default
    nonisolated(unsafe) static var now: () -> Double = { Date().timeIntervalSince1970 }
    /// Whether iCloud may be read and written (the "Sync with iCloud" switch).
    nonisolated(unsafe) static var isEnabled: () -> Bool = { OrbitCloudSyncSwitch.isOn }
    /// Where removals made while sync is off wait (this device's defaults).
    nonisolated(unsafe) static var localDefaults: UserDefaults = .standard
    /// Where synced tokens live (iCloud Keychain).
    nonisolated(unsafe) static var tokens: OrbitPCTokenVault = OrbitICloudKeychainTokenVault()
    /// Set once this device has rewritten iCloud's items without the tokens older builds put there.
    static let tokensMovedKey = "orbit.syncedPCs.tokensInKeychain.v1"

    /// `fp:<sha256>` when the item carries a valid agent certificate fingerprint, else `id:<uuid>`.
    static func identity(of item: OrbitSyncedPCItem) -> String {
        identity(fingerprint: item.certificateFingerprint, id: item.id)
    }

    static func identity(fingerprint: String, id: String) -> String {
        let normalized = normalizedFingerprint(fingerprint)
        return normalized.isEmpty ? "id:\(id)" : "fp:\(normalized)"
    }

    /// Lower-case hex SHA-256 without separators, or "" when the value is not a fingerprint.
    static func normalizedFingerprint(_ value: String) -> String {
        let hex = value.lowercased().filter { $0.isHexDigit }
        return hex.count == 64 ? hex : ""
    }

    static func isIPv4(_ value: String) -> Bool { IPv4Address(value) != nil }

    /// Prefers a numeric IPv4 address over a Bonjour `.local` name: the name becomes the
    /// fallback (`bonjourHost`) and the last known IPv4 becomes the address.
    static func normalizedAddress(address: String, lastKnownIPv4: String, bonjourHost: String?) -> (address: String, bonjourHost: String?) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        var fallback = bonjourHost?.trimmingCharacters(in: .whitespacesAndNewlines)
        if fallback?.isEmpty == true { fallback = nil }
        if isIPv4(trimmed) { return (trimmed, fallback) }
        if trimmed.lowercased().hasSuffix(".local") { fallback = trimmed }
        if isIPv4(lastKnownIPv4) { return (lastKnownIPv4, fallback) }
        return (trimmed, fallback)
    }

    static func normalized(_ item: OrbitSyncedPCItem) -> OrbitSyncedPCItem {
        var copy = item
        let resolved = normalizedAddress(address: item.address, lastKnownIPv4: item.lastKnownIPv4, bonjourHost: item.bonjourHost)
        copy.address = resolved.address
        copy.bonjourHost = resolved.bonjourHost
        copy.certificateFingerprint = normalizedFingerprint(item.certificateFingerprint).isEmpty ? item.certificateFingerprint : normalizedFingerprint(item.certificateFingerprint)
        copy.name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let secondary = item.secondaryAddress?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        copy.secondaryAddress = secondary.isEmpty ? nil : secondary
        return copy
    }

    // MARK: Reading

    /// iCloud's saved PCs, each with its token from iCloud Keychain (or the one an older app left in the item);
    /// none while the iCloud switch is off.
    static func cloudItems(from store: OrbitSyncedKeyValueStore = store) -> [OrbitSyncedPCItem] {
        storedItems(in: store).map { item in
            var copy = item
            if copy.apiToken.isEmpty { copy.apiToken = tokens.token(for: identity(of: copy)) ?? "" }
            return copy
        }
    }

    /// The items exactly as iCloud KVS holds them (normalized, tokens not filled in).
    private static func storedItems(in store: OrbitSyncedKeyValueStore) -> [OrbitSyncedPCItem] {
        guard isEnabled(), let data = store.data(forKey: itemsKey), let items = try? JSONDecoder().decode([OrbitSyncedPCItem].self, from: data) else { return [] }
        return items.map(normalized)
    }

    /// Identity → time of removal, for PCs deleted on another device, plus the ones this device removed
    /// while the iCloud switch was off (so they don't come back from iCloud before they are published).
    static func removed(from store: OrbitSyncedKeyValueStore = store) -> [String: Double] {
        var removed = pendingRemovals()
        guard isEnabled(), let data = store.data(forKey: removedKey),
              let cloud = try? JSONDecoder().decode([String: Double].self, from: data) else { return removed }
        for (key, time) in cloud { removed[key] = max(removed[key] ?? 0, time) }
        return removed
    }

    /// Removals made on this device while the iCloud switch was off.
    static func pendingRemovals() -> [String: Double] {
        (localDefaults.dictionary(forKey: pendingRemovalsKey) as? [String: Double]) ?? [:]
    }

    /// iCloud's removals alone, as stored.
    private static func cloudRemoved(from store: OrbitSyncedKeyValueStore) -> [String: Double] {
        guard let data = store.data(forKey: removedKey), let removed = try? JSONDecoder().decode([String: Double].self, from: data) else { return [:] }
        return removed
    }

    /// What a device should import: iCloud's items minus the ones removed after their last edit.
    static func importableItems(from store: OrbitSyncedKeyValueStore = store) -> [OrbitSyncedPCItem] {
        let removed = removed(from: store)
        return cloudItems(from: store).filter { (removed[identity(of: $0)] ?? 0) <= ($0.updatedAt ?? 0) }
    }

    // MARK: Merging

    static func merge(cloud: [OrbitSyncedPCItem], local: [OrbitSyncedPCItem], removed: [String: Double]) -> [OrbitSyncedPCItem] {
        var result: [OrbitSyncedPCItem] = []
        var index: [String: Int] = [:]
        func upsert(_ candidate: OrbitSyncedPCItem, preferCandidate: Bool) {
            let item = normalized(candidate)
            let key = identity(of: item)
            if (removed[key] ?? 0) > (item.updatedAt ?? 0) { return }
            if let position = index[key] {
                let existing = result[position]
                var winner: OrbitSyncedPCItem
                var loser: OrbitSyncedPCItem
                if (item.updatedAt ?? 0) > (existing.updatedAt ?? 0) || ((item.updatedAt ?? 0) == (existing.updatedAt ?? 0) && preferCandidate) {
                    winner = item; loser = existing
                } else {
                    winner = existing; loser = item
                }
                if winner.apiToken.isEmpty { winner.apiToken = loser.apiToken }
                if !isIPv4(winner.address), isIPv4(loser.address) { winner.address = loser.address }
                if winner.lastKnownIPv4.isEmpty { winner.lastKnownIPv4 = loser.lastKnownIPv4 }
                if winner.bonjourHost == nil { winner.bonjourHost = loser.bonjourHost }
                if winner.macAddress.isEmpty { winner.macAddress = loser.macAddress }
                // `wolRelay` and `secondaryAddress` are never filled in from the older copy: clearing them must stick.
                if preferCandidate { winner.isSelected = item.isSelected }
                result[position] = winner
            } else {
                index[key] = result.count
                result.append(item)
            }
        }
        for item in cloud { upsert(item, preferCandidate: false) }
        for item in local { upsert(item, preferCandidate: true) }
        return result
    }

    // MARK: Publishing

    /// Merges `local` into iCloud and writes only when something changed. `removing` lists the
    /// identities of PCs the user just deleted on this device. Returns true after a write. While the
    /// iCloud switch is off nothing is written; the removals wait on this device for the next publish.
    @discardableResult
    static func publish(local: [OrbitSyncedPCItem], removing: [String] = [], to store: OrbitSyncedKeyValueStore = store) -> Bool {
        let timestamp = now()
        let pending = pendingRemovals()
        guard isEnabled() else {
            guard !removing.isEmpty else { return false }
            var waiting = pending
            for key in removing { waiting[key] = timestamp }
            localDefaults.set(waiting, forKey: pendingRemovalsKey)
            return false
        }
        let storedRemoved = cloudRemoved(from: store)
        var removed = storedRemoved
        for (key, time) in pending { removed[key] = max(removed[key] ?? 0, time) }
        for key in removing { removed[key] = timestamp }
        let removedChanged = removed != storedRemoved
        let merged = merge(cloud: cloudItems(from: store), local: local, removed: removed)
        if !pending.isEmpty { localDefaults.removeObject(forKey: pendingRemovalsKey) }
        // PCs removed while sync was off (`pending`) lose their synced token too, not only today's removals.
        for key in Set(removing).union(pending.keys) { tokens.remove(for: key) }
        // Tokens go to iCloud Keychain; one stays in the item only when the keychain refused it.
        let outgoing = merged.map { item -> OrbitSyncedPCItem in
            var copy = item
            if !copy.apiToken.isEmpty, tokens.store(copy.apiToken, for: identity(of: copy)) { copy.apiToken = "" }
            return copy
        }
        let stored = storedItems(in: store)
        // Tokens are left out of the comparison, so an older app that puts its token back into an item and a
        // newer one that takes it out do not rewrite iCloud in turn. Once per device, the tokens are taken out.
        // The flag is set only once iCloud verifiably holds no plaintext token: not when the keychain refused one
        // (it stays in the item) and not before iCloud has downloaded the items an older version wrote.
        let movesTokens = !localDefaults.bool(forKey: tokensMovedKey) && stored.contains { !$0.apiToken.isEmpty }
            && !equivalent(outgoing, stored)
        if !removedChanged, !movesTokens, equivalent(outgoing, stored, ignoringTokens: true) {
            if !stored.isEmpty, stored.allSatisfy({ $0.apiToken.isEmpty }) { localDefaults.set(true, forKey: tokensMovedKey) }
            return false
        }
        guard let data = try? JSONEncoder().encode(outgoing) else { return false }
        store.set(data, forKey: itemsKey)
        if !outgoing.isEmpty, outgoing.allSatisfy({ $0.apiToken.isEmpty }) { localDefaults.set(true, forKey: tokensMovedKey) }
        if removedChanged, let removedData = try? JSONEncoder().encode(removed) { store.set(removedData, forKey: removedKey) }
        store.synchronize()
        return true
    }

    /// Same PCs with the same fields, ignoring which one each device has selected (and, when asked, the tokens).
    static func equivalent(_ lhs: [OrbitSyncedPCItem], _ rhs: [OrbitSyncedPCItem], ignoringTokens: Bool = false) -> Bool {
        func canonical(_ items: [OrbitSyncedPCItem]) -> [OrbitSyncedPCItem] {
            items.map { item in
                var copy = item
                copy.isSelected = false
                if ignoringTokens { copy.apiToken = "" }
                return copy
            }.sorted { identity(of: $0) < identity(of: $1) }
        }
        return canonical(lhs) == canonical(rhs)
    }
}

/// Turns a Wake-on-LAN target (`host` or `host:port`, numeric IPv4 or a DNS / Tailscale MagicDNS
/// name) into IPv4 socket addresses.
enum OrbitWakeTargets {
    static func resolve(_ target: String, defaultPort: UInt16) -> [sockaddr_in] {
        var host = target.trimmingCharacters(in: .whitespacesAndNewlines)
        var port = defaultPort
        if let colon = host.lastIndex(of: ":"), host.filter({ $0 == ":" }).count == 1, let parsed = UInt16(host[host.index(after: colon)...]) {
            port = parsed
            host = String(host[..<colon])
        }
        guard !host.isEmpty else { return [] }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        if inet_pton(AF_INET, host, &address.sin_addr) == 1 { return [address] }
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else { return [] }
        defer { freeaddrinfo(first) }
        var results: [sockaddr_in] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let entry = cursor {
            if entry.pointee.ai_family == AF_INET, let raw = entry.pointee.ai_addr {
                raw.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { resolved in
                    address.sin_addr = resolved.pointee.sin_addr
                    results.append(address)
                }
            }
            cursor = entry.pointee.ai_next
        }
        return results
    }
}

/// When the Tailscale address a PC reports becomes its Secondary IP by itself, so streaming and everything else
/// still find the PC when its normal address doesn't answer, without anybody typing an address first.
///
/// A Secondary IP the user entered is never replaced, with one exception: a Tailscale IPv4 the PC no longer has
/// follows the PC to its new one. Clearing the field on a device is remembered there (`setDeclined`).
enum OrbitTailscaleAddress {
    /// 100.64.0.0/10 and fd7a:115c:a1e0::/48, the ranges Tailscale gives its devices.
    static func isTailscale(_ host: String) -> Bool {
        if host.lowercased().hasPrefix("fd7a:115c:a1e0:") { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        guard parts.count == 4, let first = parts[0], let second = parts[1], parts[2] != nil, parts[3] != nil else { return false }
        return first == 100 && (64...127).contains(second)
    }

    /// An address or a full MagicDNS name on Tailscale.
    static func isOnTailscale(_ host: String) -> Bool { isTailscale(host) || host.lowercased().hasSuffix(".ts.net") }

    /// The Secondary IP to save for a PC that reported `reported`, or nil to leave the profile as it is.
    static func secondaryToSave(current: String?, primary: String, reported: [String], declined: Bool = false) -> String? {
        let current = (current ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let address = reported.first(where: { !OrbitAddressRoute.cleanedSecondary($0, primary: primary).isEmpty }) else { return nil }
        if current.isEmpty { return declined ? nil : address }
        return isTailscale(current) && !reported.contains(current) ? address : nil
    }

    private static func declinedKey(_ pcID: String) -> String { "orbit.tailscaleDeclined.\(pcID)" }

    static func isDeclined(_ pcID: String, defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: declinedKey(pcID)) }

    /// Call when the user saves a PC's Secondary IP: clearing one keeps Orbit from filling it in again on this device.
    static func userSaved(_ secondary: String?, previous: String?, for pcID: String, defaults: UserDefaults = .standard) {
        let isEmpty = (secondary ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let wasEmpty = (previous ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !isEmpty { defaults.removeObject(forKey: declinedKey(pcID)) } else if !wasEmpty { defaults.set(true, forKey: declinedKey(pcID)) }
    }
}

/// How this device reaches an address: the network interface its packets leave through. Asking sends nothing.
struct OrbitNetworkPath: Equatable, Sendable {
    /// A network interface of this device, as `getifaddrs` lists it.
    struct Interface: Equatable, Sendable {
        var name: String
        var addresses: [String] = []
        var isPointToPoint = false
        /// The largest packet it carries, when the system says.
        var mtu: Int?
    }

    let interface: Interface
    /// This device's own address on `interface`.
    let localAddress: String

    /// Nil when the way isn't known: `address` is a name (looking it up could block), or there is no route to it.
    init?(to address: String) {
        guard let local = Self.localAddress(towards: address) else { return nil }
        self.init(localAddress: local, among: Self.interfaces())
    }

    init?(localAddress: String, among interfaces: [Interface]) {
        guard let owner = interfaces.first(where: { $0.addresses.contains(localAddress) }) else { return nil }
        interface = owner
        self.localAddress = localAddress
    }

    /// A VPN. Cellular is a point-to-point link too, and as little a home network as a VPN is.
    var isTunnel: Bool {
        interface.isPointToPoint || ["utun", "ipsec", "ppp", "tun", "tap"].contains { interface.name.hasPrefix($0) }
    }

    /// Through Tailscale. Mobile carriers give out addresses from the same range, so cellular doesn't count.
    var isTailscale: Bool {
        isTunnel && !interface.name.hasPrefix("pdp_ip") && OrbitTailscaleAddress.isTailscale(localAddress)
    }

    /// A stream's full-size video packets (1392 bytes plus their headers) would not fit through.
    var needsSmallPackets: Bool { isTunnel || (interface.mtu ?? 1500) < 1450 }

    /// Whether a PC's LAN address is only reached through Tailscale, passed on by another device at home (a subnet
    /// router), while its `secondary` address goes straight to the PC.
    static func isDetour(_ path: OrbitNetworkPath?, primary: String, secondary: String) -> Bool {
        path?.isTailscale == true && OrbitTailscaleAddress.isOnTailscale(secondary) && !OrbitTailscaleAddress.isOnTailscale(primary)
    }

    /// The address this device would send from. Connecting a UDP socket only picks the route, and unlike an
    /// unconnected one it needs no server entitlement in the Mac sandbox.
    private static func localAddress(towards address: String) -> String? {
        func ask<Address>(_ target: Address) -> String? {
            var target = target, own = sockaddr_storage(), length = socklen_t(MemoryLayout<sockaddr_storage>.size)
            return withUnsafePointer(to: &target) { target in
                target.withMemoryRebound(to: sockaddr.self, capacity: 1) { target in
                    let descriptor = socket(Int32(target.pointee.sa_family), SOCK_DGRAM, 0)
                    guard descriptor >= 0 else { return nil }
                    defer { close(descriptor) }
                    guard connect(descriptor, target, socklen_t(target.pointee.sa_len)) == 0 else { return nil }
                    return withUnsafeMutablePointer(to: &own) { own in
                        own.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) == 0 ? text(of: $0) : nil }
                    }
                }
            }
        }
        var v4 = sockaddr_in(), v6 = sockaddr_in6()
        if inet_pton(AF_INET, address, &v4.sin_addr) == 1 {
            v4.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            v4.sin_family = sa_family_t(AF_INET)
            v4.sin_port = UInt16(9).bigEndian
            return ask(v4)
        }
        guard inet_pton(AF_INET6, address, &v6.sin6_addr) == 1 else { return nil }
        v6.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        v6.sin6_family = sa_family_t(AF_INET6)
        v6.sin6_port = UInt16(9).bigEndian
        return ask(v6)
    }

    private static func interfaces() -> [Interface] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(first) }
        var found: [String: Interface] = [:]
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let address = entry.pointee.ifa_addr else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            var item = found[name] ?? Interface(name: name, isPointToPoint: entry.pointee.ifa_flags & UInt32(IFF_POINTOPOINT) != 0)
            switch Int32(address.pointee.sa_family) {
            case AF_LINK: item.mtu = entry.pointee.ifa_data.map { Int($0.assumingMemoryBound(to: if_data.self).pointee.ifi_mtu) }
            case AF_INET, AF_INET6: if let text = text(of: address) { item.addresses.append(text) }
            default: break
            }
            found[name] = item
        }
        return Array(found.values)
    }

    private static func text(of address: UnsafePointer<sockaddr>) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
        return buffer.withUnsafeBufferPointer { $0.baseAddress.map { String(cString: $0) } }
    }
}

/// `OrbitError` in each app: a `statusCode` means the PC itself answered.
protocol OrbitRequestError: Error {
    var statusCode: Int? { get }
}

/// Which of a PC's two addresses requests go to: its LAN address whenever that answers, else its
/// optional secondary address (for example the PC's Tailscale IPv4 or MagicDNS name). While the
/// secondary address is in use the LAN address is tried again every `primaryRetryInterval` seconds and after
/// every network change, so streaming at home stays on the fast local path.
///
/// Away from home the LAN address can still answer, passed on by a Tailscale subnet router there. That detour
/// (`follow`) turns the order around: the secondary address first, the LAN address while that doesn't answer.
///
/// Certificate pinning works the same on either address. Wake-on-LAN never uses this: magic packets only go to the
/// local network.
struct OrbitAddressRoute: Equatable, Sendable {
    static let primaryRetryInterval: TimeInterval = 30
    /// The same for the secondary address on a detour.
    static let secondaryRetryInterval: TimeInterval = 60
    /// How long the LAN address may take when there is another one to try. It answers within milliseconds at home;
    /// away from home, waiting any longer only delays the other address.
    static let primaryTimeout: TimeInterval = 3.5

    private(set) var primary: String
    private(set) var secondary: String
    private(set) var usesSecondary: Bool
    /// The LAN address is only reached through Tailscale (`OrbitNetworkPath.isDetour`).
    private(set) var isDetour = false
    /// When to try the preferred address again while the other one is in use.
    private var nextRetry: Date = .distantPast

    init(primary: String = "", secondary: String = "", usesSecondary: Bool = false) {
        self.primary = primary.trimmingCharacters(in: .whitespacesAndNewlines)
        self.secondary = Self.cleanedSecondary(secondary, primary: primary)
        self.usesSecondary = usesSecondary && !self.secondary.isEmpty
    }

    /// `value` trimmed, or "" when it is empty, not a bare host name or IPv4 address (no scheme, port or
    /// path), or the same host as `primary`.
    static func cleanedSecondary(_ value: String, primary: String) -> String {
        let host = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let lan = primary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isBareHost(host), host.caseInsensitiveCompare(lan) != .orderedSame else { return "" }
        return host
    }

    /// Letters, digits, dots and hyphens only: what the API clients accept as a host.
    static func isBareHost(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 253 && value.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "." || scalar == "-")
        }
    }

    var hasSecondary: Bool { !secondary.isEmpty }
    /// Where requests go now.
    var current: String { usesSecondary ? secondary : primary }
    /// The address to use whenever it answers.
    var preferred: String { isDetour ? secondary : primary }
    /// Where the next status request goes first: `current`, or the secondary address when a detour just began or the
    /// network changed on one. Other requests stay on `current`, which answered last.
    var first: String { isDetour && nextRetry == .distantPast ? secondary : current }
    /// The other address, tried when `first` does not answer; nil without a secondary address.
    var second: String? { hasSecondary ? (first == primary ? secondary : primary) : nil }

    /// How long `host` may take when there is another address to try.
    func timeout(for host: String) -> TimeInterval { host == primary && !isDetour ? Self.primaryTimeout : 6 }

    /// Follows edited addresses. Unchanged addresses keep the path in use; a changed one starts on the LAN.
    mutating func update(primary newPrimary: String, secondary newSecondary: String) {
        let cleanPrimary = newPrimary.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSecondary = Self.cleanedSecondary(newSecondary, primary: cleanPrimary)
        guard cleanPrimary != primary || cleanSecondary != secondary else { return }
        self = OrbitAddressRoute(primary: cleanPrimary, secondary: cleanSecondary)
    }

    /// Takes in how this device reaches the LAN address now.
    mutating func follow(_ path: OrbitNetworkPath?) {
        let detour = hasSecondary && OrbitNetworkPath.isDetour(path, primary: primary, secondary: secondary)
        guard detour != isDetour else { return }
        isDetour = detour
        nextRetry = .distantPast
    }

    /// The preferred address, when the other one is in use and it is time to see (in the background) whether it answers
    /// again. Returning it schedules the next try.
    mutating func addressToRetry(now: Date = Date()) -> String? {
        guard hasSecondary, usesSecondary != isDetour, first == current, now >= nextRetry else { return nil }
        scheduleRetry(now: now)
        return preferred
    }

    private mutating func scheduleRetry(now: Date) {
        nextRetry = now.addingTimeInterval(isDetour ? Self.secondaryRetryInterval : Self.primaryRetryInterval)
    }

    /// `host` answered, so requests go there from now on. Returns whether the path changed.
    @discardableResult
    mutating func answered(_ host: String, now: Date = Date()) -> Bool {
        guard host == primary || (hasSecondary && host == secondary) else { return false }
        let changed = usesSecondary != (host != primary)
        usesSecondary = host != primary
        // The preferred address just failed: give it a while before trying it again.
        if usesSecondary != isDetour { scheduleRetry(now: now) } else { nextRetry = .distantPast }
        return changed
    }

    /// Wi-Fi, cellular or a VPN came or went: try the preferred address again at the next chance.
    mutating func networkChanged() { nextRetry = .distantPast }

    /// Whether a request that failed with `error` may work on the other address: this one did not answer
    /// (timeout, refused, unreachable, TLS failure), or another device did, with its own certificate. A reply from the PC
    /// (an HTTP status) or a cancellation would not.
    static func mayAnswerElsewhere(_ error: Error) -> Bool {
        if let error = error as? OrbitRequestError { return error.statusCode == nil }
        guard let urlError = error as? URLError else { return false }
        return urlError.code != .cancelled
    }
}
