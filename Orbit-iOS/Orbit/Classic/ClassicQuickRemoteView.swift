import SwiftUI
import UIKit

// MARK: - Classic Remote

/// Multitouch trackpad backed by UIKit gesture recognisers: one finger moves,
/// two fingers scroll, a two-finger tap right-clicks and a long press holds the
/// left button for drag. Movement is coalesced before reaching the network.
struct ClassicTrackpadSurface: UIViewRepresentable {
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
        var parent: ClassicTrackpadSurface
        private var lastTranslation: CGPoint = .zero
        private var pendingX = 0.0
        private var pendingY = 0.0
        private var lastFlush = Date.distantPast
        private var scrollTranslation: CGPoint = .zero
        private var scrollRemainderY = 0.0
        private var scrollRemainderX = 0.0
        private var isHolding = false
        private var isPanning = false

        init(parent: ClassicTrackpadSurface) { self.parent = parent }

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

struct ClassicQuickRemoteView: View {
    @ObservedObject var vm: OrbitViewModel
    @State private var keyboardInput = ""
    @State private var confirmCloseApp = false
    @State private var touchPoint: CGPoint?
    @State private var isDragging = false
    @State private var showsGamepad = false
    @AppStorage("orbit.theme") private var theme: OrbitTheme = .noir
    @AppStorage("orbit.remote.sensitivity") private var sensitivity = 2.0
    @AppStorage("orbit.reduceGlow") private var reduceGlow = false
    @FocusState private var keyboardFocused: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                ClassicAmbientBackground(isOnline: vm.metrics.isOnline)
                remoteContent
            }
            .navigationTitle("Remote")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    NavigationLink { DeckView(vm: vm) } label: {
                        Image(systemName: "square.grid.3x2.fill")
                    }
                    .accessibilityLabel("Buttons")

                    Button {
                        vm.openDesktopPreview()
                    } label: {
                        Image(systemName: "display")
                    }
                    .disabled(!vm.metrics.isOnline)
                    .accessibilityLabel("Desktop Preview")

                    Menu {
                        NavigationLink { PresentationView(vm: vm) } label: {
                            Label("Presentation Remote", systemImage: "rectangle.inset.filled.and.person.filled")
                        }
                        NavigationLink { TaskManagerView(vm: vm) } label: {
                            Label("Task Manager", systemImage: "list.bullet.rectangle")
                        }
                        NavigationLink { AudioMixerView(vm: vm) } label: {
                            Label("Audio Mixer", systemImage: "slider.vertical.3")
                        }
                        NavigationLink { DisplayModeView(vm: vm) } label: {
                            Label("Display Mode", systemImage: "display.2")
                        }
                        NavigationLink { ClipboardView(vm: vm) } label: {
                            Label("Clipboard Sync", systemImage: "doc.on.clipboard")
                        }
                        Divider()
                        Button("Toggle HDR", systemImage: "sun.max") {
                            Task { await vm.sendPowerAction("toggle_hdr") }
                        }
                        Button("Restore Display", systemImage: "display") {
                            Task { await vm.sendPowerAction("restore_display") }
                        }
                        Button("Lock PC", systemImage: "lock") {
                            Task { await vm.sendPowerAction("lock") }
                        }
                        Divider()
                        Button("Close Active Game", systemImage: "xmark.square", role: .destructive) {
                            confirmCloseApp = true
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .disabled(!vm.metrics.isOnline)
                    .accessibilityLabel("Remote Actions Menu")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { keyboardFocused = false }
                }
            }
            .confirmationDialog("Close the active game?", isPresented: $confirmCloseApp, titleVisibility: .visible) {
                Button("Close Game", role: .destructive) { Task { await vm.sendPowerAction("kill_game") } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Sends a close request to the active foreground game on your PC.")
            }
        }
    }

    private var remoteContent: some View {
        GeometryReader { geo in
            let isSplitRemote = geo.size.width >= 680
            let trackpadHeight = max(200, min(360, geo.size.height * (isSplitRemote ? 0.5 : 0.32)))
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    if !vm.metrics.isOnline {
                        ClassicNotice(title: "PC Offline", message: "Connect to your PC to use the trackpad, keyboard, and media controls.", icon: "wifi.slash", tint: .orange)
                    }
                    Group {
                        if isSplitRemote {
                            HStack(alignment: .top, spacing: 16) {
                                trackpad(height: trackpadHeight)
                                    .frame(maxWidth: .infinity)
                                VStack(spacing: 16) {
                                    keyboard
                                    mediaControls
                                    gamepad
                                }
                                .frame(maxWidth: .infinity)
                            }
                        } else {
                            VStack(spacing: 16) {
                                trackpad(height: trackpadHeight)
                                keyboard
                                mediaControls
                                gamepad
                            }
                        }
                    }
                    .disabled(!vm.metrics.isOnline)
                    .opacity(vm.metrics.isOnline ? 1 : 0.5)
                }
                .frame(maxWidth: 1400)
                .padding(18)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    // MARK: Trackpad

    private func trackpad(height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Trackpad", systemImage: "hand.draw.fill")
                    .font(.subheadline.weight(.bold))
                Spacer()
                sensitivityPicker
            }

            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.055), Color.white.opacity(0.025)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(isDragging ? theme.classicAccent.opacity(0.7) : .white.opacity(0.08), lineWidth: isDragging ? 1.5 : 1)
                    .animation(.easeInOut(duration: 0.2), value: isDragging)

                VStack(spacing: 8) {
                    Image(systemName: isDragging ? "hand.tap.fill" : "cursorarrow.motionlines")
                        .font(.system(size: 30, weight: .light))
                        .contentTransition(.symbolEffect(.replace))
                    Text(isDragging ? "Dragging · release to drop" : "Drag to move · Tap to click · Two fingers scroll · Hold to drag")
                        .font(.caption2)
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(isDragging ? theme.classicAccent.opacity(0.8) : .white.opacity(0.26))
                .padding(.horizontal, 20)
                .allowsHitTesting(false)

                if let touchPoint {
                    Circle()
                        .fill(theme.classicAccent.opacity(0.22))
                        .frame(width: 46, height: 46)
                        .overlay(Circle().strokeBorder(theme.classicAccent.opacity(0.6), lineWidth: 1))
                        .shadow(color: reduceGlow || theme.classicIsFlat ? .clear : theme.classicAccent.opacity(0.6), radius: 14)
                        .position(touchPoint)
                        .allowsHitTesting(false)
                        .transition(.scale.combined(with: .opacity))
                }

                ClassicTrackpadSurface(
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
                        withAnimation(.snappy) { isDragging = active }
                        Task { await vm.sendCursorInput(drag: active ? "down" : "up") }
                    },
                    onTouch: { point in
                        withAnimation(.easeOut(duration: 0.18)) { touchPoint = point }
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .allowsHitTesting(vm.metrics.isOnline)
            }
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .accessibilityLabel("PC trackpad")
            .accessibilityHint("Drag to move the cursor, tap to click, use two fingers to scroll, hold to drag")
            .accessibilityAction(named: "Scroll up") { Task { await vm.sendCursorInput(scroll: 3) } }
            .accessibilityAction(named: "Scroll down") { Task { await vm.sendCursorInput(scroll: -3) } }
            .accessibilityAction(named: "Left click") { Task { await vm.sendCursorInput(click: "left") } }
            .accessibilityAction(named: "Right click") { Task { await vm.sendCursorInput(click: "right") } }
            .accessibilityAction(named: isDragging ? "Drop" : "Start drag") {
                let next = !isDragging
                isDragging = next
                Task { await vm.sendCursorInput(drag: next ? "down" : "up") }
            }

            HStack(spacing: 8) {
                remoteButton("Left", icon: "computermouse") { await vm.sendCursorInput(click: "left") }
                remoteButton("Middle", icon: "scroll") { await vm.sendCursorInput(click: "middle") }
                remoteButton("Right", icon: "contextualmenu.and.cursorarrow") { await vm.sendCursorInput(click: "right") }
                remoteButton("Double", icon: "cursorarrow.click.2") { await vm.sendCursorInput(click: "double") }
                ClassicActionTile(
                    title: isDragging ? "Drop" : "Drag",
                    icon: isDragging ? "hand.point.up.left.fill" : "hand.point.up.left",
                    tint: theme.classicAccent,
                    isActive: isDragging,
                    minHeight: 52
                ) {
                    guard vm.metrics.isOnline else { return }
                    let next = !isDragging
                    withAnimation(.snappy) { isDragging = next }
                    Task { await vm.sendCursorInput(drag: next ? "down" : "up") }
                }
            }
        }
        .padding(16)
        .classicLiquidGlass(cornerRadius: 22, tint: theme.classicAccent)
        .onDisappear {
            if isDragging {
                isDragging = false
                Task { await vm.sendCursorInput(drag: "up") }
            }
        }
    }

    private var sensitivityPicker: some View {
        HStack(spacing: 4) {
            ForEach([("Slow", 1.2), ("Normal", 2.0), ("Fast", 3.0)], id: \.0) { label, value in
                let selected = abs(sensitivity - value) < 0.05
                Button {
                    OrbitHaptics.selection()
                    sensitivity = value
                } label: {
                    Text(label)
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(selected ? theme.classicAccent.opacity(0.22) : .white.opacity(0.05), in: Capsule())
                        .foregroundStyle(selected ? theme.classicAccent : .white.opacity(0.6))
                }
                .buttonStyle(.plain)
            }
        }
        .accessibilityLabel("Cursor speed")
    }

    // MARK: Keyboard

    private var keyboard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Keyboard", systemImage: "keyboard.fill")
                .font(.subheadline.weight(.bold))
            HStack(spacing: 8) {
                TextField("Type text to send…", text: $keyboardInput)
                    .submitLabel(.send)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($keyboardFocused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(keyboardFocused ? theme.classicAccent.opacity(0.5) : .white.opacity(0.06), lineWidth: 1))
                    .onSubmit(sendCurrentText)
                Button(action: sendCurrentText) {
                    Image(systemName: "paperplane.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 42, height: 42)
                        .background(keyboardInput.isEmpty ? AnyShapeStyle(Color.white.opacity(0.06)) : AnyShapeStyle(theme.classicHeroGradient), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(keyboardInput.isEmpty ? Color.secondary : Color.black.opacity(0.85))
                }
                .buttonStyle(.classicPressable)
                .disabled(keyboardInput.isEmpty)
                .accessibilityLabel("Send text")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                keyButton("Enter", key: "ENTER", icon: "return")
                keyButton("Backspace", key: "BACKSPACE", icon: "delete.left")
                keyButton("Space", key: "SPACE", icon: "space")
                keyButton("Esc", key: "ESC", icon: "escape")
                keyButton("Win", key: "WIN", icon: "command")
                keyButton("Tab", key: "TAB", icon: "arrow.right.to.line")
            }
        }
        .padding(16)
        .classicLiquidGlass(cornerRadius: 22)
    }

    private func keyButton(_ title: String, key: String, icon: String) -> some View {
        Button {
            OrbitHaptics.tap()
            Task { await vm.sendKeyboardInput(key: key) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                Text(title).font(.caption.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.white.opacity(0.06), lineWidth: 1))
        }
        .buttonStyle(.classicPressable)
    }

    // MARK: Media & shortcuts

    private var mediaControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Media & Desktop", systemImage: "play.tv.fill")
                    .font(.subheadline.weight(.bold))
                Spacer()
                if vm.metrics.activeGame != nil {
                    Button {
                        confirmCloseApp = true
                    } label: {
                        Label("Quit Game", systemImage: "xmark.circle.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(ClassicGlassButtonStyle(tint: .orange, cornerRadius: 20))
                }
            }
            HStack(spacing: 8) {
                remoteButton("Prev", icon: "backward.end.fill") { await vm.sendPowerAction("media_prev") }
                remoteButton("Play", icon: "playpause.fill") { await vm.sendPowerAction("media_play_pause") }
                remoteButton("Next", icon: "forward.end.fill") { await vm.sendPowerAction("media_next") }
                remoteButton("Vol −", icon: "speaker.minus.fill") { await vm.sendPowerAction("volume_down") }
                remoteButton("Vol +", icon: "speaker.plus.fill") { await vm.sendPowerAction("volume_up") }
                remoteButton(
                    vm.metrics.isMuted ? "Unmute" : "Mute",
                    icon: vm.metrics.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    tint: vm.metrics.isMuted ? .orange : nil
                ) {
                    await vm.sendPowerAction("mute")
                }
            }
            HStack(spacing: 8) {
                remoteButton("Desktop", icon: "menubar.dock.rectangle") { await vm.sendPowerAction("show_desktop") }
                remoteButton("Task View", icon: "rectangle.3.group") { await vm.sendPowerAction("task_view") }
                remoteButton("Alt+Tab", icon: "macwindow.on.rectangle") { await vm.sendPowerAction("alt_tab") }
                remoteButton("Fullscreen", icon: "arrow.up.left.and.arrow.down.right") { await vm.sendPowerAction("fullscreen") }
                remoteButton("Screenshot", icon: "camera.viewfinder") { await vm.sendPowerAction("screenshot") }
            }
        }
        .padding(16)
        .classicLiquidGlass(cornerRadius: 22)
    }

    // MARK: Gamepad

    private var gamepad: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                OrbitHaptics.selection()
                withAnimation(.snappy) { showsGamepad.toggle() }
            } label: {
                HStack {
                    Label("Gamepad", systemImage: "gamecontroller.fill")
                        .font(.subheadline.weight(.bold))
                    Spacer()
                    Text("WASD · Space · Esc")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(showsGamepad ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showsGamepad ? "Hide gamepad" : "Show gamepad")

            if showsGamepad {
                HStack(alignment: .center, spacing: 18) {
                    VStack(spacing: 6) {
                        padButton("UP", icon: "arrowtriangle.up.fill")
                        HStack(spacing: 6) {
                            padButton("LEFT", icon: "arrowtriangle.left.fill")
                            Circle().fill(.white.opacity(0.05)).frame(width: 44, height: 44)
                            padButton("RIGHT", icon: "arrowtriangle.right.fill")
                        }
                        padButton("DOWN", icon: "arrowtriangle.down.fill")
                    }
                    Spacer(minLength: 0)
                    VStack(spacing: 6) {
                        padButton("Y", label: "Y", tint: .yellow)
                        HStack(spacing: 6) {
                            padButton("X", label: "X", tint: .blue)
                            Circle().fill(.white.opacity(0.05)).frame(width: 44, height: 44)
                            padButton("B", label: "B", tint: .red)
                        }
                        padButton("A", label: "A", tint: .green)
                    }
                }
                .padding(.horizontal, 4)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(16)
        .classicLiquidGlass(cornerRadius: 22)
    }

    private func padButton(_ button: String, icon: String? = nil, label: String? = nil, tint: Color? = nil) -> some View {
        Button {
            OrbitHaptics.tap()
            Task { await vm.sendGamepadButton(button) }
        } label: {
            ZStack {
                Circle()
                    .fill((tint ?? theme.classicAccent).opacity(0.16))
                Circle()
                    .strokeBorder((tint ?? theme.classicAccent).opacity(0.3), lineWidth: 1)
                if let icon {
                    Image(systemName: icon).font(.system(size: 13, weight: .bold)).foregroundStyle(tint ?? theme.classicAccent)
                } else if let label {
                    Text(label).font(.system(size: 15, weight: .heavy)).foregroundStyle(tint ?? theme.classicAccent)
                }
            }
            .frame(width: 44, height: 44)
        }
        .buttonStyle(.classicPressable)
        .accessibilityLabel("Gamepad \(label ?? button.capitalized)")
    }

    private func remoteButton(_ title: String, icon: String, tint: Color? = nil, action: @escaping () async -> Void) -> some View {
        Button {
            OrbitHaptics.tap()
            Task { await action() }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint ?? .white)
                    .frame(height: 18)
                Text(title)
                    .font(.system(.caption2, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(.white.opacity(0.85))
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .padding(.horizontal, 2)
            .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(.white.opacity(0.06), lineWidth: 1))
        }
        .buttonStyle(.classicPressable)
    }

    private func sendCurrentText() {
        guard vm.metrics.isOnline, !keyboardInput.isEmpty else { return }
        let text = keyboardInput
        keyboardInput = ""
        OrbitHaptics.success()
        Task { await vm.sendKeyboardInput(text: text) }
    }
}
