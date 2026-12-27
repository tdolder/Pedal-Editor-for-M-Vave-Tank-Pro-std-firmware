/// Puts the pedals in rows on the board, in the measures of the drawings. Only arithmetic, so every screen size can share it.
public struct BoardLayout: Equatable, Sendable {
    public struct Item: Equatable, Sendable { public let block: Block, x: Double, y: Double, width: Double }
    public struct Point: Equatable, Sendable { public let x: Double, y: Double }
    /// A cable from one plug to the next. `turn` is the height at which it crosses to the row below; nil within a row.
    public struct Cable: Equatable, Sendable { public let from: Point, to: Point, turn: Double? }

    public static let pedalHeight = 154.0, drawingHeight = 168.0
    static let gap = 44.0, side = 98.0, top = 20.0, line = 188.0, plug = 6.0

    public let scale: Double, width: Double, height: Double, rows: Int
    public let items: [Item], cables: [Cable]
    /// The height of the jacks in the first and the last row.
    public let inputY: Double, outputY: Double

    /// `room` is the width on screen, `most` the largest height the board may take. `drawings` gives the width of each drawing.
    public init(blocks: [Block], drawings: [Block: Double], room: Double, most: Double) {
        typealias L = BoardLayout
        let list = blocks.map { (block: $0, w: (drawings[$0] ?? 120) * L.pedalHeight / L.drawingHeight) }
        func pack(_ max: Double) -> [[(block: Block, w: Double)]] {
            var rows: [[(block: Block, w: Double)]] = [[]], w = 0.0
            for it in list {
                if w > 0, w + L.gap + it.w > max { rows.append([]); w = 0 }
                w += (w > 0 ? L.gap : 0) + it.w
                rows[rows.count - 1].append(it)
            }
            return rows
        }
        func high(_ n: Int) -> Double { 2 * L.top + L.pedalHeight + Double(n - 1) * L.line }
        let total = list.reduce(2 * L.side - L.gap + 1) { $0 + $1.w + L.gap }
        // One row, unless more rows give clearly larger pedals in a tall window.
        var z = min(1.1, room / total)
        let single = z
        for step in 0..<60 {
            let t = 1.1 - Double(step) * 0.02
            if t <= single * 1.35 { break }
            if high(pack(room / t - 2 * L.side).count) * t <= most { z = t; break }
        }
        z = max(z, 0.5)
        let w = room / z
        var packed = pack(w - 2 * L.side)
        let n = packed.count
        // The same number of rows, filled as evenly as possible.
        var max = w - 2 * L.side - 10
        while max > 180 { let t = pack(max); if t.count > n { break }; packed = t; max -= 10 }

        func y(_ r: Int) -> Double { L.top + Double(r) * L.line + L.pedalHeight * 0.42 }
        var items: [Item] = [], cables: [Cable] = [], last = 58.0
        for (r, row) in packed.enumerated() {
            var x = (w - row.reduce(0) { $0 + $1.w } - L.gap * Double(row.count - 1)) / 2
            for (i, it) in row.enumerated() {
                items.append(Item(block: it.block, x: x, y: L.top + Double(r) * L.line, width: it.w))
                let wraps = i == 0 && r > 0
                cables.append(Cable(from: Point(x: last + L.plug, y: y(wraps ? r - 1 : r)), to: Point(x: x - L.plug, y: y(r)), turn: wraps ? L.top + Double(r) * L.line - 17 : nil))
                x += it.w; last = x; x += L.gap
            }
        }
        cables.append(Cable(from: Point(x: last + L.plug, y: y(n - 1)), to: Point(x: w - 58 - L.plug, y: y(n - 1)), turn: nil))
        scale = z; width = w; height = high(n); rows = n
        self.items = items; self.cables = cables; inputY = y(0); outputY = y(n - 1)
    }
}
