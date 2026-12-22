import Foundation

/// In-memory stand-in for iCloud Key-Value Storage.
final class MemoryStore: OrbitSyncedKeyValueStore {
    var values: [String: Data] = [:]
    var writes = 0
    func data(forKey key: String) -> Data? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value as? Data; writes += 1 }
    func synchronize() -> Bool { true }
}

/// In-memory iCloud Keychain; `refuses` behaves like a keychain that rejects every write (unsigned builds).
final class MemoryVault: OrbitPCTokenVault {
    var tokens: [String: String] = [:]
    var refuses = false
    func token(for identity: String) -> String? { tokens[identity] }
    func store(_ token: String, for identity: String) -> Bool {
        guard !refuses else { return false }
        tokens[identity] = token
        return true
    }
    func remove(for identity: String) { tokens[identity] = nil }
}

func storedTokens(_ store: MemoryStore) -> [String] {
    guard let data = store.values[OrbitPCCloudSync.itemsKey],
          let items = try? JSONDecoder().decode([OrbitSyncedPCItem].self, from: data) else { return [] }
    return items.map(\.apiToken)
}

func check(_ condition: Bool, _ message: String, file: StaticString = #file, line: UInt = #line) {
    if !condition { print("FAIL: \(message) (\(file):\(line))"); exit(1) }
}

let fingerprint = String(repeating: "ab", count: 32)
func item(id: String = "pc-1", name: String = "PC2-Dimitrie", address: String = "192.168.1.196", fingerprint fp: String = fingerprint,
          lastKnownIPv4: String = "192.168.1.196", token: String = "token-1", selected: Bool = false, updatedAt: Double? = nil,
          bonjourHost: String? = nil) -> OrbitSyncedPCItem {
    OrbitSyncedPCItem(id: id, name: name, address: address, agentPort: 8765, securePort: 8766, certificateFingerprint: fp,
                      macAddress: "AA:BB:CC:DD:EE:FF", subnetMask: "255.255.255.0", broadcastAddress: "192.168.1.255", wolPort: 9,
                      lastKnownIPv4: lastKnownIPv4, apiToken: token, isSelected: selected, bonjourHost: bonjourHost, updatedAt: updatedAt)
}

@main
enum OrbitPCSyncTests {
    static func main() {
        // Sections 1–6 cover the merge itself, with a keychain that refuses (tokens stay in the items, as before).
        let refusing = MemoryVault()
        refusing.refuses = true
        OrbitPCCloudSync.tokens = refusing
        let defaults = UserDefaults(suiteName: "orbit-pc-sync-tests")!
        defaults.removePersistentDomain(forName: "orbit-pc-sync-tests")
        OrbitPCCloudSync.localDefaults = defaults
        // 1. A Bonjour `.local` address becomes the numeric IPv4, the name stays as the fallback.
        let normalized = OrbitPCCloudSync.normalized(item(address: "orbit-ce5f12ab34cd.local", lastKnownIPv4: "192.168.1.196"))
        check(normalized.address == "192.168.1.196", "address should switch to the last known IPv4, got \(normalized.address)")
        check(normalized.bonjourHost == "orbit-ce5f12ab34cd.local", "the .local name must be kept as bonjourHost")
        let untouched = OrbitPCCloudSync.normalized(item(address: "100.64.0.9", lastKnownIPv4: "192.168.1.196"))
        check(untouched.address == "100.64.0.9", "an explicit IPv4 (VPN) address must not be replaced")
        let noIPv4 = OrbitPCCloudSync.normalized(item(address: "orbit-ce5f.local", lastKnownIPv4: ""))
        check(noIPv4.address == "orbit-ce5f.local" && noIPv4.bonjourHost == "orbit-ce5f.local", "without a known IPv4 the name stays")

        // 2. Legacy 4.2 payloads (no optional fields) still decode.
        let legacyJSON = #"[{"id":"legacy","name":"Old","address":"10.0.0.2","agentPort":8765,"securePort":8766,"certificateFingerprint":"","macAddress":"","subnetMask":"255.255.255.0","broadcastAddress":"","wolPort":9,"lastKnownIPv4":"","apiToken":"t","isSelected":true}]"#
        let legacyStore = MemoryStore()
        legacyStore.values[OrbitPCCloudSync.itemsKey] = Data(legacyJSON.utf8)
        let legacy = OrbitPCCloudSync.cloudItems(from: legacyStore)
        check(legacy.count == 1 && legacy[0].updatedAt == nil && legacy[0].name == "Old", "legacy item decodes with nil optionals")
        check(legacy[0].secondaryAddress == nil && legacy[0].wolRelay == nil, "legacy item has no secondary address or wake relay")
        // A 4.3 payload (wake relay, no secondary address) decodes too.
        let relayJSON = #"[{"id":"relay","name":"Relay","address":"10.0.0.3","agentPort":8765,"securePort":8766,"certificateFingerprint":"","macAddress":"","subnetMask":"255.255.255.0","broadcastAddress":"","wolPort":9,"lastKnownIPv4":"","apiToken":"t","isSelected":false,"updatedAt":5,"origin":"Mac","wolRelay":"router.example.net:9"}]"#
        legacyStore.values[OrbitPCCloudSync.itemsKey] = Data(relayJSON.utf8)
        let relay = OrbitPCCloudSync.cloudItems(from: legacyStore)
        check(relay.count == 1 && relay[0].wolRelay == "router.example.net:9" && relay[0].secondaryAddress == nil, "4.3 item decodes without a secondary address")

        // 3. The same PC is matched by its agent certificate even when the ids differ (paired separately on two devices).
        let store = MemoryStore()
        OrbitPCCloudSync.now = { 1_000 }
        let fromiPhone = item(id: "iphone-id", token: "token-iphone", selected: true, updatedAt: 900)
        check(OrbitPCCloudSync.publish(local: [fromiPhone], to: store), "first publish writes")
        OrbitPCCloudSync.now = { 2_000 }
        let fromMac = item(id: "mac-id", name: "PC2-Dimitrie (renamed)", token: "", updatedAt: 1_500)
        check(OrbitPCCloudSync.publish(local: [fromMac], to: store), "second device merges and writes")
        var cloud = OrbitPCCloudSync.cloudItems(from: store)
        check(cloud.count == 1, "fingerprint match keeps one PC, got \(cloud.count)")
        check(cloud[0].name == "PC2-Dimitrie (renamed)", "the newer edit wins")
        check(cloud[0].apiToken == "token-iphone", "a missing token is filled from the other copy")

        // 4. Nothing is written when the merge equals iCloud (no ping-pong between devices), selection aside.
        let writesBefore = store.writes
        check(!OrbitPCCloudSync.publish(local: [cloud[0]], to: store), "republishing identical data must not write")
        var reselected = cloud[0]; reselected.isSelected = true
        check(!OrbitPCCloudSync.publish(local: [reselected], to: store), "selection differences alone must not write")
        check(store.writes == writesBefore, "store untouched")

        // 5. A removal propagates: deleted on the Mac after the iPhone's last edit → gone for the iPhone too,
        //    while a PC edited after the removal comes back.
        OrbitPCCloudSync.now = { 3_000 }
        check(OrbitPCCloudSync.publish(local: [], removing: [OrbitPCCloudSync.identity(of: cloud[0])], to: store), "removal writes")
        check(OrbitPCCloudSync.importableItems(from: store).isEmpty, "removed PC is not importable")
        let stale = item(id: "iphone-id", updatedAt: 2_500)
        OrbitPCCloudSync.publish(local: [stale], to: store)
        check(OrbitPCCloudSync.importableItems(from: store).isEmpty, "a copy older than the removal stays removed")
        let revived = item(id: "iphone-id", updatedAt: 3_500)
        OrbitPCCloudSync.publish(local: [revived], to: store)
        cloud = OrbitPCCloudSync.importableItems(from: store)
        check(cloud.count == 1 && cloud[0].updatedAt == 3_500, "a PC paired again after the removal is back")

        // 6. Different PCs (different fingerprints) live side by side; an item without a fingerprint is keyed by id.
        let other = item(id: "pc-2", name: "Laptop", address: "192.168.1.50", fingerprint: String(repeating: "cd", count: 32), lastKnownIPv4: "192.168.1.50", updatedAt: 3_600)
        let manual = item(id: "manual", name: "Manual", address: "10.1.1.1", fingerprint: "", lastKnownIPv4: "", updatedAt: 3_600)
        OrbitPCCloudSync.publish(local: [other, manual], to: store)
        let all = OrbitPCCloudSync.importableItems(from: store)
        check(all.count == 3, "three distinct PCs expected, got \(all.count)")
        check(OrbitPCCloudSync.identity(of: manual) == "id:manual", "no fingerprint → id identity")
        check(OrbitPCCloudSync.identity(fingerprint: "AB:CD" + String(repeating: "ab", count: 30), id: "x").hasPrefix("fp:"), "fingerprints normalize")

        // 7. The secondary address (for example Tailscale) travels with the PC, trimmed, under its own JSON key;
        //    a newer edit that clears it wins, and an older copy does not bring it back.
        let tailStore = MemoryStore()
        OrbitPCCloudSync.now = { 4_000 }
        var tailnet = item(id: "pc-tail", name: "Tailnet PC", address: "192.168.1.80", fingerprint: String(repeating: "ef", count: 32),
                           lastKnownIPv4: "192.168.1.80", updatedAt: 4_000)
        tailnet.secondaryAddress = "  100.101.102.103 "
        check(String(decoding: try! JSONEncoder().encode(tailnet), as: UTF8.self).contains("\"secondaryAddress\""), "wire name secondaryAddress")
        check(OrbitPCCloudSync.publish(local: [tailnet], to: tailStore), "secondary publish writes")
        check(OrbitPCCloudSync.cloudItems(from: tailStore).first?.secondaryAddress == "100.101.102.103", "secondary address synced and trimmed")
        var blank = tailnet; blank.secondaryAddress = "   "; blank.updatedAt = 4_050
        OrbitPCCloudSync.publish(local: [blank], to: tailStore)
        check(OrbitPCCloudSync.cloudItems(from: tailStore).first?.secondaryAddress == nil, "a blank secondary address is stored as none")
        var restored = tailnet; restored.updatedAt = 4_060
        OrbitPCCloudSync.publish(local: [restored], to: tailStore)
        var cleared = tailnet; cleared.secondaryAddress = nil; cleared.updatedAt = 4_100
        OrbitPCCloudSync.publish(local: [cleared], to: tailStore)
        check(OrbitPCCloudSync.cloudItems(from: tailStore).first?.secondaryAddress == nil, "clearing the secondary address on a newer edit wins")
        OrbitPCCloudSync.publish(local: [restored], to: tailStore)
        check(OrbitPCCloudSync.cloudItems(from: tailStore).first?.secondaryAddress == nil, "an older copy does not bring the secondary address back")

        // 8. Address route: the LAN address first, the secondary address while it does not answer, back to the LAN as soon as it does.
        let t0 = Date(timeIntervalSince1970: 10_000)
        var route = OrbitAddressRoute(primary: "192.168.1.80", secondary: " 100.101.102.103 ")
        check(route.current == "192.168.1.80" && route.first == route.current && route.second == "100.101.102.103" && !route.usesSecondary,
              "starts on the LAN address")
        check(route.addressToRetry(now: t0) == nil, "nothing to retry while on the LAN address")
        check(route.answered("100.101.102.103", now: t0) && route.current == "100.101.102.103" && route.first == route.current
              && route.second == "192.168.1.80", "fails over")
        check(!route.answered("100.101.102.103", now: t0), "answering on the same path changes nothing")
        check(route.addressToRetry(now: t0.addingTimeInterval(10)) == nil, "the LAN address is not retried right after failing")
        check(route.addressToRetry(now: t0.addingTimeInterval(31)) == "192.168.1.80", "the LAN address is retried after 30 s")
        check(route.addressToRetry(now: t0.addingTimeInterval(32)) == nil, "and then not again for 30 s")
        route.networkChanged()
        check(route.first == "100.101.102.103" && route.addressToRetry(now: t0.addingTimeInterval(33)) == "192.168.1.80", "a network change retries the LAN address at once")
        check(route.answered("192.168.1.80") && route.current == "192.168.1.80", "back on the LAN address")
        check(!route.answered("10.9.9.9") && route.current == "192.168.1.80", "an unknown host is ignored")
        route.answered("100.101.102.103", now: t0)
        route.update(primary: "192.168.1.80 ", secondary: "100.101.102.103")
        check(route.usesSecondary, "unchanged addresses keep the path in use")
        route.update(primary: "192.168.1.80", secondary: "gaming-pc.tail1234.ts.net")
        check(!route.usesSecondary && route.second == "gaming-pc.tail1234.ts.net", "a new secondary address starts on the LAN address")
        check(!OrbitAddressRoute(primary: "PC.local", secondary: "pc.LOCAL").hasSecondary, "the same host is no secondary address")
        check(OrbitAddressRoute(primary: "10.0.0.2", usesSecondary: true).current == "10.0.0.2", "no secondary address, no secondary path")
        check(OrbitAddressRoute(primary: "10.0.0.2", secondary: "100.64.1.2", usesSecondary: true).current == "100.64.1.2", "a saved secondary path is restored")
        for bad in ["https://100.64.1.2", "100.64.1.2:8766", "100.64.1.2/api", "pc name", "fe80::1", ""] {
            check(OrbitAddressRoute.cleanedSecondary(bad, primary: "10.0.0.2").isEmpty, "\(bad) is not a bare host")
        }
        let twoAddresses = OrbitAddressRoute(primary: "10.0.0.2", secondary: "100.64.1.2")
        check(twoAddresses.timeout(for: "10.0.0.2") < 5 && twoAddresses.timeout(for: "100.64.1.2") >= 6,
              "the LAN address is given up sooner than the remote one")
        check(OrbitAddressRoute(primary: "10.0.0.2").second == nil, "one address: nothing else to try")

        checkNetworkPaths()
        checkDetour()

        // 9. The Tailscale address the PC reports becomes its secondary address by itself.
        typealias Tailscale = OrbitTailscaleAddress
        for (host, expected) in [("fd7a:115c:a1e0::12", true), ("fd7a:115c:a1e1::12", false), ("100.64.0.1", true), ("100.127.255.254", true), ("100.63.0.1", false), ("100.128.0.1", false),
                                 ("192.168.1.2", false), ("100.101.102", false), ("100.101.102.300", false), ("pc.tail1.ts.net", false), ("", false)] {
            check(Tailscale.isTailscale(host) == expected, "\(host) in the Tailscale range: \(expected)")
        }
        check(Tailscale.secondaryToSave(current: nil, primary: "192.168.1.80", reported: ["100.101.102.103"]) == "100.101.102.103", "filled in when empty")
        check(Tailscale.secondaryToSave(current: " ", primary: "192.168.1.80", reported: ["100.101.102.103"]) == "100.101.102.103", "blank counts as empty")
        check(Tailscale.secondaryToSave(current: nil, primary: "192.168.1.80", reported: []) == nil, "nothing without Tailscale")
        check(Tailscale.secondaryToSave(current: nil, primary: "100.101.102.103", reported: ["100.101.102.103"]) == nil, "never the PC's own address")
        check(Tailscale.secondaryToSave(current: nil, primary: "192.168.1.80", reported: ["100.101.102.103"], declined: true) == nil, "not after the user cleared it")
        check(Tailscale.secondaryToSave(current: "gaming-pc.tail1234.ts.net", primary: "192.168.1.80", reported: ["100.101.102.103"]) == nil, "an entered name stays")
        check(Tailscale.secondaryToSave(current: "10.8.0.2", primary: "192.168.1.80", reported: ["100.101.102.103"]) == nil, "another VPN's address stays")
        check(Tailscale.secondaryToSave(current: "100.101.102.103", primary: "192.168.1.80", reported: ["100.101.102.103"]) == nil, "already right")
        check(Tailscale.secondaryToSave(current: "100.90.1.1", primary: "192.168.1.80", reported: ["100.101.102.103"]) == "100.101.102.103", "follows a changed Tailscale address")
        let suite = "orbit-tailscale-test", scratch = UserDefaults(suiteName: suite)!
        scratch.removePersistentDomain(forName: suite)
        Tailscale.userSaved(nil, previous: nil, for: "pc", defaults: scratch)
        check(!Tailscale.isDeclined("pc", defaults: scratch), "saving an untouched empty field declines nothing")
        Tailscale.userSaved("", previous: "100.101.102.103", for: "pc", defaults: scratch)
        check(Tailscale.isDeclined("pc", defaults: scratch) && !Tailscale.isDeclined("other", defaults: scratch), "clearing it is remembered for that PC")
        Tailscale.userSaved("10.8.0.2", previous: nil, for: "pc", defaults: scratch)
        check(!Tailscale.isDeclined("pc", defaults: scratch), "entering one again forgets that")
        scratch.removePersistentDomain(forName: suite)

        check(OrbitAddressRoute.mayAnswerElsewhere(URLError(.timedOut)) && OrbitAddressRoute.mayAnswerElsewhere(URLError(.cannotConnectToHost))
              && OrbitAddressRoute.mayAnswerElsewhere(URLError(.secureConnectionFailed)), "no answer: try the other address")
        check(!OrbitAddressRoute.mayAnswerElsewhere(URLError(.cancelled)) && !OrbitAddressRoute.mayAnswerElsewhere(CancellationError()),
              "cancellations stay put")
        struct RequestError: OrbitRequestError { var statusCode: Int? }
        check(OrbitAddressRoute.mayAnswerElsewhere(RequestError(statusCode: nil)), "another device's certificate: try the other address")
        check(!OrbitAddressRoute.mayAnswerElsewhere(RequestError(statusCode: 401)), "a reply from the PC is final")

        // 7. Tokens live in iCloud Keychain, not in the key-value items (security review, Dec 2026).
        let vault = MemoryVault()
        OrbitPCCloudSync.tokens = vault
        defaults.removePersistentDomain(forName: "orbit-pc-sync-tests")
        OrbitPCCloudSync.now = { 5_000 }
        let keyStore = MemoryStore()
        let secret = item(id: "kc", token: "secret-token-kc", updatedAt: 5_000)
        check(OrbitPCCloudSync.publish(local: [secret], to: keyStore), "first publish writes")
        check(storedTokens(keyStore) == [""], "no token in iCloud KVS, got \(storedTokens(keyStore))")
        check(vault.tokens[OrbitPCCloudSync.identity(of: secret)] == "secret-token-kc", "the token is in the keychain")
        check(OrbitPCCloudSync.cloudItems(from: keyStore).first?.apiToken == "secret-token-kc", "readers get the token back")
        check(OrbitPCCloudSync.importableItems(from: keyStore).first?.apiToken == "secret-token-kc", "and importers too")
        check(!OrbitPCCloudSync.publish(local: [secret], to: keyStore), "republishing the same PC writes nothing")

        // An older app (shipped 1.x) puts its token back into the item: no rewrite war, it still reads fine.
        let oldAppStore = MemoryStore()
        oldAppStore.values[OrbitPCCloudSync.itemsKey] = try! JSONEncoder().encode([secret])
        defaults.removePersistentDomain(forName: "orbit-pc-sync-tests")
        vault.tokens = [:]
        check(OrbitPCCloudSync.publish(local: [], to: oldAppStore), "the first publish on this device takes tokens out of KVS")
        check(storedTokens(oldAppStore) == [""], "migrated out of KVS")
        check(vault.tokens[OrbitPCCloudSync.identity(of: secret)] == "secret-token-kc", "migrated into the keychain")
        oldAppStore.values[OrbitPCCloudSync.itemsKey] = try! JSONEncoder().encode([secret])
        let writes = oldAppStore.writes
        check(!OrbitPCCloudSync.publish(local: [secret], to: oldAppStore) && oldAppStore.writes == writes,
              "a token an older app wrote back does not cause another rewrite")
        var renamed = secret; renamed.name = "Renamed"; renamed.updatedAt = 5_100
        check(OrbitPCCloudSync.publish(local: [renamed], to: oldAppStore) && storedTokens(oldAppStore) == [""],
              "the next real change leaves the token out again")

        // Removing a PC removes its synced token; a keychain that refuses keeps the token in the item.
        OrbitPCCloudSync.now = { 5_200 }
        check(OrbitPCCloudSync.publish(local: [], removing: [OrbitPCCloudSync.identity(of: secret)], to: keyStore), "removal writes")
        check(OrbitPCCloudSync.cloudItems(from: keyStore).isEmpty, "the removed PC is gone from iCloud")
        check(vault.tokens[OrbitPCCloudSync.identity(of: secret)] == nil, "a removed PC's token leaves the keychain")
        vault.refuses = true
        let fallbackStore = MemoryStore()
        OrbitPCCloudSync.publish(local: [item(id: "fb", token: "fallback-token", updatedAt: 6_000)], to: fallbackStore)
        check(storedTokens(fallbackStore) == ["fallback-token"], "without a keychain the token stays in KVS so sync keeps working")
        defaults.removePersistentDomain(forName: "orbit-pc-sync-tests")

        // A PC removed while the iCloud switch is off loses its synced token at the next publish.
        vault.refuses = false
        let pendingStore = MemoryStore()
        let later = item(id: "pend", token: "pending-token", updatedAt: 6_900)
        OrbitPCCloudSync.now = { 7_000 }
        OrbitPCCloudSync.publish(local: [later], to: pendingStore)
        check(vault.tokens[OrbitPCCloudSync.identity(of: later)] == "pending-token", "pending PC's token is in the keychain")
        OrbitPCCloudSync.isEnabled = { false }
        OrbitPCCloudSync.now = { 7_050 }
        OrbitPCCloudSync.publish(local: [], removing: [OrbitPCCloudSync.identity(of: later)], to: pendingStore)
        OrbitPCCloudSync.isEnabled = { true }
        OrbitPCCloudSync.now = { 7_100 }
        OrbitPCCloudSync.publish(local: [], to: pendingStore)
        check(vault.tokens[OrbitPCCloudSync.identity(of: later)] == nil, "a PC removed while sync was off loses its token")

        // The tokens-moved flag waits until iCloud really holds no plaintext token: an empty (not yet downloaded)
        // store doesn't count, so an older version's plaintext token arriving later is still taken out.
        defaults.removePersistentDomain(forName: "orbit-pc-sync-tests")
        let lateStore = MemoryStore()
        OrbitPCCloudSync.publish(local: [], to: lateStore)
        check(!defaults.bool(forKey: OrbitPCCloudSync.tokensMovedKey), "nothing downloaded yet: the flag stays off")
        lateStore.values[OrbitPCCloudSync.itemsKey] = try! JSONEncoder().encode([secret])
        check(OrbitPCCloudSync.publish(local: [], to: lateStore) && storedTokens(lateStore) == [""],
              "an older version's plaintext token that arrives later is taken out")
        check(defaults.bool(forKey: OrbitPCCloudSync.tokensMovedKey), "and only then the flag is set")
        defaults.removePersistentDomain(forName: "orbit-pc-sync-tests")

        print("PASS: iCloud PC sync merge, .local → IPv4 normalisation, legacy payloads, fingerprint matching, token fill-in, no-op republish, removals, secondary addresses and the LAN/secondary route; tokens in iCloud Keychain")
    }

    private static let wifi = OrbitNetworkPath.Interface(name: "en0", addresses: ["192.168.1.40", "fe80::1%en0"], mtu: 1500)
    private static let tailscale = OrbitNetworkPath.Interface(name: "utun4", addresses: ["100.101.102.104", "fd7a:115c:a1e0::104"], isPointToPoint: true, mtu: 1280)

    /// How this device reaches an address, from the local address the system picks and the interface that has it.
    static func checkNetworkPaths() {
        let cellular = OrbitNetworkPath.Interface(name: "pdp_ip0", addresses: ["100.72.14.3"], isPointToPoint: true, mtu: 1500)
        let wireGuard = OrbitNetworkPath.Interface(name: "utun5", addresses: ["10.8.0.2"], isPointToPoint: true)
        let pppoe = OrbitNetworkPath.Interface(name: "en7", addresses: ["10.0.0.9"], mtu: 1400)
        let unknownMTU = OrbitNetworkPath.Interface(name: "en8", addresses: ["10.0.0.10"])
        let all = [wifi, tailscale, cellular, wireGuard, pppoe, unknownMTU]
        for (local, name, tunnel, viaTailscale, small) in [
            ("192.168.1.40", "en0", false, false, false), ("100.101.102.104", "utun4", true, true, true),
            ("fd7a:115c:a1e0::104", "utun4", true, true, true),
            // A carrier's own 100.64.0.0/10 address is not Tailscale's.
            ("100.72.14.3", "pdp_ip0", true, false, true),
            ("10.8.0.2", "utun5", true, false, true), ("10.0.0.9", "en7", false, false, true), ("10.0.0.10", "en8", false, false, false),
        ] {
            let path = OrbitNetworkPath(localAddress: local, among: all)
            check(path?.interface.name == name && path?.isTunnel == tunnel && path?.isTailscale == viaTailscale && path?.needsSmallPackets == small,
                  "\(local): \(String(describing: path))")
        }
        check(OrbitNetworkPath(localAddress: "10.1.1.1", among: all) == nil, "no interface has the address: unknown")

        // The real thing, without the network: loopback always has a route, and names are never looked up.
        check(OrbitNetworkPath(to: "127.0.0.1")?.localAddress == "127.0.0.1" && OrbitNetworkPath(to: "::1")?.localAddress == "::1", "loopback")
        check((OrbitNetworkPath(to: "127.0.0.1")?.interface.mtu ?? 0) > 1500 && OrbitNetworkPath(to: "127.0.0.1")?.needsSmallPackets == false, "loopback's MTU")
        for name in ["localhost", "PC2.local", "gaming-pc.tail1234.ts.net", "", "192.168.1"] {
            check(OrbitNetworkPath(to: name) == nil, "\(name) is not a numeric address")
        }
    }

    /// Away from home the LAN address may still answer, passed on by a Tailscale subnet router there.
    static func checkDetour() {
        let lan = "192.168.1.196", secondary = "100.101.102.103", t0 = Date(timeIntervalSince1970: 20_000)
        let atHome = OrbitNetworkPath(localAddress: "192.168.1.40", among: [wifi, tailscale])
        let away = OrbitNetworkPath(localAddress: "100.101.102.104", among: [wifi, tailscale])
        check(OrbitNetworkPath.isDetour(away, primary: lan, secondary: "pc.tail1234.ts.net"), "a MagicDNS name goes straight too")
        check(!OrbitNetworkPath.isDetour(atHome, primary: lan, secondary: secondary) && !OrbitNetworkPath.isDetour(nil, primary: lan, secondary: secondary),
              "Wi-Fi, or an unknown way, is no detour")
        check(!OrbitNetworkPath.isDetour(away, primary: lan, secondary: "10.8.0.2"), "another VPN's address may not answer over Tailscale")
        check(!OrbitNetworkPath.isDetour(away, primary: "100.101.102.103", secondary: "pc.tail1234.ts.net"), "the PC's own Tailscale address is no detour")

        // At home: as ever.
        var route = OrbitAddressRoute(primary: lan, secondary: secondary)
        route.follow(atHome)
        check(route.first == lan && route.preferred == lan && route.addressToRetry(now: t0) == nil, "at home the LAN address goes first")

        // Leaving: the secondary address first; other requests stay where the PC answered until it does.
        route.follow(away)
        check(route.isDetour && route.first == secondary && route.second == lan && route.current == lan, "away the secondary address goes first")
        check(route.timeout(for: lan) >= 6, "the detour gets as long as the secondary address")
        check(route.addressToRetry(now: t0) == nil, "no second request to the address the next poll asks anyway")
        check(route.answered(secondary, now: t0) && route.current == secondary, "and stays in use")
        for seconds in stride(from: 0.0, through: 300, by: 2) {
            route.follow(away)
            check(route.first == secondary && route.addressToRetry(now: t0.addingTimeInterval(seconds)) == nil, "nothing pulls it back to the detour")
        }

        // Home again: the LAN address is tried at once, in the background.
        route.follow(atHome)
        check(route.first == secondary && route.addressToRetry(now: t0) == lan && route.answered(lan, now: t0) && route.first == lan, "back home")

        // The secondary address does not answer: the detour serves, and the secondary address gets a try a minute.
        route.follow(away)
        check(!route.answered(lan, now: t0) && route.current == lan && route.first == lan && route.second == secondary, "the LAN address answered instead")
        route.follow(away)
        check(route.first == lan && route.addressToRetry(now: t0.addingTimeInterval(59)) == nil, "not again on every poll")
        check(route.addressToRetry(now: t0.addingTimeInterval(61)) == secondary && route.first == lan, "after a minute, in the background")
        check(route.addressToRetry(now: t0.addingTimeInterval(63)) == nil, "once a minute")
        route.networkChanged()
        check(route.first == secondary, "a network change gives it another chance at once")
        check(route.answered(secondary, now: t0) && route.current == secondary, "answered")

        // Opened away from home with the path of last time.
        var restored = OrbitAddressRoute(primary: lan, secondary: secondary, usesSecondary: true)
        restored.follow(away)
        check(restored.first == secondary && restored.addressToRetry(now: t0) == nil, "a restored secondary path stays")
        var single = OrbitAddressRoute(primary: lan)
        single.follow(away)
        check(!single.isDetour && single.first == lan && single.second == nil, "without a secondary address nothing changes")
    }
}
