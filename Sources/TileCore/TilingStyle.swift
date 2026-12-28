import CoreGraphics

/// How retiling shares out a display. The order of the windows is the same in every style, so switching keeps it.
public enum TilingStyle: String, Codable, CaseIterable {
    /// Each window takes half of another's tile.
    case split
    /// Tiles of about the same size, in rows.
    case grid
    case columns
    /// The first window gets the largest tile, with the rest stacked beside it, or on both sides of it.
    case mainLeft, mainCenter

    public var hasMain: Bool { self == .mainLeft || self == .mainCenter }

    public var title: String {
        switch self {
        case .split: "Split"
        case .grid: "Grid"
        case .columns: "Columns"
        case .mainLeft: "Main Window Left"
        case .mainCenter: "Main Window Center"
        }
    }

    /// Tiles in window order. Split isn't here because it follows the tree.
    func tiles(_ count: Int, in rect: CGRect) -> [CGRect] {
        guard count > 1 else { return count == 1 ? [rect] : [] }
        // On a tall display, columns become rows and the main window goes on top.
        if self != .grid, rect.height > rect.width { return tiles(count, in: rect.turned).map(\.turned) }
        switch self {
        case .split, .columns:
            return rect.columns(count)
        case .grid:
            let rows = Self.rows(count, in: rect)
            return zip(rect.rows(rows), 0..<rows).flatMap { row, i in row.columns(count / rows + (i < count % rows ? 1 : 0)) }
        case .mainCenter where count > 2:
            let side = (rect.width / 4).rounded(), left = (count - 1) / 2
            let (first, rest) = rect.divided(atDistance: side, from: .minXEdge), (last, main) = rest.divided(atDistance: side, from: .maxXEdge)
            return [main] + first.rows(left) + last.rows(count - 1 - left)
        case .mainLeft, .mainCenter:
            let (main, side) = rect.divided(atDistance: (rect.width * 0.6).rounded(), from: .minXEdge)
            return [main] + side.rows(count - 1)
        }
    }

    /// The number of rows that brings tiles closest to a comfortable shape, a little wider than tall.
    private static func rows(_ count: Int, in rect: CGRect) -> Int {
        func strain(_ rows: Int) -> CGFloat {
            abs(log(rect.width / (CGFloat(count) / CGFloat(rows)) / (rect.height / CGFloat(rows)) / 1.3))
        }
        return (1...count).min { strain($0) < strain($1) }!
    }
}

private extension CGRect {
    var turned: CGRect { CGRect(x: minY, y: minX, width: height, height: width) }

    func columns(_ count: Int) -> [CGRect] {
        // Round the cuts rather than the sizes, so neighbours meet.
        let cuts = (0...count).map { $0 == count ? width : (width * CGFloat($0) / CGFloat(count)).rounded() }
        return zip(cuts, cuts.dropFirst()).map { CGRect(x: minX + $0, y: minY, width: $1 - $0, height: height) }
    }

    func rows(_ count: Int) -> [CGRect] { turned.columns(count).map(\.turned) }
}
