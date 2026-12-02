import SwiftUI
import UIKit

/// The Remote tab (design spec §5.3): an inline "Remote" title, the mode switcher right under it, and one mode that
/// fills the rest of the screen. Trackpad and Gamepad never scroll. The last mode is remembered (`orbit.remote.mode`).
/// Toolbar: Preview (eye) and ••• (pointer speed, middle click, haptics, tips). Audio, Display, Running apps, Clipboard,
/// HDR and Lock live on the PC tab, power in the Power sheet, Quit game on the PC tab's stream card and in Game detail.
struct RemoteView: View {
    @ObservedObject var vm: OrbitViewModel
    @AppStorage(RemoteMode.storageKey) private var storedMode = RemoteMode.trackpad.rawValue
    /// iPad: the mode beside the trackpad (Keyboard unless another was picked).
    @AppStorage(RemoteMode.secondaryStorageKey) private var storedSecondaryMode = RemoteMode.keyboard.rawValue
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AppStorage("orbit.remote.sensitivity") private var sensitivity = 2.0
    @AppStorage("orbit.haptics") private var hapticsEnabled = true
    @Environment(\.orbitPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var toast: RemoteToast?
    @State private var tipsRequest = 0

    private var mode: RemoteMode { RemoteMode(rawValue: storedMode) ?? .trackpad }
    private var modeBinding: Binding<RemoteMode> {
        Binding(get: { mode }, set: { storedMode = $0.rawValue })
    }

    private var secondaryMode: RemoteMode {
        let stored = RemoteMode(rawValue: storedSecondaryMode) ?? .keyboard
        return stored == .trackpad ? .keyboard : stored
    }
    private var secondaryBinding: Binding<RemoteMode> {
        Binding(get: { secondaryMode }, set: { storedSecondaryMode = $0.rawValue })
    }

    /// A regular-width iPad window of 700 pt or more: the trackpad and a second mode side by side (§6.1).
    private func isSplit(width: CGFloat) -> Bool { sizeClass == .regular && width >= 700 }

    private var isOffline: Bool { !vm.metrics.isOnline && !vm.isDemoMode }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let gutter = OrbitSpacing.gutter(forWidth: proxy.size.width)
                if isSplit(width: proxy.size.width) {
                    split(width: proxy.size.width, gutter: gutter)
                } else {
                    single(gutter: gutter)
                }
            }
            .orbitCanvas()
            .navigationTitle("Remote")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
        }
    }

    // MARK: Layouts

    /// iPhone, and iPad windows narrower than 700 pt: the switcher, then one mode filling the screen.
    private func single(gutter: CGFloat) -> some View {
        VStack(spacing: 0) {
            RemoteModeSwitcher(selection: modeBinding, gutter: gutter)
                .padding(.top, 4)
                .padding(.bottom, 8)
            OrbitTipSequence(tips: [RemoteModesTip()])
                .padding(.horizontal, gutter)
                .padding(.bottom, 8)
            if isOffline && mode.needsOnlinePC {
                offlineLine
                    .padding(.horizontal, gutter)
                    .padding(.bottom, 8)
            }
            modeContent(mode, gutter: gutter)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .disabled(isOffline && mode.needsOnlinePC)
                .opacity(isOffline && mode.needsOnlinePC ? 0.5 : 1)
                .overlay(alignment: .bottom) { toastView }
                .animation(OrbitMotion.resolved(OrbitMotion.state, reduceMotion: reduceMotion), value: toast)
        }
    }

    /// 60 % of the width, but the right column keeps at least 360 pt (an iPhone's width), so the gamepad's
    /// six 44 pt buttons and the keyboard's keys always fit beside it.
    private func trackpadWidth(in width: CGFloat) -> CGFloat {
        max(0, min(width * 0.6, width - 360)).rounded(.down)
    }

    /// iPad: the trackpad on the left (60 %), and on the right the switcher (without Trackpad) above the chosen
    /// second mode, Keyboard by default.
    private func split(width: CGFloat, gutter: CGFloat) -> some View {
        VStack(spacing: 0) {
            if isOffline {
                offlineLine
                    .padding(.horizontal, gutter)
                    .padding(.top, 4)
                    .padding(.bottom, 8)
            }
            HStack(alignment: .top, spacing: 0) {
                modeContent(.trackpad, gutter: gutter)
                    .frame(width: trackpadWidth(in: width))
                    .frame(maxHeight: .infinity)
                    .disabled(isOffline)
                    .opacity(isOffline ? 0.5 : 1)
                VStack(spacing: 0) {
                    RemoteModeSwitcher(selection: secondaryBinding, gutter: gutter,
                                       modes: RemoteMode.allCases.filter { $0 != .trackpad })
                        .padding(.top, 4)
                        .padding(.bottom, 8)
                    modeContent(secondaryMode, gutter: gutter)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .disabled(isOffline && secondaryMode.needsOnlinePC)
                        .opacity(isOffline && secondaryMode.needsOnlinePC ? 0.5 : 1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .overlay(alignment: .bottom) { toastView }
        .animation(OrbitMotion.resolved(OrbitMotion.state, reduceMotion: reduceMotion), value: toast)
    }

    // MARK: Modes

    @ViewBuilder
    private func modeContent(_ mode: RemoteMode, gutter: CGFloat) -> some View {
        switch mode {
        case .trackpad:
            TrackpadMode(vm: vm, gutter: gutter, tipsRequest: tipsRequest, showToast: show) {
                // Its Keyboard button: the Keyboard mode, beside the trackpad on iPad.
                modeBinding.wrappedValue = .keyboard
                secondaryBinding.wrappedValue = .keyboard
            }
        case .keyboard:
            KeyboardMode(vm: vm, gutter: gutter, showToast: show)
        case .media:
            MediaMode(vm: vm, gutter: gutter)
        case .gamepad:
            GamepadMode(vm: vm, gutter: gutter)
        case .slides:
            PresentationEntryView(vm: vm, gutter: gutter)
        case .buttons:
            DeckView(vm: vm, isEmbedded: true)
        }
    }

    private var offlineLine: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                offlineStatus
                Spacer(minLength: 8)
                wakeButton
            }
            VStack(alignment: .leading, spacing: 0) {
                offlineStatus
                wakeButton
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var offlineStatus: some View {
        OrbitStatusPill(vm.isWakingUp ? .waking : .offline,
                        text: vm.isWakingUp ? "Waking \(pcName)…" : "\(pcName) is offline")
    }

    private var wakeButton: some View {
        Button("Wake PC") {
            OrbitHaptics.tap()
            Task { await vm.wakePC() }
        }
        .buttonStyle(OrbitTextButtonStyle())
        .disabled(vm.isWakingUp || vm.pcMAC.isEmpty)
    }

    private var pcName: String { vm.selectedPCName.isEmpty ? "Your PC" : vm.selectedPCName }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                vm.openDesktopPreview()
            } label: {
                Label("Preview", systemImage: "eye")
            }
            .orbitToolbarIcon()
            .disabled(!vm.metrics.isOnline)

            Menu {
                Picker(selection: $sensitivity) {
                    Text("Slow").tag(1.2)
                    Text("Normal").tag(2.0)
                    Text("Fast").tag(3.0)
                } label: {
                    Label("Pointer speed", systemImage: "cursorarrow.motionlines")
                }
                .pickerStyle(.menu)
                Button("Middle click", systemImage: "computermouse") {
                    OrbitHaptics.tap()
                    Task { await vm.sendCursorInput(click: "middle") }
                }
                .disabled(!vm.metrics.isOnline)
                Toggle(isOn: $hapticsEnabled) {
                    Label("Haptics", systemImage: "hand.tap")
                }
                Button("Show tips", systemImage: "lightbulb") {
                    modeBinding.wrappedValue = .trackpad
                    tipsRequest += 1
                }
            } label: {
                Label("More", systemImage: "ellipsis")
            }
            .orbitToolbarIcon()
        }
    }

    // MARK: Toast

    private func show(_ message: String) {
        toast = RemoteToast(message: message)
    }

    @ViewBuilder
    private var toastView: some View {
        if let toast {
            Text(toast.message)
                .font(.orbitFootnote.weight(.medium))
                .foregroundStyle(palette.text1)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .orbitGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .padding(.horizontal, 24)
                .padding(.bottom, 88)
                .frame(maxWidth: 520)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
                .task(id: toast.id) {
                    UIAccessibility.post(notification: .announcement, argument: toast.message)
                    try? await Task.sleep(for: .seconds(3))
                    if self.toast?.id == toast.id { self.toast = nil }
                }
        }
    }
}

/// A short message over the current mode that fades after 3 s (tips, "Sent to the PC clipboard").
struct RemoteToast: Identifiable, Equatable {
    let id = UUID()
    var message: String
}
