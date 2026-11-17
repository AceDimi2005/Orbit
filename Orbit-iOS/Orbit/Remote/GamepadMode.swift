import SwiftUI

/// Remote › Gamepad: a D-pad and A/B/X/Y as neutral circles, Select and Start between them, and the key map in one
/// footnote. The PC presses keyboard keys (WASD, Space, Esc, E, R, Tab, Enter). It never scrolls: the circles shrink
/// to fit (never under 44 pt).
struct GamepadMode: View {
    @ObservedObject var vm: OrbitViewModel
    var gutter: CGFloat
    @Environment(\.orbitPalette) private var palette
    /// Measured, so large text sizes shrink the circles instead of pushing the footnote off screen.
    @State private var footnoteHeight: CGFloat = 40
    @State private var menuRowHeight: CGFloat = 44

    private static let spacing: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            let landscape = proxy.size.width > proxy.size.height
            let width = proxy.size.width - 2 * gutter
            let centre: CGFloat = landscape ? 140 : 0
            let byWidth = (width - centre - 32 - 4 * Self.spacing) / 6
            let reserved = footnoteHeight + OrbitSpacing.m + 2 * OrbitSpacing.l + (landscape ? 0 : menuRowHeight + OrbitSpacing.l)
            let byHeight = (proxy.size.height - reserved - 2 * Self.spacing) / 3
            let diameter = max(44, min(64, byWidth, byHeight))

            VStack(spacing: OrbitSpacing.l) {
                Spacer(minLength: 0)
                if landscape {
                    HStack(spacing: OrbitSpacing.m) {
                        dPad(diameter)
                        Spacer(minLength: 0)
                        VStack(spacing: OrbitSpacing.item) { menuButtons }
                        Spacer(minLength: 0)
                        faceButtons(diameter)
                    }
                } else {
                    HStack(spacing: OrbitSpacing.m) {
                        dPad(diameter)
                        Spacer(minLength: 0)
                        faceButtons(diameter)
                    }
                    HStack(spacing: OrbitSpacing.item) { menuButtons }
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { menuRowHeight = $0 }
                }
                Spacer(minLength: 0)
                footnote(landscape: landscape)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footnoteHeight = $0 }
            }
            .padding(.horizontal, gutter)
            .padding(.bottom, OrbitSpacing.m)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    // MARK: Clusters

    private func dPad(_ diameter: CGFloat) -> some View {
        cross(diameter,
              top: pad("UP", label: "Up", symbol: "arrowtriangle.up.fill", diameter),
              leading: pad("LEFT", label: "Left", symbol: "arrowtriangle.left.fill", diameter),
              trailing: pad("RIGHT", label: "Right", symbol: "arrowtriangle.right.fill", diameter),
              bottom: pad("DOWN", label: "Down", symbol: "arrowtriangle.down.fill", diameter))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Direction pad")
    }

    private func faceButtons(_ diameter: CGFloat) -> some View {
        cross(diameter,
              top: pad("Y", label: "Y", diameter),
              leading: pad("X", label: "X", diameter),
              trailing: pad("B", label: "B", diameter),
              bottom: pad("A", label: "A", diameter))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Buttons")
    }

    private func cross<Top: View, Leading: View, Trailing: View, Bottom: View>(
        _ diameter: CGFloat, top: Top, leading: Leading, trailing: Trailing, bottom: Bottom
    ) -> some View {
        VStack(spacing: Self.spacing) {
            top
            HStack(spacing: Self.spacing) {
                leading
                Color.clear.frame(width: diameter, height: diameter)
                trailing
            }
            bottom
        }
        .fixedSize()
    }

    @ViewBuilder
    private var menuButtons: some View {
        Button("Select") { key("TAB") }
            .buttonStyle(OrbitSecondaryButtonStyle(size: .compact))
            .accessibilityHint("Presses Tab on the PC")
        Button("Start") { key("ENTER") }
            .buttonStyle(OrbitSecondaryButtonStyle(size: .compact))
            .accessibilityHint("Presses Enter on the PC")
    }

    private func pad(_ button: String, label: String, symbol: String? = nil, _ diameter: CGFloat) -> some View {
        Button {
            guard vm.metrics.isOnline else { return }
            OrbitHaptics.tap()
            Task { await vm.sendGamepadButton(button) }
        } label: {
            Group {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: diameter * 0.3, weight: .semibold))
                } else {
                    Text(verbatim: label)
                        .font(.system(size: diameter * 0.38, weight: .bold, design: .rounded))
                }
            }
            .foregroundStyle(palette.text1)
            .frame(width: diameter, height: diameter)
            .background(palette.surface2, in: Circle())
            .contentShape(Circle())
        }
        .buttonStyle(OrbitPlainPressStyle())
        .accessibilityLabel(symbol == nil ? "\(label) button" : label)
    }

    private func footnote(landscape: Bool) -> some View {
        VStack(spacing: 4) {
            Text("Arrows press WASD · A Space · B Esc · X E · Y R · Select Tab · Start Enter")
            if !landscape {
                Text("Turn your iPhone sideways for more room.")
            }
        }
        .font(.orbitFootnote)
        .foregroundStyle(palette.text2)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    private func key(_ code: String) {
        guard vm.metrics.isOnline else { return }
        OrbitHaptics.tap()
        Task { await vm.sendKeyboardInput(key: code) }
    }
}
