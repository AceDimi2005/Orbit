import SwiftUI

/// Toolbar buttons stay untinted `text1` (design spec §3.5): the accent marks data and selection, never chrome.
/// `.orbitAppearance()` tints the whole app with the accent (switches, sliders, the selected tab), and toolbar items
/// take the tint for their glyphs, so each toolbar button resets it. `foregroundStyle` on a toolbar label is ignored by
/// the system bar; the tint is what it reads.
private struct OrbitToolbarIconModifier: ViewModifier {
    @Environment(\.orbitPalette) private var palette

    func body(content: Content) -> some View {
        content.tint(palette.text1)
    }
}

extension View {
    /// Draws a toolbar button (or menu) in `text1` instead of the theme accent.
    func orbitToolbarIcon() -> some View {
        modifier(OrbitToolbarIconModifier())
    }
}
