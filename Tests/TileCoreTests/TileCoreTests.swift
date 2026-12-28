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

    func testEveryStyleCoversAnyDisplayWithoutOverlap() {
        for rect in [screen, CGRect(x: -900, y: 25, width: 1080, height: 1895), CGRect(x: 0, y: 31, width: 3440, height: 1409).insetBy(dx: 3.5, dy: 3.5)] {
            for style in TilingStyle.allCases { for n in 1...13 {
                var l = L(); (1...n).forEach { l.insert($0, near: $0 - 1, in: rect) }
                let tiles = l.tiles(in: rect, style: style), rects = Array(tiles.values)
                XCTAssertEqual(rects.count, n)
                XCTAssertEqual(rects.reduce(0) { $0 + $1.area }, rect.area, accuracy: 0.01, "\(style) \(n)")
                for i in rects.indices {
                    XCTAssertTrue(rect.contains(rects[i]))
                    for j in rects.indices where i < j { XCTAssertLessThan(rects[i].intersection(rects[j]).isNull ? 0 : rects[i].intersection(rects[j]).area, 0.01) }
                }
                // Retiling again changes nothing.
                let before = l
                l.adopt(centres: tiles.mapValues(\.centre), in: rect, style: style)
                XCTAssertEqual(l, before, "\(style) \(n)")
            } }
        }
    }

    func testStyleShapes() {
        let wide = CGRect(x: 0, y: 0, width: 2000, height: 1000), tall = CGRect(x: 0, y: 0, width: 1000, height: 2000)
        func tiles(_ style: TilingStyle, _ n: Int, _ rect: CGRect) -> [[CGFloat]] { style.tiles(n, in: rect).map { [$0.minX, $0.minY, $0.width, $0.height] } }
        XCTAssertEqual(tiles(.columns, 4, wide), [[0, 0, 500, 1000], [500, 0, 500, 1000], [1000, 0, 500, 1000], [1500, 0, 500, 1000]])
        XCTAssertEqual(tiles(.columns, 2, tall), [[0, 0, 1000, 1000], [0, 1000, 1000, 1000]])
        XCTAssertEqual(tiles(.mainLeft, 3, wide), [[0, 0, 1200, 1000], [1200, 0, 800, 500], [1200, 500, 800, 500]])
        XCTAssertEqual(tiles(.mainLeft, 2, tall), [[0, 0, 1000, 1200], [0, 1200, 1000, 800]])
        XCTAssertEqual(tiles(.mainCenter, 4, wide), [[500, 0, 1000, 1000], [0, 0, 500, 1000], [1500, 0, 500, 500], [1500, 500, 500, 500]])
        XCTAssertEqual(tiles(.mainCenter, 2, wide), tiles(.mainLeft, 2, wide)) // nothing to put on the other side
        XCTAssertEqual(tiles(.grid, 5, CGRect(x: 0, y: 0, width: 1500, height: 1000)),
                       [[0, 0, 500, 500], [500, 0, 500, 500], [1000, 0, 500, 500], [0, 500, 750, 500], [750, 500, 750, 500]])
    }

    func testMainWindowIsTheOneAskedForAndCanBeTradedByDragging() {
        var l = layout(1, 2, 3, 4)
        let middle = screen.centre
        l.adopt(centres: [1: middle, 2: middle, 3: middle, 4: middle], in: screen, style: .mainLeft, main: 3)
        XCTAssertEqual(l.ids.first, 3); XCTAssertEqual(Set(l.ids), [1, 2, 3, 4])

        let main = l.tiles(in: screen, style: .mainLeft)[3]!, small = l.tiles(in: screen, style: .mainLeft)[1]!
        l.adopt(centres: [1: main.centre], in: screen, style: .mainLeft)
        let after = l.tiles(in: screen, style: .mainLeft)
        XCTAssertEqual(after[1], main); XCTAssertEqual(after[3], small)
    }

    func testSwappingAcrossDisplaysHandsOverTheTile() {
        var here = layout(1, 2, 3), there = layout(4, 5)
        let before = here
        here.swap(2, 5); there.swap(2, 5)
        XCTAssertEqual(here.tiles(in: screen)[5], before.tiles(in: screen)[2]); XCTAssertEqual(Set(here.ids), [1, 5, 3]); XCTAssertEqual(there.ids, [4, 2])
        here.swap(1, 3); XCTAssertEqual(here.tiles(in: screen)[1], before.tiles(in: screen)[3])
    }

    func testTilingStyleSetting() throws {
        XCTAssertEqual(try JSONDecoder().decode(Config.self, from: Data("{}".utf8)).tilingStyle, .split)
        let c = try JSONDecoder().decode(Config.self, from: Data(#"{"tilingStyle":"mainCenter"}"#.utf8))
        XCTAssertEqual(c.tilingStyle, .mainCenter)
        XCTAssertEqual(try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(c)), c)
        XCTAssertTrue(message(#"{"tilingStyle":"rows"}"#) { try JSONDecoder().decode(Config.self, from: $0) }.contains("split, grid, columns, mainLeft, mainCenter"))
    }

    func testNewWindowOnlyDisturbsTheTileItSplits() {
        var l = layout(1, 2, 3)
        let before = l.tiles(in: screen)
        l.reconcile(with: [1, 2, 3, 4].map { .init(id: $0, pid: Int32($0)) }, owners: [:], focus: [9, 2, 1], in: screen)
        let after = l.tiles(in: screen)
        XCTAssertEqual(Set(l.ids), [1, 2, 3, 4])
        XCTAssertEqual(before.keys.filter { before[$0] != after[$0] }, [2])
        XCTAssertEqual(after[2]!.union(after[4]!), before[2]!)
    }

    func testClosingGivesSpaceToSibling() {
        var l = layout(1, 2, 3) // 3 split 1
        let before = l.tiles(in: screen)
        l.reconcile(with: [1, 2].map { .init(id: $0, pid: 1) }, owners: [3: 1], focus: [], in: screen)
        XCTAssertEqual(l.tiles(in: screen)[1], before[1]!.union(before[3]!))
        XCTAssertEqual(l.tiles(in: screen)[2], before[2])
    }

    func testTabSwitchKeepsTile() {
        var l = layout(1, 2, 3)
        let before = l.tiles(in: screen)
        l.reconcile(with: [.init(id: 1, pid: 1), .init(id: 20, pid: 2), .init(id: 3, pid: 3)],
                    owners: [1: 1, 2: 2, 3: 3], focus: [], in: screen)
        XCTAssertEqual(Set(l.ids), [1, 20, 3])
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

    /// A display without its menu bar.
    func display(_ width: CGFloat, _ height: CGFloat, bar: CGFloat = 25) -> CGRect { CGRect(x: 0, y: bar, width: width, height: height - bar) }

    func testScratchScreenSharesItsAreaWithTheFirstAppLargest() {
        let usable = CGRect(x: 0, y: 31, width: 3440, height: 1409), c = Config()
        XCTAssertEqual(c.scratchArea(windows: 1, in: usable).width, 1300) // not stretched across a wide display
        XCTAssertEqual(c.scratchArea(windows: 2, in: usable).midX, usable.midX)
        let area = c.scratchArea(windows: 4, in: usable)
        XCTAssertTrue(usable.contains(area)); XCTAssertEqual(area.width, 3440 * 0.92, accuracy: 0.01)
        let laptop = CGRect(x: 0, y: 38, width: 1512, height: 944)
        XCTAssertEqual(c.scratchArea(windows: 1, in: laptop).width, 1300); XCTAssertEqual(c.scratchArea(windows: 3, in: laptop).width, 1512 * 0.92, accuracy: 0.01)

        let three = Layout(sharing: [1, 2, 3], in: area).tiles(in: area)
        XCTAssertGreaterThan(three[1]!.area, three[2]!.area * 1.9); XCTAssertEqual(three[2]!.area, three[3]!.area, accuracy: area.area * 0.01)
        let four = Layout(sharing: [1, 2, 3, 4], in: area).tiles(in: area).values.map(\.area)
        XCTAssertEqual(four.max()!, four.min()!, accuracy: area.area * 0.01)
    }

    func testScratchSettings() throws {
        let c = try JSONDecoder().decode(Config.self, from: Data(#"{"scratchApps":["com.apple.Music"],"tileScratch":false}"#.utf8))
        XCTAssertEqual(c.scratchApps, ["com.apple.Music"]); XCTAssertFalse(c.tileScratch); XCTAssertEqual(c.shortcuts.scratch.text, "rightcmd+s")
        XCTAssertEqual(try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(c)), c)
        XCTAssertTrue(message(#"{"scratchApps":["a","a"]}"#) { try JSONDecoder().decode(Config.self, from: $0) }.contains("twice"))
    }

    /// Settings files from before automatic tiling was removed still work, and lose the old setting when next written.
    func testOldTilingSettingIsIgnored() throws {
        let c = try JSONDecoder().decode(Config.self, from: Data(#"{"tileAutomatically":true,"gap":12}"#.utf8))
        XCTAssertEqual(c.gap, 12)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(c), as: UTF8.self).contains("tileAutomatically"))
    }

    func testAutomaticFocusSizeSuitsTheDisplay() {
        func percent(_ width: CGFloat, _ height: CGFloat) -> [Int] {
            let share = Config().focusShares(in: display(width, height))
            return [Int((share.width * 100).rounded()), Int((share.height * 100).rounded())]
        }
        XCTAssertEqual(percent(1470, 956), [90, 95]); XCTAssertEqual(percent(1512, 982), [90, 95]); XCTAssertEqual(percent(1728, 1117), [90, 95])
        XCTAssertEqual(percent(1920, 1080), [89, 95]); XCTAssertEqual(percent(2560, 1440), [67, 95])
        XCTAssertEqual(percent(3440, 1440), [50, 95]); XCTAssertEqual(percent(5120, 1440), [33, 95]); XCTAssertEqual(percent(1440, 2560), [90, 95])
        for size in [(3440.0, 1440.0), (1512, 982), (1440, 2560)] {
            let usable = display(size.0, size.1), frame = Config().focusFrame(in: usable)
            XCTAssertTrue(usable.insetBy(dx: 8, dy: 8).contains(frame)); XCTAssertEqual(frame.midX, usable.midX, accuracy: 0.5); XCTAssertEqual(frame.midY, usable.midY, accuracy: 0.5)
        }
        XCTAssertEqual(Config().focusFrame(in: display(3440, 1440)).width, 1700)
    }

    func testFocusSizes() throws {
        let wide = CGRect(x: 0, y: 31, width: 3440, height: 1409)
        var c = Config()
        XCTAssertTrue(c.hasAutomaticFocusSize)
        c.resizeFocus(width: 0.604)
        XCTAssertEqual(c.focusWidth, 0.6); XCTAssertNil(c.focusHeight); XCTAssertFalse(c.hasAutomaticFocusSize)
        c.resizeFocus(height: 1)
        XCTAssertEqual(c.focusFrame(in: wide), CGRect(x: 693, y: 39, width: 2054, height: 1393))
        c.resizeFocus(width: 9, height: -3)
        XCTAssertEqual(c.focusWidth, 1); XCTAssertEqual(c.focusHeight, 0.2)

        let text = String(decoding: try readableJSON(Config()), as: UTF8.self)
        XCTAssertTrue(text.contains("\"focusWidth\": null") && text.contains("\"focusHeight\": null"), text)
        XCTAssertEqual(try JSONDecoder().decode(Config.self, from: readableJSON(c)), c)
        XCTAssertEqual(try JSONDecoder().decode(Config.self, from: readableJSON(Config())), Config())
        XCTAssertTrue(message(#"{"focusWidth":80}"#) { try JSONDecoder().decode(Config.self, from: $0) }.contains("null for automatic"))
    }

    func testFocusStyles() throws {
        var c = Config(); XCTAssertFalse(c.dimOtherWindows)
        XCTAssertTrue(message(#"{"dimAmount":40}"#) { try JSONDecoder().decode(Config.self, from: $0) }.contains("0.05 to 0.95"))
        c = try JSONDecoder().decode(Config.self, from: Data(#"{"focusStyle":"fullScreen"}"#.utf8))
        XCTAssertEqual(c.focusFrame(in: screen), layout(1).frames(in: screen, gap: 8)[1])
        XCTAssertEqual(try JSONDecoder().decode(Config.self, from: readableJSON(c)), c)
        XCTAssertTrue(message(#"{"focusStyle":"big"}"#) { try JSONDecoder().decode(Config.self, from: $0) }.contains("centered or fullScreen"))
    }

    func testMatchPrefersTitleThenApp() {
        func s(_ b: String, _ t: String) -> SavedWindow { .init(id: 1, bundleID: b, appName: b, title: t, frame: .zero) }
        let m = matchWindows([0: s("web", "Gone"), 1: s("web", "Docs"), 2: s("mail", "Inbox")],
                             to: [.init(id: 10, bundleID: "web", title: "Docs"), .init(id: 11, bundleID: "web", title: "News"),
                                  .init(id: 12, bundleID: "term", title: "Inbox")])
        XCTAssertEqual(m, [0: 11, 1: 10])
    }

    // MARK: Placements

    func testPlacementsLineUpWithTiles() {
        func f(_ p: Placement) -> CGRect { p.frame(for: CGRect(x: 100, y: 125, width: 600, height: 500), in: screen, gap: 8)! }
        let tiles = layout(1, 2).frames(in: screen, gap: 8)
        XCTAssertEqual(f(.leftHalf), tiles[1]); XCTAssertEqual(f(.rightHalf), tiles[2])
        XCTAssertEqual(f(.maximize), layout(1).frames(in: screen, gap: 8)[1])
        XCTAssertEqual(f(.bottomRight), layout(1, 2, 3, 4).frames(in: screen, gap: 8).values.max { $0.minX + $0.minY < $1.minX + $1.minY })
        XCTAssertEqual(f(.firstThird).maxX + 8, f(.centerThird).minX, accuracy: 1)
        XCTAssertEqual(f(.lastTwoThirds).maxX, f(.lastThird).maxX, accuracy: 1)
        XCTAssertEqual(f(.almostMaximize), CGRect(x: 80, y: 75, width: 1440, height: 900))
        XCTAssertEqual(f(.maximizeHeight), CGRect(x: 100, y: 33, width: 600, height: 984))
        XCTAssertEqual(f(.larger), CGRect(x: 85, y: 110, width: 630, height: 530))
        XCTAssertEqual(f(.smaller), CGRect(x: 115, y: 140, width: 570, height: 470))
        XCTAssertEqual(f(.center), CGRect(x: 500, y: 275, width: 600, height: 500))
        let odd = CGRect(x: 0, y: 31, width: 3440, height: 1409) // halves don't divide evenly here
        for p in Placement.allCases { if let r = p.frame(for: CGRect(x: 100, y: 100, width: 900, height: 600), in: odd, gap: 8) { XCTAssertTrue(odd.contains(r), "\(p)") } }
        XCTAssertEqual(Placement.bottomHalf.frame(for: screen, in: odd, gap: 8)!.maxY, 1432)
        XCTAssertNil(Placement.restore.frame(for: screen, in: screen, gap: 8))
        XCTAssertEqual(Placement.larger.frame(for: screen, in: screen, gap: 8), screen)
        let small = CGRect(x: 0, y: 25, width: 200, height: 100)
        XCTAssertEqual(Placement.smaller.frame(for: small, in: screen, gap: 8), small)
        let tall = CGRect(x: 0, y: 0, width: 600, height: 900)
        XCTAssertEqual(Placement.firstThird.frame(for: small, in: tall, gap: 0), CGRect(x: 0, y: 0, width: 600, height: 300))
    }

    func testRectangleShortcuts() throws {
        let symbols = Placement.allCases.map { "\($0.title) \(Shortcuts().placements[$0]?.symbols.joined() ?? "none")" }
        XCTAssertEqual(symbols, ["Left Half ⌥⌘←", "Right Half ⌥⌘→", "Center Half none", "Top Half ⌥⌘↑", "Bottom Half ⌥⌘↓",
                                 "Top Left ⌃⌥U", "Top Right ⌃⌥I", "Bottom Left ⌃⌥J", "Bottom Right ⌃⌥K",
                                 "First Third ⌃⌥D", "Center Third ⌃⌥F", "Last Third ⌃⌥G", "First Two Thirds ⌃⌥E", "Last Two Thirds ⌃⌥T",
                                 "Maximize ⌥⌘↩", "Almost Maximize none", "Maximize Height ⌃⌥⇧↑", "Smaller ⌃⌥-", "Larger ⌃⌥=", "Center ⌃⌥C", "Restore ⌃⌥⌫"])
        let c = try JSONDecoder().decode(Config.self, from: Data(#"{"shortcuts":{"center":null,"centerHalf":"ctrl+alt+h"}}"#.utf8)).shortcuts
        XCTAssertNil(c.placements[.center]); XCTAssertEqual(c.placements[.centerHalf]?.text, "ctrl+alt+h"); XCTAssertNotNil(c.placements[.restore])
        XCTAssertTrue(message(#"{"shortcuts":{"center":"ctrl+alt+u"}}"#) { try JSONDecoder().decode(Config.self, from: $0) }.contains("two shortcuts"))
    }

    func testPowerKeysTellSidesApart() throws {
        let f = 3, left: UInt64 = 0x100008, right: UInt64 = 0x100010
        let focus = Shortcuts().focus
        XCTAssertEqual(Shortcuts().retile.symbols, ["Right ⌘", "T"])
        XCTAssertEqual(focus.text, "rightcmd+f"); XCTAssertEqual(focus.symbols, ["Right ⌘", "F"]); XCTAssertTrue(focus.hasSide)
        XCTAssertTrue(focus.matches(keyCode: f, flags: right | 0x100)); XCTAssertFalse(focus.matches(keyCode: f, flags: left))
        XCTAssertFalse(focus.matches(keyCode: f, flags: left | right)); XCTAssertFalse(focus.matches(keyCode: f, flags: right | 0x20002))
        XCTAssertFalse(focus.matches(keyCode: 5, flags: right)); XCTAssertFalse(focus.matches(keyCode: f, flags: 0))
        XCTAssertTrue(Shortcut("rightoption+f")!.matches(keyCode: f, flags: 0x80040)); XCTAssertFalse(Shortcut("leftalt+f")!.matches(keyCode: f, flags: 0x80040))
        XCTAssertEqual(Shortcut("Right Cmd+f"), nil)
        func m(_ s: String) -> String { message(s) { try JSONDecoder().decode(Config.self, from: $0) } }
        XCTAssertTrue(m(#"{"shortcuts":{"focus":"rightcmd+f","center":"cmd+f"}}"#).contains("two shortcuts"))
        XCTAssertEqual(m(#"{"shortcuts":{"focus":"rightcmd+f","center":"leftcmd+f"}}"#), "accepted")
    }

    // MARK: Files

    func window(_ id: Int, _ x: Double = 0) -> SavedWindow {
        .init(id: id, bundleID: "app\(id)", appName: "App", title: "A \"b\" / c", frame: CGRect(x: x, y: 0, width: 0.25, height: 1))
    }

    func message(_ json: String, _ decode: (Data) throws -> Any) -> String {
        do { _ = try decode(Data(json.utf8)); return "accepted" } catch { return FileError.describe(error) }
    }

    func testWorkspaceRoundTripsAndReadsWell() throws {
        let frame = CGRect(x: 137, y: 211, width: 701, height: 333)
        var one = window(7); one.frame = frame.relative(to: screen)
        let w = Workspace(name: "Work", displays: [.init(displayID: "A", windows: [one, window(2), window(3)], tree: .split(.leaf(7), .split(.leaf(2), .leaf(3))))])
        let data = try readableJSON([w]), text = String(decoding: data, as: UTF8.self)
        let back = try decodeWorkspaces(data)
        XCTAssertEqual(back[0].displays[0].tree, w.displays[0].tree)
        XCTAssertEqual(back[0].displays[0].windows[1], w.displays[0].windows[1])
        XCTAssertEqual(back[0].displays[0].windows[0].frame.absolute(in: screen), frame)
        XCTAssertTrue(text.contains("\"tree\": [7, [2, 3]]"), text)
        XCTAssertTrue(text.contains("{ \"x\": 0, \"y\": 0, \"width\": 0.25, \"height\": 1 }"), text)
    }

    func testMinimalWorkspaceIsEnough() throws {
        let w = try decodeWorkspaces(Data(#"[{"name":"Mail","displays":[{"windows":[{"bundleID":"com.apple.mail","frame":{"x":0,"y":0,"width":1,"height":1}}]}]}]"#.utf8))
        XCTAssertEqual(w[0].displays[0].windows[0].id, 1)
        XCTAssertNil(w[0].displays[0].tree)
    }

    func testWorkspaceMistakesAreExplained() {
        let win = #"{"id":1,"bundleID":"a","frame":{"x":0,"y":0,"width":1,"height":1}}"#
        func one(_ tree: String, _ windows: String) -> String { message(#"[{"name":"W","displays":[{"tree":\#(tree),"windows":[\#(windows)]}]}]"#, decodeWorkspaces) }
        XCTAssertEqual(one("1", win), "accepted")
        XCTAssertEqual(one("[1]", win), "Each split in a tree needs exactly two parts, like [1, [2, 3]]. This one has 1.")
        XCTAssertEqual(one("[1,9]", win), "The tree uses window 9, which isn't in \"windows\".")
        XCTAssertEqual(one("[1,1]", win), "Window 1 is in the tree twice.")
        XCTAssertEqual(one("1", win + "," + win), "Two windows share the id 1. Each needs its own.")
        XCTAssertTrue(one("1", win.replacingOccurrences(of: #""width":1"#, with: #""width":800"#)).contains("fractions"))
        XCTAssertEqual(one("1", #"{"id":1,"bundleID":"a"}"#), "\"frame\" is missing at [0].displays[0].windows[0].")
        XCTAssertTrue(message(#"[{"name":"a","displays":[]},{"name":"A","displays":[]}]"#, decodeWorkspaces).contains("Names must be different"))
        XCTAssertTrue(message("[\n{\"name\" 1}]", decodeWorkspaces).contains("line 2"), message("[\n{\"name\" 1}]", decodeWorkspaces))
    }

    func testConfigDefaultsAndMistakes() throws {
        func config(_ s: String) throws -> Config { try JSONDecoder().decode(Config.self, from: Data(s.utf8)) }
        XCTAssertEqual(try config("{}"), Config())
        XCTAssertEqual(try config(String(decoding: readableJSON(Config()), as: UTF8.self)), Config())
        let c = try config(#"{"gap":0,"shortcuts":{"retile":"Option + Space"}}"#)
        XCTAssertEqual(c.gap, 0); XCTAssertEqual(c.shortcuts.retile.symbols, ["⌥", "Space"]); XCTAssertEqual(c.shortcuts.focus, Shortcuts().focus)
        XCTAssertEqual(Shortcuts().workspace(3).symbols.joined(), "⌃⌥⌘3")
        func m(_ s: String) -> String { message(s) { try JSONDecoder().decode(Config.self, from: $0) } }
        XCTAssertTrue(m(#"{"gaps":4}"#).hasPrefix("\"gaps\" isn't a setting here"))
        XCTAssertTrue(m(#"{"gap":"4"}"#).contains("Expected a number at gap"), m(#"{"gap":"4"}"#))
        XCTAssertTrue(m(#"{"focusHeight":80}"#).contains("0.2 to 1"))
        XCTAssertTrue(m(#"{"shortcuts":{"focus":"t"}}"#).contains("isn't a shortcut"))
        XCTAssertTrue(m(#"{"shortcuts":{"focus":"cmd+ctrl+option+s"}}"#).contains("two shortcuts"))
    }

    func testLayoutEditsAreFoundByComparison() throws {
        let old = CurrentLayout(focus: nil, displays: [.init(displayID: "A", windows: [window(1), window(2, 0.5)], tree: .split(.leaf(1), .leaf(2)))])
        XCTAssertTrue(try old.edit(from: old).isEmpty)
        var new = old
        new.focus = 2; new.displays[0].tree = .split(.leaf(2), .leaf(1)); new.displays[0].windows[1].frame.origin.x = 0.6
        let edit = try new.edit(from: old)
        XCTAssertEqual(edit.focus, .some(2)); XCTAssertEqual(edit.trees["A"]?.ids, [2, 1]); XCTAssertEqual(Array(edit.moves.keys), [2])
        XCTAssertEqual(try old.edit(from: new).focus, .some(nil))
        new.displays[0].windows.append(window(9))
        XCTAssertThrowsError(try new.edit(from: old))
    }
}
