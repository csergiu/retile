import CoreGraphics

public extension Layout {
    struct Member {
        public let id: ID
        public let pid: Int32
        public init(id: ID, pid: Int32) { self.id = id; self.pid = pid }
    }

    struct Change: Equatable {
        public var added: [ID] = []
        public var removed: [ID] = []
        public var isEmpty: Bool { added.isEmpty && removed.isEmpty }
    }

    /// Brings the tree in line with the windows that exist now.
    /// `focus` lists windows most recently focused first; a new window splits the first one present.
    mutating func reconcile(with members: [Member], owners: [ID: Int32], focus: [ID], in rect: CGRect) -> Change {
        let present = Set(members.map(\.id)), known = Set(ids)
        var added = members.filter { !known.contains($0.id) }
        var removed = ids.filter { !present.contains($0) }

        // Switching a native tab swaps one window for another of the same app. Keep its tile.
        for old in removed {
            guard let pid = owners[old], let i = added.firstIndex(where: { $0.pid == pid }) else { continue }
            replace(old, with: added.remove(at: i).id)
            removed.removeAll { $0 == old }
        }

        removed.forEach { remove($0) }
        let neighbour = focus.first(where: ids.contains)
        for (i, member) in added.enumerated() {
            insert(member.id, near: i == 0 ? neighbour : nil, in: rect)
        }
        return Change(added: added.map(\.id), removed: removed)
    }
}
