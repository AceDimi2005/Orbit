import Foundation
import GameController

/// Shakes, presses back and lights up the connected controller without a PC, one part after the other. It tells
/// whether something that is missing in a game is missing here already, and passes on what the system says about it.
@MainActor
public final class MoonlightControllerCheck: ObservableObject {
    public enum Part: String, CaseIterable, Identifiable, Sendable {
        case left, right, rightTrigger, leftTrigger, light
        public var id: String { rawValue }
    }

    public enum Outcome: Equatable, Sendable {
        /// Sent to the controller; only the person holding it knows whether it was felt.
        case played
        /// This controller doesn't have it.
        case missing
        case failed(String)
    }

    @Published public private(set) var name: String?
    @Published public private(set) var playing: Part?
    @Published public private(set) var outcomes: [Part: Outcome] = [:]
    private var task: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    public init() {
        let center = NotificationCenter.default
        for event in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            observers.append(center.addObserver(forName: event, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.look() }
            })
        }
        look()
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    private var controller: GCController? {
        let all = GCController.controllers().filter { $0.extendedGamepad != nil }
        return all.first { $0.extendedGamepad is GCDualSenseGamepad } ?? all.first
    }

    private func look() { name = controller.map { $0.vendorName ?? $0.productCategory } }

    public var isRunning: Bool { task != nil }

    public func start() {
        guard task == nil, let controller else { return }
        outcomes = [:]
        task = Task { [weak self] in
            await self?.run(controller)
            self?.playing = nil
            self?.task = nil
        }
    }

    public func stop() { task?.cancel() }

    private func run(_ controller: GCController) async {
        let haptics = MoonlightControllerHaptics(controller: controller)
        for part in [Part.left, .right] {
            guard !Task.isCancelled else { break }
            guard controller.haptics != nil else { outcomes[part] = .missing; continue }
            playing = part
            haptics.rumble(low: part == .left ? 52_000 : 0, high: part == .right ? 52_000 : 0)
            await pause(1.6)
            let problem = await haptics.problem()
            haptics.rumble(low: 0, high: 0)
            outcomes[part] = problem.map(Outcome.failed) ?? .played
            await pause(0.3)
        }
        haptics.stop()

        let dualSense = controller.extendedGamepad as? GCDualSenseGamepad
        for part in [Part.rightTrigger, .leftTrigger] {
            guard !Task.isCancelled else { break }
            guard let trigger = part == .rightTrigger ? dualSense?.rightTrigger : dualSense?.leftTrigger else { outcomes[part] = .missing; continue }
            playing = part
            trigger.setModeWeaponWithStartPosition(0.3, endPosition: 0.6, resistiveStrength: 1)
            await pause(3.5)
            trigger.setModeOff()
            outcomes[part] = .played
        }

        guard !Task.isCancelled else { return }
        guard let light = controller.light else { outcomes[.light] = .missing; return }
        playing = .light
        let before = light.color
        for color in [(1, 0, 0), (0, 1, 0), (0, 0, 1)] as [(Float, Float, Float)] where !Task.isCancelled {
            light.color = GCColor(red: color.0, green: color.1, blue: color.2)
            await pause(0.8)
        }
        light.color = before
        outcomes[.light] = .played
    }

    private func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
}
