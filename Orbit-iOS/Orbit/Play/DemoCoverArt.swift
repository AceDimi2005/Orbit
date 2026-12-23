import SwiftUI

/// Demo mode's cover art (the demo library's games are fictional and have none): a dark tonal gradient whose hue comes
/// from the title, the same on every launch, with the title's initials set large. Real PCs show Steam, Epic and the
/// PC's own art; this only keeps demo screenshots from reading as empty placeholders. Never a gamepad symbol.
struct DemoCoverArt: View {
    let game: OrbitLibraryGame
    var shape: GameArtwork.Shape = .portrait
    var showsMarks = true

    var body: some View {
        let hue = Self.hue(for: game.title)
        LinearGradient(
            colors: [
                Color(hue: hue, saturation: 0.45, brightness: 0.36),
                Color(hue: (hue + 0.05).truncatingRemainder(dividingBy: 1), saturation: 0.6, brightness: 0.13)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            // Sized from the art itself, so the initials fit a 56 pt thumbnail as well as a full cover.
            if showsMarks { GeometryReader { proxy in
                let side = min(proxy.size.width, proxy.size.height)
                let small = proxy.size.width < 90
                ZStack(alignment: .bottomTrailing) {
                    Text(verbatim: game.monogram)
                        .font(.system(size: max(14, side * (shape == .portrait ? 0.42 : 0.36)), weight: .bold, design: .rounded))
                        .foregroundStyle(Color(hue: hue, saturation: 0.18, brightness: 1).opacity(0.9))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(small ? 4 : 10)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                    if !small {
                        Image(systemName: game.source.symbol)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.45))
                            .padding(10)
                    }
                }
            } }
        }
    }

    /// A hue from the title (FNV-1a over its UTF-8): stable across launches, unlike `hashValue`.
    static func hue(for title: String) -> Double {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in title.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return Double(hash % 360) / 360
    }
}
