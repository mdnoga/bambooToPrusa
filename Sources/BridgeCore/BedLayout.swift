import Foundation

struct Box {
    var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity, maxZ = -Double.infinity
    var width: Double { maxX - minX }
    var depth: Double { maxY - minY }
    mutating func add(_ x: Double, _ y: Double, _ z: Double) {
        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y); maxZ = max(maxZ, z)
    }
    mutating func add(_ b: Box) { add(b.minX, b.minY, b.maxZ); add(b.maxX, b.maxY, b.maxZ) }
}

struct BedLayout {
    static let maxBeds = 9
    var minX: Double, minY: Double, width: Double, depth: Double

    init(bedShape: String) throws {
        var b = Box()
        for p in bedShape.split(separator: ",") {
            let xy = p.split(separator: "x").compactMap { Double($0) }
            if xy.count == 2 { b.add(xy[0], xy[1], 0) }
        }
        guard b.width > 0, b.depth > 0 else { throw BridgeError("PrusaSlicer returned an unexpected bed shape for your printer.") }
        (minX, minY, width, depth) = (b.minX, b.minY, b.width, b.depth)
    }

    /// Offset of a bed in PrusaSlicer 2.9's grid (MultipleBeds.cpp).
    func offset(bed: Int) -> (Double, Double) {
        guard bed > 0 else { return (0, 0) }
        let a = Int(Double(bed).squareRoot()), rest = bed - a * a
        let (x, y) = rest < a ? (a, rest) : (rest - a, a)
        let gap = min(100, (width * width + depth * depth).squareRoot() * 0.3)
        return (Double(x) * (width + gap), Double(y) * (depth + gap))
    }

    func fits(_ b: Box) -> Bool { b.width <= width && b.depth <= depth }

    /// Moves for each box so the group sits centered on one bed. Falls back to packing
    /// into rows, over several beds if needed. `bed` counts from 0 within the group.
    func place(_ boxes: [Box]) -> (moves: [(bed: Int, dx: Double, dy: Double)], rearranged: Bool) {
        func centered(_ group: Box) -> (Double, Double) {
            (minX + width / 2 - (group.minX + group.maxX) / 2, minY + depth / 2 - (group.minY + group.maxY) / 2)
        }
        var all = Box()
        boxes.forEach { all.add($0) }
        if fits(all) || boxes.count == 1 {
            let c = centered(all)
            return (boxes.map { _ in (0, c.0, c.1) }, false)
        }
        let gap = 6.0
        var moves = [(bed: Int, dx: Double, dy: Double)](repeating: (0, 0, 0), count: boxes.count)
        var bed = 0, x = 0.0, y = 0.0, row = 0.0, members: [Int] = []
        func closeBed() {
            var g = Box()
            for i in members {
                let b = boxes[i], m = moves[i]
                g.add(b.minX + m.dx, b.minY + m.dy, 0); g.add(b.maxX + m.dx, b.maxY + m.dy, 0)
            }
            let c = centered(g)
            for i in members { moves[i].dx += c.0; moves[i].dy += c.1 }
            members = []
        }
        for i in boxes.indices.sorted(by: { boxes[$0].depth > boxes[$1].depth }) {
            let b = boxes[i]
            if x > 0, x + b.width > width { x = 0; y += row + gap; row = 0 }
            if !members.isEmpty, y + b.depth > depth { closeBed(); bed += 1; x = 0; y = 0; row = 0 }
            moves[i] = (bed, x - b.minX, y - b.minY)
            members.append(i)
            x += b.width + gap
            row = max(row, b.depth)
        }
        closeBed()
        return (moves, true)
    }
}
