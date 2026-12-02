import UIKit

/// Demo mode's desktop preview and stream: one sample frame of the demo PC's screen, drawn here so the app ships no
/// screenshot of a real desktop. A calm dark wallpaper, the demo game (Neon Drift) in a window, and a taskbar.
@MainActor
enum OrbitDemoFrame {
    private static var cached: UIImage?

    static func desktop() -> UIImage {
        if let cached { return cached }
        let size = CGSize(width: 1280, height: 720)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let space = CGColorSpaceCreateDeviceRGB()
            func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> UIColor {
                UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
            }

            // Wallpaper: a deep blue-violet wash.
            if let gradient = CGGradient(colorsSpace: space, colors: [color(0x10213F).cgColor, color(0x1B1235).cgColor] as CFArray,
                                         locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }

            // The game window.
            let window = CGRect(x: 150, y: 70, width: 980, height: 560)
            let windowPath = UIBezierPath(roundedRect: window, cornerRadius: 10)
            cg.saveGState()
            windowPath.addClip()
            if let sky = CGGradient(colorsSpace: space, colors: [color(0x2A0F4F).cgColor, color(0xE0457B).cgColor, color(0xFFB35C).cgColor] as CFArray,
                                    locations: [0, 0.62, 1]) {
                cg.drawLinearGradient(sky, start: CGPoint(x: 0, y: window.minY + 32), end: CGPoint(x: 0, y: window.maxY), options: [])
            }
            // Sun and skyline.
            color(0xFFD27A, 0.9).setFill()
            UIBezierPath(ovalIn: CGRect(x: window.midX - 90, y: window.minY + 250, width: 180, height: 180)).fill()
            color(0x170A2C).setFill()
            var x = window.minX
            var seed: UInt32 = 7
            while x < window.maxX {
                seed = seed &* 1_103_515_245 &+ 12_345
                let width = CGFloat(40 + seed % 50), height = CGFloat(80 + (seed >> 8) % 170)
                UIBezierPath(rect: CGRect(x: x, y: window.maxY - 130 - height, width: width, height: height + 130)).fill()
                x += width + 6
            }
            // Road with neon lines converging to the horizon.
            color(0x0B0618).setFill()
            UIBezierPath(rect: CGRect(x: window.minX, y: window.maxY - 130, width: window.width, height: 130)).fill()
            color(0x5EDBD5, 0.85).setStroke()
            for offset in stride(from: -4, through: 4, by: 1) {
                let line = UIBezierPath()
                line.move(to: CGPoint(x: window.midX + CGFloat(offset) * 14, y: window.maxY - 130))
                line.addLine(to: CGPoint(x: window.midX + CGFloat(offset) * 150, y: window.maxY))
                line.lineWidth = 2
                line.stroke()
            }
            cg.restoreGState()
            // Title bar.
            color(0x202024).setFill()
            UIBezierPath(roundedRect: CGRect(x: window.minX, y: window.minY, width: window.width, height: 32),
                         byRoundingCorners: [.topLeft, .topRight], cornerRadii: CGSize(width: 10, height: 10)).fill()
            let title: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 14, weight: .semibold),
                                                        .foregroundColor: color(0xE5E5EA)]
            ("Neon Drift" as NSString).draw(at: CGPoint(x: window.minX + 14, y: window.minY + 8), withAttributes: title)
            let hud: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedDigitSystemFont(ofSize: 18, weight: .bold),
                                                      .foregroundColor: color(0x5EDBD5)]
            ("118 FPS" as NSString).draw(at: CGPoint(x: window.maxX - 110, y: window.minY + 46), withAttributes: hud)

            // Taskbar.
            color(0x18181B, 0.94).setFill()
            UIBezierPath(rect: CGRect(x: 0, y: size.height - 48, width: size.width, height: 48)).fill()
            let icons: [UInt32] = [0x3D8BFF, 0xE5E5EA, 0xFFB000, 0x5EDBD5, 0xE0457B]
            let start = size.width / 2 - CGFloat(icons.count) * 22
            for (index, hex) in icons.enumerated() {
                color(hex, 0.9).setFill()
                UIBezierPath(roundedRect: CGRect(x: start + CGFloat(index) * 44, y: size.height - 38, width: 28, height: 28),
                             cornerRadius: 6).fill()
            }
            let clock: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .medium),
                                                        .foregroundColor: color(0xE5E5EA)]
            ("21:30" as NSString).draw(at: CGPoint(x: size.width - 70, y: size.height - 32), withAttributes: clock)
        }
        cached = image
        return image
    }
}
