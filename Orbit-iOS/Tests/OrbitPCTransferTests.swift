import CryptoKit
import Foundation
import Network

func check(_ condition: Bool, _ message: String, file: StaticString = #file, line: UInt = #line) {
    if !condition { print("FAIL: \(message) (\(file):\(line))"); exit(1) }
}

/// Collects events from the transfer queues so the test can wait for one.
final class Events<Event: Sendable>: @unchecked Sendable {
    private let lock = NSCondition()
    private var events: [Event] = []

    func append(_ event: Event) { lock.lock(); events.append(event); lock.broadcast(); lock.unlock() }

    func wait<T>(seconds: Double = 10, _ match: (Event) -> T?) -> T? {
        let deadline = Date().addingTimeInterval(seconds)
        lock.lock(); defer { lock.unlock() }
        while true {
            if let index = events.firstIndex(where: { match($0) != nil }) { return match(events.remove(at: index)) }
            if !lock.wait(until: deadline) { return nil }
        }
    }
}

func pc(_ id: String, token: String) -> OrbitSyncedPCItem {
    OrbitSyncedPCItem(id: id, name: "PC \(id)", address: "192.168.1.\(id.count + 10)", agentPort: 8765, securePort: 8766,
                      certificateFingerprint: String(repeating: "ab", count: 32), macAddress: "AA:BB:CC:DD:EE:FF",
                      subnetMask: "255.255.255.0", broadcastAddress: "192.168.1.255", wolPort: 9, lastKnownIPv4: "",
                      apiToken: token, isSelected: id == "1")
}

@main
enum OrbitPCTransferTests {
    static func main() throws {
        // 1. Both sides derive the same 6-digit code and box key; a different key or code opens nothing.
        let phone = Curve25519.KeyAgreement.PrivateKey(), tv = Curve25519.KeyAgreement.PrivateKey()
        let phoneKey = phone.publicKey.rawRepresentation, tvKey = tv.publicKey.rawRepresentation
        let commitment = OrbitPCTransfer.commitment(phoneKey: phoneKey)
        let transcript = OrbitPCTransfer.transcript(commitment: commitment, receiverKey: tvKey, receiverName: "Living Room", phoneKey: phoneKey)
        let phoneShared = try phone.sharedSecretFromKeyAgreement(with: tv.publicKey)
        let tvShared = try tv.sharedSecretFromKeyAgreement(with: phone.publicKey)
        let code = OrbitPCTransfer.code(shared: phoneShared, transcript: transcript)
        check(code.count == 6 && code.allSatisfy(\.isNumber), "the code should be 6 digits, got \(code)")
        check(code == OrbitPCTransfer.code(shared: tvShared, transcript: transcript), "both sides should show the same code")
        let otherTranscript = OrbitPCTransfer.transcript(commitment: commitment, receiverKey: tvKey, receiverName: "Bedroom", phoneKey: phoneKey)
        check(OrbitPCTransfer.code(shared: phoneShared, transcript: otherTranscript) != code
              || OrbitPCTransfer.boxKey(shared: phoneShared, code: code, transcript: otherTranscript)
                 != OrbitPCTransfer.boxKey(shared: phoneShared, code: code, transcript: transcript),
              "a different receiver name should change the exchange")
        let items = [pc("1", token: "secret-token-one"), pc("22", token: "secret-token-two")]
        let key = OrbitPCTransfer.boxKey(shared: phoneShared, code: code, transcript: transcript)
        let box = try OrbitPCTransfer.seal(items, key: key, transcript: transcript)
        check(!String(decoding: box, as: UTF8.self).contains("secret-token"), "tokens must not travel in the clear")
        check(try OrbitPCTransfer.open(box, key: OrbitPCTransfer.boxKey(shared: tvShared, code: code, transcript: transcript),
                                       transcript: transcript) == items, "the receiver should open the box")
        let wrongCode = code == "000000" ? "000001" : "000000"
        check((try? OrbitPCTransfer.open(box, key: OrbitPCTransfer.boxKey(shared: tvShared, code: wrongCode, transcript: transcript),
                                         transcript: transcript)) == nil, "a key from another code must not open the box")
        check((try? OrbitPCTransfer.open(box, key: key, transcript: otherTranscript)) == nil, "the box is bound to the exchange")
        let attacker = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
        check(OrbitPCTransfer.commitment(phoneKey: attacker) != commitment, "a swapped iPhone key must fail the commitment")
        check(OrbitPCTransfer.codesMatch(" \(code.prefix(3)) \(code.suffix(3)) ", code), "spaces in the typed code are ignored")
        check(!OrbitPCTransfer.codesMatch(String(code.prefix(5)), code), "a short code never matches")
        check(!OrbitPCTransfer.codesMatch(wrongCode, code), "a wrong code never matches")
        check(OrbitPCTransfer.cleanName(String(repeating: "x", count: 70)).count == 60, "names stop at 60 characters")
        check(OrbitPCTransfer.cleanName("   ") == "Apple TV", "an empty name becomes Apple TV")
        print("ok: code, commitment and AES-GCM box")

        // 2. Over a real loopback connection (no Bonjour): a wrong code sends nothing, the right one delivers.
        let sent = Events<OrbitPCTransferSender.Event>(), received = Events<OrbitPCTransferReceiver.Event>()
        let sender = OrbitPCTransferSender(advertises: false) { sent.append($0) }
        sender.start()
        guard let port = sent.wait({ event -> UInt16? in if case .listening(let port) = event { return port }; return nil }) else {
            check(false, "the sender should listen"); return
        }
        // Padded on purpose: both sides must normalize the name the same way, or the code and key differ.
        let receiver = OrbitPCTransferReceiver(deviceName: "  Living Room \n") { received.append($0) }
        receiver.connect(to: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!))
        guard let shown = received.wait({ event -> String? in if case .code(let code) = event { return code }; return nil }) else {
            check(false, "the receiver should show a code"); return
        }
        let waiting = sent.wait { event -> [OrbitPCTransferSender.Receiver]? in
            if case .waiting(let list) = event, !list.isEmpty { return list }; return nil
        }
        check(waiting?.map(\.name) == ["Living Room"], "the iPhone should list the waiting receiver, got \(String(describing: waiting))")
        sender.send(code: shown == "123456" ? "654321" : "123456", items: items)
        check(sent.wait { event -> Bool? in if case .codeDidNotMatch = event { return true }; return nil } == true, "a wrong code is refused")
        check(received.wait(seconds: 1) { event -> Bool? in if case .received = event { return true }; return nil } == nil,
              "nothing may arrive after a wrong code")
        sender.send(code: shown, items: items)
        let delivered = received.wait { event -> [OrbitSyncedPCItem]? in if case .received(let list) = event { return list }; return nil }
        check(delivered == items, "the receiver should get the PCs with their tokens")
        let done = sent.wait { event -> Int? in if case .sent(to: "Living Room", let count) = event { return count }; return nil }
        check(done == 2, "the iPhone should hear that 2 PCs arrived, got \(String(describing: done))")

        // 3. Leaving the screen drops a receiver that is still waiting; it reports the interruption.
        let second = OrbitPCTransferReceiver(deviceName: "Bedroom") { received.append($0) }
        second.connect(to: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!))
        check(received.wait { event -> String? in if case .code(let code) = event { return code }; return nil } != nil, "second code")
        sender.stop()
        check(received.wait { event -> Bool? in if case .interrupted = event { return true }; return nil } == true,
              "the receiver should notice the iPhone stopped sending")
        second.stop()
        receiver.stop()
        print("ok: loopback transfer, wrong code refused, stop drops receivers")
    }
}
