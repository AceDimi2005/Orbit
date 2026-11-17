import Combine
import MoonlightCore
import SwiftUI

/// Full-screen stream: video surface, a translucent overlay that gets out of the way, and the
/// launch / connecting / ended states. Shared by iOS, tvOS and macOS.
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

    var body: some View {
        VStack(spacing: 18) {
            if let busy = controller.busyError {
                MoonlightStreamCard(icon: "exclamationmark.circle", tint: .orange, title: "\(busy.runningTitle ?? "Another app") is running",
                                    message: "Sunshine streams one app at a time. Quit it to start \(controller.request?.app.title ?? "this app"), or watch it instead.") {
                    Button { controller.quitRunningAppAndLaunch() } label: { Label("Quit it and stream", systemImage: "stop.fill") }
                        .buttonStyle(MoonlightOverlayButtonStyle(tint: .orange, prominent: true))
                    if busy.runningTitle != nil {
                        Button { controller.streamRunningAppInstead() } label: { Label("Watch \(busy.runningTitle ?? "it") instead", systemImage: "play.fill") }
                            .buttonStyle(MoonlightOverlayButtonStyle(tint: accent))
                    }
                    Button("Cancel") { controller.end(quitApp: false) }.buttonStyle(MoonlightOverlayButtonStyle(tint: .white))
                }
            } else if let error = controller.launchError {
                MoonlightStreamCard(icon: "xmark.octagon", tint: .orange, title: "Could not start the stream",
                                    message: error + (controller.signInState == .dropped ? "\n\(MoonlightSignInCopy.notSent)" : "")) {
                    Button { controller.retry() } label: { Label("Try again", systemImage: "arrow.clockwise") }
                        .buttonStyle(MoonlightOverlayButtonStyle(tint: accent, prominent: true))
                    Button("Close") { controller.end(quitApp: false) }.buttonStyle(MoonlightOverlayButtonStyle(tint: .white))
                }
            } else if controller.signInState == .waiting {
                MoonlightStreamCard(icon: nil, tint: accent, title: "Unlocking \(controller.request?.pcName ?? "the PC")",
                                    message: "Starting the stream. Orbit types your password as soon as the sign-in screen appears.", spinning: true) {
                    Button("Cancel") { controller.end(quitApp: false) }.buttonStyle(MoonlightOverlayButtonStyle(tint: .white))
                }
            } else {
                MoonlightStreamCard(icon: nil, tint: accent, title: "Starting \(controller.request?.app.title ?? "stream")",
                                    message: "Asking Sunshine on \(controller.request?.pcName ?? "the PC") to launch it…", spinning: true) {
                    Button("Cancel") { controller.end(quitApp: false) }.buttonStyle(MoonlightOverlayButtonStyle(tint: .white))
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
    @State private var hideTask: Task<Void, Never>?
    @State private var confirmEnd = false
    @State private var captureHintVisible = false
    @State private var captureHintTask: Task<Void, Never>?
    @State private var showsUnlock = false
    @State private var unlockPrompted = false
    /// The Controller button's choice for this stream; nil follows the On-screen controller setting.
    @State private var controllerChoice: Bool?

    private var isStreaming: Bool { session.phase == .streaming }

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

    var body: some View {
        ZStack {
            MoonlightStreamSurface(session: session, settings: request.settings, handle: handle,
                                   showsOnScreenController: showsController, onScreenControllerYields: controllerYields,
                                   onToggleOverlay: { toggleOverlay() }, onEndStream: { onEnd(false) })
                .ignoresSafeArea()

            switch session.phase {
            case .connecting(let stage):
                MoonlightStreamCard(icon: nil, tint: accent, title: "Connecting to \(request.pcName)",
                                    message: signInState == .waiting ? "\(stage)\nOrbit types your password as soon as the sign-in screen appears." : stage,
                                    spinning: true) {
                    Button("Cancel") { onEnd(false) }.buttonStyle(MoonlightOverlayButtonStyle(tint: .white))
                }
            case .failed(let message):
                MoonlightStreamCard(icon: "xmark.octagon", tint: .orange, title: "Stream failed",
                                    message: message + (signInState == .dropped ? "\n\(MoonlightSignInCopy.notSent)" : "")) {
                    Button { onReconnect() } label: { Label("Reconnect", systemImage: "arrow.clockwise") }
                        .buttonStyle(MoonlightOverlayButtonStyle(tint: accent, prominent: true))
                    Button("Close") { onEnd(false) }.buttonStyle(MoonlightOverlayButtonStyle(tint: .white))
                }
            case .ended(let message):
                MoonlightStreamCard(icon: "checkmark.circle", tint: accent, title: "Stream ended",
                                    message: (message ?? "\(request.app.title) is no longer streaming.") + (signInState == .dropped ? "\n\(MoonlightSignInCopy.notSent)" : "")) {
                    Button { onReconnect() } label: { Label("Reconnect", systemImage: "arrow.clockwise") }
                        .buttonStyle(MoonlightOverlayButtonStyle(tint: accent, prominent: true))
                    Button("Close") { onEnd(false) }.buttonStyle(MoonlightOverlayButtonStyle(tint: .white))
                }
            case .streaming, .idle:
                EmptyView()
            }

            if isStreaming, signInState == .typing || signInState == .waiting {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small).tint(accent)
                        Text("Signing in to \(request.pcName)…").font(.callout.weight(.semibold))
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 1))
                    .padding(.bottom, 96)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
                .accessibilityElement(children: .combine)
            }

            if isStreaming {
                VStack(spacing: 0) {
                    if overlayVisible || confirmEnd {
                        topBar
                            .transition(.move(edge: .top).combined(with: .opacity))
                    } else {
                        #if os(iOS)
                        controlsHandle.transition(.opacity)
                        #endif
                    }
                    Spacer(minLength: 0)
                    HStack(alignment: .bottom) {
                        if statsVisible { MoonlightStatisticsPanel(statistics: session.statistics, accent: accent).transition(.opacity) }
                        Spacer(minLength: 0)
                        if overlayVisible { hint.transition(.opacity) }
                    }
                    .padding(16)
                }
                .animation(.spring(response: 0.32, dampingFraction: 1), value: overlayVisible)
                .animation(.spring(response: 0.32, dampingFraction: 1), value: statsVisible)
            }

            #if os(macOS)
            if isStreaming, captureHintVisible {
                VStack {
                    Spacer()
                    Text("Mouse and keyboard captured  ·  ⌃⌥⇧Z releases them  ·  ⌃⌥⇧F full screen  ·  ⌃⌥⇧Q ends the stream")
                        .font(.callout.weight(.semibold))
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 1))
                        .padding(.bottom, 28)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
            }
            #endif
        }
        .animation(.spring(response: 0.3, dampingFraction: 1), value: captureHintVisible)
        .animation(.spring(response: 0.3, dampingFraction: 1), value: signInState)
        .onChange(of: session.physicalControllerCount) { old, new in
            // A game controller connected: it takes over from the on-screen one, unless that is set to Always.
            if new > old, controllerYields { controllerChoice = nil }
        }
        .onChange(of: session.phase) { _, phase in
            if phase == .streaming { overlayVisible = true; scheduleHide() } else { hideTask?.cancel(); overlayVisible = true }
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
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(session.connectionIsPoor ? Color.orange : accent).frame(width: 8, height: 8)
                Text(request.secondScreen ? "Second Screen" : request.app.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text("·").foregroundStyle(.secondary)
                Text(request.pcName).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                if session.isHDR { Text("HDR").font(.caption2.weight(.bold)).padding(.horizontal, 5).padding(.vertical, 2).background(accent.opacity(0.25), in: Capsule()) }
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(.ultraThinMaterial, in: Capsule())

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                if pcLocked || request.promptUnlock {
                    overlayButton("lock.open.fill", label: "Unlock PC", active: false, tint: .yellow) { showsUnlock = true }
                }
                overlayButton("chart.bar.xaxis", label: "Statistics", active: statsVisible) { statsVisible.toggle(); scheduleHide() }
                #if os(iOS)
                overlayButton("gamecontroller", label: showsController ? "Hide on-screen controller" : "Show on-screen controller", active: showsController) {
                    controllerChoice = !showsController
                    scheduleHide()
                }
                overlayButton("keyboard", label: "Keyboard", active: handle.keyboardVisible) { handle.toggleKeyboard(); scheduleHide() }
                #endif
                #if os(macOS)
                overlayButton(handle.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                              label: handle.isFullScreen ? "Exit full screen" : "Full screen", active: false) {
                    handle.toggleFullScreen()
                    scheduleHide()
                }
                overlayButton("cursorarrow.click.2", label: "Capture mouse", active: false) { handle.captureMouse() }
                #endif
                overlayButton("xmark", label: "End stream", active: false, tint: .orange) { confirmEnd = true }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    #if os(iOS)
    /// Always there while the controls are hidden: a faint grabber at the top edge that brings them back.
    private var controlsHandle: some View {
        Button { toggleOverlay() } label: {
            Capsule()
                .fill(Color.white.opacity(0.4))
                .frame(width: 38, height: 5)
                .shadow(color: .black.opacity(0.5), radius: 2)
                .frame(width: 96, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 2)
        .accessibilityLabel("Show stream controls")
    }
    #endif

    private var hint: some View {
        Group {
            #if os(iOS)
            Text(request.settings.touchMode == .trackpad
                 ? "Drag to move · tap to click · two fingers scroll · hold to drag · three-finger tap for the keyboard · tap the handle at the top or four-finger tap for controls"
                 : "Touch the screen directly · three-finger tap for the keyboard · tap the handle at the top or four-finger tap for controls")
            #elseif os(macOS)
            Text(handle.mouseCaptured ? "⌃⌥⇧Z releases the mouse and keyboard · ⌃⌥⇧F full screen · ⌃⌥⇧Q ends the stream" : "Click the video to capture mouse and keyboard · ⌃⌥⇧F full screen · ⌃⌥⇧Q or the ✕ button ends the stream")
            #else
            Text(request.secondScreen
                 ? "Touch surface moves the pointer · click selects · play/pause right-clicks · Menu stops the second screen"
                 : "Touch surface moves the pointer · click selects · play/pause right-clicks · Menu leaves the stream")
            #endif
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.trailing)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
    }

    private func overlayButton(_ symbol: String, label: String, active: Bool, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 40, height: 40)
        }
        .buttonStyle(MoonlightOverlayButtonStyle(tint: tint ?? accent, prominent: active, circular: true))
        .accessibilityLabel(label)
    }

    private func toggleOverlay() {
        overlayVisible.toggle()
        if overlayVisible { scheduleHide() }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            guard !Task.isCancelled, !confirmEnd else { return }
            #if os(macOS)
            guard handle.mouseCaptured else { return }
            #endif
            overlayVisible = false
        }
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
                    SecureField("Windows password", text: $password)
                        .focused($focused)
                        #if os(iOS) || os(tvOS)
                        .textContentType(.password)
                        #endif
                        .onSubmit(onSubmit)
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

// MARK: - Pieces

private struct MoonlightStatisticsPanel: View {
    let statistics: MoonlightStreamStatistics
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            row("Video", statistics.width > 0 ? "\(statistics.width)×\(statistics.height) @ \(statistics.frameRate) · \(statistics.codec)\(statistics.hdr ? " HDR" : "")" : "—")
            row("Decoded", "\(statistics.framesPerSecond) fps · \(statistics.pendingFrames) queued")
            row("Bitrate", "\(statistics.bitrateKbps / 1000) Mbps")
            row("Latency", statistics.roundTripMs.map { "\($0) ms ±\(statistics.roundTripVarianceMs ?? 0)" } ?? "—")
            row("Host", statistics.averageHostLatencyMs.map { String(format: "%.1f ms", $0) } ?? "—")
            row("Lost", "\(statistics.droppedFrames) of \(statistics.receivedFrames + statistics.droppedFrames)")
        }
        .font(.caption.monospacedDigit())
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(spacing: 10) {
            Text(label.uppercased()).font(.caption2.weight(.bold)).tracking(0.6).foregroundStyle(accent).frame(width: 58, alignment: .leading)
            Text(value).foregroundStyle(.primary)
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

    var body: some View {
        VStack(spacing: 14) {
            if spinning {
                ProgressView().controlSize(.large).tint(tint)
            } else if let icon {
                Image(systemName: icon).font(.system(size: 34, weight: .medium)).foregroundStyle(tint)
            }
            Text(title).font(.title3.weight(.bold)).multilineTextAlignment(.center)
            Text(message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) { actions }.padding(.top, 4)
        }
        .padding(28)
        .frame(maxWidth: 420)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 1))
        .padding(24)
    }
}

struct MoonlightOverlayButtonStyle: ButtonStyle {
    var tint: Color
    var prominent = false
    var circular = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .padding(.horizontal, circular ? 0 : 14)
            .padding(.vertical, circular ? 0 : 9)
            .foregroundStyle(prominent ? Color.black : Color.white)
            .background {
                if circular {
                    Circle().fill(prominent ? AnyShapeStyle(tint) : AnyShapeStyle(.ultraThinMaterial))
                } else {
                    Capsule().fill(prominent ? AnyShapeStyle(tint) : AnyShapeStyle(.ultraThinMaterial))
                }
            }
            .overlay {
                if circular { Circle().strokeBorder(.white.opacity(0.14), lineWidth: 1) } else { Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 1) }
            }
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 1), value: configuration.isPressed)
    }
}
