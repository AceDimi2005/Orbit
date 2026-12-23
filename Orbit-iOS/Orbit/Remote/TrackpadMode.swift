import SwiftUI
import UIKit

/// Remote › Trackpad: a big surface that fills the screen (no hint text: the gestures show once as a toast and again
/// from ••• › Show tips), then a split Left | Right click bar, Drag lock and a Keyboard shortcut. It never scrolls.
/// Gestures: drag moves, tap clicks, two fingers scroll, a two-finger tap right-clicks, hold to drag.
/// Middle click: long-press the click bar's divider, or ••• › Middle click.
struct TrackpadMode: View {
    @ObservedObject var vm: OrbitViewModel
    var gutter: CGFloat
    /// Grows each time ••• › Show tips is chosen.
    var tipsRequest: Int
    var showToast: (String) -> Void
    var openKeyboard: () -> Void

    @AppStorage("orbit.remote.sensitivity") private var sensitivity = 2.0
    @AppStorage("orbit.remote.tipsShown") private var tipsShown = false
    @Environment(\.orbitPalette) private var palette
    @State private var touchPoint: CGPoint?
    @State private var isDragging = false

    static let tips = "Drag to move · Tap to click · Two fingers to scroll · Two-finger tap to right-click · Hold to drag"

    var body: some View {
        VStack(spacing: OrbitSpacing.item) {
            surface
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(minHeight: 120)
            controls
        }
        .padding(.horizontal, gutter)
        .padding(.top, 4)
        .padding(.bottom, OrbitSpacing.item)
        .onAppear {
            guard !tipsShown else { return }
            tipsShown = true
            showToast(Self.tips)
        }
        .onChange(of: tipsRequest) { _, _ in showToast(Self.tips) }
        .onDisappear {
            if isDragging {
                isDragging = false
                Task { await vm.sendCursorInput(drag: "up") }
            }
        }
    }

    // MARK: Surface

    private var surface: some View {
        let shape = RoundedRectangle(cornerRadius: OrbitRadius.card, style: .continuous)
        return ZStack {
            shape.fill(palette.surface1)
            if let touchPoint {
                Circle()
                    .fill((isDragging ? palette.accent : palette.text1).opacity(isDragging ? 0.28 : 0.12))
                    .frame(width: 46, height: 46)
                    .position(touchPoint)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
            OrbitTrackpadSurface(
                sensitivity: sensitivity,
                onMove: { dx, dy in
                    guard vm.metrics.isOnline else { return }
                    Task { await vm.sendCursorInput(dx: dx, dy: dy) }
                },
                onScroll: { vertical, horizontal in
                    guard vm.metrics.isOnline else { return }
                    Task { await vm.sendCursorInput(scroll: vertical, hscroll: horizontal) }
                },
                onClick: { button in
                    guard vm.metrics.isOnline else { return }
                    OrbitHaptics.tap()
                    Task { await vm.sendCursorInput(click: button) }
                },
                onDrag: { active in
                    guard vm.metrics.isOnline else { return }
                    OrbitHaptics.press()
                    withAnimation(OrbitMotion.quick) { isDragging = active }
                    Task { await vm.sendCursorInput(drag: active ? "down" : "up") }
                },
                onTouch: { point in
                    withAnimation(.easeOut(duration: 0.18)) { touchPoint = point }
                }
            )
            .allowsHitTesting(vm.metrics.isOnline)
        }
        .clipShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("PC trackpad")
        .accessibilityHint("Drag to move the cursor, tap to click, use two fingers to scroll, hold to drag")
        .accessibilityAction(named: "Scroll up") { Task { await vm.sendCursorInput(scroll: 3) } }
        .accessibilityAction(named: "Scroll down") { Task { await vm.sendCursorInput(scroll: -3) } }
        .accessibilityAction(named: "Left click") { Task { await vm.sendCursorInput(click: "left") } }
        .accessibilityAction(named: "Right click") { Task { await vm.sendCursorInput(click: "right") } }
        .accessibilityAction(named: "Middle click") { Task { await vm.sendCursorInput(click: "middle") } }
        .accessibilityAction(named: isDragging ? "Drop" : "Start drag") { toggleDrag() }
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: OrbitSpacing.item) {
            RemoteClickBar(
                onClick: { button in
                    guard vm.metrics.isOnline else { return }
                    OrbitHaptics.tap()
                    Task { await vm.sendCursorInput(click: button) }
                }
            )
            Button(action: toggleDrag) {
                Label(isDragging ? "Drop" : "Drag lock", systemImage: isDragging ? "hand.point.up.left.fill" : "hand.point.up.left")
            }
            .buttonStyle(OrbitIconButtonStyle(diameter: 56, isActive: isDragging))
            .accessibilityValue(isDragging ? "On" : "Off")
            Button(action: openKeyboard) {
                Label("Keyboard", systemImage: "keyboard")
            }
            .buttonStyle(OrbitIconButtonStyle(diameter: 56))
        }
        // The click halves fill their height; without this the bar grows into the trackpad's space.
        .fixedSize(horizontal: false, vertical: true)
    }

    private func toggleDrag() {
        guard vm.metrics.isOnline else { return }
        OrbitHaptics.press()
        let next = !isDragging
        withAnimation(OrbitMotion.quick) { isDragging = next }
        Task { await vm.sendCursorInput(drag: next ? "down" : "up") }
    }
}

/// One capsule split into Left | Right with a 1 pt divider. Each half highlights on its own; a long press on the
/// divider sends a middle click.
private struct RemoteClickBar: View {
    var onClick: (String) -> Void
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        HStack(spacing: 0) {
            Button("Left") { onClick("left") }
                .buttonStyle(ClickHalfStyle())
                .accessibilityLabel("Left click")
            divider
            Button("Right") { onClick("right") }
                .buttonStyle(ClickHalfStyle())
                .accessibilityLabel("Right click")
        }
        .frame(minHeight: 56)
        .background(palette.surface2)
        .clipShape(Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Middle click") { onClick("middle") }
    }

    /// A slim zone around the line: long-press it for a middle click.
    private var divider: some View {
        Rectangle()
            .fill(palette.separator)
            .frame(width: 1)
            .padding(.vertical, 12)
            .frame(width: 24)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 0.4) {
                OrbitHaptics.press()
                onClick("middle")
            }
            .accessibilityHidden(true)
    }
}

private struct ClickHalfStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ClickHalfBody(configuration: configuration)
    }
}

private struct ClickHalfBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.orbitPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.orbitHeadline)
            .foregroundStyle(palette.text1)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .orbitFocusShape(.innerCapsule)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(minHeight: 56)
            .background(configuration.isPressed ? palette.surface3 : Color.clear)
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : OrbitMotion.disabledOpacity)
            .animation(OrbitMotion.quick, value: configuration.isPressed)
    }
}

// MARK: - Surface

/// Multitouch trackpad backed by UIKit gesture recognisers: one finger moves,
/// two fingers scroll, a two-finger tap right-clicks and a long press holds the
/// left button for drag. Movement is coalesced before reaching the network.
struct OrbitTrackpadSurface: UIViewRepresentable {
    var sensitivity: Double
    var onMove: (Int, Int) -> Void
    var onScroll: (Int, Int) -> Void
    var onClick: (String) -> Void
    var onDrag: (Bool) -> Void
    var onTouch: (CGPoint?) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        let coordinator = context.coordinator

        let move = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleMove(_:)))
        move.minimumNumberOfTouches = 1
        move.maximumNumberOfTouches = 1
        move.delegate = coordinator

        let scroll = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleScroll(_:)))
        scroll.minimumNumberOfTouches = 2
        scroll.maximumNumberOfTouches = 2
        scroll.delegate = coordinator

        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.numberOfTouchesRequired = 1
        tap.delegate = coordinator

        let secondaryTap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleSecondaryTap(_:)))
        secondaryTap.numberOfTouchesRequired = 2
        secondaryTap.delegate = coordinator

        let hold = UILongPressGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleHold(_:)))
        hold.minimumPressDuration = 0.38
        hold.allowableMovement = 8
        hold.delegate = coordinator

        [move, scroll, tap, secondaryTap, hold].forEach { view.addGestureRecognizer($0) }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: OrbitTrackpadSurface
        private var lastTranslation: CGPoint = .zero
        private var pendingX = 0.0
        private var pendingY = 0.0
        private var lastFlush = Date.distantPast
        private var scrollTranslation: CGPoint = .zero
        private var scrollRemainderY = 0.0
        private var scrollRemainderX = 0.0
        private var isHolding = false
        private var isPanning = false

        init(parent: OrbitTrackpadSurface) { self.parent = parent }

        /// Only the trackpad's own recognisers run together; anything around it
        /// (a scroll view, a sheet) keeps UIKit's default exclusivity so it does
        /// not move while the cursor is being moved.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer.view === gestureRecognizer.view
        }

        @objc func handleMove(_ recognizer: UIPanGestureRecognizer) {
            guard let view = recognizer.view else { return }
            switch recognizer.state {
            case .began:
                isPanning = true
                lastTranslation = .zero
                pendingX = 0; pendingY = 0
                parent.onTouch(recognizer.location(in: view))
            case .changed:
                let translation = recognizer.translation(in: view)
                pendingX += Double(translation.x - lastTranslation.x) * parent.sensitivity
                pendingY += Double(translation.y - lastTranslation.y) * parent.sensitivity
                lastTranslation = translation
                parent.onTouch(recognizer.location(in: view))
                if Date().timeIntervalSince(lastFlush) >= 0.024 { flush() }
            case .ended, .cancelled, .failed:
                flush()
                isPanning = false
                lastTranslation = .zero
                parent.onTouch(nil)
            default:
                break
            }
        }

        private func flush() {
            let dx = Int(pendingX)
            let dy = Int(pendingY)
            guard dx != 0 || dy != 0 else { return }
            pendingX -= Double(dx)
            pendingY -= Double(dy)
            lastFlush = Date()
            parent.onMove(dx, dy)
        }

        @objc func handleScroll(_ recognizer: UIPanGestureRecognizer) {
            guard let view = recognizer.view else { return }
            switch recognizer.state {
            case .began:
                scrollTranslation = .zero
                scrollRemainderX = 0; scrollRemainderY = 0
            case .changed:
                let translation = recognizer.translation(in: view)
                scrollRemainderY += Double(translation.y - scrollTranslation.y)
                scrollRemainderX += Double(translation.x - scrollTranslation.x)
                scrollTranslation = translation
                let stepSize = 16.0
                let verticalSteps = Int(scrollRemainderY / stepSize)
                let horizontalSteps = Int(scrollRemainderX / stepSize)
                if verticalSteps != 0 || horizontalSteps != 0 {
                    scrollRemainderY -= Double(verticalSteps) * stepSize
                    scrollRemainderX -= Double(horizontalSteps) * stepSize
                    // Natural scrolling: fingers down moves content down (wheel up).
                    parent.onScroll(max(-8, min(8, verticalSteps)), max(-8, min(8, -horizontalSteps)))
                }
            default:
                break
            }
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, !isHolding else { return }
            parent.onClick("left")
        }

        @objc func handleSecondaryTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            parent.onClick("right")
        }

        @objc func handleHold(_ recognizer: UILongPressGestureRecognizer) {
            switch recognizer.state {
            case .began:
                // A slow, precise nudge must stay a plain cursor move.
                guard !isPanning else { return }
                isHolding = true
                parent.onDrag(true)
            case .ended, .cancelled, .failed:
                guard isHolding else { return }
                isHolding = false
                flush()
                parent.onDrag(false)
            default:
                break
            }
        }
    }
}
