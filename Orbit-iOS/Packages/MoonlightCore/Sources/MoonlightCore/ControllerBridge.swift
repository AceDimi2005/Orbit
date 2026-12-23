import CMoonlight
import Foundation
import GameController
#if os(macOS)
import CoreAudio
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

/// Forwards connected game controllers (and the Siri Remote on tvOS) to the host and plays back what games do to
/// them: rumble, and on a DualSense its haptics, adaptive triggers, light and speaker.
///
/// A controller is announced to the host once the connection is up (`connectionEstablished`): the host ignores
/// anything sent earlier, and a button pressed before the announcement would make it guess an Xbox controller.
///
/// The value handlers live on the shared `GCController` objects, so only one bridge can own them. A stream
/// that starts while the previous one is still being torn down takes them over (`start`), and the older
/// bridge then leaves them alone when its late `stop` runs.
final class MoonlightControllerBridge {
    private var observers: [NSObjectProtocol] = []
    private var slots: [ObjectIdentifier: Int] = [:]
    private var controllers: [Int: GCController] = [:]
    private var pads: [Int: Pad] = [:]
    /// Siri Remotes (micro gamepads): they move the pointer and take no gamepad slot.
    private var remotes: [ObjectIdentifier: GCController] = [:]
    private var remoteLastPoint: CGPoint?
    private var active = false
    /// The host takes input now.
    private var connected = false
    /// Controllers the host has been told about (for tests).
    private(set) var announced = 0
    /// Slots the host was told to empty when the connection came up (for tests).
    private(set) var cleared: [Int] = []
    /// Slots Sunshine has a controller for in this stream.
    private var hosted: Set<Int> = []
    /// The slots emptied again before the stream ended (for tests).
    private(set) var released: [Int] = []
    /// The PC can plug in a software DualSense, so a controller Sunshine keeps after this stream would sit beside it.
    private var sharesPC = false
    private var batteryTimer: Timer?
    #if os(macOS)
    private var usbOutputs: [Int: MoonlightControllerUSBAudio] = [:]
    private var usbListener: AudioObjectPropertyListenerBlock?
    #endif
    let audio = MoonlightControllerAudio()
    var options: MoonlightControllerOptions
    /// The on-screen controller's slot while it is shown; it never shares a slot with a physical controller.
    private(set) var virtualSlot: Int?
    /// The on-screen controller steps aside when a physical controller connects (its Automatic mode): it lets go of
    /// its slot first, so the physical controller becomes the first gamepad on the PC.
    private var virtualYieldsToPhysical = false
    private var virtualState = MoonlightGamepadState()
    /// PC Companion's software DualSense for this stream, set before `start`. The first DualSense uses it instead of
    /// Sunshine, which is then never told about that controller: games would see it twice.
    var dualSenseLink: MoonlightDualSenseLink?
    private var relay: (slot: Int, driver: MoonlightDualSenseRelay)?
    /// Called on the main queue.
    var onDualSenseStatusChanged: ((MoonlightDualSenseStatus) -> Void)?
    /// Physical gamepads forwarded right now (Siri Remotes not counted). Called on the main queue.
    var onPhysicalControllersChanged: ((Int) -> Void)?
    /// The on-screen controller let go of its slot for a physical controller.
    var onVirtualYielded: (() -> Void)?

    init(options: MoonlightControllerOptions = MoonlightControllerOptions()) {
        self.options = options
    }

    /// What a gamepad in a slot has besides its buttons, and what it looked like before the stream.
    private final class Pad {
        let controller: GCController
        let gamepad: GCExtendedGamepad
        let profile: MoonlightControllerProfile
        var haptics: MoonlightControllerHaptics?
        var motion: MoonlightMotionForwarder?
        var touches = [MoonlightControllerSensors.Touch(), MoonlightControllerSensors.Touch()]
        var battery: (state: UInt8, percentage: UInt8)?
        /// What PC Companion's DualSense asked for last.
        var asked: MoonlightDualSenseMessage.State?
        private let color: GCColor?
        private var gestures: [(GCControllerElement, GCControllerElement.SystemGestureState)] = []

        init(controller: GCController, gamepad: GCExtendedGamepad, profile: MoonlightControllerProfile) {
            self.controller = controller
            self.gamepad = gamepad
            self.profile = profile
            color = controller.light?.color
            #if !os(tvOS)
            // The PS (Xbox) and Create (Share) buttons belong to the game while it streams. Not on Apple TV, where
            // they are the way back to the system.
            for button in [gamepad.buttonHome, gamepad.buttonOptions].compactMap({ $0 }) {
                gestures.append((button, button.preferredSystemGestureState))
                button.preferredSystemGestureState = .disabled
            }
            #endif
        }

        func has(_ capability: Int32) -> Bool { profile.capabilities & capability != 0 }

        /// Leaves the controller as it was found.
        func restore() {
            haptics?.stop()
            motion?.stop()
            if let dualSense = gamepad as? GCDualSenseGamepad {
                dualSense.leftTrigger.setModeOff()
                dualSense.rightTrigger.setModeOff()
            }
            if let color, has(LI_CCAP_RGB_LED) { controller.light?.color = color }
            for (button, state) in gestures { button.preferredSystemGestureState = state }
        }
    }

    /// The bridge whose handlers are installed on the controllers right now.
    @MainActor private static weak var owner: MoonlightControllerBridge?

    private var activeMask: Int16 {
        let physical = controllers.keys.reduce(Int16(0)) { $1 == relay?.slot ? $0 : $0 | Int16(1 << $1) }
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
        batteryTimer?.invalidate()
        batteryTimer = nil
        stopRelay()
        dualSenseLink = nil
        #if os(macOS)
        stopUSBOutputs()
        #endif
        pads.keys.forEach { audio.detach(slot: $0) }
        pads.values.forEach { $0.restore() }
        pads.removeAll()
        connected = false
        hosted = []
        sharesPC = false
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
        announceVirtual()
        return true
    }

    private func announceVirtual() {
        guard connected, let slot = virtualSlot else { return }
        hosted.insert(slot)
        LiSendControllerArrivalEvent(UInt8(slot), UInt16(bitPattern: activeMask), UInt8(LI_CTYPE_XBOX),
                                     UInt32(MoonlightControllerProfile.standardButtons), UInt16(LI_CCAP_ANALOG_TRIGGERS))
        sendVirtual()
    }

    /// The on-screen controller's new state; ignored while it has no slot.
    @MainActor
    func updateVirtualGamepad(_ state: MoonlightGamepadState) {
        guard virtualSlot != nil, state != virtualState else { return }
        virtualState = state
        sendVirtual()
    }

    private func sendVirtual() {
        guard connected, let slot = virtualSlot else { return }
        let state = virtualState
        LiSendMultiControllerEvent(Int16(slot), activeMask, state.buttons, state.leftTrigger, state.rightTrigger,
                                   state.leftStickX, state.leftStickY, state.rightStickX, state.rightStickY)
    }

    private func removeVirtualGamepad() {
        guard let slot = virtualSlot else { return }
        virtualSlot = nil
        virtualState = MoonlightGamepadState()
        // Zeroed state with the updated mask tells the host the pad is gone (as for a physical controller).
        if connected { LiSendMultiControllerEvent(Int16(slot), activeMask, 0, 0, 0, 0, 0, 0, 0) }
        hosted.remove(slot)
    }

    // MARK: Connection

    /// The host is ready for input: tell it about every controller that was waiting.
    @MainActor
    func connectionEstablished() {
        guard active, !connected else { return }
        connected = true
        sharesPC = dualSenseLink != nil || relay != nil
        startRelay()
        clearLeftovers()
        pads.keys.sorted().forEach(announce)
        announceVirtual()
        batteryTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.sendBatteries() }
        #if os(macOS)
        watchUSBOutputs()
        #endif
    }

    /// Sunshine keeps a device's controllers plugged into the PC between its streams, and gives them back to the next
    /// one. Whatever an earlier stream left in a slot this one doesn't use has to go: with the DualSense on PC
    /// Companion, games would also see the PS4 controller that Sunshine once made for it.
    private func clearLeftovers() {
        let mask = activeMask
        cleared = (0..<4).filter { mask & Int16(1 << $0) == 0 }
        for slot in cleared { LiSendMultiControllerEvent(Int16(slot), mask, 0, 0, 0, 0, 0, 0, 0) }
    }

    /// Right before the stream ends, while the host still listens: takes this device's controllers off the PC. Sunshine
    /// would keep them for the next stream from this device, and no other device could remove them: a DualSense played
    /// from there would get a PS4 controller at its side. On a PC without the software DualSense they may stay.
    @MainActor
    func releaseHostControllers() {
        guard connected, sharesPC else { return }
        connected = false
        pads.values.forEach { $0.motion?.stop() }
        released = hosted.sorted()
        hosted = []
        for slot in released { LiSendMultiControllerEvent(Int16(slot), 0, 0, 0, 0, 0, 0, 0, 0) }
    }

    // MARK: The DualSense that PC Companion plugs in

    /// Gives the first DualSense to PC Companion, when this stream has a link and nothing uses it yet.
    private func startRelay() {
        guard connected, relay == nil, let link = dualSenseLink, options.playStationFeatures,
              let slot = pads.keys.sorted().first(where: { pads[$0]?.gamepad is GCDualSenseGamepad }) else { return }
        startRelay(slot: slot, link: link)
    }

    /// Internal for tests, which have no DualSense.
    func startRelay(slot: Int, link: MoonlightDualSenseLink, timing: MoonlightDualSenseRelay.Timing = .init()) {
        guard let pad = pads[slot] else { return }
        pad.asked = nil
        let audio = self.audio, haptics = pad.haptics
        audio.attach(slot: slot, owner: MoonlightControllerAudio.newOwner()) { left, right in haptics?.waveform(left: left, right: right) }
        let driver = MoonlightDualSenseRelay(
            link: link, haptics: options.wantsHapticSamples, speaker: options.wantsSpeakerSamples, exclusive: options.dualSenseOnly,
            timing: timing,
            input: { MoonlightDualSenseInput(pad: pad.gamepad, motion: pad.controller.motion, battery: pad.controller.battery) },
            sound: { message in
                switch message {
                case .haptics(let samples): audio.playHaptics(samples, slot: slot)
                case .speaker(let samples, let restarts): audio.playSpeaker(samples, restart: restarts, slot: slot)
                case .state: break
                }
            },
            apply: { [weak self] in self?.apply($0, slot: slot) },
            changed: { [weak self] in self?.relayChanged($0, slot: slot) })
        relay = (slot, driver)
        // Sunshine asked for the motion of the PS4 controller it had here. Nothing takes it now.
        pad.motion?.stop()
        if let motion = pad.controller.motion, motion.sensorsRequireManualActivation { motion.sensorsActive = true }
        driver.start()
    }

    private func relayChanged(_ status: MoonlightDualSenseStatus, slot: Int) {
        if case .fallback = status, relay?.slot == slot {
            // From here on this is an ordinary controller for Sunshine. Not tried again during this stream: games
            // dislike controllers that come and go.
            relay = nil
            dualSenseLink = nil
            endRelay(slot: slot)
            announce(slot)
            #if os(macOS)
            updateUSBOutputs()
            #endif
        }
        onDualSenseStatusChanged?(status)
    }

    private func stopRelay() {
        guard let relay else { return }
        self.relay = nil
        relay.driver.stop()
        endRelay(slot: relay.slot)
        onDualSenseStatusChanged?(.unused)
    }

    private func endRelay(slot: Int) {
        audio.detach(slot: slot)
        if let motion = pads[slot]?.controller.motion, motion.sensorsRequireManualActivation { motion.sensorsActive = false }
    }

    private func apply(_ state: MoonlightDualSenseMessage.State, slot: Int) {
        guard let pad = pads[slot] else { return }
        // Only what changed: every effect and colour is a message to the controller, and a game that rumbles sends a
        // new state many times a second. Repeating the rest restarts trigger effects and delays the light.
        let old = pad.asked
        pad.asked = state
        if options.vibration { pad.haptics?.rumble(low: state.rumbleLow, high: state.rumbleHigh) }
        if options.adaptiveTriggers, let dualSense = pad.gamepad as? GCDualSenseGamepad {
            if state.leftTrigger != old?.leftTrigger { state.leftTrigger.apply(to: dualSense.leftTrigger) }
            if state.rightTrigger != old?.rightTrigger { state.rightTrigger.apply(to: dualSense.rightTrigger) }
        }
        if let light = state.light, light != old?.light, pad.has(LI_CCAP_RGB_LED) {
            pad.controller.light?.color = GCColor(red: Float(light[0]) / 255, green: Float(light[1]) / 255, blue: Float(light[2]) / 255)
        }
        audio.setSpeakerVolume(state.speakerVolume, slot: slot)
    }

    private func announce(_ slot: Int) {
        guard connected, slot != relay?.slot, let pad = pads[slot] else { return }
        announced += 1
        hosted.insert(slot)
        let owner = MoonlightControllerAudio.newOwner()
        if pad.has(Int32(ORBIT_CCAP_CONTROLLER_HAPTICS)) || pad.has(Int32(ORBIT_CCAP_CONTROLLER_SPEAKER)) {
            let haptics = pad.haptics
            audio.attach(slot: slot, owner: owner) { left, right in haptics?.waveform(left: left, right: right) }
        }
        // Right before the arrival, on the same channel, so the host knows the name when it makes the controller.
        if pad.has(Int32(ORBIT_CCAP_CONTROLLER_SPEAKER)) { _ = OrbitSendControllerSpeakerBinding(UInt8(slot), owner) }
        LiSendControllerArrivalEvent(UInt8(slot), UInt16(bitPattern: activeMask), UInt8(pad.profile.type), UInt32(pad.profile.buttons),
                                     UInt16(truncatingIfNeeded: pad.profile.capabilities))
        send(pad.gamepad, slot: slot)
        sendBattery(slot)
    }

    private func sendBatteries() { pads.keys.forEach(sendBattery) }

    private func sendBattery(_ slot: Int) {
        guard connected, slot != relay?.slot, let pad = pads[slot], pad.has(LI_CCAP_BATTERY_STATE), let battery = pad.controller.battery else { return }
        let reading = MoonlightControllerSensors.battery(battery)
        guard pad.battery == nil || pad.battery! != reading else { return }
        pad.battery = reading
        LiSendControllerBatteryEvent(UInt8(slot), reading.state, reading.percentage)
    }

    // MARK: What the game does to the controller (called from library threads)

    /// Not for the DualSense that PC Companion has: Sunshine may still speak for the PS4 controller it once made for
    /// it, and that one's light, rumble and motion requests would get in the way of the game's own.
    private func onPad(_ index: UInt16, _ body: @escaping (Pad) -> Void) {
        DispatchQueue.main.async { [self] in
            guard active, connected, relay?.slot != Int(index), let pad = pads[Int(index)] else { return }
            body(pad)
        }
    }

    func rumble(controller index: UInt16, low: UInt16, high: UInt16) {
        guard options.vibration else { return }
        onPad(index) { $0.haptics?.rumble(low: low, high: high) }
    }

    func rumbleTriggers(controller index: UInt16, left: UInt16, right: UInt16) {
        guard options.vibration else { return }
        onPad(index) { $0.haptics?.rumbleTriggers(left: left, right: right) }
    }

    func setMotion(controller index: UInt16, type: UInt8, rate: UInt16) {
        onPad(index) { $0.motion?.set(type: type, rate: Int(rate)) }
    }

    func setLight(controller index: UInt16, red: UInt8, green: UInt8, blue: UInt8) {
        onPad(index) { pad in
            guard pad.has(LI_CCAP_RGB_LED) else { return }
            pad.controller.light?.color = GCColor(red: Float(red) / 255, green: Float(green) / 255, blue: Float(blue) / 255)
        }
    }

    /// nil leaves that trigger as it is.
    func setTriggers(controller index: UInt16, left: MoonlightTriggerEffect?, right: MoonlightTriggerEffect?) {
        guard options.adaptiveTriggers, options.playStationFeatures else { return }
        onPad(index) { pad in
            guard let dualSense = pad.gamepad as? GCDualSenseGamepad else { return }
            left?.apply(to: dualSense.leftTrigger)
            right?.apply(to: dualSense.rightTrigger)
        }
    }

    // MARK: A DualSense on a USB cable (Mac)

    #if os(macOS)
    /// The sound device appears a moment after the controller does, and comes and goes with the cable.
    private func watchUSBOutputs() {
        guard options.wantsHapticSamples || options.speaker == .controller, usbListener == nil else { return }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.updateUSBOutputs() }
        usbListener = listener
        var address = Self.usbAddress
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        updateUSBOutputs()
    }

    private static let usbAddress = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
                                                               mElement: kAudioObjectPropertyElementMain)

    private func updateUSBOutputs() {
        guard connected, usbListener != nil else { return }
        let slots = pads.keys.sorted().filter { pads[$0]?.gamepad is GCDualSenseGamepad }
        let devices = slots.isEmpty ? [] : MoonlightControllerUSBAudio.connected()
        // Nothing tells which sound device belongs to which controller: only sure when every DualSense has one.
        let pairs = devices.count >= slots.count ? Array(zip(slots, devices)) : []
        for (slot, output) in usbOutputs where !pairs.contains(where: { $0.0 == slot && $0.1 == output.device }) {
            audio.setOutput(nil, slot: slot)
            output.stop()
            usbOutputs.removeValue(forKey: slot)
        }
        for (slot, device) in pairs {
            let output = usbOutputs[slot] ?? MoonlightControllerUSBAudio(device: device)
            usbOutputs[slot] = output
            audio.setOutput(output, slot: slot)
        }
    }

    private func stopUSBOutputs() {
        if let usbListener {
            var address = Self.usbAddress
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, usbListener)
        }
        usbListener = nil
        for (slot, output) in usbOutputs {
            audio.setOutput(nil, slot: slot)
            output.stop()
        }
        usbOutputs.removeAll()
    }
    #endif

    // MARK: Attaching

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
            let kind: MoonlightControllerProfile.Kind
            if pad is GCXboxGamepad { kind = .xbox }
            else if pad is GCDualSenseGamepad { kind = .dualSense }
            else if pad is GCDualShockGamepad { kind = .dualShock }
            else if controller.productCategory.localizedCaseInsensitiveContains("switch") || controller.productCategory.localizedCaseInsensitiveContains("nintendo") { kind = .nintendo }
            else { kind = .other }
            let profile = MoonlightControllerProfile(kind: kind, rumble: controller.haptics != nil,
                                                     triggerRumble: MoonlightControllerHaptics.hasTriggerMotors(controller),
                                                     gyro: controller.motion?.hasRotationRate == true, accelerometer: controller.motion != nil,
                                                     light: controller.light != nil, battery: controller.battery != nil, options: options)
            let entry = Pad(controller: controller, gamepad: pad, profile: profile)
            if controller.haptics != nil, options.vibration { entry.haptics = MoonlightControllerHaptics(controller: controller) }
            if let motion = controller.motion, entry.has(LI_CCAP_GYRO) || entry.has(LI_CCAP_ACCEL) {
                entry.motion = MoonlightMotionForwarder(slot: slot, motion: motion)
            }
            pads[slot] = entry
            pad.valueChangedHandler = { [weak self] pad, _ in self?.send(pad, slot: slot) }
            startRelay()
            announce(slot)
            #if os(macOS)
            updateUSBOutputs()
            #endif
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
        let relayed = relay?.slot == slot
        if relayed { stopRelay() }
        controllers.removeValue(forKey: slot)
        audio.detach(slot: slot)
        pads.removeValue(forKey: slot)?.restore()
        #if os(macOS)
        updateUSBOutputs()
        #endif
        // Zeroed state with the updated mask tells the host the pad is gone.
        if connected, !relayed { LiSendMultiControllerEvent(Int16(slot), activeMask, 0, 0, 0, 0, 0, 0, 0) }
        hosted.remove(slot)
        onPhysicalControllersChanged?(controllers.count)
    }

    /// Fingers on a PlayStation controller's touchpad.
    private func sendTouches(_ pad: GCExtendedGamepad, slot: Int) {
        guard let entry = pads[slot], entry.has(LI_CCAP_TOUCHPAD) else { return }
        let fingers: [GCControllerDirectionPad]
        if let dualSense = pad as? GCDualSenseGamepad { fingers = [dualSense.touchpadPrimary, dualSense.touchpadSecondary] }
        else if let dualShock = pad as? GCDualShockGamepad { fingers = [dualShock.touchpadPrimary, dualShock.touchpadSecondary] }
        else { return }
        for (index, finger) in fingers.enumerated() {
            guard let touch = entry.touches[index].update(x: finger.xAxis.value, y: finger.yAxis.value) else { continue }
            LiSendControllerTouchEvent(UInt8(slot), touch.event.rawValue, UInt32(index), touch.x, touch.y, touch.event == .up ? 0 : 1)
        }
    }

    private func send(_ pad: GCExtendedGamepad, slot: Int) {
        guard connected else { return }
        if let relay, relay.slot == slot { relay.driver.inputChanged(); return }
        sendTouches(pad, slot: slot)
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
        if options.playStationFeatures {
            if let dualShock = pad as? GCDualShockGamepad, dualShock.touchpadButton.isPressed { flags |= TOUCHPAD_FLAG }
            if let dualSense = pad as? GCDualSenseGamepad, dualSense.touchpadButton.isPressed { flags |= TOUCHPAD_FLAG }
        }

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
