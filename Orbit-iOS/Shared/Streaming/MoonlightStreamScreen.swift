import Combine
import MoonlightCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Full-screen stream: video surface, a glass overlay that gets out of the way, and the launch / connecting /
/// ended states. Shared by iOS, tvOS and macOS (spec §5.9).
struct MoonlightStreamScreen: View {
    @ObservedObject var controller: MoonlightStreamController
    var accent: Color
    @StateObject private var handle = MoonlightSurfaceHandle()
    @State private var overlayVisible = true
    @State private var statsVisible = false
    #if os(tvOS)
    /// The stream this screen showed last: Menu on the Siri Remote dismisses the screen, which only flips `isPresented`.
    @State private var shownRequestID: UUID?
    #endif

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let session = controller.session, let request = controller.request {
                MoonlightSessionLayer(session: session, request: request, handle: handle, accent: accent, pcLocked: controller.pcLocked,
                                      signInState: controller.signInState,
                                      overlayVisible: $overlayVisible, statsVisible: $statsVisible,
                                      onEnd: { quit in controller.end(quitApp: quit) }, onReconnect: { controller.retry() })
            } else {
                MoonlightLaunchStateView(controller: controller, accent: accent)
            }
        }
        .preferredColorScheme(.dark)
        #if os(iOS)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        #endif
        .onAppear { statsVisible = controller.request?.settings.showStatistics ?? false }
        #if os(tvOS)
        .onChange(of: controller.request?.id, initial: true) { _, id in if let id { shownRequestID = id } }
        .onDisappear {
            // Menu left the stream: end it too (a second screen then turns off), but never a stream requested since.
            if controller.isPresented || (controller.request != nil && controller.request?.id == shownRequestID) { controller.end(quitApp: false) }
        }
        #else
        .onDisappear { if controller.isPresented { controller.end(quitApp: false) } }
        #endif
    }
}

// MARK: - Launching

private struct MoonlightLaunchStateView: View {
    @ObservedObject var controller: MoonlightStreamController
    var accent: Color
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        VStack(spacing: 18) {
            if let busy = controller.busyError {
                MoonlightStreamCard(icon: "exclamationmark.circle", tint: palette.warning, title: "\(busy.runningTitle ?? "Another app") is running",
                                    message: "Sunshine streams one app at a time. Quit it to start \(controller.request?.app.title ?? "this app"), or watch it instead.") {
                    Button { controller.quitRunningAppAndLaunch() } label: { Label("Quit it and stream", systemImage: "stop.fill") }
                        .buttonStyle(StreamOverlayButtonStyle(kind: .primary))
                    if busy.runningTitle != nil {
                        Button { controller.streamRunningAppInstead() } label: { Label("Watch \(busy.runningTitle ?? "it") instead", systemImage: "play.fill") }
                            .buttonStyle(StreamOverlayButtonStyle(kind: .secondary))
                    }
                    Button("Cancel") { controller.end(quitApp: false) }.buttonStyle(StreamOverlayButtonStyle(kind: .secondary))
                }
            } else if let error = controller.launchError {
                MoonlightStreamCard(icon: "exclamationmark.triangle", tint: palette.warning, title: "Could not start the stream",
                                    message: error + (controller.signInState == .dropped ? "\n\(MoonlightSignInCopy.notSent)" : "")) {
                    Button { controller.retry() } label: { Label("Try again", systemImage: "arrow.clockwise") }
                        .buttonStyle(StreamOverlayButtonStyle(kind: .primary))
                    Button("Close") { controller.end(quitApp: false) }.buttonStyle(StreamOverlayButtonStyle(kind: .secondary))
                }
            } else if controller.signInState == .waiting {
                MoonlightStreamCard(icon: nil, tint: palette.text1, title: "Unlocking \(controller.request?.pcName ?? "the PC")",
                                    message: "Starting the stream. Orbit types your password as soon as the sign-in screen appears.", spinning: true) {
                    Button("Cancel") { controller.end(quitApp: false) }.buttonStyle(StreamOverlayButtonStyle(kind: .secondary))
                }
            } else {
                MoonlightStreamCard(icon: nil, tint: palette.text1, title: "Starting \(controller.request?.app.title ?? "stream")",
                                    message: "Asking Sunshine on \(controller.request?.pcName ?? "the PC") to launch it…", spinning: true) {
                    Button("Cancel") { controller.end(quitApp: false) }.buttonStyle(StreamOverlayButtonStyle(kind: .secondary))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Live session

private struct MoonlightSessionLayer: View {
    @ObservedObject var session: MoonlightStreamSession
    let request: MoonlightStreamController.Request
    @ObservedObject var handle: MoonlightSurfaceHandle
    let accent: Color
    let pcLocked: Bool
    let signInState: MoonlightStreamController.SignInState
    @Binding var overlayVisible: Bool
    @Binding var statsVisible: Bool
    let onEnd: (Bool) -> Void
    let onReconnect: () -> Void
    /// DEBUG preview: a session that never connects, drawn as if it were streaming.
    var preview = false

    @Environment(\.orbitPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hideTask: Task<Void, Never>?
    @State private var confirmEnd = false
    @State private var confirmQuit = false
    @State private var captureHintVisible = false
    @State private var captureHintTask: Task<Void, Never>?
    @State private var showsUnlock = false
    @State private var unlockPrompted = false
    /// The Controller button's choice for this stream; nil follows the On-screen controller setting.
    @State private var controllerChoice: Bool?
    /// The Input button's choice; nil is the saved Touch setting.
    @State private var touchModeChoice: MoonlightStreamSettings.TouchMode?
    /// A short message at the bottom (the first-streams tip, "Pasted to the PC").
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?
    /// The grabber fades to 10 % three seconds after the controls hide.
    @State private var grabberDimmed = false
    /// When a finger on the video last hid the controls: a four-finger tap that follows keeps them hidden.
    @State private var hiddenByTouchAt: Date?
    /// How many streams have shown the gesture tip (the first three do).
    @AppStorage("orbit.stream.tipsShown") private var tipsShown = 0

    private var isStreaming: Bool { preview || session.phase == .streaming }
    private var touchMode: MoonlightStreamSettings.TouchMode { touchModeChoice ?? request.settings.touchMode }

    /// The settings the surface works with: the request's, with this stream's Input choice.
    private var surfaceSettings: MoonlightStreamSettings {
        var settings = request.settings
        settings.touchMode = touchMode
        return settings
    }

    /// iPhone and iPad: whether the on-screen game controller shows right now.
    private var showsController: Bool {
        #if os(iOS)
        guard isStreaming else { return false }
        if let controllerChoice { return controllerChoice }
        switch request.settings.onScreenController {
        case .off: return false
        case .automatic: return session.physicalControllerCount == 0
        case .always: return true
        }
        #else
        return false
        #endif
    }

    /// Outside Always, a physical controller that connects takes over from the on-screen one.
    private var controllerYields: Bool { request.settings.onScreenController != .always }

    /// "1080p · 60 fps · 40 Mbps · HDR" for the ••• menu.
    private var summary: String {
        let size = request.target.size
        var parts = [size.shortTitle, "\(request.settings.frameRate) fps", MoonlightStreamSettingsCopy.bitrate(request.settings.bitrateKbps(for: size))]
        if session.isHDR { parts.append("HDR") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        ZStack {
            MoonlightStreamSurface(session: session, settings: surfaceSettings, handle: handle,
                                   showsOnScreenController: showsController, onScreenControllerYields: controllerYields,
                                   onToggleOverlay: { toggleOverlay() }, onEndStream: { onEnd(false) },
                                   onTouchDown: touchDownHandler)
                .ignoresSafeArea()

            if !preview { phaseCard }

            if isStreaming, signInState == .typing || signInState == .waiting {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small).tint(palette.text1)
                        Text("Signing in to \(request.pcName)…").font(.orbitSubheadStrong).foregroundStyle(palette.text1)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .orbitGlass(in: Capsule())
                    .padding(.bottom, 96)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
                .accessibilityElement(children: .combine)
            }

            if isStreaming { controls }

            if let toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.orbitSubheadStrong)
                        .foregroundStyle(palette.text1)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .orbitGlass(in: Capsule())
                        .padding(.horizontal, 24)
                        .padding(.bottom, 28)
                    // The on-screen controller owns the bottom edge: the toast sits in the free middle instead.
                    if showsController { Spacer() }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
                .accessibilityAddTraits(.updatesFrequently)
            }

            #if os(macOS)
            if isStreaming, captureHintVisible {
                VStack {
                    Spacer()
                    Text("Mouse and keyboard captured  ·  ⌃⌥⇧Z releases them  ·  ⌃⌥⇧F full screen  ·  ⌃⌥⇧Q ends the stream")
                        .font(.orbitSubheadStrong)
                        .foregroundStyle(palette.text1)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .orbitGlass(in: Capsule())
                        .padding(.bottom, 28)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
            }
            #endif
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .animation(motion(OrbitMotion.state), value: captureHintVisible)
        .animation(motion(OrbitMotion.state), value: signInState)
        .animation(motion(OrbitMotion.state), value: toast)
        .onChange(of: session.physicalControllerCount) { old, new in
            // A game controller connected: it takes over from the on-screen one, unless that is set to Always.
            if new > old, controllerYields { controllerChoice = nil }
        }
        .onChange(of: session.dualSenseStatus) { _, new in
            switch new {
            case .wired: showToast("DualSense ready: \(request.pcName) sees it as a wired one")
            case .fallback(let reason): showToast(reason ?? "\(request.pcName) didn't take the DualSense: this stream has no adaptive triggers", seconds: 6)
            case .unavailable(let reason, retrying: true):
                showToast([reason, "Your DualSense is waiting for \(request.pcName). Orbit keeps trying."].compactMap { $0 }.joined(separator: " "), seconds: 6)
            case .unavailable(let reason, retrying: false):
                showToast([reason ?? "\(request.pcName) didn't take the DualSense.", "To play without it, turn off DualSense only."].joined(separator: " "), seconds: 8)
            default: break
            }
        }
        .onChange(of: session.phase) { _, phase in
            if phase == .streaming { overlayVisible = true; scheduleHide(); showTipIfNeeded() } else { hideTask?.cancel(); overlayVisible = true }
            // Ask here only when no password came with the stream, or it was dropped before it could be typed
            // (the stream failed and was reconnected). A password that is waiting or was typed needs no prompt.
            if phase == .streaming, request.promptUnlock, !unlockPrompted, signInState == .none || signInState == .dropped {
                unlockPrompted = true
                Task {
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    showsUnlock = true
                }
            }
        }
        .onAppear {
            guard preview else { return }
            overlayVisible = true
            scheduleHide()
            showTipIfNeeded()
        }
        .task(id: overlayVisible) {
            // The grabber starts at 30 % and fades to 10 % after three seconds.
            grabberDimmed = false
            guard !overlayVisible else { return }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.6)) { grabberDimmed = true }
        }
        .sheet(isPresented: $showsUnlock) {
            MoonlightUnlockSheet(session: session, pcName: request.pcName, accent: accent)
        }
        .onChange(of: handle.mouseCaptured) { _, captured in
            if captured {
                overlayVisible = false
                captureHintVisible = true
                captureHintTask?.cancel()
                captureHintTask = Task {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    guard !Task.isCancelled else { return }
                    captureHintVisible = false
                }
            } else {
                captureHintVisible = false
                overlayVisible = true
                scheduleHide()
            }
        }
        .confirmationDialog(request.secondScreen ? "Stop the second screen?" : "End the stream?", isPresented: $confirmEnd, titleVisibility: .visible) {
            if request.secondScreen {
                // OrbitSecondScreenSession closes the Desktop session and turns the virtual display off afterwards.
                Button("Stop Second Screen", role: .destructive) { onEnd(false) }
            } else {
                Button("Disconnect") { onEnd(false) }
                Button("Quit \(request.app.title) on PC", role: .destructive) { onEnd(true) }
            }
            Button("Keep streaming", role: .cancel) { scheduleHide() }
        } message: {
            Text(request.secondScreen
                 ? "Orbit ends the stream, turns the virtual display on \(request.pcName) off and puts Sunshine's settings back."
                 : "Disconnecting leaves \(request.app.title) running on \(request.pcName); you can resume later.")
        }
        .confirmationDialog("Quit \(request.app.title) on \(request.pcName)?", isPresented: $confirmQuit, titleVisibility: .visible) {
            Button("Quit \(request.app.title)", role: .destructive) { onEnd(true) }
            Button("Keep streaming", role: .cancel) { scheduleHide() }
        } message: {
            Text("Unsaved progress in \(request.app.title) is lost, and the stream ends.")
        }
    }

    // MARK: Phase cards

    @ViewBuilder
    private var phaseCard: some View {
        switch session.phase {
        case .connecting(let stage):
            MoonlightStreamCard(icon: nil, tint: palette.text1, title: "Connecting to \(request.pcName)",
                                message: signInState == .waiting ? "\(stage)\nOrbit types your password as soon as the sign-in screen appears." : stage,
                                spinning: true) {
                Button("Cancel") { onEnd(false) }.buttonStyle(StreamOverlayButtonStyle(kind: .secondary))
            }
        case .failed(let message):
            MoonlightStreamCard(icon: "exclamationmark.triangle", tint: palette.warning, title: "Stream failed",
                                message: message + (signInState == .dropped ? "\n\(MoonlightSignInCopy.notSent)" : "")) {
                Button { onReconnect() } label: { Label("Reconnect", systemImage: "arrow.clockwise") }
                    .buttonStyle(StreamOverlayButtonStyle(kind: .primary))
                Button("Close") { onEnd(false) }.buttonStyle(StreamOverlayButtonStyle(kind: .secondary))
            }
        case .ended(let message):
            MoonlightStreamCard(icon: "checkmark.circle", tint: palette.text2, title: "Stream ended",
                                message: (message ?? "\(request.app.title) is no longer streaming.") + (signInState == .dropped ? "\n\(MoonlightSignInCopy.notSent)" : "")) {
                Button { onReconnect() } label: { Label("Reconnect", systemImage: "arrow.clockwise") }
                    .buttonStyle(StreamOverlayButtonStyle(kind: .primary))
                Button("Close") { onEnd(false) }.buttonStyle(StreamOverlayButtonStyle(kind: .secondary))
            }
        case .streaming, .idle:
            EmptyView()
        }
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 10) {
            #if os(iOS)
            if overlayVisible || confirmEnd || confirmQuit {
                VStack(spacing: 8) {
                    ViewThatFits(in: .horizontal) {
                        toolbar(diameter: 44, spacing: 4)
                        toolbar(diameter: 36, spacing: 0)
                    }
                    if session.connectionIsPoor { weakConnectionPill }
                }
                .padding(.top, 10)
                .padding(.horizontal, 12)
                .transition(.move(edge: .top).combined(with: .opacity))
            } else {
                grabber.transition(.opacity)
            }
            #else
            if overlayVisible || confirmEnd {
                HStack(alignment: .top, spacing: 10) {
                    titlePill
                    Spacer(minLength: 0)
                    toolbar(diameter: 44, spacing: 4)
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            #endif
            // With the on-screen controller up, the statistics move to the top so they never cover its buttons.
            if statsVisible && showsController {
                HStack {
                    MoonlightStatisticsPanel(statistics: session.statistics, dualSense: session.dualSenseStatus)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .transition(.opacity)
            }
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                if statsVisible && !showsController { MoonlightStatisticsPanel(statistics: session.statistics, dualSense: session.dualSenseStatus).transition(.opacity) }
                Spacer(minLength: 0)
                #if !os(iOS)
                if overlayVisible { hint.transition(.opacity) }
                #endif
            }
            .padding(16)
        }
        .animation(motion(OrbitMotion.state), value: overlayVisible)
        .animation(motion(OrbitMotion.state), value: statsVisible)
    }

    /// The glass toolbar: Keyboard · Controller · Input · Statistics · Unlock PC · ••• | End (iPhone and iPad);
    /// Full screen · Capture mouse · Statistics · Unlock PC | End (Mac); Statistics · Unlock PC | End (Apple TV).
    @ViewBuilder
    private func toolbar(diameter: CGFloat, spacing: CGFloat) -> some View {
        let bar = HStack(spacing: spacing) {
            #if os(iOS)
            toolButton("keyboard", label: handle.keyboardVisible ? "Hide keyboard" : "Keyboard", active: handle.keyboardVisible, diameter: diameter) {
                handle.toggleKeyboard()
            }
            toolButton("gamecontroller", label: showsController ? "Hide controller" : "Show controller", active: showsController, diameter: diameter) {
                controllerChoice = !showsController
            }
            toolButton(touchMode == .trackpad ? "cursorarrow.motionlines" : "hand.point.up.left",
                       label: touchMode == .trackpad ? "Input: Trackpad" : "Input: Touchscreen", active: false, diameter: diameter) {
                toggleInput()
            }
            #endif
            #if os(macOS)
            toolButton(handle.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                       label: handle.isFullScreen ? "Exit full screen" : "Full screen", active: false, diameter: diameter) {
                handle.toggleFullScreen()
            }
            toolButton("cursorarrow.click.2", label: "Capture mouse", active: false, diameter: diameter, keepsControls: true) { handle.captureMouse() }
            #endif
            toolButton("chart.bar.xaxis", label: "Statistics", active: statsVisible, diameter: diameter) { toggleStatistics() }
            if pcLocked || request.promptUnlock {
                toolButton("lock.open", label: "Unlock PC", active: false, diameter: diameter, keepsControls: true) { showsUnlock = true }
            }
            #if os(iOS)
            moreMenu(diameter: diameter)
            #endif
            Rectangle()
                .fill(palette.text1.opacity(0.18))
                .frame(width: 1, height: diameter * 0.55)
                .padding(.horizontal, 6)
                .accessibilityHidden(true)
            Button(request.secondScreen ? "Stop" : "End") { confirmEnd = true }
                .buttonStyle(StreamOverlayButtonStyle(kind: .endText, diameter: diameter))
                .accessibilityLabel(request.secondScreen ? "Stop Second Screen" : "End stream")
        }
        .padding(6)
        if #available(iOS 26, macOS 26, tvOS 26, *) {
            GlassEffectContainer { bar.orbitGlass(in: Capsule()) }
        } else {
            bar.orbitGlass(in: Capsule())
        }
    }

    private func toolButton(_ symbol: String, label: String, active: Bool, diameter: CGFloat, keepsControls: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button {
            action()
            if !keepsControls { scheduleHide() }
        } label: {
            Label(label, systemImage: symbol)
        }
        .buttonStyle(StreamOverlayButtonStyle(kind: .icon(active: active), diameter: diameter))
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    #if os(iOS)
    private var deviceName: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }

    private func moreMenu(diameter: CGFloat) -> some View {
        Menu {
            Section(summary) {
                Button { pasteFromDevice() } label: { Label("Paste from \(deviceName)", systemImage: "doc.on.clipboard") }
            }
            if !request.secondScreen {
                Section {
                    Button(role: .destructive) { confirmQuit = true } label: {
                        Label("Quit \(request.app.title) on the PC", systemImage: "xmark.square")
                    }
                }
            }
        } label: {
            Label("More", systemImage: "ellipsis")
                .labelStyle(.iconOnly)
                .font(.system(size: diameter >= 44 ? 17 : 15, weight: .semibold))
                .foregroundStyle(palette.text1)
                .frame(width: diameter, height: diameter)
                .contentShape(Circle())
        }
        .tint(palette.text1)
        // The menu stays usable: the controls wait longer before hiding once it opens.
        .simultaneousGesture(TapGesture().onEnded { scheduleHide(after: 12) })
        .accessibilityLabel("More")
    }

    /// Always there while the controls are hidden: a small grabber at the top edge. A tap or a pull down brings
    /// the controls back.
    private var grabber: some View {
        Capsule()
            .fill(Color.white.opacity(grabberDimmed ? 0.10 : 0.30))
            .frame(width: 36, height: 5)
            .padding(.top, 6)
            .frame(width: 120, height: 32, alignment: .top)
            .contentShape(Rectangle())
            .onTapGesture { showOverlay() }
            .gesture(DragGesture(minimumDistance: 6).onEnded { value in if value.translation.height > 8 { showOverlay() } })
            .accessibilityElement()
            .accessibilityLabel("Show stream controls")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { showOverlay() }
    }

    private var weakConnectionPill: some View {
        HStack(spacing: 8) {
            Circle().fill(palette.warning).frame(width: 8, height: 8)
            Text("Weak connection").font(.orbitFootnote.weight(.medium)).foregroundStyle(palette.text1)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .orbitGlass(in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private func pasteFromDevice() {
        guard UIPasteboard.general.hasStrings, let text = UIPasteboard.general.string, !text.isEmpty else {
            showToast("Nothing to paste: copy some text first.")
            return
        }
        // Sent as typed text, a few hundred characters at a time so no input packet gets too large.
        var rest = Substring(text.prefix(4000))
        while !rest.isEmpty {
            let chunk = rest.prefix(200)
            session.sendText(String(chunk))
            rest = rest.dropFirst(chunk.count)
        }
        showToast(text.count > 4000 ? "Pasted the first 4,000 characters" : "Pasted to \(request.pcName)")
    }

    private func toggleInput() {
        let next: MoonlightStreamSettings.TouchMode = touchMode == .trackpad ? .touchscreen : .trackpad
        touchModeChoice = next
        // The overlay flips the same stored setting as Stream quality › Touch (not for a second screen's own settings).
        if !request.secondScreen, !preview { MoonlightStreamSettingsStore.shared.settings.touchMode = next }
        showToast(next == .trackpad ? "Trackpad: drag to move the pointer, tap to click" : "Touchscreen: touch where you want to click")
    }
    #endif

    /// The first three streams say how to reach the controls and the keyboard.
    private func showTipIfNeeded() {
        #if os(iOS)
        guard tipsShown < 3 || (preview && MoonlightStreamPreviewFlags.current.contains("tip")) else { return }
        if !preview { tipsShown += 1 }
        showToast("Tap the handle at the top for controls · Tap with three fingers to type", seconds: preview ? 60 : 3)
        #endif
    }

    private func toggleStatistics() {
        statsVisible.toggle()
        if !request.secondScreen, !preview { MoonlightStreamSettingsStore.shared.settings.showStatistics = statsVisible }
    }

    private func showToast(_ text: String, seconds: Double = 2.5) {
        toastTask?.cancel()
        toast = text
        toastTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            toast = nil
        }
    }

    // MARK: Mac and Apple TV pieces

    #if !os(iOS)
    private var titlePill: some View {
        HStack(spacing: 8) {
            Circle().fill(session.connectionIsPoor ? palette.warning : palette.positive).frame(width: 8, height: 8)
            Text(request.secondScreen ? "Second Screen" : request.app.title).font(.orbitSubheadStrong).foregroundStyle(palette.text1).lineLimit(1)
            Text(request.pcName).font(.orbitSubhead).foregroundStyle(palette.text2).lineLimit(1)
            if session.isHDR {
                Text("HDR")
                    .font(.orbitCaption.weight(.semibold))
                    .foregroundStyle(palette.text2)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: 1))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .orbitGlass(in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private var hint: some View {
        Group {
            #if os(macOS)
            Text(handle.mouseCaptured ? "⌃⌥⇧Z releases the mouse and keyboard · ⌃⌥⇧F full screen · ⌃⌥⇧Q ends the stream" : "Click the video to capture mouse and keyboard · ⌃⌥⇧F full screen · ⌃⌥⇧Q or End ends the stream")
            #else
            Text(request.secondScreen
                 ? "Touch surface moves the pointer · click selects · play/pause right-clicks · Menu stops the second screen"
                 : "Touch surface moves the pointer · click selects · play/pause right-clicks · Menu leaves the stream")
            #endif
        }
        .font(.orbitFootnote)
        .foregroundStyle(palette.text2)
        .multilineTextAlignment(.trailing)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .orbitGlass(in: Capsule())
    }
    #endif

    // MARK: Showing and hiding

    /// iPhone and iPad: a finger on the video hides the controls.
    private var touchDownHandler: (() -> Void)? {
        #if os(iOS)
        return {
            guard overlayVisible, !confirmEnd, !confirmQuit else { return }
            hiddenByTouchAt = Date()
            hideTask?.cancel()
            overlayVisible = false
        }
        #else
        return nil
        #endif
    }

    private func showOverlay() {
        overlayVisible = true
        scheduleHide()
    }

    private func toggleOverlay() {
        // A four-finger tap starts with fingers on the video, which already hid the controls: keep them hidden.
        if !overlayVisible, let hiddenByTouchAt, Date().timeIntervalSince(hiddenByTouchAt) < 0.6 { return }
        overlayVisible.toggle()
        if overlayVisible { scheduleHide() }
    }

    private func scheduleHide(after seconds: Double = 4) {
        hideTask?.cancel()
        // The DEBUG preview keeps its controls up for screenshots unless asked to hide them like a stream does.
        if preview, !MoonlightStreamPreviewFlags.current.contains("autohide") { return }
        hideTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, !confirmEnd, !confirmQuit else { return }
            #if os(macOS)
            guard handle.mouseCaptured else { return }
            #endif
            overlayVisible = false
        }
    }

    private func motion(_ animation: Animation) -> Animation? {
        OrbitMotion.resolved(animation, reduceMotion: reduceMotion)
    }
}

// MARK: - Unlock

enum MoonlightSignInCopy {
    static let notSent = "Your password was not sent, and Orbit has forgotten it."
}

/// The secure field, explanation and button that both unlock sheets show.
private struct MoonlightUnlockForm<Status: View>: View {
    let pcName: String
    let accent: Color
    let footer: String
    let actionTitle: String
    var fieldLabel = "Windows password"
    var busy = false
    @Binding var password: String
    let onSubmit: () -> Void
    let onCancel: () -> Void
    @ViewBuilder let status: Status
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField(fieldLabel, text: $password)
                        .focused($focused)
                        #if os(iOS) || os(tvOS)
                        .textContentType(.password)
                        #endif
                        .onSubmit(onSubmit)
                        .disabled(busy)
                } header: {
                    Text("Sign in to \(pcName)")
                } footer: {
                    Text(footer)
                }
                Section {
                    Button(action: onSubmit) {
                        HStack(spacing: 8) {
                            if busy { ProgressView().controlSize(.small) }
                            Text(busy ? "Signing in…" : actionTitle)
                        }
                    }
                    .disabled(password.isEmpty || busy)
                } footer: {
                    status
                }
            }
            #if os(macOS)
            .formStyle(.grouped)
            #endif
            .navigationTitle("Unlock PC")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onCancel) }
            }
        }
        .tint(accent)
        #if os(macOS)
        .frame(width: 440, height: 300)
        #endif
        .onAppear { focused = true }
    }
}

/// Sign-in helper for a PC that locked during the stream: what is typed here goes to the PC as
/// keystrokes over the encrypted stream (Sunshine accepts input on the sign-in screen), framed by
/// two Enter presses. Nothing is stored anywhere.
private struct MoonlightUnlockSheet: View {
    let session: MoonlightStreamSession
    let pcName: String
    let accent: Color
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var sending = false

    var body: some View {
        MoonlightUnlockForm(pcName: pcName, accent: accent,
                            footer: "Orbit presses Enter to reach the sign-in field, sends what you type here as keystrokes over the encrypted stream, then presses Enter again. The password is not saved on any device.",
                            actionTitle: "Unlock", busy: sending, password: $password,
                            onSubmit: { Task { await unlock() } }, onCancel: { password = ""; dismiss() }) { EmptyView() }
    }

    @MainActor
    private func unlock() async {
        guard !password.isEmpty, !sending else { return }
        sending = true
        let text = password
        password = ""
        try? await MoonlightHostCoordinator.typeSignIn(text, into: session)
        sending = false
        dismiss()
    }
}

/// "Unlock PC" before any stream: the Windows password is asked for right away, with no network
/// work in front of it. While it is typed the Sunshine host is checked in the background, so the
/// stream that follows starts without waiting; `onUnlock` then starts that stream, which types the
/// password as soon as the sign-in screen is up. The password only ever lives in memory.
struct MoonlightUnlockPromptSheet: View {
    @ObservedObject var host: MoonlightHostCoordinator
    let pcName: String
    let accent: Color
    let onUnlock: (MoonlightSignInSecret) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""

    var body: some View {
        MoonlightUnlockForm(pcName: pcName, accent: accent,
                            footer: "Orbit opens the stream, presses Enter to reach the sign-in field, types this as keystrokes over the encrypted stream and presses Enter again. The password stays in memory only until then and is never saved.",
                            actionTitle: "Unlock", password: $password, onSubmit: submit,
                            onCancel: { password = ""; dismiss() }) {
            hostStatus
        }
        // Warm up after the prompt is on screen: server info and app list, the client identity, and
        // which of the PC's addresses answers.
        .task { await host.refresh() }
    }

    @ViewBuilder
    private var hostStatus: some View {
        if host.isRefreshing {
            Label("Checking Sunshine on \(pcName)…", systemImage: "antenna.radiowaves.left.and.right")
        } else if host.reachable {
            Label(host.isUsingSecondary ? "Sunshine is ready · Remote" : "Sunshine is ready", systemImage: "checkmark.circle")
        } else if let error = host.lastError {
            Label("Sunshine is not answering: \(error)", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        }
    }

    private func submit() {
        guard !password.isEmpty else { return }
        let secret = MoonlightSignInSecret(password: password)
        password = ""
        onUnlock(secret)
        dismiss()
    }
}

/// "Unlock only": signs in to the locked PC without opening a stream. What is typed here (the Windows
/// PIN or password) goes through a short headless Sunshine session, the only channel that reaches the
/// sign-in screen: Enter, the keystrokes, Enter, then the session ends and nothing is shown. The sheet
/// stays open on failure so the user can retry; the text is forgotten as soon as it is sent.
struct MoonlightUnlockOnlySheet: View {
    @ObservedObject var host: MoonlightHostCoordinator
    let pcName: String
    let accent: Color
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var sending = false
    @State private var failure: String?
    @State private var done = false

    var body: some View {
        MoonlightUnlockForm(pcName: pcName, accent: accent,
                            footer: "Orbit presses Enter to reach the sign-in field, types this as keystrokes over a short encrypted Sunshine connection and presses Enter again. No stream opens, and the PIN or password is never saved.",
                            actionTitle: "Unlock", fieldLabel: "Windows PIN or password", busy: sending, password: $password,
                            onSubmit: { Task { await unlock() } }, onCancel: { password = ""; dismiss() }) {
            status
        }
        .interactiveDismissDisabled(sending)
        .task { await host.refresh() }
    }

    @ViewBuilder
    private var status: some View {
        if done {
            Label("Sent to \(pcName).", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        } else if let failure {
            Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        } else if host.isRefreshing {
            Label("Checking Sunshine on \(pcName)…", systemImage: "antenna.radiowaves.left.and.right")
        } else if !host.isPaired {
            Label("Pair Orbit with Sunshine first; the sign-in goes through it.", systemImage: "link").foregroundStyle(.orange)
        } else if host.reachable {
            Label(host.isUsingSecondary ? "Sunshine is ready · Remote" : "Sunshine is ready", systemImage: "checkmark.circle")
        } else if let error = host.lastError {
            Label("Sunshine is not answering: \(error)", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        }
    }

    @MainActor
    private func unlock() async {
        guard !password.isEmpty, !sending else { return }
        let text = password
        password = ""
        failure = nil
        sending = true
        defer { sending = false }
        do {
            try await host.unlockThroughStream(password: text, settings: MoonlightStreamSettingsStore.shared.settings)
            done = true
            try? await Task.sleep(nanoseconds: 700_000_000)
            dismiss()
        } catch {
            failure = ((error as? MoonlightError)?.message ?? error.localizedDescription) + "\n" + MoonlightSignInCopy.notSent
        }
    }
}

// MARK: - Pieces

private struct MoonlightStatisticsPanel: View {
    let statistics: MoonlightStreamStatistics
    var dualSense = MoonlightDualSenseStatus.unused
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            row("Video", statistics.width > 0 ? "\(statistics.width)×\(statistics.height) @ \(statistics.frameRate) · \(statistics.codec)\(statistics.hdr ? " HDR" : "")" : "—")
            row("Decoded", "\(statistics.framesPerSecond) fps · \(statistics.pendingFrames) queued")
            row("Bitrate", "\(statistics.bitrateKbps / 1000) Mbps")
            row("Latency", statistics.roundTripMs.map { "\($0) ms ±\(statistics.roundTripVarianceMs ?? 0)" } ?? "—")
            row("Host", statistics.averageHostLatencyMs.map { String(format: "%.1f ms", $0) } ?? "—")
            row("Lost", "\(statistics.droppedFrames) of \(statistics.receivedFrames + statistics.droppedFrames)")
            switch dualSense {
            case .unused: EmptyView()
            case .connecting: row("DualSense", "Connecting…")
            case .wired: row("DualSense", "Wired on the PC")
            case .fallback: row("DualSense", "Through Sunshine")
            case .unavailable(_, let retrying): row("DualSense", retrying ? "Waiting for the PC" : "Not on the PC")
            }
        }
        .padding(12)
        .orbitGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).font(.orbitCaption).foregroundStyle(palette.text2)
            Text(verbatim: value)
                .font(.system(.caption, design: .rounded, weight: .semibold).monospacedDigit())
                .foregroundStyle(palette.text1)
                .lineLimit(1)
        }
    }
}

private struct MoonlightStreamCard<Actions: View>: View {
    let icon: String?
    let tint: Color
    let title: String
    let message: String
    var spinning = false
    @ViewBuilder let actions: Actions
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        VStack(spacing: 14) {
            if spinning {
                ProgressView().controlSize(.large).tint(palette.text1)
            } else if let icon {
                Image(systemName: icon).font(.system(size: 40, weight: .light)).foregroundStyle(tint)
            }
            Text(title)
                .font(.orbitTitle)
                .foregroundStyle(palette.text1)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(message)
                .font(.orbitSubhead)
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { actions }
                VStack(spacing: 10) { actions }
            }
            .padding(.top, 6)
        }
        .padding(28)
        .frame(maxWidth: 440)
        .orbitGlass(in: RoundedRectangle(cornerRadius: OrbitRadius.card, style: .continuous))
        .padding(24)
    }
}

/// Buttons over the stream: glass-toolbar icons (active = `primaryFill`), End in `danger`, and the cards'
/// primary (white capsule) and secondary (neutral capsule) buttons. On Apple TV focus lifts and inverts them,
/// since a custom style has no system focus effect.
struct StreamOverlayButtonStyle: ButtonStyle {
    enum Kind: Equatable {
        case icon(active: Bool)
        case endText
        case primary
        case secondary
    }

    var kind: Kind
    var diameter: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        StreamOverlayButtonBody(kind: kind, diameter: diameter, configuration: configuration)
    }
}

private struct StreamOverlayButtonBody: View {
    let kind: StreamOverlayButtonStyle.Kind
    let diameter: CGFloat
    let configuration: ButtonStyleConfiguration
    @Environment(\.orbitPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let pressed = configuration.isPressed
        content
            .scaleEffect(pressed && !reduceMotion ? OrbitMotion.pressScale : (focused && !reduceMotion ? 1.08 : 1))
            .opacity(!isEnabled ? OrbitMotion.disabledOpacity : (pressed ? OrbitMotion.pressOpacity : 1))
            .animation(OrbitMotion.quick, value: pressed)
            .animation(OrbitMotion.quick, value: focused)
    }

    /// Apple TV only: the focused button.
    private var focused: Bool {
        #if os(tvOS)
        return isFocused
        #else
        return false
        #endif
    }

    @ViewBuilder
    private var content: some View {
        switch kind {
        case .icon(let active):
            let lit = active || focused
            configuration.label
                .labelStyle(.iconOnly)
                .font(.system(size: diameter >= 44 ? 17 : 15, weight: .semibold))
                .foregroundStyle(lit ? palette.onPrimary : palette.text1)
                .frame(width: diameter, height: diameter)
                .background {
                    Circle().fill(lit ? palette.primaryFill : (configuration.isPressed ? palette.text1.opacity(0.12) : Color.clear))
                }
                .contentShape(Circle())
        case .endText:
            configuration.label
                .font(.orbitSubheadStrong)
                .foregroundStyle(focused ? palette.onPrimary : palette.danger)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minHeight: diameter)
                .background { Capsule().fill(focused ? palette.danger : Color.clear) }
                .contentShape(Capsule())
        case .primary, .secondary:
            let primary = kind == .primary || focused
            configuration.label
                .font(.orbitHeadline)
                .foregroundStyle(primary ? palette.onPrimary : palette.text1)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 20)
                .frame(minHeight: 48)
                .background(primary ? palette.primaryFill : palette.surface3, in: Capsule())
                .contentShape(Capsule())
        }
    }
}

/// DEBUG flags for the stream overlay preview (always empty in release builds).
enum MoonlightStreamPreviewFlags {
    /// `ORBIT_STREAM_PREVIEW` (environment) or `-orbitStreamPreview` (launch argument): a comma-separated list.
    static var current: Set<String> {
        #if DEBUG
        let raw = ProcessInfo.processInfo.environment["ORBIT_STREAM_PREVIEW"] ?? UserDefaults.standard.string(forKey: "orbitStreamPreview")
        guard let raw else { return [] }
        var flags = Set(raw.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        flags.insert("on")
        return flags
        #else
        return []
        #endif
    }

    static var isEnabled: Bool { !current.isEmpty }
}

#if DEBUG && os(iOS)
/// DEBUG only: the stream overlay and the on-screen controller over a black picture, with no PC. The iPhone app
/// opens it when launched with `ORBIT_STREAM_PREVIEW` (or `-orbitStreamPreview <flags>`) set. Flags, comma
/// separated: `controller` shows the on-screen controller, `stats` the statistics, `locked` the Unlock PC button,
/// `tip` the first-streams tip, `hidden` starts with the controls hidden (grabber only), `touch` starts in
/// Touchscreen input, `autohide` hides the controls after 4 s as a stream does. Any other value (`1`) shows the toolbar.
struct MoonlightStreamOverlayPreview: View {
    @StateObject private var handle = MoonlightSurfaceHandle()
    @StateObject private var host = MoonlightHostCoordinator()
    @StateObject private var session = MoonlightStreamSession()
    @State private var overlayVisible = true
    @State private var statsVisible = false
    @State private var request: MoonlightStreamController.Request?
    private let flags = MoonlightStreamPreviewFlags.current

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let request {
                MoonlightSessionLayer(session: session, request: request, handle: handle, accent: OrbitPalette.standard.accent,
                                      pcLocked: flags.contains("locked"), signInState: .none,
                                      overlayVisible: $overlayVisible, statsVisible: $statsVisible,
                                      onEnd: { _ in }, onReconnect: {}, preview: true)
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .orbitAppearance()
        .onAppear {
            var settings = MoonlightStreamSettingsStore.shared.settings
            settings.onScreenController = flags.contains("controller") ? .always : .off
            if flags.contains("touch") { settings.touchMode = .touchscreen }
            request = MoonlightStreamController.Request(host: host, app: MoonlightApp(id: 1, title: "Neon Drift", supportsHDR: true),
                                                        pcName: "Gaming PC", settings: settings,
                                                        target: MoonlightStreamTarget(size: MoonlightStreamSize(width: 1920, height: 1080)))
            statsVisible = flags.contains("stats")
            if flags.contains("hidden") {
                Task {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    overlayVisible = false
                }
            }
        }
    }
}
#endif
