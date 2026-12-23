import SwiftUI

/// The launcher chips above the library (§3.6, filter variant): a horizontal row of 32 pt capsules with a count.
/// The selected chip is inverted (`primaryFill`) and slides between chips; the trailing edge fades to show it scrolls.
struct LauncherFilterBar: View {
    let options: [PlayFilterOption]
    @Binding var selection: PlayLauncherFilter
    /// The screen gutter, so the first chip lines up with the content and the row scrolls edge to edge.
    var gutter: CGFloat
    @Namespace private var namespace
    @Environment(\.orbitPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(options) { option in
                        chip(option).id(option.id)
                    }
                }
                .padding(.horizontal, gutter)
                .padding(.vertical, 2)
            }
            .scrollClipDisabled(PadNavigator.shared.isOn)
            .mask {
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 24)
                }
                .padding(.vertical, -8)
            }
            .onAppear { proxy.scrollTo(selection.storage, anchor: .center) }
            .onChange(of: selection) { _, new in
                withAnimation(OrbitMotion.resolved(OrbitMotion.state, reduceMotion: reduceMotion)) { proxy.scrollTo(new.storage, anchor: .center) }
            }
        }
        .sensoryFeedback(.selection, trigger: selection) { _, _ in OrbitHapticsPreference.isEnabled }
    }

    private func chip(_ option: PlayFilterOption) -> some View {
        let selected = option.filter == selection
        return Button {
            withAnimation(OrbitMotion.resolved(OrbitMotion.state, reduceMotion: reduceMotion)) { selection = option.filter }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: option.symbol)
                    .font(.system(size: 15, weight: .medium))
                    .accessibilityHidden(true)
                Text(option.title)
                Text(verbatim: "\(option.count)")
                    .monospacedDigit()
                    .foregroundStyle(selected ? palette.onPrimary.opacity(0.65) : palette.text3)
            }
            .font(.orbitSubheadStrong)
            .foregroundStyle(selected ? palette.onPrimary : palette.text2)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 14)
            .frame(minHeight: 32)
            .background {
                if selected {
                    Capsule().fill(palette.primaryFill).matchedGeometryEffect(id: "selectedChip", in: namespace)
                } else {
                    Capsule().fill(palette.surface1)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(OrbitPlainPressStyle())
        .accessibilityLabel("\(option.title), \(option.count)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
