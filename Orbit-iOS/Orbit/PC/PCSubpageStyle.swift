import SwiftUI

// Shared pieces of the PC sub-pages (Audio, Display, Running apps, Clipboard): `List(.insetGrouped)` pages on `bg0`
// with `surface1` rows, title3 section headers, and plain one-line messages instead of tinted notice cards.

/// A `List` section header in the design system's `section` style (title3 bold, `text1`, no uppercase).
struct PCSubpageHeader: View {
    var title: String
    @Environment(\.orbitPalette) private var palette

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.orbitSection)
            .foregroundStyle(palette.text1)
            .textCase(nil)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A one-line status inside a list: a glyph and a footnote that wraps. Errors read in `danger`; everything else in
/// `text2`.
struct PCSubpageMessage: View {
    enum Kind { case info, success, error }

    var text: String
    var kind: Kind = .info
    var systemImage: String?
    @Environment(\.orbitPalette) private var palette

    var body: some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage ?? defaultSymbol)
        }
        .font(.orbitFootnote)
        .foregroundStyle(kind == .error ? palette.danger : palette.text2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var defaultSymbol: String {
        switch kind {
        case .info: "info.circle"
        case .success: "checkmark.circle"
        case .error: "exclamationmark.circle"
        }
    }
}

extension View {
    /// The PC sub-pages' list look: inset grouped, flat `bg0` behind, inline title.
    func pcSubpageList(title: String) -> some View {
        self
            .listStyle(.insetGrouped)
            .orbitListChrome()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}
