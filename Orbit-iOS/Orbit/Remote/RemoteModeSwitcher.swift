import SwiftUI

/// The Remote tab's modes, in switcher order. The raw value is stored in `orbit.remote.mode`.
enum RemoteMode: String, CaseIterable, Identifiable {
    case trackpad, keyboard, media, gamepad, slides, buttons

    static let storageKey = "orbit.remote.mode"
    /// iPad: the mode shown beside the trackpad.
    static let secondaryStorageKey = "orbit.remote.secondaryMode"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .trackpad: "Trackpad"
        case .keyboard: "Keyboard"
        case .media: "Media"
        case .gamepad: "Gamepad"
        case .slides: "Slides"
        case .buttons: "Buttons"
        }
    }

    var symbol: String {
        switch self {
        case .trackpad: "rectangle.and.hand.point.up.left"
        case .keyboard: "keyboard"
        case .media: "play.circle"
        case .gamepad: "gamecontroller"
        case .slides: "rectangle.on.rectangle"
        case .buttons: "square.grid.2x2"
        }
    }

    /// Modes that send input to the PC and need it online. Slides and Buttons explain their own states.
    var needsOnlinePC: Bool {
        switch self {
        case .trackpad, .keyboard, .media, .gamepad: true
        case .slides, .buttons: false
        }
    }
}

/// A horizontal row of capsule chips (design spec §3.6). The selected chip is `primaryFill` with an `onPrimary`
/// label and slides between chips; the others are `surface1` with a `text2` label. The row scrolls, and a fade at
/// the trailing edge says so.
struct RemoteModeSwitcher: View {
    @Binding var selection: RemoteMode
    var gutter: CGFloat
    /// All modes on iPhone; on iPad the modes beside the trackpad.
    var modes: [RemoteMode] = RemoteMode.allCases
    @Environment(\.orbitPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var namespace

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(modes) { mode in
                        chip(mode).id(mode)
                    }
                }
                .padding(.horizontal, gutter)
            }
            .mask {
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 24)
                }
            }
            // The remembered mode may be off screen (Slides, Buttons): bring it into view once the chips have their
            // sizes. On the first pass of a freshly built tab they don't yet, so it scrolls again a moment later.
            .task {
                proxy.scrollTo(selection, anchor: .center)
                try? await Task.sleep(for: .milliseconds(80))
                proxy.scrollTo(selection, anchor: .center)
            }
            .onChange(of: selection) { _, mode in
                withAnimation(OrbitMotion.resolved(OrbitMotion.state, reduceMotion: reduceMotion)) {
                    proxy.scrollTo(mode, anchor: .center)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Remote mode")
    }

    private func chip(_ mode: RemoteMode) -> some View {
        let selected = mode == selection
        return Button {
            guard !selected else { return }
            OrbitHaptics.selection()
            withAnimation(OrbitMotion.resolved(OrbitMotion.state, reduceMotion: reduceMotion)) { selection = mode }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: mode.symbol)
                    .font(.system(size: 15, weight: .semibold))
                Text(mode.title)
                    .font(.orbitSubheadStrong)
            }
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(selected ? palette.onPrimary : palette.text2)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background {
                if selected {
                    Capsule().fill(palette.primaryFill)
                        .matchedGeometryEffect(id: "selectedChip", in: namespace)
                } else {
                    Capsule().fill(palette.surface1)
                }
            }
            // 36 pt chips, 44 pt tap targets.
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(OrbitPlainPressStyle())
        .accessibilityLabel(mode.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
