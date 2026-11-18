import SwiftUI

// Small pieces every Settings page shares (design spec §3.3–3.4, §4.4): a section title in `title3` bold without
// uppercase, list rows whose glyph sits on a monochrome `surface3` square, and switches laid out the same way.

/// A Settings section title: `title3` bold `text1`, no uppercase, no icon.
struct OrbitSettingsHeader: View {
    let title: String
    @Environment(\.orbitPalette) private var palette

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.orbitSection)
            .foregroundStyle(palette.text1)
            .textCase(nil)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The 30 pt monochrome glyph square of a Settings row (`OrbitRowGlyphStyle.settings`), for rows that are not an
/// `OrbitListRow` (switches, text fields).
struct OrbitSettingsGlyph: View {
    let systemImage: String
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(palette.text1)
            .frame(width: 30, height: 30)
            .background(palette.surface3, in: RoundedRectangle(cornerRadius: OrbitRadius.glyph, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A switch row: glyph square · title (and an optional subtitle) · the system switch in the accent.
struct OrbitSettingsToggleRow: View {
    let title: String
    let systemImage: String
    var subtitle: String? = nil
    @Binding var isOn: Bool
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                OrbitSettingsGlyph(systemImage: systemImage)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.orbitBody)
                        .foregroundStyle(palette.text1)
                        .fixedSize(horizontal: false, vertical: true)
                    if let subtitle {
                        Text(subtitle)
                            .font(.orbitFootnote)
                            .foregroundStyle(palette.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .frame(minHeight: OrbitSpacing.rowMinHeight)
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
        .alignmentGuide(.listRowSeparatorLeading) { _ in 58 }
    }
}

extension View {
    /// For a `Button`, `NavigationLink` or `Menu` whose label is an `OrbitListRow` inside a `List`: the row draws its own
    /// padding and chevron, the whole row darkens while pressed, and the separator starts at the title.
    func orbitSettingsRow() -> some View {
        buttonStyle(OrbitRowButtonStyle())
            .listRowInsets(EdgeInsets())
            .alignmentGuide(.listRowSeparatorLeading) { _ in 58 }
    }
}
