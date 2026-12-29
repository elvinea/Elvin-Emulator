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
