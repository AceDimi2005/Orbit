import CoreGraphics
import Foundation

/// Where the on-screen controller's pieces sit. Pure geometry, so the rules are tested on every platform.
///
/// Landscape (iPhone and iPad held sideways): the controls hug the bottom corners like a gamepad's grips, so the
/// middle of the picture stays clear. Left: LT and LB stacked above the left stick, the D-pad to its lower right.
/// Right, mirrored: RT and RB above A/B/X/Y (56–64 pt circles), the right stick to their lower left, under X. View and Menu sit small at the
/// bottom centre. Portrait: two rows along the bottom edge (left stick and A/B/X/Y above the D-pad and the right
/// stick), so the letterboxed picture above stays free.
public struct MoonlightGamepadLayout: Equatable, Sendable {
    public enum Control: String, CaseIterable, Hashable, Sendable {
        case leftStick, rightStick, dpad, a, b, x, y, leftBumper, rightBumper, leftTrigger, rightTrigger, back, start
    }

    /// Each control's frame (sticks: the base circle's square).
    public var frames: [Control: CGRect]
    /// Size multiplier: 1 on a landscape iPhone, larger (capped) on an iPad.
    public var scale: CGFloat

    public func frame(_ control: Control) -> CGRect { frames[control] ?? .zero }

    /// Lays the controls out inside `safeArea` (the view's bounds minus its safe-area insets).
    public static func make(in safeArea: CGRect) -> MoonlightGamepadLayout {
        let area = safeArea.insetBy(dx: 12, dy: 10)
        guard area.width > 80, area.height > 80 else { return MoonlightGamepadLayout(frames: [:], scale: 1) }
        let landscape = area.width >= area.height
        let scale = min(1.3, max(0.8, min(area.width, area.height) / (landscape ? 350 : 370)))
        let stickRadius = 52 * scale
        let dpadSize = 108 * scale
        let faceSize = min(64, max(56, 56 * scale))   // one of A/B/X/Y: 56 pt on a phone, up to 64 on an iPad
        let faceOffset = faceSize * 0.8               // from the cluster's centre to each button's centre (7 pt apart)
        let clusterSize = faceOffset * 2 + faceSize
        let shoulder = CGSize(width: 70 * scale, height: 32 * scale)
        let small = CGSize(width: 44 * scale, height: 28 * scale)
        let gap = 8 * scale

        func square(center: CGPoint, side: CGFloat) -> CGRect {
            CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
        }

        var frames: [Control: CGRect] = [:]
        let leftStickCenter: CGPoint, rightStickCenter: CGPoint, dpadCenter: CGPoint, clusterCenter: CGPoint
        if landscape {
            dpadCenter = CGPoint(x: area.minX + stickRadius * 2 + gap + dpadSize / 2, y: area.maxY - dpadSize / 2)
            leftStickCenter = CGPoint(x: area.minX + stickRadius, y: area.maxY - dpadSize * 0.55 - stickRadius)
            // The face buttons sit high enough for the right stick to tuck in under X, left of A (as on a gamepad),
            // which keeps the stick out of the middle of the picture.
            let clusterY = min(area.maxY - dpadSize * 0.55 - clusterSize / 2, area.maxY - stickRadius * 2 - gap / 2 - faceSize / 2)
            clusterCenter = CGPoint(x: area.maxX - clusterSize / 2, y: clusterY)
            rightStickCenter = CGPoint(x: clusterCenter.x - faceSize / 2 - gap - stickRadius, y: area.maxY - stickRadius)
        } else {
            dpadCenter = CGPoint(x: area.minX + dpadSize / 2, y: area.maxY - dpadSize / 2)
            rightStickCenter = CGPoint(x: area.maxX - stickRadius, y: area.maxY - stickRadius)
            let upperRow = area.maxY - max(dpadSize, stickRadius * 2) - gap * 2 - clusterSize / 2
            leftStickCenter = CGPoint(x: area.minX + stickRadius, y: upperRow)
            clusterCenter = CGPoint(x: area.maxX - clusterSize / 2, y: upperRow)
        }
        frames[.leftStick] = square(center: leftStickCenter, side: stickRadius * 2)
        frames[.rightStick] = square(center: rightStickCenter, side: stickRadius * 2)
        frames[.dpad] = square(center: dpadCenter, side: dpadSize)
        frames[.y] = square(center: CGPoint(x: clusterCenter.x, y: clusterCenter.y - faceOffset), side: faceSize)
        frames[.a] = square(center: CGPoint(x: clusterCenter.x, y: clusterCenter.y + faceOffset), side: faceSize)
        frames[.x] = square(center: CGPoint(x: clusterCenter.x - faceOffset, y: clusterCenter.y), side: faceSize)
        frames[.b] = square(center: CGPoint(x: clusterCenter.x + faceOffset, y: clusterCenter.y), side: faceSize)

        // Shoulders above each side's upper control: the bumper nearest, the trigger above it, as on a gamepad.
        let leftTop = square(center: leftStickCenter, side: stickRadius * 2).minY - gap * 1.5
        let rightTop = square(center: CGPoint(x: clusterCenter.x, y: clusterCenter.y - faceOffset), side: faceSize).minY - gap * 1.5
        frames[.leftBumper] = CGRect(x: area.minX, y: leftTop - shoulder.height, width: shoulder.width, height: shoulder.height)
        frames[.leftTrigger] = CGRect(x: area.minX, y: leftTop - shoulder.height * 2 - gap, width: shoulder.width, height: shoulder.height)
        frames[.rightBumper] = CGRect(x: area.maxX - shoulder.width, y: rightTop - shoulder.height, width: shoulder.width, height: shoulder.height)
        frames[.rightTrigger] = CGRect(x: area.maxX - shoulder.width, y: rightTop - shoulder.height * 2 - gap, width: shoulder.width, height: shoulder.height)

        // View and Menu: small, at the bottom centre between the two sides.
        let menuY = area.maxY - small.height
        frames[.back] = CGRect(x: area.midX - gap / 2 - small.width, y: menuY, width: small.width, height: small.height)
        frames[.start] = CGRect(x: area.midX + gap / 2, y: menuY, width: small.width, height: small.height)
        if !landscape {
            // Portrait: between the D-pad and the right stick, a row higher if they would touch.
            let dpad = square(center: dpadCenter, side: dpadSize), rightStick = square(center: rightStickCenter, side: stickRadius * 2)
            if rightStick.minX - dpad.maxX - gap * 2 < small.width * 2 + gap {
                let y = dpad.minY - gap - small.height
                frames[.back] = CGRect(x: area.midX - gap / 2 - small.width, y: y, width: small.width, height: small.height)
                frames[.start] = CGRect(x: area.midX + gap / 2, y: y, width: small.width, height: small.height)
            }
        }
        return MoonlightGamepadLayout(frames: frames, scale: scale)
    }

    /// The D-pad directions (UP_FLAG…) for a touch at `offset` from the D-pad's centre: eight sectors, nothing in
    /// the small dead zone at the middle.
    public static func dpadButtons(offset: CGVector, size: CGFloat) -> Int32 {
        let distance = (offset.dx * offset.dx + offset.dy * offset.dy).squareRoot()
        guard distance >= size * 0.12 else { return 0 }
        // Screen y grows downwards; turn it into a compass angle with up = 90°.
        var degrees = atan2(-offset.dy, offset.dx) * 180 / .pi
        if degrees < 0 { degrees += 360 }
        let sector = Int(((degrees + 22.5) / 45).rounded(.down)) % 8
        switch sector {
        case 0: return RIGHT_FLAG
        case 1: return RIGHT_FLAG | UP_FLAG
        case 2: return UP_FLAG
        case 3: return UP_FLAG | LEFT_FLAG
        case 4: return LEFT_FLAG
        case 5: return LEFT_FLAG | DOWN_FLAG
        case 6: return DOWN_FLAG
        default: return DOWN_FLAG | RIGHT_FLAG
        }
    }

    /// A stick's position for a touch at `offset` from its centre: within the unit circle, a small dead zone at
    /// the middle, up positive (as the host expects).
    public static func stickValue(offset: CGVector, radius: CGFloat) -> (x: Double, y: Double) {
        guard radius > 0 else { return (0, 0) }
        var x = Double(offset.dx / radius), y = Double(-offset.dy / radius)
        let length = (x * x + y * y).squareRoot()
        let deadZone = 0.08
        guard length > deadZone, length.isFinite else { return (0, 0) }
        let scaled = min(1, (length - deadZone) / (1 - deadZone))
        x = x / length * scaled
        y = y / length * scaled
        return (x, y)
    }
}

#if os(iOS)
import UIKit

/// A translucent Xbox-style gamepad over the stream: two sticks, D-pad, A/B/X/Y, bumpers, triggers, View and
/// Menu. Every finger is tracked on its own, so both sticks and several buttons work at once. Double-tap a stick
/// and keep the finger down to click it (L3/R3). Touches anywhere else fall through to the stream.
final class MoonlightOnScreenControllerView: UIView {
    typealias Control = MoonlightGamepadLayout.Control

    /// Every change of buttons, triggers or sticks.
    var onChange: ((MoonlightGamepadState) -> Void)?

    private var layout = MoonlightGamepadLayout(frames: [:], scale: 1)
    private var layers: [Control: CAShapeLayer] = [:]
    /// Each control's legend: a text layer (A, LB…) or a layer masked by a symbol or arrows, recoloured on press.
    private var labels: [Control: CALayer] = [:]

    /// The look: translucent dark glass with a hairline, white legends, no colour. A pressed control inverts
    /// (white fill, dark legend), like an active button in the stream's toolbar.
    private enum Style {
        static let fill = UIColor(white: 0.06, alpha: 0.40)
        static let stroke = UIColor(white: 1, alpha: 0.22)
        static let legend = UIColor(white: 1, alpha: 0.92)
        static let pressedFill = UIColor(white: 0.96, alpha: 0.88)
        static let pressedStroke = UIColor(white: 1, alpha: 0.95)
        static let pressedLegend = UIColor(white: 0.06, alpha: 1)
        static let knob = UIColor(white: 1, alpha: 0.30)
        static let knobHeld = UIColor(white: 1, alpha: 0.55)
        static let knobStroke = UIColor(white: 1, alpha: 0.5)
    }
    private let leftKnob = CAShapeLayer()
    private let rightKnob = CAShapeLayer()
    private let dpadHighlight = CAShapeLayer()
    private let feedback = UIImpactFeedbackGenerator(style: .light)

    /// Which control each finger holds, and where a stick's finger is.
    private var touchControls: [ObjectIdentifier: Control] = [:]
    private var touchPoints: [ObjectIdentifier: CGPoint] = [:]
    /// Fingers that double-tapped a stick: they hold its click.
    private var clickingTouches = Set<ObjectIdentifier>()
    private var lastStickTap: [Control: TimeInterval] = [:]
    private(set) var state = MoonlightGamepadState()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        for control in Control.allCases {
            let shape = CAShapeLayer()
            shape.lineWidth = 1
            layer.addSublayer(shape)
            layers[control] = shape
        }
        dpadHighlight.fillColor = Style.pressedFill.cgColor
        layer.addSublayer(dpadHighlight)
        for knob in [leftKnob, rightKnob] {
            knob.fillColor = Style.knob.cgColor
            knob.strokeColor = Style.knobStroke.cgColor
            knob.lineWidth = 1
            layer.addSublayer(knob)
        }
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let fresh = MoonlightGamepadLayout.make(in: bounds.inset(by: safeAreaInsets))
        guard fresh != layout else { return }
        layout = fresh
        rebuildShapes()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { feedback.prepare() }
    }

    /// Only the controls take touches; the rest of the screen stays the stream's.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        !isHidden && control(at: point) != nil
    }

    /// Lets go of everything (the pad was hidden or the app went to the background).
    func reset() {
        touchControls.removeAll()
        touchPoints.removeAll()
        clickingTouches.removeAll()
        update()
    }

    // MARK: Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let before = state
        for touch in touches {
            let point = touch.location(in: self)
            guard let control = control(at: point) else { continue }
            let key = ObjectIdentifier(touch)
            touchControls[key] = control
            touchPoints[key] = point
            if control == .leftStick || control == .rightStick {
                if let last = lastStickTap[control], touch.timestamp - last < 0.3 { clickingTouches.insert(key) }
                lastStickTap[control] = touch.timestamp
            }
        }
        update(pressFeedbackSince: before)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        let before = state
        for touch in touches where touchControls[ObjectIdentifier(touch)] != nil {
            let key = ObjectIdentifier(touch)
            let point = touch.location(in: self)
            touchPoints[key] = point
            // A/B/X/Y: a finger sliding across the cluster presses whichever button it is on.
            if let control = touchControls[key], Self.faceButtons.contains(control),
               let other = faceButton(at: point), other != control {
                touchControls[key] = other
            }
        }
        update(pressFeedbackSince: before)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { end(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { end(touches) }

    private func end(_ touches: Set<UITouch>) {
        for touch in touches {
            let key = ObjectIdentifier(touch)
            touchControls.removeValue(forKey: key)
            touchPoints.removeValue(forKey: key)
            clickingTouches.remove(key)
        }
        update()
    }

    private static let faceButtons: Set<Control> = [.a, .b, .x, .y]

    private func faceButton(at point: CGPoint) -> Control? {
        let reach = layout.frame(.a).width * 0.62
        return Self.faceButtons.min { distance(point, layout.frame($0).center) < distance(point, layout.frame($1).center) }
            .flatMap { distance(point, layout.frame($0).center) <= reach ? $0 : nil }
    }

    /// The control under `point`, with a little slack around each so thumbs do not miss.
    private func control(at point: CGPoint) -> Control? {
        // A touch right on a face button is that button, even where the right stick's slack reaches it.
        if let face = faceButton(at: point), distance(point, layout.frame(face).center) <= layout.frame(face).width / 2 { return face }
        for control in [Control.leftStick, .rightStick] {
            let frame = layout.frame(control)
            if frame.width > 0, distance(point, frame.center) <= frame.width / 2 * 1.3 { return control }
        }
        if let face = faceButton(at: point) { return face }
        for control in [Control.dpad, .leftBumper, .rightBumper, .leftTrigger, .rightTrigger, .back, .start] {
            let frame = layout.frame(control)
            if frame.width > 0, frame.insetBy(dx: -6, dy: -6).contains(point) { return control }
        }
        return nil
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    // MARK: State

    private func update(pressFeedbackSince before: MoonlightGamepadState? = nil) {
        var next = MoonlightGamepadState()
        var left = CGVector.zero, right = CGVector.zero
        for (key, control) in touchControls {
            let point = touchPoints[key] ?? .zero
            let frame = layout.frame(control)
            switch control {
            case .leftStick, .rightStick:
                let offset = CGVector(dx: point.x - frame.midX, dy: point.y - frame.midY)
                let value = MoonlightGamepadLayout.stickValue(offset: offset, radius: frame.width / 2)
                if control == .leftStick {
                    next.leftStickX = MoonlightGamepadState.axis(value.x); next.leftStickY = MoonlightGamepadState.axis(value.y)
                    left = offset
                    if clickingTouches.contains(key) { next.buttons |= MoonlightGamepadState.leftStickClick }
                } else {
                    next.rightStickX = MoonlightGamepadState.axis(value.x); next.rightStickY = MoonlightGamepadState.axis(value.y)
                    right = offset
                    if clickingTouches.contains(key) { next.buttons |= MoonlightGamepadState.rightStickClick }
                }
            case .dpad:
                next.buttons |= MoonlightGamepadLayout.dpadButtons(offset: CGVector(dx: point.x - frame.midX, dy: point.y - frame.midY), size: frame.width)
            case .a: next.buttons |= MoonlightGamepadState.a
            case .b: next.buttons |= MoonlightGamepadState.b
            case .x: next.buttons |= MoonlightGamepadState.x
            case .y: next.buttons |= MoonlightGamepadState.y
            case .leftBumper: next.buttons |= MoonlightGamepadState.leftBumper
            case .rightBumper: next.buttons |= MoonlightGamepadState.rightBumper
            case .leftTrigger: next.leftTrigger = 255
            case .rightTrigger: next.rightTrigger = 255
            case .back: next.buttons |= MoonlightGamepadState.back
            case .start: next.buttons |= MoonlightGamepadState.start
            }
        }
        if let before {
            let newlyPressed = next.buttons & ~before.buttons
            if newlyPressed != 0 || (next.leftTrigger > 0 && before.leftTrigger == 0) || (next.rightTrigger > 0 && before.rightTrigger == 0) {
                feedback.impactOccurred(intensity: 0.75)
                feedback.prepare()
            }
        }
        let changed = next != state
        state = next
        render(leftOffset: left, rightOffset: right)
        if changed { onChange?(next) }
    }

    // MARK: Drawing

    private func rebuildShapes() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        labels.values.forEach { $0.removeFromSuperlayer() }
        labels.removeAll()
        let scale = layout.scale
        for control in Control.allCases {
            guard let shape = layers[control] else { continue }
            let frame = layout.frame(control)
            shape.frame = bounds
            shape.path = path(for: control, in: frame)
            guard frame.width > 0 else { continue }
            let label = labelLayer(for: control, in: frame, scale: scale)
            if let label {
                layer.insertSublayer(label, above: shape)
                labels[control] = label
            }
        }
        dpadHighlight.frame = bounds
        for (knob, control) in [(leftKnob, Control.leftStick), (rightKnob, .rightStick)] {
            let frame = layout.frame(control)
            let knobSize = frame.width * 0.46
            knob.bounds = CGRect(x: 0, y: 0, width: knobSize, height: knobSize)
            knob.path = UIBezierPath(ovalIn: knob.bounds).cgPath
            knob.position = frame.center
        }
        render(leftOffset: .zero, rightOffset: .zero)
    }

    private func path(for control: Control, in frame: CGRect) -> CGPath {
        guard frame.width > 0 else { return CGMutablePath() }
        switch control {
        case .leftStick, .rightStick, .a, .b, .x, .y:
            return UIBezierPath(ovalIn: frame).cgPath
        case .dpad:
            // A plus sign with rounded arms.
            let arm = frame.width / 3
            let path = UIBezierPath(roundedRect: CGRect(x: frame.minX, y: frame.midY - arm / 2, width: frame.width, height: arm), cornerRadius: arm * 0.25)
            path.append(UIBezierPath(roundedRect: CGRect(x: frame.midX - arm / 2, y: frame.minY, width: arm, height: frame.height), cornerRadius: arm * 0.25))
            return path.cgPath
        default:
            return UIBezierPath(roundedRect: frame, cornerRadius: frame.height / 2).cgPath
        }
    }

    private func labelLayer(for control: Control, in frame: CGRect, scale: CGFloat) -> CALayer? {
        let text: String
        switch control {
        case .a: text = "A"
        case .b: text = "B"
        case .x: text = "X"
        case .y: text = "Y"
        case .leftBumper: text = "LB"
        case .rightBumper: text = "RB"
        case .leftTrigger: text = "LT"
        case .rightTrigger: text = "RT"
        case .back: return symbolLayer("rectangle.on.rectangle", in: frame, pointSize: 13 * scale)
        case .start: return symbolLayer("line.3.horizontal", in: frame, pointSize: 13 * scale)
        case .dpad: return dpadArrows(in: frame)
        case .leftStick, .rightStick: return nil
        }
        let label = CATextLayer()
        label.string = text
        let isFace = control == .a || control == .b || control == .x || control == .y
        let size = (isFace ? 22 : 14) * scale
        let base = UIFont.systemFont(ofSize: size, weight: .semibold)
        label.font = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? base
        label.fontSize = size
        label.foregroundColor = Style.legend.cgColor
        label.alignmentMode = .center
        label.contentsScale = window?.screen.scale ?? UIScreen.main.scale
        let height = size * 1.22
        label.frame = CGRect(x: frame.minX, y: frame.midY - height / 2, width: frame.width, height: height)
        return label
    }

    /// A layer in the legend colour, cut out by an SF Symbol, so a press can recolour it.
    private func symbolLayer(_ name: String, in frame: CGRect, pointSize: CGFloat) -> CALayer? {
        let configuration = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        guard let image = UIImage(systemName: name, withConfiguration: configuration)?
            .withTintColor(.white, renderingMode: .alwaysOriginal) else { return nil }
        let renderer = UIGraphicsImageRenderer(size: image.size)
        let flat = renderer.image { _ in image.draw(at: .zero) }
        let mask = CALayer()
        mask.contents = flat.cgImage
        mask.contentsScale = flat.scale
        mask.contentsGravity = .resizeAspect
        mask.frame = CGRect(origin: .zero, size: image.size)
        let symbol = CALayer()
        symbol.backgroundColor = Style.legend.cgColor
        symbol.mask = mask
        symbol.frame = CGRect(x: frame.midX - image.size.width / 2, y: frame.midY - image.size.height / 2, width: image.size.width, height: image.size.height)
        return symbol
    }

    private func dpadArrows(in frame: CGRect) -> CALayer {
        let arrows = CAShapeLayer()
        arrows.frame = bounds
        arrows.fillColor = Style.legend.withAlphaComponent(0.75).cgColor
        let path = UIBezierPath()
        let size = frame.width * 0.08
        let reach = frame.width * 0.36
        for (dx, dy) in [(0.0, -1.0), (0.0, 1.0), (-1.0, 0.0), (1.0, 0.0)] {
            let tip = CGPoint(x: frame.midX + CGFloat(dx) * (reach + size), y: frame.midY + CGFloat(dy) * (reach + size))
            let base = CGPoint(x: frame.midX + CGFloat(dx) * reach, y: frame.midY + CGFloat(dy) * reach)
            let side = CGPoint(x: CGFloat(-dy) * size, y: CGFloat(dx) * size)
            path.move(to: tip)
            path.addLine(to: CGPoint(x: base.x + side.x, y: base.y + side.y))
            path.addLine(to: CGPoint(x: base.x - side.x, y: base.y - side.y))
            path.close()
        }
        arrows.path = path.cgPath
        return arrows
    }

    private func render(leftOffset: CGVector, rightOffset: CGVector) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let held = Set(touchControls.values)
        for (control, shape) in layers {
            let pressed: Bool
            switch control {
            case .dpad, .leftStick, .rightStick: pressed = false
            default: pressed = held.contains(control)
            }
            shape.fillColor = (pressed ? Style.pressedFill : Style.fill).cgColor
            shape.strokeColor = (pressed ? Style.pressedStroke : Style.stroke).cgColor
            // The legend inverts with its button (the D-pad's arrows stay; its pressed arm lights up below).
            if control != .dpad, let label = labels[control] {
                let color = (pressed ? Style.pressedLegend : Style.legend).cgColor
                if let text = label as? CATextLayer { text.foregroundColor = color } else { label.backgroundColor = color }
            }
        }
        // Sticks: the knob follows the finger within the base; a clicked stick lights up.
        for (knob, control, offset, click) in [(leftKnob, Control.leftStick, leftOffset, MoonlightGamepadState.leftStickClick),
                                               (rightKnob, .rightStick, rightOffset, MoonlightGamepadState.rightStickClick)] {
            let frame = layout.frame(control)
            let radius = frame.width / 2
            let length = hypot(offset.dx, offset.dy)
            let limited = length > radius && length > 0 ? CGVector(dx: offset.dx / length * radius, dy: offset.dy / length * radius) : offset
            knob.position = CGPoint(x: frame.midX + limited.dx, y: frame.midY + limited.dy)
            knob.fillColor = (state.buttons & click != 0 ? Style.pressedFill : (length > 0 ? Style.knobHeld : Style.knob)).cgColor
        }
        // D-pad: the pressed arms light up.
        let dpad = layout.frame(.dpad)
        let arm = dpad.width / 3
        let highlight = UIBezierPath()
        if state.buttons & UP_FLAG != 0 { highlight.append(UIBezierPath(roundedRect: CGRect(x: dpad.midX - arm / 2, y: dpad.minY, width: arm, height: arm), cornerRadius: arm * 0.25)) }
        if state.buttons & DOWN_FLAG != 0 { highlight.append(UIBezierPath(roundedRect: CGRect(x: dpad.midX - arm / 2, y: dpad.maxY - arm, width: arm, height: arm), cornerRadius: arm * 0.25)) }
        if state.buttons & LEFT_FLAG != 0 { highlight.append(UIBezierPath(roundedRect: CGRect(x: dpad.minX, y: dpad.midY - arm / 2, width: arm, height: arm), cornerRadius: arm * 0.25)) }
        if state.buttons & RIGHT_FLAG != 0 { highlight.append(UIBezierPath(roundedRect: CGRect(x: dpad.maxX - arm, y: dpad.midY - arm / 2, width: arm, height: arm), cornerRadius: arm * 0.25)) }
        dpadHighlight.path = highlight.cgPath
    }
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}
#endif
