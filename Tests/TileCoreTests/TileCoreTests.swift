import XCTest
@testable import TileCore

final class TileCoreTests: XCTestCase {
    let screen = CGRect(x: 0, y: 25, width: 1600, height: 1000)
    typealias L = Layout<Int>

    func layout(_ ids: Int...) -> L {
        var l = L(); ids.forEach { l.insert($0, in: screen) }; return l
    }

    func testTilesCoverScreenWithoutOverlap() {
        for n in 1...13 {
            var l = L(); (1...n).forEach { l.insert($0, in: screen) }
            let rects = Array(l.tiles(in: screen).values)
            XCTAssertEqual(rects.count, n)
            XCTAssertEqual(rects.reduce(0) { $0 + $1.area }, screen.area, accuracy: 0.01)
            for i in rects.indices { for j in rects.indices where i < j {
                XCTAssertEqual(rects[i].intersection(rects[j]).isNull ? 0 : rects[i].intersection(rects[j]).area, 0)
            } }
        }
    }

    func testFourWindowsMakeAGrid() {
        XCTAssertEqual(Set(layout(1, 2, 3, 4).tiles(in: screen).values.map { "\($0.size)" }), ["(800.0, 500.0)"])
    }

    func testGapIsEvenEverywhere() {
        let f = layout(1, 2).frames(in: screen, gap: 8)
        XCTAssertEqual(f[1]!.minX - screen.minX, 8)
        XCTAssertEqual(f[2]!.minX - f[1]!.maxX, 8)
        XCTAssertEqual(screen.maxX - f[2]!.maxX, 8)
        XCTAssertEqual(f[1]!.minY - screen.minY, 8)
    }

    func testNewWindowOnlyDisturbsTheTileItSplits() {
        var l = layout(1, 2, 3)
        let before = l.tiles(in: screen)
        let change = l.reconcile(with: [1, 2, 3, 4].map { .init(id: $0, pid: Int32($0)) }, owners: [:], focus: [9, 2, 1], in: screen)
        let after = l.tiles(in: screen)
        XCTAssertEqual(change.added, [4])
        XCTAssertEqual(before.keys.filter { before[$0] != after[$0] }, [2])
        XCTAssertEqual(after[2]!.union(after[4]!), before[2]!)
    }

    func testClosingGivesSpaceToSibling() {
        var l = layout(1, 2, 3) // 3 split 1
        let before = l.tiles(in: screen)
        _ = l.reconcile(with: [1, 2].map { .init(id: $0, pid: 1) }, owners: [3: 1], focus: [], in: screen)
        XCTAssertEqual(l.tiles(in: screen)[1], before[1]!.union(before[3]!))
        XCTAssertEqual(l.tiles(in: screen)[2], before[2])
    }

    func testTabSwitchKeepsTile() {
        var l = layout(1, 2, 3)
        let before = l.tiles(in: screen)
        let change = l.reconcile(with: [.init(id: 1, pid: 1), .init(id: 20, pid: 2), .init(id: 3, pid: 3)],
                                 owners: [1: 1, 2: 2, 3: 3], focus: [], in: screen)
        XCTAssertTrue(change.isEmpty)
        XCTAssertEqual(l.tiles(in: screen)[20], before[2])
    }

    func testClosingLastWindowEmptiesLayout() {
        var l = layout(1); l.remove(1)
        XCTAssertEqual(l, L())
    }

    func testAdoptSwapsDraggedWindow() {
        var l = layout(1, 2, 3, 4)
        let t = l.tiles(in: screen)
        l.adopt(centres: [1: t[4]!.centre, 2: t[2]!.centre, 3: t[3]!.centre, 4: t[4]!.centre], in: screen)
        let after = l.tiles(in: screen)
        XCTAssertEqual(after[1], t[4]); XCTAssertEqual(after[4], t[1])
        XCTAssertEqual(after[2], t[2]); XCTAssertEqual(after[3], t[3])
    }

    func testAdoptHandlesRotationAndOffscreen() {
        var l = layout(1, 2, 3, 4)
        let t = l.tiles(in: screen)
        l.adopt(centres: [1: t[2]!.centre, 2: t[3]!.centre, 3: t[1]!.centre, 4: t[4]!.centre], in: screen)
        let after = l.tiles(in: screen)
        XCTAssertEqual([after[1], after[2], after[3], after[4]], [t[2], t[3], t[1], t[4]])
        l.adopt(centres: [1: CGPoint(x: -5000, y: -5000)], in: screen)
        XCTAssertEqual(Set(l.ids), [1, 2, 3, 4])
    }

    func testSmallNudgeKeepsTile() {
        var l = layout(1, 2)
        let before = l, c = l.tiles(in: screen)[1]!.centre
        l.adopt(centres: [1: CGPoint(x: c.x + 100, y: c.y - 80)], in: screen)
        XCTAssertEqual(l, before)
    }

    func testFocusSquareIsCentredAndFits() {
        XCTAssertEqual(screen.centredSquare(share: 0.8), CGRect(x: 400, y: 125, width: 800, height: 800))
        let portrait = CGRect(x: 0, y: 0, width: 600, height: 1000)
        XCTAssertEqual(portrait.centredSquare(share: 0.8), CGRect(x: 0, y: 200, width: 600, height: 600))
    }

    func testMatchPrefersTitleThenApp() {
        func s(_ b: String, _ t: String) -> SavedWindow { .init(bundleID: b, appName: b, title: t, frame: .zero) }
        let m = matchWindows([0: s("web", "Gone"), 1: s("web", "Docs"), 2: s("mail", "Inbox")],
                             to: [.init(id: 10, bundleID: "web", title: "Docs"), .init(id: 11, bundleID: "web", title: "News"),
                                  .init(id: 12, bundleID: "term", title: "Inbox")])
        XCTAssertEqual(m, [0: 11, 1: 10])
    }

    func testWorkspaceRoundTripsThroughJSON() throws {
        let frame = CGRect(x: 137, y: 211, width: 701, height: 333)
        let w = Workspace(name: "Work", displays: [.init(displayID: "A", windows: [
            .init(bundleID: "web", appName: "Web", title: "Docs", frame: frame.relative(to: screen))],
            tree: .split(.leaf(0), .split(.leaf(1), .leaf(2))))])
        let back = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(w))
        XCTAssertEqual(back, w)
        XCTAssertEqual(back.displays[0].windows[0].frame.absolute(in: screen), frame)
        XCTAssertEqual(back.displays[0].tree?.compactMap { $0 == 1 ? nil : $0 + 10 }, .split(.leaf(10), .leaf(12)))
    }
}
