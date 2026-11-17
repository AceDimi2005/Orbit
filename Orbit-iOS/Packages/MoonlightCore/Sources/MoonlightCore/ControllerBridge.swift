import Foundation
import GameController
#if canImport(CoreHaptics)
import CoreHaptics
#endif

/// One moment of a gamepad as the host sees it: Xbox button flags (A_FLAG…), triggers 0…255 and sticks
/// -32768…32767 with up positive. The on-screen controller builds these.
public struct MoonlightGamepadState: Equatable, Sendable {
    public var buttons: Int32 = 0
    public var leftTrigger: UInt8 = 0
    public var rightTrigger: UInt8 = 0
    public var leftStickX: Int16 = 0
    public var leftStickY: Int16 = 0
    public var rightStickX: Int16 = 0
    public var rightStickY: Int16 = 0

    public init() {}

    public static let a = A_FLAG, b = B_FLAG, x = X_FLAG, y = Y_FLAG
    public static let up = UP_FLAG, down = DOWN_FLAG, left = LEFT_FLAG, right = RIGHT_FLAG
    public static let leftBumper = LB_FLAG, rightBumper = RB_FLAG
    public static let start = PLAY_FLAG, back = BACK_FLAG, guide = SPECIAL_FLAG
    public static let leftStickClick = LS_CLK_FLAG, rightStickClick = RS_CLK_FLAG

    /// A stick axis from -1…1.
    public static func axis(_ value: Double) -> Int16 {
        guard value.isFinite else { return 0 }
        return Int16(max(-32768, min(32767, (value * 32767).rounded())))
    }
}

/// Forwards connected game controllers (and the Siri Remote on tvOS) to the host and plays rumble.
///
/// The value handlers live on the shared `GCController` objects, so only one bridge can own them. A stream
/// that starts while the previous one is still being torn down takes them over (`start`), and the older
/// bridge then leaves them alone when its late `stop` runs.
final class MoonlightControllerBridge {
    private var observers: [NSObjectProtocol] = []
    private var slots: [ObjectIdentifier: Int] = [:]
    private var controllers: [Int: GCController] = [:]
    /// Siri Remotes (micro gamepads): they move the pointer and take no gamepad slot.
    private var remotes: [ObjectIdentifier: GCController] = [:]
    private var rumblers: [Int: MoonlightRumble] = [:]
    private var remoteLastPoint: CGPoint?
    private var active = false
    /// The on-screen controller's slot while it is shown; it never shares a slot with a physical controller.
    private(set) var virtualSlot: Int?
    /// The on-screen controller steps aside when a physical controller connects (its Automatic mode): it lets go of
    /// its slot first, so the physical controller becomes the first gamepad on the PC.
    private var virtualYieldsToPhysical = false
    private var virtualState = MoonlightGamepadState()
    /// Physical gamepads forwarded right now (Siri Remotes not counted). Called on the main queue.
    var onPhysicalControllersChanged: ((Int) -> Void)?
    /// The on-screen controller let go of its slot for a physical controller.
    var onVirtualYielded: (() -> Void)?

    /// The bridge whose handlers are installed on the controllers right now.
    @MainActor private static weak var owner: MoonlightControllerBridge?

    private var activeMask: Int16 {
        let physical = controllers.keys.reduce(Int16(0)) { $0 | Int16(1 << $1) }
        return virtualSlot.map { physical | Int16(1 << $0) } ?? physical
    }

    var physicalControllerCount: Int { controllers.count }

    /// Whether this bridge's handlers are the ones installed on the controllers.
    @MainActor var ownsControllers: Bool { Self.owner === self }

    @MainActor
    func start() {
        guard !active else { return }
        if let previous = Self.owner, previous !== self { previous.yieldControllers() }
        Self.owner = self
        active = true
        GCController.shouldMonitorBackgroundEvents = true
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
            if let controller = note.object as? GCController { self?.attach(controller) }
        })
        observers.append(center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] note in
            if let controller = note.object as? GCController { self?.detach(controller) }
        })
        GCController.controllers().forEach(attach)
    }

    /// Stops forwarding. The controllers' handlers are cleared only while they are still this bridge's: a newer
    /// stream may already have installed its own.
    @MainActor
    func stop() {
        let owned = ownsControllers
        if owned { Self.owner = nil }
        release(clearingHandlers: owned)
    }

    /// A newer stream is taking the controllers over: stop listening and rumbling, but leave the handlers,
    /// which it replaces right away.
    @MainActor
    private func yieldControllers() {
        release(clearingHandlers: false)
    }

    @MainActor
    private func release(clearingHandlers: Bool) {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        if clearingHandlers {
            for controller in Array(controllers.values) + Array(remotes.values) {
                controller.extendedGamepad?.valueChangedHandler = nil
                controller.microGamepad?.dpad.valueChangedHandler = nil
                controller.microGamepad?.buttonA.pressedChangedHandler = nil
                controller.microGamepad?.buttonX.pressedChangedHandler = nil
            }
        }
        rumblers.values.forEach { $0.stop() }
        rumblers.removeAll()
        controllers.removeAll()
        remotes.removeAll()
        slots.removeAll()
        remoteLastPoint = nil
        virtualSlot = nil
        virtualState = MoonlightGamepadState()
        active = false
        onPhysicalControllersChanged?(0)
    }

    // MARK: On-screen controller

    /// Shows the on-screen controller to the host as one more Xbox gamepad, or takes it away. Returns false when
    /// every slot is taken (four physical controllers).
    @MainActor @discardableResult
    func setVirtualGamepad(active wanted: Bool, yieldsToPhysical: Bool) -> Bool {
        virtualYieldsToPhysical = yieldsToPhysical
        if !wanted { removeVirtualGamepad(); return true }
        guard active else { return false }
        if virtualSlot != nil { return true }
        guard let slot = (0..<4).first(where: { controllers[$0] == nil }) else { return false }
        virtualSlot = slot
        virtualState = MoonlightGamepadState()
        let supported = A_FLAG | B_FLAG | X_FLAG | Y_FLAG | UP_FLAG | DOWN_FLAG | LEFT_FLAG | RIGHT_FLAG | LB_FLAG | RB_FLAG
            | PLAY_FLAG | BACK_FLAG | LS_CLK_FLAG | RS_CLK_FLAG | SPECIAL_FLAG
        LiSendControllerArrivalEvent(UInt8(slot), UInt16(bitPattern: activeMask), UInt8(LI_CTYPE_XBOX), UInt32(supported), UInt16(LI_CCAP_ANALOG_TRIGGERS))
        sendVirtual()
        return true
    }

    /// The on-screen controller's new state; ignored while it has no slot.
    @MainActor
    func updateVirtualGamepad(_ state: MoonlightGamepadState) {
        guard virtualSlot != nil, state != virtualState else { return }
        virtualState = state
        sendVirtual()
    }

    private func sendVirtual() {
        guard let slot = virtualSlot else { return }
        let state = virtualState
        LiSendMultiControllerEvent(Int16(slot), activeMask, state.buttons, state.leftTrigger, state.rightTrigger,
                                   state.leftStickX, state.leftStickY, state.rightStickX, state.rightStickY)
    }

    private func removeVirtualGamepad() {
        guard let slot = virtualSlot else { return }
        virtualSlot = nil
        virtualState = MoonlightGamepadState()
        // Zeroed state with the updated mask tells the host the pad is gone (as for a physical controller).
        LiSendMultiControllerEvent(Int16(slot), activeMask, 0, 0, 0, 0, 0, 0, 0)
    }

    /// Called from a library thread.
    func rumble(controller index: UInt16, low: UInt16, high: UInt16) {
        DispatchQueue.main.async { [self] in
            guard active, let controller = controllers[Int(index)] else { return }
            if rumblers[Int(index)] == nil { rumblers[Int(index)] = MoonlightRumble(controller: controller) }
            rumblers[Int(index)]?.set(intensity: Float(max(low, high)) / 65535)
        }
    }

    /// Internal for tests; connected controllers arrive through `start` and the connect notification.
    func attach(_ controller: GCController) {
        let key = ObjectIdentifier(controller)
        guard slots[key] == nil else { return }
        if let pad = controller.extendedGamepad {
            if virtualSlot != nil, virtualYieldsToPhysical {
                removeVirtualGamepad()
                onVirtualYielded?()
            }
            guard let slot = (0..<4).first(where: { controllers[$0] == nil && $0 != virtualSlot }) else { return }
            slots[key] = slot
            controllers[slot] = controller
            let type: Int32
            if pad is GCXboxGamepad { type = LI_CTYPE_XBOX }
            else if pad is GCDualShockGamepad || pad is GCDualSenseGamepad { type = LI_CTYPE_PS }
            else if controller.productCategory.localizedCaseInsensitiveContains("switch") || controller.productCategory.localizedCaseInsensitiveContains("nintendo") { type = LI_CTYPE_NINTENDO }
            else { type = LI_CTYPE_UNKNOWN }
            var capabilities = Int32(LI_CCAP_ANALOG_TRIGGERS)
            if controller.haptics != nil { capabilities |= LI_CCAP_RUMBLE }
            var supported = A_FLAG | B_FLAG | X_FLAG | Y_FLAG | UP_FLAG | DOWN_FLAG | LEFT_FLAG | RIGHT_FLAG | LB_FLAG | RB_FLAG
                | PLAY_FLAG | BACK_FLAG | LS_CLK_FLAG | RS_CLK_FLAG | SPECIAL_FLAG
            if pad is GCDualShockGamepad || pad is GCDualSenseGamepad { supported |= TOUCHPAD_FLAG }
            LiSendControllerArrivalEvent(UInt8(slot), UInt16(bitPattern: activeMask), UInt8(type), UInt32(supported), UInt16(capabilities))
            pad.valueChangedHandler = { [weak self] pad, _ in self?.send(pad, slot: slot) }
            send(pad, slot: slot)
            onPhysicalControllersChanged?(controllers.count)
        } else if let micro = controller.microGamepad {
            attachRemote(controller, micro)
        }
    }

    private func detach(_ controller: GCController) {
        let key = ObjectIdentifier(controller)
        guard let slot = slots.removeValue(forKey: key) else { return }
        // A Siri Remote has no gamepad slot to report gone.
        guard slot >= 0 else { remotes.removeValue(forKey: key); remoteLastPoint = nil; return }
        controllers.removeValue(forKey: slot)
        rumblers.removeValue(forKey: slot)?.stop()
        // Zeroed state with the updated mask tells the host the pad is gone.
        LiSendMultiControllerEvent(Int16(slot), activeMask, 0, 0, 0, 0, 0, 0, 0)
        onPhysicalControllersChanged?(controllers.count)
    }

    private func send(_ pad: GCExtendedGamepad, slot: Int) {
        var flags: Int32 = 0
        if pad.buttonA.isPressed { flags |= A_FLAG }
        if pad.buttonB.isPressed { flags |= B_FLAG }
        if pad.buttonX.isPressed { flags |= X_FLAG }
        if pad.buttonY.isPressed { flags |= Y_FLAG }
        if pad.dpad.up.isPressed { flags |= UP_FLAG }
        if pad.dpad.down.isPressed { flags |= DOWN_FLAG }
        if pad.dpad.left.isPressed { flags |= LEFT_FLAG }
        if pad.dpad.right.isPressed { flags |= RIGHT_FLAG }
        if pad.leftShoulder.isPressed { flags |= LB_FLAG }
        if pad.rightShoulder.isPressed { flags |= RB_FLAG }
        if pad.buttonMenu.isPressed { flags |= PLAY_FLAG }
        if pad.buttonOptions?.isPressed == true { flags |= BACK_FLAG }
        if pad.buttonHome?.isPressed == true { flags |= SPECIAL_FLAG }
        if pad.leftThumbstickButton?.isPressed == true { flags |= LS_CLK_FLAG }
        if pad.rightThumbstickButton?.isPressed == true { flags |= RS_CLK_FLAG }
        if let dualShock = pad as? GCDualShockGamepad, dualShock.touchpadButton.isPressed { flags |= TOUCHPAD_FLAG }
        if let dualSense = pad as? GCDualSenseGamepad, dualSense.touchpadButton.isPressed { flags |= TOUCHPAD_FLAG }

        func trigger(_ value: Float) -> UInt8 { UInt8(max(0, min(255, (value * 255).rounded()))) }
        func axis(_ value: Float) -> Int16 { Int16(max(-32768, min(32767, (value * 32767).rounded()))) }
        LiSendMultiControllerEvent(Int16(slot), activeMask, flags,
                                   trigger(pad.leftTrigger.value), trigger(pad.rightTrigger.value),
                                   axis(pad.leftThumbstick.xAxis.value), axis(pad.leftThumbstick.yAxis.value),
                                   axis(pad.rightThumbstick.xAxis.value), axis(pad.rightThumbstick.yAxis.value))
    }

    /// Siri Remote: the touch surface moves the pointer, click is a left click, play/pause a right click.
    private func attachRemote(_ controller: GCController, _ micro: GCMicroGamepad) {
        slots[ObjectIdentifier(controller)] = -1
        remotes[ObjectIdentifier(controller)] = controller
        micro.reportsAbsoluteDpadValues = true
        micro.allowsRotation = true
        micro.dpad.valueChangedHandler = { [weak self] _, x, y in self?.remoteMoved(x: x, y: y) }
        micro.buttonA.pressedChangedHandler = { _, _, pressed in LiSendMouseButtonEvent(pressed ? 0x07 : 0x08, BUTTON_LEFT) }
        micro.buttonX.pressedChangedHandler = { _, _, pressed in LiSendMouseButtonEvent(pressed ? 0x07 : 0x08, BUTTON_RIGHT) }
    }

    private func remoteMoved(x: Float, y: Float) {
        if x == 0, y == 0 { remoteLastPoint = nil; return }
        let point = CGPoint(x: CGFloat(x), y: CGFloat(y))
        defer { remoteLastPoint = point }
        guard let last = remoteLastPoint else { return }
        let dx = Int(((point.x - last.x) * 900).rounded())
        let dy = Int(((last.y - point.y) * 900).rounded())
        if dx != 0 || dy != 0 { LiSendMouseMoveEvent(Int16(clamping: dx), Int16(clamping: dy)) }
    }
}

/// Continuous haptic player driven by the host's rumble values.
final class MoonlightRumble {
    #if canImport(CoreHaptics)
    private var engine: CHHapticEngine?
    private var player: CHHapticAdvancedPatternPlayer?
    private var playing = false

    init(controller: GCController) {
        engine = controller.haptics?.createEngine(withLocality: .default)
        try? engine?.start()
    }

    func set(intensity: Float) {
        guard let engine else { return }
        if intensity <= 0.02 {
            if playing { try? player?.stop(atTime: CHHapticTimeImmediate); playing = false }
            return
        }
        if player == nil {
            let event = CHHapticEvent(eventType: .hapticContinuous,
                                      parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
                                                   CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.4)],
                                      relativeTime: 0, duration: 3600)
            if let pattern = try? CHHapticPattern(events: [event], parameters: []) {
                player = try? engine.makeAdvancedPlayer(with: pattern)
            }
        }
        guard let player else { return }
        if !playing {
            try? engine.start()
            try? player.start(atTime: CHHapticTimeImmediate)
            playing = true
        }
        try? player.sendParameters([CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: intensity, relativeTime: 0)],
                                   atTime: CHHapticTimeImmediate)
    }

    func stop() {
        try? player?.stop(atTime: CHHapticTimeImmediate)
        engine?.stop(completionHandler: nil)
        playing = false
    }
    #else
    init(controller: GCController) {}
    func set(intensity: Float) {}
    func stop() {}
    #endif
}
