import EmuCore
import XCTest
@testable import ElvinEmulator

final class UnitTests: XCTestCase {
    private var testRom: Data { try! Data(contentsOf: Bundle.main.url(forResource: "testrom", withExtension: "gba")!) }

    private func put(_ name: String, code: String = "TEST") -> Game {
        Folders.make()
        var d = testRom
        d.replaceSubrange(0xAC..<0xB0, with: Array(code.utf8))
        let g = Game(file: name)
        try! d.write(to: g.url)
        try? FileManager.default.removeItem(at: g.stateFolder)
        try? FileManager.default.removeItem(at: g.cheatURL)
        return g
    }

    func testTitles() {
        XCTAssertEqual(Game(file: "Pokemon_ FireRed Version (USA) [!].zip").title, "Pokemon: FireRed Version")
        XCTAssertEqual(Game(file: "Legend of Zelda, The - The Minish Cap (USA).gba").title, "The Legend of Zelda - The Minish Cap")
        XCTAssertEqual(Game(file: "Legend of Zelda, The_ The Minish Cap.zip").title, "The Legend of Zelda: The Minish Cap")
        XCTAssertEqual(Game(file: "(E).gba").title, "(E)")
    }

    /// No two buttons may overlap, and everything must be on screen, on every iPhone and iPad size.
    func testPadFitsEveryScreen() {
        let phones: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(375, 667, 20, 0), (375, 812, 50, 34), (390, 844, 47, 34), (393, 852, 59, 34), (402, 874, 62, 34), (420, 912, 68, 34), (430, 932, 59, 34), (440, 956, 62, 34), (744, 1133, 24, 20), (1024, 1366, 24, 20)]
        for (w, h, top, bottom) in phones {
            for gba in [true, false] {
                for wide in [false, true] {
                    let size = wide ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
                    let side = top > 40 ? top : 0
                    let insets = wide ? UIEdgeInsets(top: 0, left: side, bottom: bottom > 0 ? 21 : 0, right: side) : UIEdgeInsets(top: top, left: 0, bottom: bottom, right: 0)
                    let l = PadLayout(size: size, insets: insets, isGBA: gba)
                    let what = "\(size) gba=\(gba)"
                    let ks = Array(l.keys)
                    XCTAssertEqual(ks.count, gba ? 9 : 7, what)
                    for (i, a) in ks.enumerated() {
                        XCTAssertTrue(CGRect(origin: .zero, size: size).contains(a.value), "\(a.key) off screen \(what)")
                        for b in ks[(i + 1)...] {
                            if Set([a.key, b.key]) == [.a, .b] { XCTAssertGreaterThan(hypot(a.value.midX - b.value.midX, a.value.midY - b.value.midY), a.value.width, what) }
                            else { XCTAssertFalse(a.value.intersects(b.value), "\(a.key) \(a.value) over \(b.key) \(b.value) \(what)") }
                        }
                        if !wide { XCTAssertFalse(a.value.intersects(l.screen), "\(a.key) over picture \(what)") }
                    }
                    XCTAssertEqual(l.screen.width / l.screen.height, gba ? 1.5 : 160 / 144, accuracy: 0.02, what)
                }
            }
        }
    }

    func testAccentColourIsSolid() {
        var a: CGFloat = 0, r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        UIColor(named: "AccentColor")!.getRed(&r, green: &g, blue: &b, alpha: &a)
        XCTAssertEqual(a, 1, accuracy: 0.01); XCTAssertEqual(r, 0.843, accuracy: 0.02)
    }

    func testDSPadFitsEveryScreen() {
        let phones: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(320, 568, 20, 0), (375, 667, 20, 0), (375, 812, 50, 34), (390, 844, 47, 34), (393, 852, 59, 34), (402, 874, 62, 34), (420, 912, 68, 34), (430, 932, 59, 34), (440, 956, 62, 34), (744, 1133, 24, 20), (1024, 1366, 24, 20)]
        for (w, h, top, bottom) in phones {
            for wide in [false, true] {
                for mode in 0...2 {
                    let size = wide ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
                    let side = top > 40 ? top : 0
                    let insets = wide ? UIEdgeInsets(top: 0, left: side, bottom: bottom > 0 ? 21 : 0, right: side) : UIEdgeInsets(top: top, left: 0, bottom: bottom, right: 0)
                    let l = PadLayout(dsSize: size, insets: insets, mode: mode)
                    let what = "DS \(size) mode=\(mode)", all = CGRect(origin: .zero, size: size).insetBy(dx: -0.01, dy: -0.01)
                    let ks = Array(l.keys)
                    XCTAssertEqual(ks.count, 12, what)
                    for (i, a) in ks.enumerated() {
                        XCTAssertTrue(all.contains(a.value), "\(a.key) \(a.value) off screen \(what)")
                        for b in ks[(i + 1)...] {
                            if [a.key, b.key].allSatisfy({ [.a, .b, .x, .y].contains($0) }) { XCTAssertGreaterThan(hypot(a.value.midX - b.value.midX, a.value.midY - b.value.midY), a.value.width, what) }
                            else { XCTAssertFalse(a.value.intersects(b.value), "\(a.key) \(a.value) over \(b.key) \(b.value) \(what)") }
                        }
                        if !wide { for s in l.screens { XCTAssertFalse(a.value.intersects(s), "\(a.key) \(a.value) over a screen \(s) \(what)") } }
                    }
                    XCTAssertEqual(l.screens.count, 2)
                    for s in l.screens { XCTAssertTrue(all.contains(s), "\(s) \(what)"); XCTAssertEqual(s.width / s.height, 4.0 / 3, accuracy: 0.01, what); XCTAssertGreaterThan(s.width, wide ? 150 : 110, what) }
                    XCTAssertFalse(l.screens[0].insetBy(dx: 0.01, dy: 0.01).intersects(l.screens[1].insetBy(dx: 0.01, dy: 0.01)), what)
                    if mode == 1 { XCTAssertGreaterThanOrEqual(l.lower!.width, l.screen.width, what) }
                    let mid = l.stylus(CGPoint(x: l.lower!.midX, y: l.lower!.midY))!, out = l.stylus(CGPoint(x: -500, y: 5000))!
                    XCTAssertEqual(mid.x, 0.5, accuracy: 0.01); XCTAssertEqual(mid.y, 0.5, accuracy: 0.01); XCTAssertEqual(out.x, 0); XCTAssertLessThan(out.y, 1)
                }
            }
        }
    }

    func testDirections() {
        let r = CGRect(x: 0, y: 0, width: 100, height: 100)
        XCTAssertEqual(PadLayout.direction(CGPoint(x: 90, y: 50), in: r), EMU_RIGHT)
        XCTAssertEqual(PadLayout.direction(CGPoint(x: 10, y: 50), in: r), EMU_LEFT)
        XCTAssertEqual(PadLayout.direction(CGPoint(x: 50, y: 5), in: r), EMU_UP)
        XCTAssertEqual(PadLayout.direction(CGPoint(x: 50, y: 95), in: r), EMU_DOWN)
        XCTAssertEqual(PadLayout.direction(CGPoint(x: 15, y: 15), in: r), EMU_LEFT | EMU_UP)
        XCTAssertEqual(PadLayout.direction(CGPoint(x: 51, y: 51), in: r), 0)
        // A thumb pushing down while leaning left still means down
        XCTAssertEqual(PadLayout.direction(CGPoint(x: 32, y: 90), in: r), EMU_DOWN)
        XCTAssertEqual(PadLayout.direction(CGPoint(x: 15, y: 90), in: r, fourWay: true), EMU_DOWN)
        // Four ways only ever gives one direction, and holding one resists flickering to the next
        for a in stride(from: 0.0, to: 360, by: 1) {
            let p = CGPoint(x: 50 + 40 * cos(a * .pi / 180), y: 50 + 40 * sin(a * .pi / 180))
            XCTAssertEqual(PadLayout.direction(p, in: r, fourWay: true).nonzeroBitCount, 1)
            XCTAssertTrue((1...2).contains(PadLayout.direction(p, in: r).nonzeroBitCount))
        }
        let edge = CGPoint(x: 50 - 40 * cos(0.733), y: 50 + 40 * sin(0.733))   // 42 degrees below left
        XCTAssertEqual(PadLayout.direction(edge, in: r, fourWay: true), EMU_LEFT); XCTAssertEqual(PadLayout.direction(edge, in: r, fourWay: true, was: EMU_DOWN), EMU_DOWN)
    }

    func testLinkedPadFitsEveryScreen() {
        for (w, h, top, bottom) in [(320, 568, 20, 0), (375, 667, 20, 0), (390, 844, 47, 34), (402, 874, 62, 34), (440, 956, 62, 34), (820, 1180, 24, 20)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            for wide in [false, true] { for gba in [false, true] {
                let size = wide ? CGSize(width: h, height: w) : CGSize(width: w, height: h), side = top > 40 ? top : 0
                let l = PadLayout(dsSize: size, insets: wide ? UIEdgeInsets(top: 0, left: side, bottom: bottom > 0 ? 21 : 0, right: side) : UIEdgeInsets(top: top, left: 0, bottom: bottom, right: 0), mode: 0, pair: gba ? 2 / 3 : 0.9, shoulders: gba)
                let all = CGRect(origin: .zero, size: size).insetBy(dx: -0.01, dy: -0.01), ks = Array(l.keys), what = "\(size) \(gba)"
                XCTAssertEqual(ks.count, gba ? 10 : 8, what); XCTAssertEqual(l.screens.count, 2)
                for (i, a) in ks.enumerated() {
                    XCTAssertTrue(all.contains(a.value), "\(a.key) \(what)")
                    for b in ks[(i + 1)...] where Set([a.key, b.key]) != [.a, .b] { XCTAssertFalse(a.value.intersects(b.value), "\(a.key) over \(b.key) \(what)") }
                    if !wide { for s in l.screens { XCTAssertFalse(a.value.intersects(s), "\(a.key) over a picture \(what)") } }
                }
                for s in l.screens { XCTAssertTrue(all.contains(s), what); XCTAssertEqual(s.height / s.width, gba ? 2 / 3 : 0.9, accuracy: 0.01) }
            } }
        }
    }

    func testSavesBackUpAndRestore() throws {
        let g = put("Vault é Test.gba"), old = Data(repeating: 7, count: 32768), new = Data((0..<32768).map { UInt8(truncatingIfNeeded: $0 / 3) })
        try? FileManager.default.removeItem(at: Vault.folder.appendingPathComponent(g.base)); try? FileManager.default.removeItem(at: g.saveURL)
        XCTAssertThrowsError(try Vault.export(g)) { XCTAssertEqual($0 as? Vault.Problem, Vault.Problem.none) }
        try old.write(to: g.saveURL); try StateSlot.auto(g).write(Data("state".utf8), nil); try StateSlot(game: g, name: "1").write(Data("one".utf8), nil)
        let sav = try Vault.export(g); XCTAssertEqual(try Data(contentsOf: sav), old); XCTAssertEqual(sav.lastPathComponent, g.base + ".sav")
        let zip = try Data(contentsOf: Vault.exportAll(g)), names = try Zip.read(zip).map(\.name)
        XCTAssertEqual(Set(names), ["Saves/\(g.base).sav", "States/\(g.base)/auto.state", "States/\(g.base)/1.state"])
        // Restoring keeps the old save, and forgets the old place in the game so it can't bring the old save back
        try Vault.restore(new, name: "x.sav", to: g); XCTAssertEqual(try Data(contentsOf: g.saveURL), new); XCTAssertFalse(StateSlot.auto(g).exists); XCTAssertEqual(Vault.kept(g).count, 1)
        try Vault.goBack(g, to: Vault.kept(g)[0]); XCTAssertEqual(try Data(contentsOf: g.saveURL), old); XCTAssertTrue(StateSlot.auto(g).exists)
        try Vault.restore(new, name: "x.sav", to: g); try Vault.restore(zip, name: "b.zip", to: g); XCTAssertEqual(try Data(contentsOf: g.saveURL), old)
        try new.write(to: g.saveURL); XCTAssertEqual(try Vault.restoreAll(zip), 1); XCTAssertEqual(try Data(contentsOf: g.saveURL), old); XCTAssertEqual(try Data(contentsOf: StateSlot(game: g, name: "1").url), Data("one".utf8))
        for bad in [testRom, Data("<!DOCTYPE html>".utf8) + Data(count: 900), Data(count: 10)] { XCTAssertThrowsError(try Vault.restore(bad, name: "x", to: g)) { XCTAssertEqual($0 as? Vault.Problem, .notASave) } }
        XCTAssertThrowsError(try Zip.read(zip.prefix(60))); XCTAssertThrowsError(try Vault.restoreAll(Zip.write([.init(name: "../evil.sav", data: Data(count: 9))])))
        var hurt = zip; hurt[60] ^= 1; XCTAssertThrowsError(try Zip.read(hurt))
        XCTAssertEqual(try Vault.plain(old + Data(count: 106) + Data("|-DESMUME SAVE-|".utf8)), old)
        XCTAssertEqual(try Data(contentsOf: g.saveURL), old); try? FileManager.default.removeItem(at: g.url)
    }

    private func putLink(_ name: String) throws -> (Game, Rom) {
        Folders.make()
        let g = Game(file: name)
        try Data(contentsOf: Bundle.main.url(forResource: "linktest", withExtension: "gba")!).write(to: g.url)
        for u in [g.saveURL, g.stateFolder] { try? FileManager.default.removeItem(at: u) }
        return (g, try Rom.load(g))
    }
    func testTwoGamesOnThisPhone() throws {
        let (a, ra) = try putLink("Link A.gba"), (b, rb) = try putLink("Link B.gba")
        let e = try XCTUnwrap(Emulator(a, ra, with: b, rb)); XCTAssertTrue(e.isPair && e.isGBA)
        var size = CGSize.zero; e.onFrame = { size = CGSize(width: $0.width, height: $0.height) }
        e.play(); let done = expectation(description: "played"); DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { e.chosen = 1; e.setKeys(EMU_A) }; DispatchQueue.main.asyncAfter(deadline: .now() + 3) { done.fulfill() }; wait(for: [done], timeout: 9)
        e.pause(); e.close(); XCTAssertEqual(size, CGSize(width: 240, height: 320))
        // Only the second game saved, and both know where they'd got to
        XCTAssertNotEqual(try Data(contentsOf: b.saveURL)[0], 0xFF); XCTAssertFalse(Vault.hasSave(a)); XCTAssertTrue(StateSlot.auto(a).exists && StateSlot.auto(b).exists)
        for g in [a, b] { try? FileManager.default.removeItem(at: g.url) }
    }
    /// The bank: every way in and out, on real files.
    @MainActor func testBank() throws {
        try? FileManager.default.removeItem(at: PokeBank.folder)
        func seed(_ k: String, _ name: String) throws -> Game { let g = Game(file: name); try FileManager.default.createDirectory(at: Folders.saves, withIntermediateDirectories: true); try Data("x".utf8).write(to: g.url); try? FileManager.default.removeItem(at: g.saveURL); try FileManager.default.copyItem(at: Bundle.main.url(forResource: "practice-" + k, withExtension: "sav")!, to: g.saveURL); return g }
        let e = try seed("e", "Bank E.gba"), c = try seed("c", "Bank C.gbc"), y = try seed("y", "Bank Y.gb"), junk = Game(file: "Bank Junk.gba"); try Data("x".utf8).write(to: junk.url); try Data(repeating: 7, count: 131072).write(to: junk.saveURL)
        defer { for g in [e, c, y, junk] { try? FileManager.default.removeItem(at: g.url); try? FileManager.default.removeItem(at: g.saveURL); try? FileManager.default.removeItem(at: Vault.folder.appendingPathComponent(g.base)) }; try? FileManager.default.removeItem(at: PokeBank.folder) }
        let b = PokeBank(); func at(_ g: Game?) -> PokeBank.Place { b.places.first { $0.game == g }! }
        XCTAssertTrue(b.others.contains { $0.game == junk }); XCTAssertEqual(at(e).trainer, "Sam"); XCTAssertEqual(at(c).gen, 2)
        func find(_ n: String, _ g: Game?) -> (Mon, Int, Int)? { let p = at(g); for x in (p.isBank ? 0 : -1)..<min(p.boxes, 4) { for (i, m) in b.mons(p, box: x).enumerated() { if let m, m.name == n { return (m, x, i) } } }; return nil }
        // Crystal to the bank, evolve there, on to Emerald
        try StateSlot.auto(c).write(Data("old".utf8), nil)
        var (m, x, i) = find("Kadabra", c)!; try b.move(m, from: at(c), box: x, slot: i, to: at(nil)); XCTAssertNil(find("Kadabra", c)); XCTAssertFalse(StateSlot.auto(c).exists); XCTAssertFalse(Vault.kept(c).isEmpty)
        (m, x, i) = find("Kadabra", nil)!; XCTAssertEqual(m.evolves, "Alakazam"); try b.evolve(m, in: at(nil), box: x, slot: i)
        (m, x, i) = find("Alakazam", nil)!; XCTAssertThrowsError(try b.plan(m, to: Self.fake(at(e), 11))); XCTAssertFalse(try b.plan(m, to: at(e)).notes.isEmpty); try b.move(m, from: at(nil), box: x, slot: i, to: at(e)); XCTAssertEqual(b.count, 0)
        (m, x, i) = find("Alakazam", e)!; XCTAssertEqual(m.gen, 3); XCTAssertEqual(m.level, 29); XCTAssertEqual(m.trainer, "Sam"); XCTAssertFalse(m.nature.isEmpty)
        // and all the way back down to Yellow
        try b.move(m, from: at(e), box: x, slot: i, to: at(c)); (m, x, i) = find("Alakazam", c)!; try b.move(m, from: at(c), box: x, slot: i, to: at(y)); XCTAssertEqual(find("Alakazam", y)!.0.level, 29)
        (m, x, i) = find("Togepi", c)!; XCTAssertThrowsError(try b.plan(m, to: at(y)))
        // The bank survives being reopened, and refuses rubbish
        (m, x, i) = find("Latios", e)!; try b.move(m, from: at(e), box: x, slot: i, to: at(nil)); XCTAssertEqual(PokeBank().count, 1); XCTAssertThrowsError(try b.add(file: Data("no".utf8))); XCTAssertThrowsError(try b.add(file: Data()))
        XCTAssertEqual(b.ticket(3, at(e)), 1); try b.give(3, at(e)); XCTAssertEqual(b.ticket(3, at(e)), 2); XCTAssertEqual(b.ticket(3, at(c)), 0)
        // Never the last one that can battle
        let (p1, _, _) = find("Pikachu", y)!; try b.move(p1, from: at(y), box: -1, slot: 0, to: at(nil)); let (p2, _, _) = find("Squirtle", y)!; XCTAssertThrowsError(try b.move(p2, from: at(y), box: -1, slot: 0, to: at(nil))); XCTAssertNotNil(find("Squirtle", y))
        let zip = try Data(contentsOf: Vault.exportAll(nil)); try b.release(box: 0, slot: 0); XCTAssertEqual(b.count, 1); _ = try Vault.restoreAll(zip); b.load(); XCTAssertEqual(b.count, 2)
        let t = PokeBank(practice: true); XCTAssertEqual(t.places.count, 6)
        // Picked up together, put down together, sorted, named, and the names come back from a backup
        func bag(_ k: PokeBank, _ p: PokeBank.Place) -> [PokeBank.Carry] { (0..<p.boxes).flatMap { x in k.mons(p, box: x).enumerated().compactMap { i, m in m.map { .init(mon: $0, box: x, slot: i) } } } }
        func data(_ l: [PokeBank.Carry]) -> [String] { l.map { $0.mon.data.base64EncodedString() }.sorted() }
        let plat = try XCTUnwrap(t.places.first { $0.id == "pt" }), store = try XCTUnwrap(t.places.first { $0.isBank }), lot = bag(t, plat); XCTAssertGreaterThan(lot.count, 2)
        XCTAssertEqual(try t.arrange(lot, from: plat, to: store, box: 2, slot: 28), lot.count); XCTAssertTrue(bag(t, plat).isEmpty); XCTAssertNotNil(t.mons(store, box: 3)[0]); XCTAssertNil(t.mons(store, box: 2)[27])
        XCTAssertThrowsError(try t.arrange(lot, from: plat, to: store, box: 0)); try t.sort(store, box: nil, by: .number); let order = bag(t, store); XCTAssertEqual(data(order), data(lot)); XCTAssertEqual(order.map(\.mon.species), order.map(\.mon.species).sorted()); XCTAssertEqual(t.counts(store)[0], lot.count)
        try t.arrange(order, from: store, to: plat, box: 1); XCTAssertEqual(data(bag(t, plat)), data(lot)); XCTAssertEqual(t.count, 0); t.startAgain()
        try b.rename(4, " Shinies "); XCTAssertEqual(b.boxName(at(nil), 4), "Shinies"); let called = try Data(contentsOf: Vault.exportAll(nil)); try b.rename(4, ""); XCTAssertEqual(b.boxName(at(nil), 4), "Box 5"); _ = try Vault.restoreAll(called); b.load(); XCTAssertEqual(b.boxName(at(nil), 4), "Shinies")
        // A loose save gets its own place, and Crystal can have the GS Ball
        let raw = try Data(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "practice-c", withExtension: "sav"))), loose = try XCTUnwrap(b.keep(save: raw, name: "Events.sav")); XCTAssertEqual(loose.title, "Events"); XCTAssertTrue(loose.loose)
        XCTAssertNil(try b.keep(save: Data(count: 32768), name: "x.sav")); XCTAssertEqual(b.ticket(4, loose), 1); try b.give(4, loose); XCTAssertEqual(b.ticket(4, loose), 2); XCTAssertEqual(b.ticket(4, at(e)), 0)
        let all = try Data(contentsOf: Vault.exportAll(nil)); b.remove(loose); XCTAssertFalse(b.places.contains(loose)); _ = try Vault.restoreAll(all); b.load(); XCTAssertTrue(b.places.contains(loose)); XCTAssertEqual(b.ticket(4, loose), 2)
        // Mystery Gift: a made-up Platinum card that gives an item, in, seen, full, and out again
        XCTAssertGreaterThan(GameEvent.all.count, 250); let pt = try XCTUnwrap(PokeBank(practice: true).places.first { $0.id == "pt" }), w = PokeBank(practice: true)
        func card(_ id: Int) -> Data { var d = Data(count: 0x358); d[0] = 3; d[4] = 1; d[0x104] = 0x2B; d[0x105] = 1; d[0x106] = 255; d[0x107] = 255; d[0x14D] = 0x10; d[0x150] = UInt8(id); d[0x152] = 13; return d }
        for i in 1...3 { try w.gift(card(i), to: pt); XCTAssertEqual(w.gifts(pt).cards.count, i) }
        XCTAssertEqual(w.gifts(pt).room, 3); XCTAssertEqual(w.gifts(pt).cards.first?.title, "A"); XCTAssertTrue(w.gifts(pt).cards.allSatisfy(\.waiting)); XCTAssertThrowsError(try w.gift(card(4), to: pt)) { XCTAssertTrue($0.localizedDescription.contains("full")) }
        try w.removeGift(1, from: pt); XCTAssertEqual(w.gifts(pt).cards.map(\.id), [0, 2]); w.startAgain(); XCTAssertEqual(w.gifts(pt).cards.count, 0)
        XCTAssertTrue(GameEvent.all.contains { $0.name == "Member Card" && $0.fits(pt) && !$0.canBank })
        // The Pokédex: Garchomp's in Platinum, and Haunter becomes Gengar by trade
        XCTAssertEqual(DexPage.all.count, 649); XCTAssertEqual(DexPage.at(94).from, 93); XCTAssertEqual(DexPage.at(94).how, "Trade"); XCTAssertEqual(DexPage.at(445).types, ["Dragon", "Ground"]); XCTAssertEqual(DexPage.at(133).to.count, 7)
        XCTAssertEqual(t.yours[445]?.map(\.place.id), ["pt", "b2w2"]); XCTAssertTrue(t.has(445)); XCTAssertFalse(t.has(150)); XCTAssertGreaterThan(t.dexCount, 20)
    }
    /// The pictures are where the app looks for them. Nothing's kept.
    func testPictures() async throws {
        for n in ["1.png", "649.png", "shiny/445.png"] { let (d, r) = try await URLSession.shared.data(from: XCTUnwrap(URL(string: Sprites.base + n))); XCTAssertEqual((r as? HTTPURLResponse)?.statusCode, 200); XCTAssertNotNil(UIImage(data: d)) }
    }
    private static func fake(_ p: PokeBank.Place, _ kind: Int) -> PokeBank.Place { .init(id: "x", title: "x", url: p.url, game: nil, kind: kind, boxes: 1, slots: 30, party: 0, trainer: "", current: 0) }
    /// An invite, end to end, on one machine.
    @MainActor func testInvites() async throws {
        let (a, ra) = try putLink("Far A.gba"), (b, rb) = try putLink("Far B.gba")
        LinkSession.myName = "James"
        let host = LinkSession(game: a, rom: ra), guest = LinkSession(game: b, rom: rb)
        func until(_ s: Double, _ f: () -> Bool) async { let t = Date(); while !f(), Date().timeIntervalSince(t) < s { try? await Task.sleep(nanoseconds: 20_000_000) } }
        host.startInviting(); await until(20) { host.link != nil }
        let l = try XCTUnwrap(host.link); print("LINK invite \(l) doors \(host.doors)")
        let n = try XCTUnwrap(FarWire.read("Hi! " + l)); XCTAssertEqual(n.name, "James"); XCTAssertEqual(n.system, "GBA"); XCTAssertFalse(n.reply); XCTAssertNil(FarWire.read("hello")); XCTAssertNotNil(URL(string: l))
        XCTAssertFalse(host.reply("hello")); XCTAssertNotNil(host.trouble); XCTAssertFalse(host.reply(l)); guest.join(invite: "nothing"); XCTAssertNotNil(guest.trouble)
        guest.join(invite: "Hi! " + l)
        await until(20) { if case .asked = host.phase { return true }; return false }
        guard case .asked = host.phase else { return XCTFail("never met: \(host.phase) \(guest.phase)") }
        host.accept(); await until(15) { host.ready && guest.ready }; XCTAssertTrue(host.ready && guest.ready, "\(host.phase) \(guest.phase)")
        let x = try XCTUnwrap(Emulator(game: a, net: host.box!)), y = try XCTUnwrap(Emulator(game: b, net: guest.box!))
        var nx = 0, ny = 0, why: Int?; x.onFrame = { _ in nx += 1 }; y.onFrame = { _ in ny += 1 }; y.onLinkEnd = { why = $0 }
        x.play(); y.play(); try await Task.sleep(nanoseconds: 3_000_000_000); XCTAssertGreaterThan(nx, 60); XCTAssertGreaterThan(ny, 60)
        x.pause(); x.close(); host.finish(nil); await until(5) { why != nil }; XCTAssertEqual(why, EMU_NET_LEFT); y.pause(); y.close(); guest.finish(nil)
        try await Task.sleep(nanoseconds: 1_500_000_000); for g in [a, b] { try? FileManager.default.removeItem(at: g.url) }
    }
    /// Two whole sessions over a real network connection, on one machine.
    @MainActor func testTwoPhones() async throws {
        let (a, ra) = try putLink("Phone A.gba"), (b, rb) = try putLink("Phone B.gba")
        LinkSession.myName = "James"
        let host = LinkSession(game: a, rom: ra), guest = LinkSession(game: b, rom: rb)
        func until(_ s: Double, _ f: () -> Bool) async { let t = Date(); while !f(), Date().timeIntervalSince(t) < s { try? await Task.sleep(nanoseconds: 20_000_000) } }
        host.startHosting(blue: false); guest.startLooking(blue: false); try await Task.sleep(nanoseconds: 700_000_000)
        guest.join(address: "127.0.0.1")
        await until(10) { if case .asked = host.phase { return true }; return false }
        guard case .asked(let who, let title) = host.phase else { return XCTFail("never met: \(host.phase) \(guest.phase)") }
        XCTAssertEqual(who, "James"); XCTAssertEqual(title, "Phone B"); host.accept()
        await until(15) { host.ready && guest.ready }; XCTAssertTrue(host.ready && guest.ready, "\(host.phase) \(guest.phase)")
        let x = try XCTUnwrap(Emulator(game: a, net: host.box!)), y = try XCTUnwrap(Emulator(game: b, net: guest.box!))
        var nx = 0, ny = 0, why: Int?; x.onFrame = { _ in nx += 1 }; y.onFrame = { _ in ny += 1 }; y.onLinkEnd = { why = $0 }
        x.play(); y.play(); try await Task.sleep(nanoseconds: 1_000_000_000); x.setKeys(EMU_A); try await Task.sleep(nanoseconds: 500_000_000); x.setKeys(0); try await Task.sleep(nanoseconds: 2_500_000_000)
        print("LINK frames \(nx) \(ny) ping \(host.box!.use { emu_net_ping($0) } ?? -1)"); XCTAssertGreaterThan(nx, 100); XCTAssertGreaterThan(ny, 100)
        XCTAssertTrue(Vault.hasSave(a), "saved while playing")
        x.pause(); x.close(); host.finish(nil); await until(5) { why != nil }; XCTAssertEqual(why, EMU_NET_LEFT); y.pause(); y.close(); guest.finish(nil)
        XCTAssertFalse(Vault.hasSave(b)); XCTAssertTrue(StateSlot.auto(a).exists && StateSlot.auto(b).exists)
        try await Task.sleep(nanoseconds: 1_000_000_000); for g in [a, b] { try? FileManager.default.removeItem(at: g.url) }
    }

    private func putDS(_ name: String, code: String = "TEST") -> Game {
        Folders.make()
        var d = try! Data(contentsOf: Bundle.main.url(forResource: "testrom", withExtension: "nds")!)
        d.replaceSubrange(0x0C..<0x10, with: Array(code.utf8))
        let g = Game(file: name)
        try! d.write(to: g.url)
        for u in [g.stateFolder, g.cheatURL, g.saveURL] { try? FileManager.default.removeItem(at: u) }
        return g
    }

    func testDSPlaysTouchesSavesAndLoads() throws {
        let g = putDS("DS Engine Test.nds"), rom = try Rom.load(g)
        XCTAssertTrue(rom.isDS); XCTAssertTrue(rom.data.isEmpty); XCTAssertEqual(rom.info["code"] as? String, "TEST")
        let e = try XCTUnwrap(Emulator(game: g, rom: rom, cheats: ""))
        var frames = 0, last: CGImage?
        e.onFrame = { frames += 1; last = $0 }
        func colour(_ y: Int) -> (UInt8, UInt8, UInt8) {
            let i = last!, d = i.dataProvider!.data! as Data, o = y * i.bytesPerRow + 9 * 4
            return (d[o], d[o + 1], d[o + 2])
        }
        e.play(); RunLoop.main.run(until: Date(timeIntervalSinceNow: 3))
        print("FRAMES DS in 3s:", frames, "speed", e.measured ?? -1)
        XCTAssertEqual(last?.width, 256); XCTAssertEqual(last?.height, 384); XCTAssertGreaterThan(frames, 60)
        XCTAssertGreaterThan(colour(300).2, 200); XCTAssertLessThan(colour(300).1, 50)
        e.touch(CGPoint(x: 0.5, y: 0.5)); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6)); XCTAssertGreaterThan(colour(300).1, 200, "touch turns it green")
        e.touch(nil); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6)); XCTAssertLessThan(colour(300).1, 50)
        e.setKeys(EMU_A); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4)); e.pause()
        XCTAssertGreaterThan(try Data(contentsOf: g.saveURL).count, 100)
        let slot = StateSlot(game: g, name: "1")
        try e.save(to: slot); XCTAssertTrue(e.load(from: slot)); XCTAssertEqual(slot.image?.cgImage?.height, 192)
        e.setSpeed(2); e.play(); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3)); e.reset(); e.close()
    }

    @MainActor func testDSCheats() async throws {
        let g = putDS("DS Cheat Test.nds", code: "CPUE")
        let list = CheatList(game: g, rom: try Rom.load(g))
        await list.findMatch()
        let m = try XCTUnwrap(list.match)
        XCTAssertGreaterThan(m.cheats.count, 1500); XCTAssertTrue(m.note.isEmpty)
        let walk = try XCTUnwrap(m.cheats.first { $0.n == "Walk Through Walls" }); XCTAssertEqual(walk.d, "Press R+B or L+B")
        list.toggle(walk)
        XCTAssertTrue(list.take(CheatEngine.shared.addOwn(list.sets, name: "Mine", code: "02000000 00000001", sys: "NDS")))
        XCTAssertFalse(list.take(CheatEngine.shared.addOwn(list.sets, name: "Bad", code: "02000000", sys: "NDS")))
        XCTAssertEqual(CheatList(game: g, rom: list.rom).sets.map(\.n).sorted(), ["Mine", "Walk Through Walls"])
    }

    @MainActor func testCodesFromTheWeb() throws {
        let g = putDS("Web Codes.nds"), list = CheatList(game: g, rom: try Rom.load(g))
        let f = CheatEngine.shared.find("<h3>Walk Through Walls:</h3><p>94000130 FCFF0000<br>12060C20 00002000</p><p>Call 0800 123456</p>", sys: "NDS")
        XCTAssertEqual(f.map(\.n), ["Walk Through Walls"]); XCTAssertEqual(f.first?.l.count, 2)
        XCTAssertTrue(list.take(CheatEngine.shared.addFound(list.sets, f, sys: "NDS"))); XCTAssertEqual(list.sets.first?.on, false)
        XCTAssertEqual(CheatEngine.shared.fileLink("github.com/a/b/blob/m/c.txt")?.absoluteString, "https://raw.githubusercontent.com/a/b/m/c.txt")
        XCTAssertNotNil(CheatEngine.shared.searchLink("Pokémon Platinum", sys: "NDS"))
    }

    /// An R4's cheat file, made here with one folder and one cheat in it.
    func testR4File() throws {
        let g = putDS("R4 Codes.nds"); var head = [UInt8](repeating: 0, count: 512); XCTAssertEqual(emu_identify(g.url.path, &head), 3)
        func w(_ v: UInt32) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
        func made(_ id: UInt32) -> Data {
            var d = Data("R4 CheatCode".utf8); d.append(Data(count: 0x4C - d.count)); d.append(w(0x594153D5)); d.append(Data(count: 0x100 - d.count))
            d.append(Data(head[12..<16])); d.append(w(id)); d.append(w(0x120)); d.append(w(0)); d.append(Data(count: 0x120 - d.count))
            d.append(Data("Gam\0".utf8)); d.append(w(2)); d.append(Data(count: 32)); d.append(w(0x1000_0001)); d.append(Data("Money\0\0\0".utf8)); d.append(w(5)); d.append(Data("Max\0L\0\0\0".utf8)); d.append(w(2)); d.append(w(0x0200_1234)); d.append(w(0x000F_423F))
            return d
        }
        let ok = made(cheat_pack_id(head)); XCTAssertTrue(R4Cheats.isOne(ok))
        let f = try R4Cheats.codes(ok, for: g); XCTAssertEqual(f.map(\.n), ["Money: Max (L)"]); XCTAssertEqual(f.first?.l, ["02001234 000F423F"])
        XCTAssertNotNil(CheatEngine.shared.addFound([], f, sys: "NDS").sets)
        XCTAssertThrowsError(try R4Cheats.codes(made(1), for: g)) { XCTAssertTrue($0.localizedDescription.contains("exact version")) }
        XCTAssertThrowsError(try R4Cheats.codes(ok.dropLast(9), for: g)); XCTAssertThrowsError(try R4Cheats.codes(Data(), for: g))
    }

    func testReleases() throws {
        let j = #"[{"assets":[{"id":7,"name":"Pokemon.Platinum.zip","size":9,"digest":"sha256:ab","updated_at":"2026-01-01T00:00:00Z","state":"uploaded"},{"id":8,"name":"notes.txt","size":1,"digest":null}]},{"assets":[{"id":9,"name":"pokemon.platinum.ZIP","size":9}]},{"assets":[]}]"#
        let f = try GameRepo.parseReleases(Data(j.utf8))
        XCTAssertEqual(f.map(\.asset), [7]); XCTAssertEqual(f[0].sha256, "ab")
        XCTAssertEqual(Game(file: "Pokemon.Platinum.zip").title, "Pokemon Platinum"); XCTAssertEqual(Game(file: "Mario v1.2.nds").title, "Mario v1.2"); XCTAssertEqual(Game(file: "Black.2.nds").title, "Black 2")
    }

    func testRepoLinks() {
        for t in ["https://github.com/me/my-games", "github.com/me/my-games.git", " me/my-games ", "https://www.github.com/me/my-games/tree/main/gba?x=1", "git@github.com:me/my-games.git", "ssh://git@github.com/me/my-games.git", "https://github.com/me/my-games/#readme", "ME/My-Games"] {
            XCTAssertEqual(SavedRepo(t)?.id, "me/my-games", t)
        }
        for t in ["", "me", "https://example.com/me/games", "https://github.com/me", "me/..", "a b/c", "x@y.com/z", "https://github.com.evil.com/me/games"] { XCTAssertNil(SavedRepo(t), t) }
    }

    /// Games must keep working after the repo has gone.
    @MainActor func testRepoDeletedLater() async {
        let g = put("Stays.gba")
        let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [FakeGitHub.self]
        FakeGitHub.answer = { _ in (404, Data()) }
        let sync = RepoSync()
        await sync.check(GameRepo(owner: "me", name: "gone", token: "", session: URLSession(configuration: cfg)))
        XCTAssertNotNil(sync.error); XCTAssertNil(sync.listing)
        XCTAssertTrue(Library().games.contains(g)); XCTAssertNoThrow(try Rom.load(g))
    }

    func testRepoList() throws {
        // `printf hello | git hash-object --stdin`
        XCTAssertEqual(GameRepo.blobSHA(Data("hello".utf8)), "b6fc4c620b67d95f953a5c1c1230aaab5db5a1b0")
        let j = #"{"sha":"x","truncated":false,"tree":[{"path":"README.md","type":"blob","sha":"1","size":5},{"path":"gba","type":"tree","sha":"2"},{"path":"gba/B Game.zip","type":"blob","sha":"3","size":9},{"path":"A.GBA","type":"blob","sha":"4","size":7},{"path":"old/a.gba","type":"blob","sha":"5","size":7},{"path":"A.sav","type":"blob","sha":"6","size":7},{"path":"big.zip","type":"blob","sha":"7","size":999999999}]}"#
        let (f, cut) = try GameRepo.parseTree(Data(j.utf8))
        XCTAssertEqual(f.map(\.name), ["A.GBA", "A.sav", "B Game.zip"]); XCTAssertFalse(cut)
    }

    /// The whole copy path against a pretend GitHub.
    func testRepoDownloadAndErrors() async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [FakeGitHub.self]
        let game = Data("hello".utf8), sha = GameRepo.blobSHA(game)
        FakeGitHub.answer = { r in
            guard r.value(forHTTPHeaderField: "Authorization") == "Bearer good" else { return (r.value(forHTTPHeaderField: "Authorization") == nil ? 404 : 401, Data()) }
            switch r.url!.path {
            case "/repos/me/games": return (200, Data(#"{"private":true,"default_branch":"main"}"#.utf8))
            case "/repos/me/games/git/trees/main": return (200, Data(#"{"tree":[{"path":"a b.gba","type":"blob","sha":"\#(sha)","size":5}]}"#.utf8))
            case "/repos/me/games/releases": return (200, Data(#"[{"assets":[{"id":5,"name":"Big.nds","size":5,"digest":"sha256:2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"},{"id":6,"name":"Bad.nds","size":5,"digest":"sha256:00"}]}]"#.utf8))
            case "/repos/me/games/releases/assets/5", "/repos/me/games/releases/assets/6": return r.value(forHTTPHeaderField: "Accept") == "application/octet-stream" ? (200, game) : (500, Data())
            case "/repos/me/games/git/blobs/\(sha)": return (200, game)
            case "/repos/me/games/git/blobs/bad": return (200, game)
            case "/repos/me/empty": return (200, Data(#"{"private":true,"default_branch":"main"}"#.utf8))
            case "/repos/me/empty/git/trees/main": return (409, Data())
            default: return (404, Data())
            }
        }
        let s = URLSession(configuration: cfg)
        let repo = GameRepo(owner: "me", name: "games", token: "good", session: s)
        let l = try await repo.list()
        XCTAssertFalse(l.isPublic); XCTAssertEqual(l.files.map(\.name), ["a b.gba", "Bad.nds", "Big.nds"])
        for i in [0, 2] { let u = try await repo.download(l.files[i]); XCTAssertEqual(try Data(contentsOf: u), game); try? FileManager.default.removeItem(at: u) }
        func fails(_ e: RepoError, _ f: () async throws -> Void) async { do { try await f(); XCTFail("expected \(e)") } catch { XCTAssertEqual(error as? RepoError, e) } }
        await fails(.damaged("x.gba")) { _ = try await repo.download(RepoFile(path: "x.gba", size: 5, sha: "bad")) }
        await fails(.damaged("Bad.nds")) { _ = try await repo.download(l.files[1]) }
        await fails(.badToken) { _ = try await GameRepo(owner: "me", name: "games", token: "old", session: s).list() }
        await fails(.notFound(false)) { _ = try await GameRepo(owner: "me", name: "games", token: "", session: s).list() }
        await fails(.notFound(true)) { _ = try await GameRepo(owner: "me", name: "nope", token: "good", session: s).list() }
        await fails(.empty) { _ = try await GameRepo(owner: "me", name: "empty", token: "good", session: s).list() }
    }

    func testGameLinks() {
        for (a, b) in [("https://www.dropbox.com/scl/fi/a/My%20Game.zip?rlkey=k&dl=0", "https://www.dropbox.com/scl/fi/a/My%20Game.zip?rlkey=k&dl=1"),
                       ("https://drive.google.com/file/d/ID_1/view?usp=sharing", "https://drive.usercontent.google.com/download?id=ID_1&export=download&confirm=t"),
                       ("https://drive.google.com/open?id=ID_1", "https://drive.usercontent.google.com/download?id=ID_1&export=download&confirm=t"),
                       ("github.com/a/b/blob/main/x/y.gba", "https://github.com/a/b/raw/main/x/y.gba"), (" http://my.site/g.nds\n", "https://my.site/g.nds")] { XCTAssertEqual(WebGame.link(a)?.absoluteString, b) }
        for t in ["", "hello", "ftp://a.b/c.gba", "file:///etc/x.gba", "https://"] { XCTAssertNil(WebGame.link(t), t) }
        XCTAssertEqual(WebGame.name("My Game v1.2.zip", kind: 2, zip: true), "My Game v1.2.zip"); XCTAssertEqual(WebGame.name("My Game v1.2", kind: 2, zip: false), "My Game v1.2.gba")
        XCTAssertEqual(WebGame.name("download.php", kind: 3, zip: false), "download.nds"); XCTAssertEqual(WebGame.name("../.x.GBC", kind: 1, zip: false), "x.gbc"); XCTAssertEqual(WebGame.name(nil, kind: 1, zip: false), "Downloaded game.gb")
    }
    func testGameFromALink() async throws {
        Folders.make()
        let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [FakeGitHub.self]
        let rom = try Data(contentsOf: Bundle.main.url(forResource: "testrom", withExtension: "gba")!), ds = try Data(contentsOf: Bundle.main.url(forResource: "testrom", withExtension: "nds")!)
        FakeGitHub.answer = { r in
            switch r.url!.path {
            case "/Link%20Game.gba", "/Link Game.gba": return (200, rom)
            case "/Link DS.nds": return (200, ds)
            case "/page": return (200, Data("<!DOCTYPE html><html>".utf8))
            case "/a.7z": return (200, Data([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]))
            case "/bad.zip": return (200, Data([0x50, 0x4B, 3, 4, 0, 0]))
            case "/junk.gba": return (200, Data(count: 4000))
            case "/no": return (403, Data())
            default: return (404, Data())
            }
        }
        for n in ["Link Game.gba", "Link DS.nds"] { try? FileManager.default.removeItem(at: Folders.games.appendingPathComponent(n)) }
        let w = WebGame(session: URLSession(configuration: cfg))
        let a = try await w.add("https://my.site/Link%20Game.gba"); XCTAssertEqual(a, "Link Game.gba"); XCTAssertEqual(try Rom.load(Game(file: a)).system, "GBA")
        let b = try await w.add("https://my.site/Link%20DS.nds"); XCTAssertTrue(try Rom.load(Game(file: b)).isDS)
        for (p, e) in [("page", WebGame.Problem.page), ("a.7z", .archive), ("bad.zip", .emptyZip), ("junk.gba", .notAGame), ("no", .refused), ("gone", .nothing), ("Link%20Game.gba", .have("Link Game"))] {
            do { _ = try await w.add("https://my.site/" + p); XCTFail(p) } catch { XCTAssertEqual(error as? WebGame.Problem, e, p) }
        }
        for n in [a, b] { try? FileManager.default.removeItem(at: Folders.games.appendingPathComponent(n)) }
    }

    @MainActor func testCheatsEndToEnd() async throws {
        let g = put("Cheat Test.gba", code: "BPRE")
        let list = CheatList(game: g, rom: try Rom.load(g))
        await list.findMatch()
        let m = try XCTUnwrap(list.match)
        XCTAssertEqual(m.kind, "hack"); XCTAssertGreaterThan(m.cheats.count, 25); XCTAssertGreaterThan(m.items.count, 300); XCTAssertGreaterThan(m.species.count, 380)
        let c = m.cheats[0]
        list.toggle(c); XCTAssertTrue(list.isOn(c)); XCTAssertEqual(list.onCount, 1)
        XCTAssertTrue(list.take(CheatEngine.shared.addItem(list.sets, list.rom, m.items[0], 99)))
        XCTAssertTrue(list.take(CheatEngine.shared.addWild(list.sets, list.rom, m.species[24], 50)))
        XCTAssertTrue(list.take(CheatEngine.shared.addOwn(list.sets, name: "Mine", code: "330042BC+0063", sys: "GBA")))
        XCTAssertFalse(list.take(CheatEngine.shared.addOwn(list.sets, name: "Bad", code: "hello", sys: "GBA"))); XCTAssertNotNil(list.error)
        list.toggle(c); XCTAssertFalse(list.isOn(c))
        let again = CheatList(game: g, rom: list.rom)   // read back from the .cheats file
        XCTAssertEqual(Set(again.sets.map { $0.n + "\($0.on)" }), Set(list.sets.map { $0.n + "\($0.on)" })); XCTAssertEqual(again.sets.count, 4)
    }

    func testPlaysSavesAndLoads() throws {
        let g = put("Engine Test.gba")
        let e = try XCTUnwrap(Emulator(game: g, rom: try Rom.load(g), cheats: ""))
        var frames = 0, last: CGImage?
        e.onFrame = { frames += 1; last = $0 }
        e.play()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 2))
        print("FRAMES in 2s:", frames)
        XCTAssertGreaterThan(frames, 60); XCTAssertEqual(last?.width, 240); XCTAssertEqual(last?.height, 160)
        e.pause()
        let slot = StateSlot(game: g, name: "1")
        try e.save(to: slot); XCTAssertTrue(slot.exists); XCTAssertNotNil(slot.image); XCTAssertTrue(e.load(from: slot))
        XCTAssertFalse(e.load(from: StateSlot(game: g, name: "4")))
        e.setSpeed(3); e.play(); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3)); e.reset()
        e.close()
        XCTAssertGreaterThanOrEqual((try Data(contentsOf: g.saveURL)).count, 32768)
    }

    func testBadFiles() {
        Folders.make()
        let g = Game(file: "junk.zip"); try? Data([0x50, 0x4B, 3, 4, 0, 0]).write(to: g.url)
        XCTAssertThrowsError(try Rom.load(g))
        XCTAssertThrowsError(try Rom.load(Game(file: "missing.gba")))
        try? FileManager.default.removeItem(at: g.url)
    }
}

final class FakeGitHub: URLProtocol {
    static var answer: (URLRequest) -> (Int, Data) = { _ in (500, Data()) }
    override class func canInit(with r: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func startLoading() {
        let (c, d) = FakeGitHub.answer(request)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: c, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: d)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
