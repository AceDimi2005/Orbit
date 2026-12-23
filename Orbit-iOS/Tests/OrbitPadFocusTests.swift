import CoreGraphics
import Foundation

// Driven by check_controller_navigation.py.

@main
struct OrbitPadFocusTests {
    static func main() {
        directions()
        lists()
        scrolling()
        presses()
        stick()
        print("PASS: controller navigation")
    }

    static func check(_ condition: Bool, _ what: String, line: Int = #line) {
        guard !condition else { return }
        print("FAIL (line \(line)): \(what)")
        exit(1)
    }

    /// Three columns of covers, 100 × 180, 12 apart.
    static func grid(rows: Int, last: Int = 3, y: CGFloat = 0) -> [CGRect] {
        (0..<rows).flatMap { row in
            (0..<(row == rows - 1 ? last : 3)).map { CGRect(x: 16 + CGFloat($0) * 112, y: y + CGFloat(row) * 200, width: 100, height: 180) }
        }
    }

    static func next(_ direction: PadPress, _ index: Int, _ frames: [CGRect]) -> Int? {
        let others = frames.indices.filter { $0 != index }
        return PadFocusMap.next(direction, from: frames[index], among: others.map { frames[$0] }).map { others[$0] }
    }

    static func directions() {
        let covers = grid(rows: 3, last: 2)
        check(next(.right, 0, covers) == 1 && next(.right, 1, covers) == 2, "right goes to the neighbour, not past it")
        check(next(.right, 2, covers) == nil, "the end of a row doesn't wrap or jump to another row")
        check(next(.left, 0, covers) == nil, "nothing left of the first column")
        check(next(.down, 1, covers) == 4 && next(.up, 4, covers) == 1, "up and down stay in the column")
        check(next(.down, 5, covers) == 7, "below the last column of a short row is its nearest cover")
        check(next(.down, 7, covers) == nil && next(.up, 0, covers) == nil, "no way out of the page")
        print("directions: ok")
    }

    static func lists() {
        // A shelf of cards (scrolled a little, some off the screen), a full-width row, chips, then covers.
        let shelf = (0..<6).map { CGRect(x: -200 + CGFloat($0) * 186, y: 100, width: 168, height: 252) }
        let row = CGRect(x: 16, y: 400, width: 361, height: 60)
        let chips = [CGRect(x: 16, y: 520, width: 70, height: 32), CGRect(x: 94, y: 520, width: 90, height: 32), CGRect(x: 192, y: 520, width: 90, height: 32)]
        let covers = grid(rows: 2, y: 580)
        let all = shelf + [row] + chips + covers
        check(next(.down, 2, all) == 6, "from the shelf down to the row")
        check(next(.down, 6, all).map { (7...9).contains($0) } == true, "from the row down to the chips, not past them")
        check(next(.down, 7, all) == 10, "from the first chip to the first cover")
        check(next(.up, 10, all) == 7, "and back")
        check((0..<6).contains(next(.up, 6, all) ?? -1) && all[next(.up, 6, all)!].minX >= 0, "from the row up to a card on the screen")
        check(next(.right, 6, all) == nil, "a full-width row has nothing beside it")
        // A close button lying on a picture above a button.
        let sheet = [CGRect(x: 320, y: 30, width: 44, height: 44), CGRect(x: 20, y: 400, width: 350, height: 52), CGRect(x: 20, y: 464, width: 350, height: 52)]
        check(next(.up, 1, sheet) == 0 && next(.down, 0, sheet) == 1 && next(.down, 1, sheet) == 2, "a sheet's buttons and its close button")
        check(PadFocusMap.first(among: [covers[4], chips[1], chips[0].offsetBy(dx: 0, dy: 4)]) == 2, "a screen starts at the top left; tops a few points apart are one row")
        check(PadFocusMap.first(among: []) == nil, "an empty screen has no start")
        print("lists: ok")
    }

    static func scrolling() {
        check(PadFocusMap.scroll(toShow: 100, 200, in: 0, 600, margin: 28) == 0, "what can be seen stays put")
        check(PadFocusMap.scroll(toShow: 560, 700, in: 0, 600, margin: 28) == 128, "down to its end")
        check(PadFocusMap.scroll(toShow: -50, 40, in: 0, 600, margin: 28) == -78, "up to its start")
        check(PadFocusMap.scroll(toShow: 300, 1300, in: 0, 600, margin: 28) == 272, "the top of something taller than the screen")
        print("scrolling: ok")
    }

    static func presses() {
        var reader = PadPressReader(repeatDelay: 0.4, repeatEvery: 0.1)
        check(reader.read([.confirm], at: 0).isEmpty && reader.read([.confirm], at: 1).isEmpty, "a button held since before doesn't count")
        check(reader.read([], at: 1.1).isEmpty, "let go")
        check(reader.read([.confirm], at: 1.2) == [.confirm], "a press counts once")
        check(reader.read([.confirm], at: 3).isEmpty, "and doesn't repeat")
        check(reader.read([], at: 3.1).isEmpty && reader.read([.down], at: 4) == [.down], "a direction")
        check(reader.read([.down], at: 4.3).isEmpty && reader.read([.down], at: 4.41) == [.down], "repeats after a while")
        check(reader.read([.down], at: 4.45).isEmpty && reader.read([.down], at: 4.52) == [.down], "then faster")
        check(reader.read([.down, .confirm], at: 4.53) == [.confirm], "another button while it is held")
        reader.reset()
        check(reader.read([.down], at: 9).isEmpty, "nothing until all is let go after a reset")
        print("presses: ok")
    }

    static func stick() {
        var stick = PadStick()
        check(stick.read(x: 0.3, y: 0.2) == nil, "a resting thumb")
        check(stick.read(x: 0.1, y: -0.9) == .down && stick.read(x: 0.1, y: -0.4) == .down, "keeps its direction until well back")
        check(stick.read(x: 0.1, y: -0.2) == nil, "then lets go")
        check(stick.read(x: 0.8, y: 0.3) == .right && stick.read(x: 0.6, y: 0.7) == .right, "a diagonal keeps the direction it had")
        check(stick.read(x: 0.2, y: 0.9) == .up, "until it clearly turns")
        print("stick: ok")
    }
}
