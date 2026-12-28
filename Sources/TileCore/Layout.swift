import CoreGraphics

/// A binary space partition. Each split divides its tile in half across the longer side,
/// so orientation follows the shape of the tile and never has to be stored.
public indirect enum Node<ID: Hashable & Codable>: Equatable {
    case leaf(ID)
    case split(Node, Node)

    public var ids: [ID] {
        switch self {
        case .leaf(let id): return [id]
        case .split(let a, let b): return a.ids + b.ids
        }
    }

    public func tiles(in rect: CGRect) -> [ID: CGRect] {
        switch self {
        case .leaf(let id):
            return [id: rect]
        case .split(let a, let b):
            let (first, second) = rect.halved
            return a.tiles(in: first).merging(b.tiles(in: second)) { x, _ in x }
        }
    }

    /// Rebuilds the tree with new IDs. A leaf mapped to nil disappears and its sibling takes the space.
    public func compactMap<T>(_ transform: (ID) -> T?) -> Node<T>? {
        switch self {
        case .leaf(let id):
            return transform(id).map(Node<T>.leaf)
        case .split(let a, let b):
            switch (a.compactMap(transform), b.compactMap(transform)) {
            case let (x?, y?): return .split(x, y)
            case let (x?, nil): return x
            case let (nil, y): return y
            }
        }
    }

    func splitting(_ target: ID, with new: ID) -> Node {
        switch self {
        case .leaf(let id): return id == target ? .split(self, .leaf(new)) : self
        case .split(let a, let b):
            return .split(a.splitting(target, with: new), b.splitting(target, with: new))
        }
    }
}

public struct Layout<ID: Hashable & Codable>: Equatable {
    public private(set) var root: Node<ID>?

    public init(root: Node<ID>? = nil) { self.root = root }

    /// Shares an area out evenly. Where tiles can't all be the same size, the first windows get the largest.
    public init(sharing ids: [ID], in rect: CGRect) {
        for (i, id) in ids.enumerated() {
            let tiles = tiles(in: rect), largest = tiles.values.map(\.area).max() ?? 0
            insert(id, near: ids[..<i].last { tiles[$0]!.area > largest * 0.99 }, in: rect)
        }
    }

    public var ids: [ID] { root?.ids ?? [] }

    public func tiles(in rect: CGRect, style: TilingStyle = .split) -> [ID: CGRect] {
        guard style != .split else { return root?.tiles(in: rect) ?? [:] }
        return Dictionary(uniqueKeysWithValues: zip(ids, style.tiles(ids.count, in: rect)))
    }

    /// Window frames: tiles with an even gap between them and around the edge.
    public func frames(in rect: CGRect, gap: CGFloat, style: TilingStyle = .split) -> [ID: CGRect] {
        tiles(in: rect.insetBy(dx: gap / 2, dy: gap / 2), style: style).mapValues { $0.insetBy(dx: gap / 2, dy: gap / 2) }
    }

    /// Splits the tile of `neighbour`, or the largest tile when there is no usable neighbour.
    public mutating func insert(_ id: ID, near neighbour: ID? = nil, in rect: CGRect) {
        guard let root else { self.root = .leaf(id); return }
        guard !ids.contains(id) else { return }
        let target = neighbour.flatMap { ids.contains($0) ? $0 : nil } ?? largest(in: rect)
        self.root = root.splitting(target, with: id)
    }

    public mutating func remove(_ id: ID) {
        root = root?.compactMap { $0 == id ? nil : $0 }
    }

    public mutating func replace(_ old: ID, with new: ID) {
        root = root?.compactMap { $0 == old ? new : $0 }
    }

    public mutating func swap(_ x: ID, _ y: ID) {
        root = root?.compactMap { $0 == x ? y : $0 == y ? x : $0 }
    }

    /// Lets windows keep the places they were dragged to: a window whose centre sits in another
    /// tile trades places with that tile's window. The furthest-moved windows go first.
    /// `main` gets the first tile, wherever anything is.
    public mutating func adopt(centres: [ID: CGPoint], in rect: CGRect, style: TilingStyle = .split, main: ID? = nil) {
        if let main, let first = ids.first, first != main, ids.contains(main) { swap(first, main) }
        let start = tiles(in: rect, style: style), others = ids.filter { $0 != main }
        let moved = others
            .compactMap { id in centres[id].map { (id, $0, $0.distance(to: start[id]!.centre)) } }
            .filter { !start[$0.0]!.contains($0.1) } // the rest only move if someone takes their tile
            .sorted { $0.2 > $1.2 }
        for (id, centre, _) in moved {
            let now = tiles(in: rect, style: style)
            if now[id]!.contains(centre) { continue }
            let target = others.first { now[$0]!.contains(centre) }
                ?? others.min { now[$0]!.centre.distance(to: centre) < now[$1]!.centre.distance(to: centre) }!
            if target != id { swap(id, target) }
        }
    }

    /// First in tree order wins a tie, which keeps results stable.
    private func largest(in rect: CGRect) -> ID {
        let tiles = tiles(in: rect)
        var best = ids[0]
        // Rounding makes halves differ by a point, so ignore differences that small.
        for id in ids where tiles[id]!.area > tiles[best]!.area * 1.01 { best = id }
        return best
    }
}

public extension CGRect {
    var centre: CGPoint { CGPoint(x: midX, y: midY) }
    var area: CGFloat { width * height }

    var halved: (CGRect, CGRect) {
        let parts = width >= height
            ? divided(atDistance: (width / 2).rounded(), from: .minXEdge)
            : divided(atDistance: (height / 2).rounded(), from: .minYEdge)
        return (parts.slice, parts.remainder)
    }

    func centred(in container: CGRect) -> CGRect {
        CGRect(x: (container.midX - width / 2).rounded(), y: (container.midY - height / 2).rounded(), width: width, height: height)
    }

    /// This rect as fractions of `container`, and back again.
    func relative(to container: CGRect) -> CGRect {
        CGRect(x: (minX - container.minX) / container.width, y: (minY - container.minY) / container.height,
               width: width / container.width, height: height / container.height)
    }

    func absolute(in container: CGRect) -> CGRect {
        // Round edges rather than sizes, so neighbours meet and nothing runs past the container.
        let left = (container.minX + minX * container.width).rounded(), right = (container.minX + maxX * container.width).rounded()
        let top = (container.minY + minY * container.height).rounded(), bottom = (container.minY + maxY * container.height).rounded()
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}

private extension CGPoint {
    func distance(to other: CGPoint) -> CGFloat { hypot(x - other.x, y - other.y) }
}
