import SwiftUI

/// Remote › Media: one card with the transport (play/pause is the one big white circle) and the PC volume, then a
/// "Windows" list of desktop shortcuts. It replaces the old ten identical "Media & Desktop" buttons.
struct MediaMode: View {
    @ObservedObject var vm: OrbitViewModel
    var gutter: CGFloat
    @Environment(\.orbitPalette) private var palette
    @ScaledMetric(relativeTo: .title) private var playDiameter: CGFloat = 64
    @ScaledMetric(relativeTo: .title) private var skipDiameter: CGFloat = 52

    private struct Shortcut: Identifiable {
        let title: String
        let symbol: String
        let keys: String?
        let action: String
        var id: String { action }
    }

    private static let shortcuts = [
        Shortcut(title: "Show desktop", symbol: "menubar.dock.rectangle", keys: nil, action: "show_desktop"),
        Shortcut(title: "Switch app", symbol: "macwindow.on.rectangle", keys: "Alt+Tab", action: "alt_tab"),
        Shortcut(title: "Task view", symbol: "rectangle.3.group", keys: "Win+Tab", action: "task_view"),
        Shortcut(title: "Full screen", symbol: "arrow.up.left.and.arrow.down.right", keys: "F11", action: "fullscreen"),
        Shortcut(title: "Screenshot", symbol: "camera.viewfinder", keys: "Win+Shift+S", action: "screenshot")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                mediaCard
                OrbitSectionHeader("Windows", topPadding: OrbitSpacing.section)
                    .padding(.bottom, OrbitSpacing.item)
                OrbitListGroup {
                    ForEach(Array(Self.shortcuts.enumerated()), id: \.element.id) { index, shortcut in
                        if index > 0 { OrbitListDivider() }
                        Button {
                            run(shortcut.action)
                        } label: {
                            OrbitListRow(shortcut.title, systemImage: shortcut.symbol, value: shortcut.keys, showsChevron: false)
                        }
                        .buttonStyle(OrbitRowButtonStyle())
                        .accessibilityHint(shortcut.keys.map { "Presses \($0) on the PC" } ?? "")
                    }
                }
            }
            .frame(maxWidth: 700)
            .padding(.horizontal, gutter)
            .padding(.top, 4)
            .padding(.bottom, OrbitSpacing.section)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var mediaCard: some View {
        VStack(alignment: .leading, spacing: OrbitSpacing.l) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Playback")
                    .font(.orbitHeadline)
                    .foregroundStyle(palette.text1)
                Text("Controls whatever plays on \(pcName).")
                    .font(.orbitFootnote)
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Button { run("media_prev") } label: { Label("Previous", systemImage: "backward.fill") }
                    .buttonStyle(OrbitIconButtonStyle(diameter: skipDiameter))
                Spacer(minLength: OrbitSpacing.m)
                Button { run("media_play_pause") } label: {
                    Image(systemName: "playpause.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(palette.onPrimary)
                        .frame(width: playDiameter, height: playDiameter)
                        .background(palette.primaryFill, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(OrbitPlainPressStyle())
                .accessibilityLabel("Play or pause")
                Spacer(minLength: OrbitSpacing.m)
                Button { run("media_next") } label: { Label("Next", systemImage: "forward.fill") }
                    .buttonStyle(OrbitIconButtonStyle(diameter: skipDiameter))
                Spacer(minLength: 0)
            }

            RemoteVolumeControl(vm: vm)
        }
        .padding(OrbitSpacing.cardPadding)
        .orbitCard()
    }

    private var pcName: String {
        if vm.isDemoMode { return vm.metrics.hostname }
        return vm.selectedPCName.isEmpty ? "your PC" : vm.selectedPCName
    }

    private func run(_ action: String) {
        guard vm.metrics.isOnline else { return }
        OrbitHaptics.tap()
        Task { await vm.sendPowerAction(action) }
    }
}

/// The PC volume: a mute button (inverted while muted), the slider in the accent and the level. The same control as
/// the PC tab's volume card.
struct RemoteVolumeControl: View {
    @ObservedObject var vm: OrbitViewModel
    @Environment(\.orbitPalette) private var palette

    private var available: Bool { vm.metrics.isOnline && vm.metrics.volumeAvailable != false }

    var body: some View {
        HStack(spacing: OrbitSpacing.item) {
            Button {
                OrbitHaptics.tap()
                Task { await vm.sendPowerAction("mute") }
            } label: {
                Label(vm.metrics.isMuted ? "Unmute PC" : "Mute PC",
                      systemImage: vm.metrics.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
            }
            .buttonStyle(OrbitIconButtonStyle(isActive: vm.metrics.isMuted))

            Slider(value: Binding(get: { vm.metrics.volume }, set: { vm.setVolume($0) }), in: 0...100, step: 1) { editing in
                vm.isDraggingVolume = editing
            }
            .tint(palette.accent)
            .accessibilityLabel("PC volume")
            .accessibilityValue(vm.metrics.isMuted ? "Muted" : "\(Int(vm.metrics.volume)) percent")

            Group {
                if vm.metrics.volumeAvailable == false {
                    Text(verbatim: "—")
                } else if vm.metrics.isMuted {
                    Text("Muted")
                } else {
                    Text(verbatim: "\(Int(vm.metrics.volume.rounded())) %")
                }
            }
            .orbitNumberFont(.row)
            .foregroundStyle(palette.text2)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .contentTransition(.numericText())
            .fixedSize()
            .accessibilityHidden(true)
        }
        .disabled(!available)
        .opacity(available ? 1 : OrbitMotion.disabledOpacity)
    }
}
