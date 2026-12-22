import AppKit
import SwiftUI

// MARK: - Remote control page

/// Remote control as modes (Trackpad · Keyboard · Media · Gamepad, ⌥⌘1–4): one mode on screen at a time,
/// the pointer-capturing trackpad surface first. Cursor packets go through the view model's
/// coalesced `/ws/input` path; keys, gamepad buttons and actions use HTTP.
struct MacRemoteView: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.macTheme) private var theme
    @AppStorage("mac.pointerSpeed") private var pointerSpeed: Double = 1.4
    @State private var captureEnabled = false
    @State private var isCapturing = false
    @State private var isHovering = false
    @State private var typedText = ""
    @State private var inputNote: String?
    @AppStorage("mac.remote.mode") private var modeRaw = MacRemoteMode.trackpad.rawValue
    @Environment(\.orbitPalette) private var palette

    private var mode: MacRemoteMode { MacRemoteMode(rawValue: modeRaw) ?? .trackpad }

    private var isUnpaired: Bool { vm.currentPC == nil && !vm.isDemoMode }
    private var isReady: Bool { vm.metrics.isOnline || vm.isDemoMode }
    private var isLive: Bool { vm.metrics.isOnline && !vm.isDemoMode }
    private var isConnecting: Bool { !isReady && !isUnpaired && vm.lastUpdated == nil && vm.connectionError == nil }
    private var hasActiveGame: Bool { !(vm.metrics.activeGame ?? "").isEmpty }
    private var canSendText: Bool { !typedText.isEmpty && typedText.count <= 1000 }

    var body: some View {
        Group {
            if isUnpaired {
                MacPage { unpairedCard }
            } else if mode == .trackpad {
                // The pad takes all the room the window has.
                controlColumns
                    .frame(maxWidth: MacLayout.contentWidth, maxHeight: .infinity, alignment: .top)
                    .padding(.horizontal, MacLayout.gutter)
                    .padding(.top, 12)
                    .padding(.bottom, 20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                MacPage { controlColumns }
            }
        }
        .task { await vm.refreshMetrics() }
        .onChange(of: vm.selectedPCID) { _, _ in
            releaseCapture()
            typedText = ""
            inputNote = nil
            Task { await vm.refreshMetrics() }
        }
        .onChange(of: vm.metrics.isOnline) { _, online in
            if !online { releaseCapture() }
        }
        .onDisappear {
            releaseCapture()
            vm.closeInputSocket()
        }
    }

    private var unpairedCard: some View {
        MacEmptyState(
            icon: "computermouse.fill",
            title: "Pair your PC to use remote control",
            message: "Import the PC you already paired on your iPhone, or pair directly with the 6-digit code shown by Orbit PC Companion on Windows. The trackpad, keyboard, media and gamepad controls appear here once a PC is connected.",
            tint: theme.accent,
            actionTitle: "Pair or import a PC"
        ) { vm.showSettings(.pcs) }
        .macGlass(tint: theme.accent, elevated: true)
    }

    // MARK: Columns

    private var controlColumns: some View {
        VStack(alignment: .leading, spacing: 16) {
            modeSwitcher
            switch mode {
            case .trackpad: trackpadColumn
            case .keyboard: keyboardCard
            case .media:
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: MacLayout.card) {
                        mediaCard.frame(minWidth: 360, maxWidth: .infinity)
                        windowsList.frame(minWidth: 300, maxWidth: .infinity)
                    }
                    VStack(alignment: .leading, spacing: MacLayout.card) { mediaCard; windowsList }
                }
            case .gamepad: gamepadCard
            }
        }
        .disabled(!isReady)
        .opacity(isReady ? 1 : 0.35)
        .overlay {
            if !isReady { offlineOverlay }
        }
        .animation(.easeInOut(duration: 0.2), value: isReady)
    }

    private var offlineOverlay: some View {
        let name = vm.currentPC?.name ?? "PC"
        let canWake = !(vm.currentPC?.macAddress.isEmpty ?? true)
        return VStack(spacing: 0) {
            if isConnecting || vm.isWaking {
                ProgressView().controlSize(.regular).padding(.top, 28)
                Text(vm.isWaking ? "Waking \(name)…" : "Connecting to \(name)…")
                    .font(.orbitHeadline)
                    .padding(.top, 12)
                Text("Remote controls unlock as soon as Orbit PC Companion replies.")
                    .font(.orbitSubhead)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                    .padding(.bottom, 28)
            } else {
                MacEmptyState(
                    icon: "wifi.slash",
                    title: "\(name) is offline",
                    message: vm.connectionError ?? "Remote control needs a live connection to Orbit PC Companion on your PC.",
                    tint: .orange,
                    actionTitle: canWake ? "Power On" : "Retry"
                ) {
                    Task {
                        if canWake { await vm.wakePC() } else { await vm.refreshMetrics() }
                    }
                }
            }
        }
        .frame(maxWidth: 460)
        .macGlass(tint: .orange, elevated: true)
        .padding(.top, 48)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// Trackpad · Keyboard · Media · Gamepad as capsule chips (§3.6); the last one used comes back next time.
    private var modeSwitcher: some View {
        HStack(spacing: 8) {
            ForEach(MacRemoteMode.allCases) { item in
                MacFilterChip(title: item.title, count: nil, isSelected: item == mode) {
                    releaseCapture()
                    withAnimation(OrbitMotion.state) { modeRaw = item.rawValue }
                }
                .keyboardShortcut(item.key, modifiers: [.command, .option])
                .help("\(item.title) (⌥⌘\(String(item.key.character).uppercased()))")
            }
            Spacer(minLength: 8)
            if mode == .trackpad {
                Toggle("Capture pointer", isOn: $captureEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.orbitSubhead)
                    .disabled(!isLive)
                    .help(isLive ? "Lock the Mac pointer inside the pad and forward keystrokes · press ⎋ to release" : "Available when a real PC is connected")
                    .padding(.trailing, 6)
            }
            Button { vm.selectedSection = .preview } label: { Label("Preview", systemImage: "eye") }
                .buttonStyle(MacIconButtonStyle())
                .help("Watch the PC's screen while you control it")
        }
    }

    /// Media › Windows: desktop shortcuts as rows with the keys they press.
    private var windowsList: some View {
        OrbitListGroup {
            ForEach(Array(windowsActions.enumerated()), id: \.element.id) { index, item in
                if index > 0 { OrbitListDivider() }
                Button { perform(item.id) } label: {
                    OrbitListRow(item.title, systemImage: item.icon, value: item.keys, showsChevron: false)
                }
                .buttonStyle(OrbitRowButtonStyle())
            }
        }
    }

    // MARK: Trackpad

    private var trackpadColumn: some View {
        VStack(alignment: .leading, spacing: MacLayout.card) {
            trackpadSurface
            mouseBar
        }
    }

    private var trackpadSurface: some View {
        ZStack {
            surfaceBackdrop
            MacRemoteTrackpadSurface(
                vm: vm,
                pointerSpeed: pointerSpeed,
                enabled: isReady,
                captureEnabled: $captureEnabled,
                isCapturing: $isCapturing,
                isHovering: $isHovering
            )
            .accessibilityLabel("Remote trackpad")
            .accessibilityHint("Move the pointer here to move the PC cursor. Click for a left click, right-click for a right click, scroll to scroll.")
        }
        .frame(maxWidth: .infinity, minHeight: 300, maxHeight: .infinity)
    }

    private var surfaceBackdrop: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(palette.surface1)
            .overlay { MacRemoteDotGrid(tint: palette.text1) }
            .overlay { surfaceHint }
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(isCapturing ? palette.accent : (isHovering ? palette.text3.opacity(0.6) : palette.hairline), lineWidth: isCapturing ? 2 : 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .animation(.easeOut(duration: 0.15), value: isHovering)
            .animation(OrbitMotion.state, value: isCapturing)
            .allowsHitTesting(false)
    }

    private var hintDetail: String {
        if isCapturing { return "Your keystrokes go to the PC too. Press ⎋ to get the pointer back." }
        if captureEnabled { return "Move onto the pad to lock the pointer to it." }
        if vm.isDemoMode { return "In demo mode nothing is sent to a PC." }
        return "Move, click, right-click, drag and scroll like on a laptop."
    }

    /// Says what the pad does until the pointer is on it, then gets out of the way.
    private var surfaceHint: some View {
        VStack(spacing: 6) {
            Image(systemName: isCapturing ? "cursorarrow.rays" : "cursorarrow.motionlines")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(palette.text3)
                .padding(.bottom, 4)
            Text(isCapturing ? "Pointer captured" : "Trackpad for \(vm.selectedPCName)")
                .font(.orbitHeadline)
                .foregroundStyle(palette.text1)
            Text(hintDetail)
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
        }
        .opacity(isHovering && !isCapturing ? 0 : 1)
    }

    private var mouseBar: some View {
        HStack(spacing: 8) {
            ForEach(MacRemoteMouseButton.all) { button in
                Button(button.title) { click(button.id) }
                    .buttonStyle(MacHoverButtonStyle())
                    .help(button.help)
            }
            Spacer(minLength: 12)
            Text("Pointer speed").font(.orbitSubhead).foregroundStyle(palette.text2)
            Slider(value: $pointerSpeed, in: 0.5...3.0)
                .controlSize(.small)
                .labelsHidden()
                .frame(width: 150)
                .accessibilityLabel("Pointer speed")
            Text("\(MacFormat.decimal(pointerSpeed, digits: 1))×")
                .orbitNumberFont(.row)
                .foregroundStyle(palette.text2)
                .frame(width: 38, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 52)
        .macGlass()
    }

    // MARK: Keyboard

    private var keyboardCard: some View {
        VStack(alignment: .leading, spacing: MacLayout.card) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    TextField("Type on \(vm.selectedPCName)", text: $typedText)
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 40)
                        .background(palette.bg0, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .onSubmit { sendTypedText() }
                    Button { sendTypedText() } label: { Label("Send", systemImage: "paperplane.fill") }
                        .buttonStyle(OrbitPrimaryButtonStyle(size: .large, fullWidth: false))
                        .disabled(!canSendText)
                        .help("Send text (Return)")
                        .accessibilityLabel("Send text")
                }
                Text(typedText.count > 1000 ? "One send takes up to 1000 characters." : (inputNote ?? "Return sends the text to the PC."))
                    .font(.orbitFootnote)
                    .foregroundStyle(typedText.count > 1000 ? palette.warning : palette.text2)
                    .padding(.leading, 2)
            }
            .padding(16)
            .macGlass()
            MacBalancedGrid(minTileWidth: 110) {
                ForEach(MacRemoteKeyChip.all) { chip in
                    MacActionTile(title: chip.title, icon: chip.icon, tint: .white, minHeight: 72) { sendKey(chip.id) }
                        .help("Send \(chip.title)")
                }
            }
        }
    }

    // MARK: Media

    private var mediaCard: some View {
        VStack(spacing: 28) {
            HStack(spacing: 18) {
                mediaButton("Previous track", icon: "backward.fill", action: "media_prev", diameter: 48)
                    .keyboardShortcut(.leftArrow, modifiers: [.command, .shift])
                mediaButton("Play or pause", icon: "playpause.fill", action: "media_play_pause", diameter: 68, isActive: true)
                    .keyboardShortcut(.space, modifiers: [.command, .shift])
                mediaButton("Next track", icon: "forward.fill", action: "media_next", diameter: 48)
                    .keyboardShortcut(.rightArrow, modifiers: [.command, .shift])
            }
            volumeRow
        }
        .padding(.horizontal, 20)
        .padding(.top, 30)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity)
        .macGlass()
    }

    private func mediaButton(_ title: String, icon: String, action: String, diameter: CGFloat, isActive: Bool = false) -> some View {
        Button { Task { await vm.sendAction(action) } } label: { Image(systemName: icon) }
            .buttonStyle(OrbitIconButtonStyle(diameter: diameter, isActive: isActive))
            .help(title)
            .accessibilityLabel(title)
    }

    private var volumeRow: some View {
        let available = vm.metrics.volumeAvailable != false
        return HStack(spacing: 12) {
            Button { Task { await vm.sendAction("mute") } } label: {
                Image(systemName: vm.metrics.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
            }
            .buttonStyle(OrbitIconButtonStyle(diameter: 30, isActive: vm.metrics.isMuted))
            .help(vm.metrics.isMuted ? "Unmute PC" : "Mute PC")
            .accessibilityLabel(vm.metrics.isMuted ? "Unmute" : "Mute")
            Slider(value: Binding(get: { vm.metrics.volume }, set: { vm.setVolume($0) }), in: 0...100) { editing in
                vm.isDraggingVolume = editing
            }
            .controlSize(.small)
            .labelsHidden()
            .disabled(!available)
            .accessibilityLabel("PC volume")
            Text(available ? MacFormat.percent(vm.metrics.volume) : "—")
                .orbitNumberFont(.row)
                .foregroundStyle(palette.text2)
                .frame(width: 42, alignment: .trailing)
        }
    }

    // MARK: Quick actions

    private var windowsActions: [MacRemoteQuickAction] {
        [
            MacRemoteQuickAction(id: "show_desktop", title: "Show desktop", icon: "menubar.dock.rectangle", keys: "Win+D"),
            MacRemoteQuickAction(id: "alt_tab", title: "Switch app", icon: "rectangle.2.swap", keys: "Alt+Tab"),
            MacRemoteQuickAction(id: "task_view", title: "Task view", icon: "rectangle.3.group", keys: "Win+Tab"),
            MacRemoteQuickAction(id: "fullscreen", title: "Full screen", icon: "arrow.up.left.and.arrow.down.right", keys: "F11"),
            MacRemoteQuickAction(id: "screenshot", title: "Screenshot", icon: "camera.viewfinder", keys: "Win+Shift+S")
        ]
    }

    // MARK: Gamepad

    private var gamepadCard: some View {
        VStack(spacing: 24) {
            HStack(alignment: .center, spacing: 0) {
                dpad
                Spacer(minLength: 24)
                faceButtons
            }
            .frame(maxWidth: 520)
            Text(inputNote ?? "The PC gets them as keys: W A S D, Space, Esc, E and R.")
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
        }
        .padding(.vertical, 36)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .macGlass()
    }

    private var dpad: some View {
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            GridRow {
                Color.clear.frame(width: 52, height: 52)
                padButton("UP", icon: "arrowtriangle.up.fill")
                Color.clear.frame(width: 52, height: 52)
            }
            GridRow {
                padButton("LEFT", icon: "arrowtriangle.left.fill")
                Circle().fill(palette.surface2).frame(width: 52, height: 52)
                padButton("RIGHT", icon: "arrowtriangle.right.fill")
            }
            GridRow {
                Color.clear.frame(width: 52, height: 52)
                padButton("DOWN", icon: "arrowtriangle.down.fill")
                Color.clear.frame(width: 52, height: 52)
            }
        }
    }

    private var faceButtons: some View {
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            GridRow {
                Color.clear.frame(width: 52, height: 52)
                faceButton("Y", tint: .yellow)
                Color.clear.frame(width: 52, height: 52)
            }
            GridRow {
                faceButton("X", tint: Color(red: 0.48, green: 0.72, blue: 1))
                Color.clear.frame(width: 52, height: 52)
                faceButton("B", tint: Color(red: 1.0, green: 0.45, blue: 0.48))
            }
            GridRow {
                Color.clear.frame(width: 52, height: 52)
                faceButton("A", tint: .mint)
                Color.clear.frame(width: 52, height: 52)
            }
        }
    }

    private func padButton(_ button: String, icon: String) -> some View {
        Button {
            gamepad(button)
        } label: {
            Image(systemName: icon)
        }
        .buttonStyle(MacIconButtonStyle(tint: theme.accent, size: 52))
        .help("D-pad \(button.capitalized)")
        .accessibilityLabel("D-pad \(button.capitalized)")
    }

    private func faceButton(_ button: String, tint: Color) -> some View {
        Button {
            gamepad(button)
        } label: {
            Text(button)
        }
        .buttonStyle(MacIconButtonStyle(tint: tint, size: 52))
        .help("Gamepad \(button)")
        .accessibilityLabel("Gamepad \(button)")
    }

    // MARK: Actions

    private func releaseCapture() {
        captureEnabled = false
        isCapturing = false
    }

    private func note(_ text: String) {
        inputNote = vm.isDemoMode ? "Demo mode · input is not sent to a PC" : text
    }

    private func click(_ button: String) {
        note("Sent \(button) click")
        Task { await vm.sendCursor(click: button) }
    }

    private func sendKey(_ key: String) {
        note("Sent \(key)")
        Task { await vm.sendKeyboard(key: key) }
    }

    private func sendTypedText() {
        guard canSendText else { return }
        let text = typedText
        typedText = ""
        note("Sent \(text.count) character\(text.count == 1 ? "" : "s")")
        Task { await vm.sendKeyboard(text: text) }
    }

    private func gamepad(_ button: String) {
        note("Sent gamepad \(button)")
        Task { await vm.sendGamepad(button) }
    }

    private func perform(_ action: String) {
        Task { await vm.sendAction(action) }
    }
}

// MARK: - Static descriptors

private struct MacRemoteMouseButton: Identifiable {
    let id: String
    let title: String
    let help: String
    static let all: [MacRemoteMouseButton] = [
        MacRemoteMouseButton(id: "left", title: "Left click", help: "Left click"),
        MacRemoteMouseButton(id: "middle", title: "Middle", help: "Middle click"),
        MacRemoteMouseButton(id: "right", title: "Right click", help: "Right click"),
        MacRemoteMouseButton(id: "double", title: "Double-click", help: "Double-click")
    ]
}

private struct MacRemoteKeyChip: Identifiable {
    let id: String
    let title: String
    let icon: String
    static let all: [MacRemoteKeyChip] = [
        MacRemoteKeyChip(id: "ENTER", title: "Enter", icon: "return"),
        MacRemoteKeyChip(id: "BACKSPACE", title: "Backspace", icon: "delete.left"),
        MacRemoteKeyChip(id: "SPACE", title: "Space", icon: "space"),
        MacRemoteKeyChip(id: "ESC", title: "Esc", icon: "escape"),
        MacRemoteKeyChip(id: "TAB", title: "Tab", icon: "arrow.right.to.line"),
        MacRemoteKeyChip(id: "WIN", title: "Win", icon: "command")
    ]
}

private struct MacRemoteQuickAction: Identifiable {
    let id: String
    let title: String
    let icon: String
    let keys: String
}

/// Remote's modes on the Mac (the iPhone's Slides and Buttons have their own places: Buttons is in the sidebar).
enum MacRemoteMode: String, CaseIterable, Identifiable {
    case trackpad, keyboard, media, gamepad
    var id: String { rawValue }
    var title: String {
        switch self {
        case .trackpad: "Trackpad"
        case .keyboard: "Keyboard"
        case .media: "Media"
        case .gamepad: "Gamepad"
        }
    }
    var key: KeyEquivalent {
        switch self {
        case .trackpad: "1"
        case .keyboard: "2"
        case .media: "3"
        case .gamepad: "4"
        }
    }
}

/// Subtle dot grid drawn under the trackpad surface.
private struct MacRemoteDotGrid: View {
    var tint: Color
    var body: some View {
        Canvas { context, size in
            let spacing: CGFloat = 26
            var x = spacing / 2
            while x < size.width {
                var y = spacing / 2
                while y < size.height {
                    context.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: .color(tint.opacity(0.10)))
                    y += spacing
                }
                x += spacing
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Trackpad surface (AppKit)

/// One batched cursor packet; consecutive movement-only packets are merged.
private struct MacRemotePacket {
    var dx = 0
    var dy = 0
    var scroll = 0
    var hscroll = 0
    var click = ""
    var drag = ""
    var isMovementOnly: Bool { click.isEmpty && drag.isEmpty }
}

private func macRemoteClamp(_ value: Int, _ limit: Int) -> Int { max(-limit, min(limit, value)) }

private struct MacRemoteTrackpadSurface: NSViewRepresentable {
    let vm: OrbitMacViewModel
    var pointerSpeed: Double
    var enabled: Bool
    @Binding var captureEnabled: Bool
    @Binding var isCapturing: Bool
    @Binding var isHovering: Bool

    @MainActor
    func makeNSView(context: Context) -> MacRemoteTrackpadView {
        let view = MacRemoteTrackpadView()
        configure(view)
        return view
    }

    @MainActor
    func updateNSView(_ view: MacRemoteTrackpadView, context: Context) {
        configure(view)
    }

    @MainActor
    static func dismantleNSView(_ view: MacRemoteTrackpadView, coordinator: ()) {
        view.endCapture(latch: false)
        view.viewModel = nil
    }

    @MainActor
    private func configure(_ view: MacRemoteTrackpadView) {
        view.viewModel = vm
        view.pointerSpeed = pointerSpeed
        view.onCaptureChange = { capturing in
            Task { @MainActor in
                isCapturing = capturing
                if !capturing { captureEnabled = false }
            }
        }
        view.onHoverChange = { hovering in
            Task { @MainActor in isHovering = hovering }
        }
        view.isEnabled = enabled
        view.captureEnabled = captureEnabled && enabled
    }
}

/// Transparent AppKit surface that turns local pointer, scroll and key events
/// into coalesced packets for the PC. All work happens on the main actor.
@MainActor
final class MacRemoteTrackpadView: NSView {
    weak var viewModel: OrbitMacViewModel?
    var pointerSpeed: Double = 1.4
    var onCaptureChange: ((Bool) -> Void)?
    var onHoverChange: ((Bool) -> Void)?

    var isEnabled = true {
        didSet { if !isEnabled { endCapture(latch: true) } }
    }

    /// Armed by the SwiftUI toggle; capture starts once the pointer is inside.
    var captureEnabled = false {
        didSet {
            if !captureEnabled {
                releaseLatch = false
                endCapture(latch: false)
            } else if !releaseLatch, pointerInside, isEnabled {
                beginCapture()
            }
        }
    }

    private(set) var isCapturing = false
    private var pointerInside = false
    private var cursorHidden = false
    /// After a user-initiated release, ignore a stale "armed" value until SwiftUI catches up.
    private var releaseLatch = false
    private var trackingArea: NSTrackingArea?
    private var keyMonitor: Any?
    private var windowObserver: NSObjectProtocol?

    private var pendingDX: Double = 0
    private var pendingDY: Double = 0
    private var pendingScroll: Double = 0
    private var pendingHScroll: Double = 0
    private var flushTask: Task<Void, Never>?
    private var queue: [MacRemotePacket] = []
    private var worker: Task<Void, Never>?
    private var dragActive = false

    override var acceptsFirstResponder: Bool { true }

    deinit {
        flushTask?.cancel()
        worker?.cancel()
        let hidden = cursorHidden
        let capturing = isCapturing
        Task { @MainActor in
            if hidden { NSCursor.unhide() }
            if capturing { _ = CGAssociateMouseAndMouseCursorPosition(1) }
        }
    }

    // MARK: Lifecycle

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { endCapture(latch: false) }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let windowObserver {
            NotificationCenter.default.removeObserver(windowObserver)
            self.windowObserver = nil
        }
        guard let window else { return }
        windowObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.endCapture(latch: true) }
        }
    }

    override func removeFromSuperview() {
        endCapture(latch: false)
        super.removeFromSuperview()
    }

    // MARK: Capture

    func beginCapture() {
        guard !isCapturing, isEnabled, captureEnabled else { return }
        isCapturing = true
        _ = CGAssociateMouseAndMouseCursorPosition(0)
        if !cursorHidden {
            NSCursor.hide()
            cursorHidden = true
        }
        window?.makeFirstResponder(self)
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let swallow: Bool = MainActor.assumeIsolated {
                    guard let self, self.isCapturing, event.keyCode == 53 else { return false }
                    self.endCapture(latch: true)
                    return true
                }
                return swallow ? nil : event
            }
        }
        onCaptureChange?(true)
    }

    /// Restores the pointer. `latch` marks a release the SwiftUI toggle has not seen yet.
    func endCapture(latch: Bool) {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if cursorHidden {
            NSCursor.unhide()
            cursorHidden = false
        }
        guard isCapturing else { return }
        isCapturing = false
        if latch { releaseLatch = true }
        _ = CGAssociateMouseAndMouseCursorPosition(1)
        if dragActive {
            dragActive = false
            enqueue(MacRemotePacket(drag: "up"))
        }
        onCaptureChange?(false)
    }

    // MARK: Pointer events

    override func mouseEntered(with event: NSEvent) {
        pointerInside = true
        onHoverChange?(true)
        if captureEnabled, isEnabled, !releaseLatch { beginCapture() }
    }

    override func mouseExited(with event: NSEvent) {
        pointerInside = false
        onHoverChange?(false)
        pendingScroll = 0
        pendingHScroll = 0
    }

    override func mouseMoved(with event: NSEvent) { accumulate(event) }
    override func rightMouseDragged(with event: NSEvent) { accumulate(event) }
    override func otherMouseDragged(with event: NSEvent) { accumulate(event) }

    override func mouseDragged(with event: NSEvent) {
        guard isEnabled else { return }
        if !dragActive {
            dragActive = true
            flushMovementNow()
            enqueue(MacRemotePacket(drag: "down"))
        }
        accumulate(event)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { super.mouseDown(with: event); return }
        window?.makeFirstResponder(self)
        dragActive = false
        if captureEnabled, !releaseLatch { beginCapture() }
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabled else { super.mouseUp(with: event); return }
        flushMovementNow()
        if dragActive {
            dragActive = false
            enqueue(MacRemotePacket(drag: "up"))
        } else {
            // Each click is relayed as a single click; Windows coalesces two rapid
            // clicks into a double-click itself, so clickCount == 2 is not tripled.
            enqueue(MacRemotePacket(click: "left"))
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard isEnabled else { super.rightMouseDown(with: event); return }
        window?.makeFirstResponder(self)
        flushMovementNow()
        enqueue(MacRemotePacket(click: "right"))
    }

    override func otherMouseDown(with event: NSEvent) {
        guard isEnabled, event.buttonNumber == 2 else { super.otherMouseDown(with: event); return }
        window?.makeFirstResponder(self)
        flushMovementNow()
        enqueue(MacRemotePacket(click: "middle"))
    }

    override func scrollWheel(with event: NSEvent) {
        guard isEnabled, pointerInside || isCapturing else { super.scrollWheel(with: event); return }
        if event.hasPreciseScrollingDeltas {
            // Trackpads report points; roughly one wheel step per 14 pt.
            pendingScroll += event.scrollingDeltaY / 14
            pendingHScroll -= event.scrollingDeltaX / 14
        } else {
            // Wheels report whole lines. AppKit and Windows both treat positive as "up".
            pendingScroll += event.scrollingDeltaY.rounded(.awayFromZero)
            pendingHScroll -= event.scrollingDeltaX.rounded(.awayFromZero)
        }
        scheduleFlush()
    }

    // MARK: Keyboard (capture mode only)

    override func keyDown(with event: NSEvent) {
        guard isCapturing, isEnabled, let vm = viewModel, !event.modifierFlags.contains(.command) else {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 53:                       // Escape
            endCapture(latch: true)
        case 36, 76:                   // Return, keypad Enter
            Task { await vm.sendKeyboard(key: "ENTER") }
        case 51:                       // Delete
            Task { await vm.sendKeyboard(key: "BACKSPACE") }
        case 49:                       // Space
            Task { await vm.sendKeyboard(key: "SPACE") }
        case 48:                       // Tab
            Task { await vm.sendKeyboard(key: "TAB") }
        case 123, 124, 125, 126:       // Arrows: the agent has no arrow keys; absorbed locally
            break
        default:
            guard let text = event.characters, let scalar = text.unicodeScalars.first,
                  scalar.value >= 32, scalar.value != 127, !(0xF700...0xF8FF).contains(scalar.value) else { return }
            Task { await vm.sendKeyboard(text: text) }
        }
    }

    // MARK: Coalescing

    private func accumulate(_ event: NSEvent) {
        guard isEnabled, pointerInside || isCapturing else { return }
        pendingDX += event.deltaX * pointerSpeed
        pendingDY += event.deltaY * pointerSpeed
        scheduleFlush()
    }

    /// Flushes at most every ~16 ms so a fast pointer never produces one request per pixel.
    private func scheduleFlush() {
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(16))
            guard let self else { return }
            self.flushTask = nil
            self.flushMovementNow()
        }
    }

    private func flushMovementNow() {
        let dx = Int(pendingDX.rounded())
        let dy = Int(pendingDY.rounded())
        pendingDX -= Double(dx)
        pendingDY -= Double(dy)
        let scroll = Int(pendingScroll.rounded(.towardZero))
        let hscroll = Int(pendingHScroll.rounded(.towardZero))
        pendingScroll -= Double(scroll)
        pendingHScroll -= Double(hscroll)
        guard dx != 0 || dy != 0 || scroll != 0 || hscroll != 0 else { return }
        enqueue(MacRemotePacket(dx: dx, dy: dy, scroll: scroll, hscroll: hscroll))
    }

    /// Serial sender: preserves ordering (drag down → moves → drag up) and merges movement.
    private func enqueue(_ packet: MacRemotePacket) {
        guard viewModel != nil else { return }
        queue.append(packet)
        if queue.count > 256 { queue.removeFirst(queue.count - 256) }
        guard worker == nil else { return }
        worker = Task { [weak self] in
            while true {
                guard let self, !self.queue.isEmpty else { break }
                var packet = self.queue.removeFirst()
                while packet.isMovementOnly, let next = self.queue.first, next.isMovementOnly {
                    packet.dx += next.dx
                    packet.dy += next.dy
                    packet.scroll += next.scroll
                    packet.hscroll += next.hscroll
                    self.queue.removeFirst()
                }
                guard let vm = self.viewModel else { break }
                await vm.sendCursor(
                    dx: macRemoteClamp(packet.dx, 10_000),
                    dy: macRemoteClamp(packet.dy, 10_000),
                    click: packet.click,
                    scroll: macRemoteClamp(packet.scroll, 100),
                    hscroll: macRemoteClamp(packet.hscroll, 100),
                    drag: packet.drag
                )
            }
            self?.worker = nil
        }
    }
}


// MARK: - Display mode

/// Win+P from the Mac: PC screen only, Duplicate, Extend or Second screen only, and the displays Windows
/// sees (PC Companion 4.6.0b4+, Shared/OrbitPCDisplayAudio.swift).
struct MacDisplayModeCard: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.orbitPalette) private var palette
    @StateObject private var model = OrbitDisplayModeController()

    private var isLive: Bool { vm.metrics.isOnline && !vm.isDemoMode }

    private var subtitle: String {
        if let error = model.error { return error }
        if let message = model.message { return message }
        guard let status = model.status, status.available else { return "Like Win+P on the PC" }
        let count = status.displays.count
        return "\(count == 1 ? "1 display" : "\(count) displays") · \(status.currentMode?.title ?? "custom layout")"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MacLayout.section) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("Display mode").font(.orbitSection).foregroundStyle(palette.text1).accessibilityAddTraits(.isHeader)
                    Text(subtitle).font(.orbitSubhead).foregroundStyle(model.error == nil ? palette.text2 : palette.warning).lineLimit(2)
                    Spacer(minLength: 8)
                    if model.isLoading || model.switching != nil { ProgressView().controlSize(.small) }
                }
                modes
            }
            if let displays = model.status?.displays, !displays.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    OrbitSectionHeader("Displays", topPadding: 0)
                    OrbitListGroup {
                        ForEach(Array(displays.enumerated()), id: \.offset) { index, display in
                            if index > 0 { OrbitListDivider() }
                            OrbitListRow(display.name, systemImage: display.symbol, value: display.virtual ? "Virtual display" : display.connection, showsChevron: false) {
                                HStack(spacing: 6) {
                                    Circle().fill(display.active ? palette.positive : palette.text3).frame(width: 7, height: 7)
                                    Text(display.active ? "On" : "Off").font(.orbitSubhead).foregroundStyle(palette.text2)
                                }
                                .frame(width: 44, alignment: .leading)
                            }
                        }
                    }
                }
            }
        }
        // Another PC or demo mode turning on or off starts over.
        .task(id: "\(vm.selectedPCID)|\(vm.isDemoMode)") {
            model.reset()
            while !Task.isCancelled {
                if vm.isDemoMode { model.showDemo() }
                else if vm.metrics.isOnline { await model.refresh({ try vm.client() }) }
                do { try await Task.sleep(for: .seconds(8)) } catch { break }
            }
        }
    }

    @ViewBuilder
    private var modes: some View {
        if model.olderAgent {
            MacNotice(title: "Update the PC Companion", message: "Version 4.6.0 or later can switch the PC's displays from here.", icon: "arrow.down.circle")
        } else if let status = model.status, !status.available {
            MacNotice(title: "Displays unavailable", message: status.reason ?? "Windows didn't report its displays.", icon: "display.trianglebadge.exclamationmark")
        } else {
            MacBalancedGrid(minTileWidth: 190) {
                ForEach(OrbitDisplayMode.allCases) { mode in modeButton(mode) }
            }
        }
    }

    private func modeButton(_ mode: OrbitDisplayMode) -> some View {
        let current = model.status?.currentMode == mode
        let refusal = model.status?.refusal(for: mode)
        return Button {
            if vm.isDemoMode { model.selectDemo(mode); return }
            Task { await model.select(mode, { try vm.client() }) }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    Image(systemName: mode.symbol)
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(current ? palette.accent : palette.text2)
                        .frame(height: 30)
                    Spacer(minLength: 0)
                    if model.switching == mode {
                        ProgressView().controlSize(.small)
                    } else if current {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 16)).foregroundStyle(palette.accent)
                    }
                }
                Spacer(minLength: 14)
                Text(mode.title).font(.orbitHeadline).foregroundStyle(palette.text1).lineLimit(1)
                Text(mode.subtitle)
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                    .padding(.top, 2)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(palette.surface1, in: RoundedRectangle(cornerRadius: OrbitRadius.card, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: OrbitRadius.card, style: .continuous)
                    .strokeBorder(palette.accent, lineWidth: 1.5)
                    .opacity(current ? 1 : 0)
            }
            .contentShape(RoundedRectangle(cornerRadius: OrbitRadius.card, style: .continuous))
        }
        .buttonStyle(OrbitPlainPressStyle())
        .accessibilityAddTraits(current ? .isSelected : [])
        .disabled(model.switching != nil || refusal != nil || model.status == nil || (!isLive && !vm.isDemoMode))
        .help(refusal ?? mode.subtitle)
    }
}
