import SwiftUI
import WatchKit

// The Watch app (premium redesign §6.4): pages PC · Mouse · Media · Buttons, plus Slides while a slide show runs.
// Horizontal paging stays, so the Digital Crown keeps scrolling each page and setting the volume.
// Black, with the theme accent as the page tint (`containerBackground(… for: .tabView)`); buttons are `surface2`
// capsules, destructive text is `danger`, and colours come from the shared design system (`OrbitDesignSystem.swift`).

struct OrbitWatchRootView: View {
    @ObservedObject var vm: OrbitWatchViewModel
    @ObservedObject private var presentation: WatchPresentationStore

    init(vm: OrbitWatchViewModel) {
        self.vm = vm
        presentation = vm.presentation
    }

    private var palette: OrbitPalette {
        OrbitPalette(accent: .forTheme(vm.themeName), background: .black, isDark: true)
    }

    /// Slides is a page only while a slide show runs (or a deck waits in PowerPoint's editor), and while it is open.
    private var showsSlides: Bool {
        presentation.isPresenting || vm.selectedTab == WatchPage.slides
    }

    var body: some View {
        TabView(selection: $vm.selectedTab) {
            WatchPCPage(vm: vm).tag(WatchPage.pc)
            WatchMousePage(vm: vm).tag(WatchPage.mouse)
            WatchMediaPage(vm: vm).tag(WatchPage.media)
            WatchDeckPage(vm: vm, deck: vm.deck).tag(WatchPage.buttons)
            if showsSlides {
                WatchPresentPage(vm: vm, store: presentation).tag(WatchPage.slides)
            }
        }
        // Horizontal paging leaves the Digital Crown available to scroll each page.
        .tabViewStyle(.page(indexDisplayMode: .automatic))
        .background(Color.black)
        .environment(\.orbitPalette, palette)
        .tint(palette.accent)
        .onChange(of: vm.selectedTab) { _, newTab in
            if newTab != WatchPage.mouse { vm.stopMotionCursor() }
        }
    }
}

// MARK: - Shared watch components

extension View {
    /// Black page tinted with the theme accent, like every Watch page.
    func watchPageBackground() -> some View {
        modifier(WatchPageBackground())
    }
}

private struct WatchPageBackground: ViewModifier {
    @Environment(\.orbitPalette) private var palette

    func body(content: Content) -> some View {
        content.containerBackground(palette.accent.opacity(0.18).gradient, for: .tabView)
    }
}

enum WatchButtonKind {
    /// `surface2` capsule with a `text1` label: every ordinary button.
    case secondary
    /// White capsule with a black label: the one main action on a page (Cancel in the countdown, Wake PC).
    case primary
    /// `danger` capsule with a white label: only the confirm step of Shut down / Restart.
    case destructive
}

/// The Watch's capsule button: at least 44 pt tall, press feedback on touch-down, 35 % when disabled.
struct WatchCapsuleButtonStyle: ButtonStyle {
    var kind: WatchButtonKind = .secondary
    var alignment: Alignment = .center
    @Environment(\.orbitPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.footnote.weight(.semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: alignment)
            .background(fill, in: Capsule())
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed && !reduceMotion ? OrbitMotion.pressScale : 1)
            .opacity(isEnabled ? (configuration.isPressed ? OrbitMotion.pressOpacity : 1) : OrbitMotion.disabledOpacity)
            .animation(reduceMotion ? nil : OrbitMotion.quick, value: configuration.isPressed)
    }

    private var fill: Color {
        switch kind {
        case .secondary: palette.surface2
        case .primary: palette.primaryFill
        case .destructive: palette.danger
        }
    }

    private var foreground: Color {
        switch kind {
        case .secondary: palette.text1
        case .primary: palette.onPrimary
        case .destructive: .white
        }
    }
}

/// A capsule with a leading glyph and a title that may wrap to two lines.
struct WatchActionButton: View {
    let title: String
    let symbol: String
    /// The glyph's colour; nil is `text2`. Only state uses colour (an active mode, a held button).
    var tint: Color? = nil
    var prominent = false
    var destructive = false
    var enabled = true
    var action: () -> Void
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(glyphColor)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                Text(title)
                    .foregroundStyle(titleColor)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(WatchCapsuleButtonStyle(kind: prominent ? .primary : .secondary, alignment: .leading))
        .disabled(!enabled)
        .accessibilityLabel(title)
    }

    private var glyphColor: Color {
        if prominent { return palette.onPrimary }
        if destructive { return palette.danger }
        return tint ?? palette.text2
    }

    private var titleColor: Color {
        if prominent { return palette.onPrimary }
        return destructive ? palette.danger : palette.text1
    }
}

/// The page title, top left (the system clock sits top right).
struct WatchPageTitle: View {
    let title: String
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(palette.text1)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A group title on a scrolling page: sentence case, no icon.
struct WatchSectionLabel: View {
    let title: String
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.text2)
            .padding(.top, 8)
            .padding(.leading, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The last thing an action said ("Lock sent", "Couldn't cancel: …").
struct WatchFeedback: View {
    let message: String
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Text(message)
            .font(.caption2)
            .foregroundStyle(palette.text3)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 4)
    }
}

/// A short note in a `surface1` card (offline, needs the iPhone, update the agent).
struct WatchNotice: View {
    let text: String
    let symbol: String
    var tint: Color? = nil
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint ?? palette.text2)
        }
        .font(.caption2)
        .foregroundStyle(palette.text2)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface1, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct WatchOfflineHint: View {
    @ObservedObject var vm: OrbitWatchViewModel

    var body: some View {
        if !vm.isOnline {
            WatchNotice(
                text: vm.hasDirectCredentials || !vm.savedPCs.isEmpty ? "Wake your PC or check its connection." : "Pair your PC in Orbit on iPhone, then open both apps to sync.",
                symbol: vm.hasDirectCredentials || !vm.savedPCs.isEmpty ? "wifi.exclamationmark" : "iphone.and.arrow.forward"
            )
        }
    }
}

/// The 8 pt status dot: Online (fresh readings), a stale sample, or offline. Locked shows a lock instead.
struct WatchStatusDot: View {
    @ObservedObject var vm: OrbitWatchViewModel
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Group {
            if vm.isOnline && vm.sessionLocked {
                Image(systemName: "lock.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.text2)
            } else {
                Circle()
                    .fill(color)
                    .frame(width: 8, height: 8)
            }
        }
        .accessibilityHidden(true)
    }

    private var color: Color {
        if vm.isTelemetryFresh { return palette.positive }
        return vm.isOnline ? palette.warning : palette.text3
    }
}

/// Asks for the Windows password and hands it to the iPhone, which types it through the stream.
struct WatchUnlockSheet: View {
    @ObservedObject var vm: OrbitWatchViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitPalette) private var palette
    @State private var password = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Sign in to \(vm.pcName)")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                SecureField("Windows password", text: $password)
                Text("Typed on the PC's sign-in screen through your iPhone and the encrypted stream. Not saved anywhere.")
                    .font(.caption2)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    let typed = password
                    password = ""
                    Task {
                        await vm.unlockPC(password: typed)
                        dismiss()
                    }
                } label: {
                    Text(vm.isUnlocking ? "Signing in…" : "Unlock")
                }
                .buttonStyle(WatchCapsuleButtonStyle(kind: .primary))
                .disabled(password.isEmpty || vm.isUnlocking)
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle("Unlock PC")
    }
}

// MARK: - Mouse (air mouse and touchpad)

struct WatchMousePage: View {
    @ObservedObject var vm: OrbitWatchViewModel
    @State private var lastTouchPoint: CGPoint?
    @State private var showModes = false
    @State private var showSettings = false
    @State private var crownScrolling = false
    @FocusState private var isCrownFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.orbitPalette) private var palette

    private var controlsEnabled: Bool { vm.canControlPC }
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 6), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                WatchPageTitle(title: "Mouse")
                if !vm.isWatchDemo { WatchOfflineHint(vm: vm) }

                Button { showModes = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: vm.motionMode.symbol)
                            .foregroundStyle(palette.text2)
                            .accessibilityHidden(true)
                        Text(vm.motionMode.rawValue)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.glyph)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(WatchCapsuleButtonStyle(alignment: .leading))
                .accessibilityLabel("Cursor mode: \(vm.motionMode.rawValue). Choose mode")

                if vm.motionMode != .touchPad {
                    WatchActionButton(title: vm.isMotionCursorActive ? "Pause motion" : "Start motion",
                                      symbol: vm.isMotionCursorActive ? "pause.fill" : "gyroscope",
                                      prominent: !vm.isMotionCursorActive,
                                      enabled: (controlsEnabled && vm.isMotionAvailable) || vm.isMotionCursorActive) {
                        vm.toggleMotionCursor()
                    }
                }

                if vm.motionMode != .touchPad && !vm.isMotionAvailable {
                    Text("Wrist sensors are unavailable. Choose Touchpad to control your PC.")
                        .font(.caption2)
                        .foregroundStyle(palette.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                cursorTransportStatus
                cursorPad

                if vm.isMotionCursorActive {
                    WatchActionButton(title: "Recenter wrist", symbol: "scope") {
                        vm.calibrateWristCenter()
                    }
                    Text("Hold your wrist comfortably, then recenter.")
                        .font(.caption2)
                        .foregroundStyle(palette.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                LazyVGrid(columns: columns, spacing: 6) {
                    mouseButton("Left click", symbol: "cursorarrow.click") { vm.sendCursorPacket(click: "left") }
                    mouseButton("Right click", symbol: "cursorarrow.and.square.on.square.dashed") { vm.sendCursorPacket(click: "right") }
                    mouseButton("Double click", symbol: "cursorarrow.click.2") { vm.sendCursorPacket(click: "double") }
                    mouseButton(vm.isDragLocked ? "Release drag" : "Hold to drag",
                                symbol: vm.isDragLocked ? "hand.raised.fill" : "hand.point.up.left.fill",
                                active: vm.isDragLocked) { vm.toggleDragLock() }
                }
                if vm.isDragLocked {
                    Label("Mouse button held. Tap Release drag when done.", systemImage: "hand.raised.fill")
                        .font(.caption2)
                        .foregroundStyle(palette.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }

                WatchActionButton(title: crownScrolling ? "Done scrolling" : "Scroll with Crown",
                                  symbol: "digitalcrown.horizontal.arrow.counterclockwise",
                                  tint: crownScrolling ? palette.accentText : nil,
                                  enabled: controlsEnabled) {
                    vm.resetCrownScroll()
                    crownScrolling.toggle()
                    isCrownFocused = crownScrolling
                }
                if crownScrolling {
                    Text("Turn the Digital Crown to scroll your PC. Tap Done to scroll this page again.")
                        .font(.caption2)
                        .foregroundStyle(palette.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                WatchActionButton(title: "Speed and help", symbol: "slider.horizontal.3") { showSettings = true }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 20)
        }
        .watchPageBackground()
        .sheet(isPresented: $showModes) { modePicker }
        .sheet(isPresented: $showSettings) { cursorSettings }
        .onDisappear {
            lastTouchPoint = nil
            crownScrolling = false
            isCrownFocused = false
            vm.stopMotionCursor()
        }
        .onChange(of: vm.selectedTab) { _, newValue in
            if newValue != WatchPage.mouse {
                crownScrolling = false
                isCrownFocused = false
                lastTouchPoint = nil
            }
        }
        .onChange(of: controlsEnabled) { _, enabled in
            if !enabled {
                crownScrolling = false
                isCrownFocused = false
                lastTouchPoint = nil
            }
        }
    }

    private var cursorTransportStatus: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                if vm.isCursorSending {
                    ProgressView().controlSize(.mini)
                }
                Text(vm.cursorRouteLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.text1)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(vm.cursorStatusMessage)
                .font(.caption2)
                .foregroundStyle(palette.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var cursorPad: some View {
        GeometryReader { geometry in
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(palette.surface1)
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(vm.isMotionCursorActive ? palette.accent.opacity(0.6) : palette.hairline, lineWidth: 1)
                    }
                Path { path in
                    let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
                    path.move(to: CGPoint(x: center.x, y: 14))
                    path.addLine(to: CGPoint(x: center.x, y: geometry.size.height - 14))
                    path.move(to: CGPoint(x: 14, y: center.y))
                    path.addLine(to: CGPoint(x: geometry.size.width - 14, y: center.y))
                }
                .stroke(palette.separator, style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                Image(systemName: vm.isMotionCursorActive ? "cursorarrow" : "hand.draw.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(controlsEnabled ? (vm.isMotionCursorActive ? palette.accent : palette.text2) : palette.disabled)
                    .offset(vm.isMotionCursorActive ? vm.cursorIndicatorOffset : .zero)
                    .accessibilityHidden(true)
                VStack {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(vm.isMotionCursorActive ? palette.positive : palette.text3)
                            .frame(width: 6, height: 6)
                        Text(vm.isMotionCursorActive ? "Motion on" : "Touchpad")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.text2)
                        Spacer(minLength: 0)
                    }
                    Spacer(minLength: 0)
                }
                .padding(10)
            }
            .contentShape(RoundedRectangle(cornerRadius: 18))
            .gesture(DragGesture(minimumDistance: 3)
                .onChanged { value in
                    guard controlsEnabled else { return }
                    if let last = lastTouchPoint {
                        let dx = Int(((value.location.x - last.x) * 2.4 * vm.sensitivity).rounded())
                        let dy = Int(((value.location.y - last.y) * 2.4 * vm.sensitivity).rounded())
                        if dx != 0 || dy != 0 { vm.sendCursorPacket(dx: dx, dy: dy) }
                    }
                    lastTouchPoint = value.location
                }
                .onEnded { _ in lastTouchPoint = nil }
            )
            .simultaneousGesture(TapGesture().onEnded {
                if controlsEnabled { vm.sendCursorPacket(click: "left") }
            })
            .focusable(crownScrolling)
            .focused($isCrownFocused)
            .digitalCrownRotation($vm.crownScrollAccumulator, from: -1000, through: 1000, by: 0.5, sensitivity: .medium, isContinuous: true, isHapticFeedbackEnabled: true)
            .onChange(of: vm.crownScrollAccumulator) { _, value in
                if crownScrolling && controlsEnabled { vm.handleCrownScrollChange(value) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("PC touchpad")
            .accessibilityHint("Swipe to move the PC pointer. Tap to left click. Mouse buttons are below.")
            .accessibilityAction(named: "Left click") { if controlsEnabled { vm.sendCursorPacket(click: "left") } }
            .accessibilityAction(named: "Right click") { if controlsEnabled { vm.sendCursorPacket(click: "right") } }
        }
        .frame(height: dynamicTypeSize.isAccessibilitySize ? 150 : 112)
    }

    private var modePicker: some View {
        NavigationStack {
            List {
                ForEach(WatchCursorMode.allCases) { mode in
                    Button {
                        vm.setCursorMode(mode)
                        WKInterfaceDevice.current().play(.click)
                        showModes = false
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 7) {
                                Image(systemName: mode.symbol).foregroundStyle(palette.text2)
                                Text(mode.rawValue).font(.footnote.weight(.semibold))
                                Spacer(minLength: 0)
                                if mode == vm.motionMode {
                                    Image(systemName: "checkmark").foregroundStyle(palette.accentText)
                                }
                            }
                            Text(mode.subtitle)
                                .font(.caption2)
                                .foregroundStyle(palette.text2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Cursor mode")
        }
    }

    private var cursorSettings: some View {
        NavigationStack {
            List {
                Section("Pointer speed") {
                    ForEach([("Precise", 0.7), ("Balanced", 1.2), ("Fast", 1.8), ("Very fast", 2.5)], id: \.0) { label, value in
                        Button {
                            vm.sensitivity = value
                            WKInterfaceDevice.current().play(.click)
                        } label: {
                            HStack {
                                Text(label).font(.footnote)
                                Spacer(minLength: 0)
                                if abs(vm.sensitivity - value) < 0.15 {
                                    Image(systemName: "checkmark").foregroundStyle(palette.accentText)
                                }
                            }
                            .frame(minHeight: 30)
                        }
                    }
                }
                Section("How to use") {
                    helpRow("1", title: "Connect", detail: "Keep your PC and Orbit Companion running. Your watch connects directly or through Orbit on iPhone.")
                    helpRow("2", title: "Find your center", detail: "Hold your wrist in a comfortable position. Start motion, then move your wrist gently. Recenter whenever you change position.")
                    helpRow("3", title: "Choose your style", detail: "Gyro Glide moves the pointer with wrist motion. Laser Pointer maps your wrist position to the screen. Touchpad works with screen swipes.")
                    helpRow("4", title: "Take a break", detail: "Pause motion before lowering your wrist. Leaving Mouse also pauses motion and releases drag.")
                }
            }
            .navigationTitle("Mouse settings")
        }
    }

    private func helpRow(_ number: String, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(number). \(title)").font(.footnote.weight(.semibold))
            Text(detail).font(.caption2).foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }

    private func mouseButton(_ title: String, symbol: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(active ? palette.warning : palette.text1)
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.text1)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
            .background(active ? palette.warning.opacity(0.16) : palette.surface2,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .opacity(controlsEnabled || active ? 1 : OrbitMotion.disabledOpacity)
        .disabled(!controlsEnabled && !active)
    }
}

// MARK: - Media (volume with the Crown, transport, mute)

struct WatchMediaPage: View {
    @ObservedObject var vm: OrbitWatchViewModel
    @State private var crownVolume: Double = 40
    @State private var volumeControlActive = false
    @FocusState private var isVolumeCrownFocused: Bool
    @Environment(\.orbitPalette) private var palette

    private var controlsEnabled: Bool { vm.canControlPC }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                WatchPageTitle(title: "Media")
                if !vm.isWatchDemo { WatchOfflineHint(vm: vm) }

                volumeBlock
                transport
                WatchActionButton(title: vm.isMuted ? "Unmute PC" : "Mute PC",
                                  symbol: vm.isMuted ? "speaker.wave.2.fill" : "speaker.slash.fill",
                                  tint: vm.isMuted ? palette.warning : nil,
                                  enabled: controlsEnabled) {
                    Task { await vm.sendPowerAction("mute") }
                }
                WatchFeedback(message: vm.statusMessage)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 20)
        }
        .watchPageBackground()
        .onAppear { crownVolume = vm.volume }
        .onChange(of: vm.volume) { _, value in
            if abs(crownVolume - value) >= 1 { crownVolume = value }
        }
        .onChange(of: vm.selectedTab) { _, value in
            if value != WatchPage.media { finishVolumeControl() }
        }
        .onChange(of: controlsEnabled) { _, enabled in
            if !enabled { finishVolumeControl() }
        }
        .onDisappear { finishVolumeControl() }
    }

    private var volumeBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(verbatim: controlsEnabled ? "\(Int(crownVolume.rounded()))" : "—")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(palette.text1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                Text(verbatim: "%")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.text2)
                Spacer(minLength: 4)
                Text(vm.isMuted ? "Muted" : "PC volume")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(vm.isMuted ? palette.warning : palette.text2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Capsule()
                .fill(palette.track)
                .overlay(alignment: .leading) {
                    GeometryReader { geometry in
                        Capsule()
                            .fill(vm.isMuted ? palette.text3 : palette.accent)
                            .frame(width: geometry.size.width * min(1, max(0, crownVolume / 100)))
                    }
                }
                .frame(height: 4)
                .accessibilityHidden(true)
            HStack(spacing: 6) {
                volumeStep("Decrease volume", symbol: "minus", amount: -5)
                volumeStep("Increase volume", symbol: "plus", amount: 5)
            }
            Button {
                volumeControlActive.toggle()
                isVolumeCrownFocused = volumeControlActive
            } label: {
                Label(volumeControlActive ? "Done" : "Adjust with Crown", systemImage: "digitalcrown.horizontal.arrow.counterclockwise")
                    .foregroundStyle(volumeControlActive ? palette.accentText : palette.text1)
            }
            .buttonStyle(WatchCapsuleButtonStyle())
            .disabled(!controlsEnabled)
            if volumeControlActive {
                Text("Turn the Crown to change the PC's volume.")
                    .font(.caption2)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(palette.surface1, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(volumeControlActive ? palette.accent.opacity(0.7) : .clear, lineWidth: 1)
        }
        .focusable(volumeControlActive)
        .focused($isVolumeCrownFocused)
        .digitalCrownRotation($crownVolume, from: 0, through: 100, by: 1, sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
        .onChange(of: crownVolume) { _, value in
            // Telemetry changes update the display without becoming another volume command.
            if volumeControlActive && controlsEnabled && abs(value - vm.volume) >= 1 { vm.setPCVolume(value) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("PC volume")
        .accessibilityValue(controlsEnabled ? "\(Int(crownVolume.rounded())) percent" : "Unavailable")
    }

    private var transport: some View {
        HStack(spacing: 8) {
            mediaButton("Previous track", symbol: "backward.end.fill", diameter: 44) { await vm.sendPowerAction("media_prev") }
            mediaButton("Play or pause", symbol: "playpause.fill", diameter: 52, primary: true) { await vm.sendPowerAction("media_play_pause") }
            mediaButton("Next track", symbol: "forward.end.fill", diameter: 44) { await vm.sendPowerAction("media_next") }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
    }

    private func finishVolumeControl() {
        volumeControlActive = false
        isVolumeCrownFocused = false
    }

    private func volumeStep(_ title: String, symbol: String, amount: Double) -> some View {
        Button {
            let value = min(100, max(0, vm.volume + amount))
            crownVolume = value
            vm.setPCVolume(value)
            WKInterfaceDevice.current().play(.click)
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
        }
        .buttonStyle(WatchCapsuleButtonStyle())
        .disabled(!controlsEnabled)
        .accessibilityLabel(title)
    }

    private func mediaButton(_ title: String, symbol: String, diameter: CGFloat, primary: Bool = false,
                             action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(primary ? palette.onPrimary : palette.text1)
                .frame(width: diameter, height: diameter)
                .background(primary ? palette.primaryFill : palette.surface2, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(controlsEnabled ? 1 : OrbitMotion.disabledOpacity)
        .disabled(!controlsEnabled)
        .frame(maxWidth: .infinity)
        .accessibilityLabel(title)
    }
}
