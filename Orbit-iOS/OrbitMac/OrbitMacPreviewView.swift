import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shared stream lifecycle

/// Number of canvases currently showing the stream (section page and detached window).
/// The stream is stopped only when the last one disappears, so moving the preview
/// into its own window never interrupts it.
@MainActor
fileprivate final class MacPreviewViewerCount {
    static var count = 0
}

fileprivate enum MacPreviewText {
    static func fps(_ value: Double, hasFrame: Bool) -> String {
        guard hasFrame, value.isFinite else { return "— fps" }
        return "\(Int(value.rounded())) fps"
    }
    /// Pixel dimensions of the decoded frame (NSImage.size is in points and follows the JPEG DPI).
    static func pixelSize(_ image: NSImage) -> CGSize {
        if let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        return image.size
    }
    static func frameSize(_ image: NSImage?) -> String {
        guard let image else { return "—" }
        let size = pixelSize(image)
        return "\(Int(size.width.rounded()))×\(Int(size.height.rounded()))"
    }
    static let fileStamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return formatter
    }()
}

fileprivate struct MacPreviewShortcut: Identifiable {
    let keys: String
    let label: String
    var id: String { keys }
}

// MARK: - Section page

/// Desktop Preview: the live picture first, then how to control the PC, the options and the shortcuts.
struct MacPreviewView: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.orbitPalette) private var palette
    @AppStorage("mac.previewAutoStart") private var autoStart = true
    @AppStorage("mac.previewAlwaysOnTop") private var alwaysOnTop = false

    private static let shortcuts: [MacPreviewShortcut] = [
        MacPreviewShortcut(keys: "⌘⇧D", label: "Start or stop the preview"),
        MacPreviewShortcut(keys: "⌘⇧K", label: "Turn Control on or off"),
        MacPreviewShortcut(keys: "⌘⌥D", label: "Open the preview window"),
        MacPreviewShortcut(keys: "⌘⇧C", label: "Copy a snapshot"),
        MacPreviewShortcut(keys: "⌘⇧S", label: "Save a snapshot as PNG"),
        MacPreviewShortcut(keys: "⌘⇧T", label: "Keep the window on top")
    ]

    var body: some View {
        MacPage {
            VStack(alignment: .leading, spacing: MacLayout.section) {
                VStack(alignment: .leading, spacing: MacLayout.card) {
                    if let error = vm.streamError {
                        MacNotice(title: "Preview interrupted", message: error, icon: "exclamationmark.triangle.fill", tint: .orange)
                    }
                    MacPreviewCanvas(isWindowed: false, showsInlineError: false)
                }
                HStack(alignment: .top, spacing: MacLayout.gutter) {
                    controlSection
                    optionsSection
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: MacLayout.card) {
            MacSectionHeader(title)
            VStack(spacing: 0) { content() }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.vertical, 4)
                .orbitCard()
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var controlSection: some View {
        section("Control the PC from the picture") {
            guideRow("Turn on Control", "The switch sits above the picture while it's live.", icon: "cursorarrow.click.2")
            OrbitListDivider()
            guideRow("Click, drag and scroll", "Works like on the PC, with right-click and the middle button too.", icon: "cursorarrow.motionlines")
            OrbitListDivider()
            guideRow("Type", "Click the picture first. ⌘ shortcuts stay on the Mac.", icon: "keyboard")
            OrbitListDivider()
            optionRow("Start automatically", "When this page opens and the PC is online.", icon: "play.circle", isOn: $autoStart)
            OrbitListDivider()
            optionRow("Keep the window on top", "Above other apps, on every Space.", icon: "pin", isOn: $alwaysOnTop)
        }
    }

    private var optionsSection: some View {
        section("Shortcuts") {
            ForEach(Array(Self.shortcuts.enumerated()), id: \.element.id) { index, shortcut in
                if index > 0 { OrbitListDivider(leadingInset: 16) }
                HStack(spacing: 10) {
                    Text(shortcut.label).font(.body).foregroundStyle(palette.text1).lineLimit(1)
                    Spacer(minLength: 8)
                    MacKeyCap(shortcut.keys)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
            }
        }
    }

    private func guideRow(_ title: String, _ text: String, icon: String) -> some View {
        rowBody(title, text, icon: icon) { EmptyView() }
    }

    private func optionRow(_ title: String, _ detail: String, icon: String, isOn: Binding<Bool>) -> some View {
        rowBody(title, detail, icon: icon) {
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .accessibilityLabel(title)
        }
    }

    private func rowBody<Accessory: View>(_ title: String, _ detail: String, icon: String, @ViewBuilder accessory: () -> Accessory) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(palette.text2)
                .frame(width: OrbitSpacing.rowIconColumn)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.body).foregroundStyle(palette.text1)
                Text(detail).font(.orbitFootnote).foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            accessory()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 52)
    }
}

// MARK: - Detached window

/// Content of the `Window(id: "preview")` scene: the picture from edge to edge, with the controls floating over it.
struct MacPreviewWindowView: View {
    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.macTheme) private var theme
    @AppStorage("mac.previewAlwaysOnTop") private var alwaysOnTop = false

    var body: some View {
        ZStack {
            MacAmbientBackground(isOnline: vm.metrics.isOnline)
            MacPreviewCanvas(isWindowed: true, showsInlineError: true)
                .ignoresSafeArea()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.background)
        .background(
            MacPreviewWindowLevel(floating: alwaysOnTop)
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
        )
    }
}

/// Grabs the hosting window and toggles its level between normal and floating.
fileprivate struct MacPreviewWindowLevel: NSViewRepresentable {
    var floating: Bool

    func makeNSView(context: Context) -> MacPreviewWindowLevelView {
        let view = MacPreviewWindowLevelView()
        view.floating = floating
        return view
    }

    func updateNSView(_ nsView: MacPreviewWindowLevelView, context: Context) {
        nsView.floating = floating
        nsView.apply()
    }
}

@MainActor
fileprivate final class MacPreviewWindowLevelView: NSView {
    var floating = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        apply()
    }

    func apply() {
        guard let window else { return }
        window.level = floating ? .floating : .normal
        if floating {
            window.collectionBehavior.insert(.canJoinAllSpaces)
        } else {
            window.collectionBehavior.remove(.canJoinAllSpaces)
        }
    }
}

// MARK: - Canvas shared by the page and the window

fileprivate struct MacPreviewCanvas: View {
    var isWindowed: Bool
    var showsInlineError: Bool

    @EnvironmentObject var vm: OrbitMacViewModel
    @Environment(\.macTheme) private var theme
    @Environment(\.orbitPalette) private var palette
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @AppStorage("mac.previewAutoStart") private var autoStart = true
    @AppStorage("mac.previewAlwaysOnTop") private var alwaysOnTop = false
    @State private var controlEnabled = false
    @State private var keyboardCaptured = false
    @State private var snapshotMessage: String?
    @State private var snapshotTask: Task<Void, Never>?

    /// A real, online PC is selected: the only state in which frames can flow.
    private var canStream: Bool { vm.isConfigured && !vm.isDemoMode && vm.metrics.isOnline }

    private var aspect: CGFloat {
        guard let image = vm.previewFrame, image.size.width > 0, image.size.height > 0 else { return 16 / 9 }
        return min(3, max(1, image.size.width / image.size.height))
    }

    var body: some View {
        Group {
            if isWindowed {
                surface
            } else if canStream || macShowsSamples {
                surface.aspectRatio(aspect, contentMode: .fit)
            } else {
                // Nothing to show yet: no need for a screen-sized black panel.
                surface.frame(height: 340)
            }
        }
        .onAppear(perform: attach)
        .onDisappear(perform: detach)
        .onChange(of: vm.metrics.isOnline) { _, online in handleOnlineChange(online) }
        .onChange(of: vm.selectedPCID) { _, _ in
            controlEnabled = false
            syncStream()
        }
        .onChange(of: vm.isStreaming) { _, streaming in
            if !streaming { controlEnabled = false }
        }
        .onChange(of: controlEnabled) { _, enabled in
            if !enabled { keyboardCaptured = false }
        }
    }

    private var surface: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let fitted = fittedRect(in: size)
            ZStack {
                if canStream || macShowsSamples || isWindowed { Color.black } else { palette.surface1 }
                content(size: size)
                if controlEnabled, vm.isStreaming, let rect = fitted {
                    controlOverlay(in: rect)
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .overlay(alignment: .top) {
            if vm.isConfigured && (!vm.isDemoMode || macShowsSamples) { hud }
        }
        .overlay(alignment: .bottom) { bottomOverlay }
        .clipShape(RoundedRectangle(cornerRadius: isWindowed ? 0 : 20, style: .continuous))
        .overlay {
            if !isWindowed && canStream { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(palette.hairline, lineWidth: 1) }
        }
    }

    // MARK: Picture & placeholders

    @ViewBuilder
    private func content(size: CGSize) -> some View {
        if !vm.isConfigured {
            MacEmptyState(icon: "desktopcomputer", title: "Pair your PC",
                          message: "Import the PC you already paired on your iPhone, or pair with the 6-digit code shown on the PC.",
                          tint: theme.accent, actionTitle: "Open My PCs") { goToPCs() }
        } else if vm.isDemoMode && !macShowsSamples {
            MacEmptyState(icon: "display", title: "Your PC's desktop, live",
                          message: "Demo mode has no picture to show. Pair your PC to see its screen here and control it with this Mac's mouse and keyboard.",
                          tint: .orange, actionTitle: "Pair a PC") {
                vm.setDemoMode(false)
                goToPCs()
            }
        } else if !vm.metrics.isOnline {
            MacEmptyState(icon: "power", title: "\(vm.selectedPCName) is offline",
                          message: vm.connectionError ?? "Wake the PC or check that PC Companion is running. The preview starts as soon as it's back.",
                          tint: .orange, actionTitle: vm.isWaking ? "Waking…" : "Power On") {
                Task { await vm.wakePC() }
            }
            .disabled(vm.isWaking || vm.currentPC?.macAddress.isEmpty == true)
        } else {
            ZStack {
                if let image = vm.previewFrame {
                    if vm.isStreaming {
                        frameImage(image, size: size)
                    } else {
                        frameImage(image, size: size)
                            .opacity(0.35)
                            .blur(radius: 8)
                    }
                }
                if !vm.isStreaming {
                    playPlaceholder
                } else if vm.previewFrame == nil {
                    connectingPlaceholder
                }
            }
        }
    }

    private func frameImage(_ image: NSImage, size: CGSize) -> some View {
        Image(nsImage: image)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: size.width, height: size.height)
            .accessibilityLabel("Live desktop of \(vm.selectedPCName)")
    }

    private var playPlaceholder: some View {
        VStack(spacing: 16) {
            MacPreviewPlayButton(tint: theme.accent) { vm.startPreview() }
            VStack(spacing: 4) {
                Text(vm.previewFrame == nil ? "Start the desktop preview" : "Preview paused")
                    .font(.orbitHeadline)
                Text("Shows \(vm.selectedPCName)'s screen here, over the encrypted connection.")
                    .font(.orbitSubhead)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
        }
        .padding(24)
    }

    private var connectingPlaceholder: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.large)
            Text("Connecting to the desktop stream…")
                .font(.orbitSubhead)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: HUD

    /// Floating glass over the picture: what's playing on the left, the controls on the right.
    private var hud: some View {
        HStack(alignment: .center, spacing: 8) {
            HStack(spacing: 10) {
                if vm.isStreaming {
                    MacStatusPill(text: "Live", tint: palette.danger)
                } else if canStream || macShowsSamples {
                    MacStatusPill(text: "Paused", tint: palette.text2)
                } else {
                    MacStatusPill(text: "Offline", tint: palette.text2)
                }
                if vm.isStreaming, vm.previewFrame != nil {
                    Text("\(MacPreviewText.fps(vm.previewFPS, hasFrame: true)) · \(MacPreviewText.frameSize(vm.previewFrame))")
                        .font(.orbitFootnote.monospacedDigit())
                        .foregroundStyle(palette.text2)
                        .contentTransition(.numericText())
                        .lineLimit(1)
                }
                if controlEnabled {
                    Text(keyboardCaptured ? "Keys go to the PC" : "Click the picture to type")
                        .font(.orbitFootnote.weight(.medium))
                        .foregroundStyle(palette.accentText)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .orbitGlass(in: Capsule())
            // Clear of the window's close, minimise and zoom buttons.
            .padding(.leading, isWindowed ? 74 : 0)
            Spacer(minLength: 8)
            HStack(spacing: 8) { hudButtons }
        }
        .padding(12)
        .background(
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
        )
    }

    @ViewBuilder
    private var hudButtons: some View {
        if vm.isStreaming || vm.previewFrame != nil { frameButtons }

        if isWindowed {
            Button {
                alwaysOnTop.toggle()
            } label: {
                Image(systemName: alwaysOnTop ? "pin.fill" : "pin")
            }
            .buttonStyle(MacIconButtonStyle(size: 28))
            .keyboardShortcut("t", modifiers: [.command, .shift])
            .help(alwaysOnTop ? "Stop floating above other windows (⌘⇧T)" : "Keep on top (⌘⇧T)")
            .accessibilityLabel("Keep on top")
        } else {
            Button {
                openWindow(id: "preview")
            } label: {
                Image(systemName: "macwindow.on.rectangle")
            }
            .buttonStyle(MacIconButtonStyle(size: 28))
            .help("Open in a separate window (⌘⌥D)")
            .accessibilityLabel("Open in window")
        }

        // Paused, the play button in the middle of the picture starts it.
        if vm.isStreaming {
            Button("Stop") { vm.stopPreview() }
                .buttonStyle(MacHoverButtonStyle())
                .help("Stop the desktop preview (⌘⇧D)")
        }
    }

    /// What you can do with a picture: copy it, save it, control the PC through it.
    @ViewBuilder
    private var frameButtons: some View {
        Button(action: copySnapshot) {
            Image(systemName: "camera.on.rectangle")
        }
        .buttonStyle(MacIconButtonStyle(size: 28))
        .keyboardShortcut("c", modifiers: [.command, .shift])
        .disabled(vm.previewFrame == nil)
        .help("Copy snapshot to the clipboard (⌘⇧C)")
        .accessibilityLabel("Copy snapshot")

        Button(action: saveSnapshot) {
            Image(systemName: "square.and.arrow.down")
        }
        .buttonStyle(MacIconButtonStyle(size: 28))
        .keyboardShortcut("s", modifiers: [.command, .shift])
        .disabled(vm.previewFrame == nil)
        .help("Save snapshot as PNG… (⌘⇧S)")
        .accessibilityLabel("Save snapshot")

        Button {
            controlEnabled.toggle()
        } label: {
            Label("Control", systemImage: controlEnabled ? "cursorarrow.click.2" : "cursorarrow")
        }
        .buttonStyle(MacHoverButtonStyle(tint: theme.accent, prominent: controlEnabled))
        .keyboardShortcut("k", modifiers: [.command, .shift])
        .disabled(!vm.isStreaming)
        .help(controlEnabled ? "Stop sending clicks and keys to the PC (⌘⇧K)" : "Send clicks, scrolling and typing to the PC (⌘⇧K)")
    }

    private var bottomOverlay: some View {
        VStack(spacing: 8) {
            if let message = snapshotMessage {
                Label(message, systemImage: "checkmark.circle.fill")
                    .font(.orbitFootnote.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .orbitGlass(in: Capsule())
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if showsInlineError, let error = vm.streamError {
                MacNotice(title: "Preview interrupted", message: error, icon: "exclamationmark.triangle.fill", tint: .orange)
                    .frame(maxWidth: 560)
            }
        }
        .padding(12)
    }

    // MARK: Control overlay geometry

    /// Rect of the picture inside the canvas after aspect-fit scaling (same maths as `Image.aspectRatio(.fit)`).
    private func fittedRect(in size: CGSize) -> CGRect? {
        guard let image = vm.previewFrame, size.width > 0, size.height > 0 else { return nil }
        let imageSize = image.size
        guard imageSize.width > 0, imageSize.height > 0 else { return nil }
        let scale = min(size.width / imageSize.width, size.height / imageSize.height)
        let width = imageSize.width * scale
        let height = imageSize.height * scale
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }

    private func controlOverlay(in rect: CGRect) -> some View {
        MacPreviewControlOverlay(vm: vm, keyboardCaptured: $keyboardCaptured)
            .overlay(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(theme.accent.opacity(keyboardCaptured ? 0.9 : 0.5), lineWidth: 1.5)
                    .allowsHitTesting(false)
            )
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
            .accessibilityLabel("Remote control surface for \(vm.selectedPCName)")
    }

    // MARK: Lifecycle

    private func attach() {
        MacPreviewViewerCount.count += 1
        syncStream()
    }

    private func detach() {
        MacPreviewViewerCount.count = max(0, MacPreviewViewerCount.count - 1)
        controlEnabled = false
        snapshotTask?.cancel()
        if MacPreviewViewerCount.count == 0 { vm.stopPreview() }
    }

    /// Starts the stream when auto-start is on and a real PC is online.
    private func syncStream() {
        guard autoStart, canStream, !vm.isStreaming else { return }
        vm.startPreview()
    }

    private func handleOnlineChange(_ online: Bool) {
        if online {
            syncStream()
        } else {
            controlEnabled = false
            if vm.isStreaming { vm.stopPreview() }
        }
    }

    private func goToPCs() {
        vm.showSettings(.pcs)
        if isWindowed { openWindow(id: "main") }
    }

    // MARK: Snapshots

    private func copySnapshot() {
        guard let image = vm.previewFrame else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let written = pasteboard.writeObjects([image])
        flash(written ? "Snapshot copied to the clipboard" : "Could not copy the snapshot")
    }

    private func saveSnapshot() {
        guard let image = vm.previewFrame, let png = pngData(from: image) else {
            flash("No frame to save yet")
            return
        }
        let safeName = vm.selectedPCName.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let panel = NSSavePanel()
        panel.message = "Save the current preview frame as a PNG image."
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = "Orbit \(safeName) \(MacPreviewText.fileStamp.string(from: Date())).png"
        Task { @MainActor in
            let response = await panel.begin()
            guard response == .OK, let url = panel.url else { return }
            do {
                try png.write(to: url, options: .atomic)
                flash("Saved \(url.lastPathComponent)")
            } catch {
                flash("Could not save: \(error.localizedDescription)")
            }
        }
    }

    private func pngData(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }

    private func flash(_ message: String) {
        snapshotTask?.cancel()
        withAnimation(.snappy(duration: 0.25)) { snapshotMessage = message }
        snapshotTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.6))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { snapshotMessage = nil }
        }
    }
}

// MARK: - Play button

fileprivate struct MacPreviewPlayButton: View {
    var tint: Color
    var action: () -> Void
    @State private var hovered = false
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(palette.primaryFill)
                Image(systemName: "play.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(palette.onPrimary)
                    .offset(x: 3)
            }
            .frame(width: 72, height: 72)
            .opacity(hovered ? 0.9 : 1)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: hovered)
        .help("Start the desktop preview")
        .accessibilityLabel("Start desktop preview")
    }
}

// MARK: - Input overlay (click-to-control)

fileprivate enum MacPreviewInputEvent {
    case pointerDown(x: Double, y: Double)
    case pointerMove(x: Double, y: Double)
    case pointerUp(x: Double, y: Double)
    case click(button: String, x: Double, y: Double)
    case scroll(vertical: Int, horizontal: Int)
    case text(String)
    case key(String)
}

/// Transparent AppKit view laid exactly over the picture. It turns pointer and key
/// events into normalised (0…1, origin top-left) input for the agent.
@MainActor
fileprivate final class MacPreviewInputView: NSView {
    var onEvent: (@MainActor (MacPreviewInputEvent) -> Void)?
    var onFocusChange: (@MainActor (Bool) -> Void)?

    private var lastMoveSent = Date.distantPast
    private var scrollRemainderY = 0.0
    private var scrollRemainderX = 0.0

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        _ = window.makeFirstResponder(self)
    }

    override func becomeFirstResponder() -> Bool {
        onFocusChange?(true)
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        onFocusChange?(false)
        return super.resignFirstResponder()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    /// Normalised position of an event. AppKit's origin is bottom-left; the PC expects 0 at the top.
    private func normalized(_ event: NSEvent) -> CGPoint? {
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        let x = min(1, max(0, point.x / bounds.width))
        let y = min(1, max(0, 1 - point.y / bounds.height))
        return CGPoint(x: x, y: y)
    }

    // The agent's drag "down"/"up" are a real button press and release, so a press without
    // movement is already a click on Windows and double-clicks come from Windows' own timing.
    override func mouseDown(with event: NSEvent) {
        _ = window?.makeFirstResponder(self)
        guard let point = normalized(event) else { return }
        lastMoveSent = Date()
        onEvent?(.pointerDown(x: Double(point.x), y: Double(point.y)))
    }

    override func mouseDragged(with event: NSEvent) {
        let now = Date()
        guard now.timeIntervalSince(lastMoveSent) >= 1.0 / 30.0, let point = normalized(event) else { return }
        lastMoveSent = now
        onEvent?(.pointerMove(x: Double(point.x), y: Double(point.y)))
    }

    override func mouseUp(with event: NSEvent) {
        guard let point = normalized(event) else { return }
        onEvent?(.pointerUp(x: Double(point.x), y: Double(point.y)))
    }

    override func rightMouseDown(with event: NSEvent) {
        _ = window?.makeFirstResponder(self)
    }

    override func rightMouseUp(with event: NSEvent) {
        guard let point = normalized(event) else { return }
        onEvent?(.click(button: "right", x: Double(point.x), y: Double(point.y)))
    }

    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2, let point = normalized(event) else { return }
        onEvent?(.click(button: "middle", x: Double(point.x), y: Double(point.y)))
    }

    override func scrollWheel(with event: NSEvent) {
        var deltaY = Double(event.scrollingDeltaY)
        var deltaX = Double(event.scrollingDeltaX)
        if event.hasPreciseScrollingDeltas {
            // Trackpads report points; about 12 pt per wheel notch keeps the feel close to a mouse.
            deltaY /= 12
            deltaX /= 12
        }
        scrollRemainderY += deltaY
        scrollRemainderX += deltaX
        let stepsY = Int(scrollRemainderY.rounded(.towardZero))
        let stepsX = Int(scrollRemainderX.rounded(.towardZero))
        scrollRemainderY -= Double(stepsY)
        scrollRemainderX -= Double(stepsX)
        guard stepsY != 0 || stepsX != 0 else { return }
        // Positive deltaY is "wheel up" on the Mac and WHEEL_DELTA > 0 is "up" on Windows; horizontal is mirrored.
        onEvent?(.scroll(vertical: max(-20, min(20, stepsY)), horizontal: max(-20, min(20, -stepsX))))
    }

    override func keyDown(with event: NSEvent) {
        guard !event.modifierFlags.contains(.command) else { return }
        switch event.keyCode {
        case 36, 76: onEvent?(.key("ENTER"))
        case 51: onEvent?(.key("BACKSPACE"))
        case 48: onEvent?(.key("TAB"))
        case 53: onEvent?(.key("ESC"))
        case 49: onEvent?(.key("SPACE"))
        default:
            guard let characters = event.characters else { return }
            let printable = characters.filter { character in
                character.unicodeScalars.allSatisfy { scalar in
                    scalar.value >= 0x20 && scalar.value != 0x7F && !(0xF700...0xF8FF).contains(scalar.value)
                }
            }
            guard !printable.isEmpty else { return }
            onEvent?(.text(printable))
        }
    }
}

fileprivate struct MacPreviewControlOverlay: NSViewRepresentable {
    let vm: OrbitMacViewModel
    @Binding var keyboardCaptured: Bool

    func makeCoordinator() -> Coordinator { Coordinator(vm: vm) }

    func makeNSView(context: Context) -> MacPreviewInputView {
        let view = MacPreviewInputView()
        let coordinator = context.coordinator
        view.onEvent = { [weak coordinator] event in coordinator?.enqueue(event) }
        view.onFocusChange = { [weak coordinator] focused in coordinator?.onFocus?(focused) }
        return view
    }

    func updateNSView(_ nsView: MacPreviewInputView, context: Context) {
        let binding = $keyboardCaptured
        context.coordinator.onFocus = { focused in
            // Focus can change while SwiftUI is mid-update (the view just got attached); defer the state write.
            Task { @MainActor in binding.wrappedValue = focused }
        }
    }

    static func dismantleNSView(_ nsView: MacPreviewInputView, coordinator: Coordinator) {
        nsView.onEvent = nil
        nsView.onFocusChange = nil
        coordinator.onFocus = nil
        coordinator.cancel()
    }

    /// Serialises input so a drag "up" can never overtake the moves before it.
    @MainActor
    final class Coordinator {
        let vm: OrbitMacViewModel
        var onFocus: ((Bool) -> Void)?
        private var chain: Task<Void, Never>?

        init(vm: OrbitMacViewModel) { self.vm = vm }

        func enqueue(_ event: MacPreviewInputEvent) {
            let previous = chain
            let model = vm
            chain = Task { @MainActor in
                await previous?.value
                guard !Task.isCancelled else { return }
                await Coordinator.deliver(event, to: model)
            }
        }

        func cancel() {
            chain?.cancel()
            chain = nil
        }

        private static func deliver(_ event: MacPreviewInputEvent, to vm: OrbitMacViewModel) async {
            switch event {
            case let .pointerDown(x, y):
                await vm.sendCursor(normX: x, normY: y, drag: "down")
            case let .pointerMove(x, y):
                await vm.sendCursor(normX: x, normY: y)
            case let .pointerUp(x, y):
                await vm.sendCursor(normX: x, normY: y, drag: "up")
            case let .click(button, x, y):
                await vm.sendCursor(click: button, normX: x, normY: y)
            case let .scroll(vertical, horizontal):
                await vm.sendCursor(scroll: vertical, hscroll: horizontal)
            case let .text(text):
                await vm.sendKeyboard(text: text)
            case let .key(key):
                await vm.sendKeyboard(key: key)
            }
        }
    }
}
