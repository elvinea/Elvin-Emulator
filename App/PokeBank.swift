import EmuCore
import Foundation
import SwiftUI

/// One Pokémon, exactly as its generation stores it, and what to say about it.
struct Mon: Identifiable, Equatable {
    static let size = MemoryLayout<BankMon>.size
    let raw: BankMon
    let id = UUID()
    let name: String, nick: String, trainer: String, item: String, nature: String, ability: String, moves: [String], evolves: String, needs: String
    let gen: Int, species: Int, level: Int, gender: Int, number: Int, shiny: Bool, egg: Bool
    static func == (a: Mon, b: Mon) -> Bool { a.id == b.id }
    init(_ m: BankMon) {
        raw = m
        var m = m, t = [CChar](repeating: 0, count: 700)
        bank_text(&m, &t, 700)
        let l = String(cString: t).components(separatedBy: "\n"), n = l.dropFirst(12).map { Int($0) ?? 0 }
        name = l[0]; nick = l[1]; trainer = l[2]; item = l[3]; nature = l[4]; ability = l[5]; moves = l[6..<10].filter { !$0.isEmpty }; evolves = l[10]; needs = l[11]
        gen = n[0]; species = n[1]; level = n[2]; gender = n[3]; number = n[4]; shiny = n[5] == 1; egg = n[6] == 1
    }
    var title: String { egg ? "Egg" : nick.isEmpty ? name : nick }
    var data: Data { withUnsafeBytes(of: raw) { Data($0) } }
    static func read(_ d: Data) -> BankMon? { guard d.count == size else { return nil }; var m = BankMon(); _ = withUnsafeMutableBytes(of: &m) { d.copyBytes(to: $0) }; return (1...5).contains(m.gen) ? m : nil }
}

/// The bank: Pokémon kept outside any game, and moving them in and out of saves. Nothing here runs while a game's playing.
/// A move is written to where it's going before it's taken from where it was, so a crash can leave two but never none.
@MainActor final class PokeBank: ObservableObject {
    struct Failure: LocalizedError { let errorDescription: String? }
    struct Place: Identifiable, Hashable {
        let id: String, title: String, url: URL?, game: Game?
        let kind: Int, boxes: Int, slots: Int, party: Int, trainer: String, current: Int
        var isBank: Bool { url == nil }
        /// A save file of its own, with no game in the app.
        var loose: Bool { id.hasPrefix("save:") }
        var gen: Int { [0, 1, 1, 2, 2, 3, 3, 3, 4, 4, 4, 5, 5][kind] }
        static func == (a: Place, b: Place) -> Bool { a.id == b.id }
        func hash(into h: inout Hasher) { h.combine(id) }
    }
    nonisolated static let perBox = 30, bankBoxes = 40
    nonisolated static let folder = Folders.docs.appendingPathComponent("Bank", isDirectory: true)

    let practice: Bool
    @Published private(set) var places: [Place] = []
    /// Games whose saves can't be used, and why.
    @Published private(set) var others: [(game: Game, why: String)] = []
    private(set) var held: [BankMon] = []
    /// The Pokédex across the bank and every game: where yours are now, and which games say you've caught or seen one.
    private(set) var yours: [Int: [Spot]] = [:], caught: [Int: [Place]] = [:], seen: Set<Int> = []
    struct Spot: Hashable { let place: Place, box: Int }
    func has(_ n: Int) -> Bool { yours[n] != nil || caught[n] != nil }
    var dexCount: Int { Set(yours.keys).union(caught.keys).count }
    private var dir: URL { practice ? Self.folder.appendingPathComponent("Practice", isDirectory: true) : Self.folder }
    private var file: URL { dir.appendingPathComponent("bank.dat") }
    private var saves: URL { dir.appendingPathComponent("Saves", isDirectory: true) }
    private let fm = FileManager.default

    init(practice: Bool = false) { self.practice = practice; load() }

    // MARK: what's where
    func load() {
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        held = Self.unpack((try? Data(contentsOf: file)) ?? Data())
        var p = [bank], no: [(game: Game, why: String)] = []
        if practice {
            for (k, t) in [("y", "Yellow"), ("c", "Crystal"), ("e", "Emerald"), ("pt", "Platinum"), ("b2w2", "Black 2")] {
                let u = dir.appendingPathComponent("practice-\(k).sav")
                if !fm.fileExists(atPath: u.path), let from = Bundle.main.url(forResource: "practice-\(k)", withExtension: "sav") { try? fm.copyItem(at: from, to: u) }
                if let x = place(u, id: k, title: t, game: nil) { p.append(x) }
            }
        } else {
            for g in Game.all() {
                guard Vault.hasSave(g) else { no.append((g, "No save yet. Save inside the game first.")); continue }
                if let x = place(g.saveURL, id: g.file, title: g.title, game: g) { p.append(x) } else { no.append((g, "Not a Pokémon save the bank can read.")) }
            }
        }
        for n in ((try? fm.contentsOfDirectory(atPath: saves.path)) ?? []).sorted() where n.hasSuffix(".sav") {
            if let x = place(saves.appendingPathComponent(n), id: "save:" + n, title: String(n.dropLast(4)), game: nil) { p.append(x) }
        }
        look(p); places = p; others = no
    }
    private func look(_ all: [Place]) {
        yours = [:]; caught = [:]; seen = []
        func note(_ m: BankMon, _ p: Place, _ box: Int) {
            var m = m, s = BankShow(); bank_show(&m, &s)
            let n = Int(s.species), at = Spot(place: p, box: box)
            if !s.egg, n > 0, yours[n]?.contains(at) != true { yours[n, default: []].append(at) }
        }
        for p in all {
            guard let u = p.url else { for (i, m) in held.enumerated() where m.gen > 0 { note(m, p, i / Self.perBox) }; continue }
            guard let s = try? SaveBox(u) else { continue }
            for box in -1..<p.boxes { for i in 0..<(box < 0 ? 6 : p.slots) { if let m = s.get(box, i) { note(m, p, box) } } }
            for (n, f) in s.dex.enumerated() where f > 0 { seen.insert(n); if f == UInt8(BANK_DEX_CAUGHT) { caught[n, default: []].append(p) } }
        }
    }
    private var bank: Place { Place(id: "", title: "Bank", url: nil, game: nil, kind: 0, boxes: Self.bankBoxes, slots: Self.perBox, party: 0, trainer: "", current: 0) }
    private func place(_ u: URL, id: String, title: String, game: Game?) -> Place? {
        guard let s = try? SaveBox(u) else { return nil }
        let a = s.about
        return Place(id: id, title: title, url: u, game: game, kind: a.kind, boxes: a.boxes, slots: a.slots, party: a.party, trainer: a.trainer, current: a.current)
    }
    /// Box -1 is the party.
    func mons(_ p: Place, box: Int) -> [Mon?] {
        guard let u = p.url else { return (0..<Self.perBox).map { let i = box * Self.perBox + $0; return i < held.count && held[i].gen > 0 ? Mon(held[i]) : nil } }
        guard let s = try? SaveBox(u) else { return [] }
        return (0..<(box < 0 ? 6 : p.slots)).map { s.get(box, $0).map(Mon.init) }
    }
    var count: Int { held.filter { $0.gen > 0 }.count }

    // MARK: moving
    struct Plan { let mon: BankMon, notes: [String] }
    /// What it would become there, or why it can't go.
    func plan(_ m: Mon, to: Place) throws -> Plan {
        if to.isBank { return Plan(mon: m.raw, notes: []) }
        var from = m.raw, out = BankMon(), t = [CChar](repeating: 0, count: 600)
        let d = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date())
        let r = bank_convert(&from, Int32(to.kind), Int32(d.year ?? 2026), Int32(d.month ?? 1), Int32(d.day ?? 1), &out, &t, 600)
        guard r == Int32(BANK_OK) else { throw Failure(errorDescription: String(cString: bank_why(r))) }
        return Plan(mon: out, notes: String(cString: t).split(separator: "\n").map(String.init))
    }
    /// Returns where it ended up. Box nil means the first with room, starting from the one open in the game.
    @discardableResult func move(_ m: Mon, from: Place, box: Int, slot: Int, to: Place, into: Int? = nil) throws -> Int {
        let p = try plan(m, to: to)
        guard from != to else { return box }
        let source = try from.url.map { try SaveBox($0) }
        if let source {
            guard let now = source.get(box, slot), Mon(now).data == m.data else { throw Failure(errorDescription: "That save has changed since. Go back and open the bank again.") }
            guard source.take(box, slot) else { throw Failure(errorDescription: box < 0 ? "That's the last one in the party that can battle, so it has to stay." : "That one couldn't be taken out.") }
        } else { let i = box * Self.perBox + slot; guard i < held.count, Mon(held[i]).data == m.data else { throw Failure(errorDescription: "The bank has changed since. Go back and open it again.") } }
        let there = try to.url.map { try SaveBox($0) }
        var landed = -1
        if let there {
            for k in 0..<to.boxes where landed < 0 { let b = into ?? (to.current + k) % to.boxes; if there.put(b, p.mon) >= 0 { landed = b }; if into != nil { break } }
            guard landed >= 0 else { throw Failure(errorDescription: "There's no room in \(to.title).") }
            if let g = to.game { Vault.keep(g) }
            try there.save(); touched(to)
        } else { landed = try hold(p.mon, into) }
        if let source { if let g = from.game { Vault.keep(g) }; try source.save(); touched(from) } else { try drop(box, slot) }
        load()
        return landed
    }
    func evolve(_ m: Mon, in p: Place, box: Int, slot: Int) throws {
        var e = m.raw
        guard bank_evolve(&e) else { throw Failure(errorDescription: "It doesn't evolve by trading.") }
        if let u = p.url {
            let s = try SaveBox(u)
            guard box >= 0, let now = s.get(box, slot), Mon(now).data == m.data, s.take(box, slot), s.put(box, e, at: p.gen <= 2 ? -1 : slot) >= 0 else { throw Failure(errorDescription: "Put it in a box first, then try again.") }
            if let g = p.game { Vault.keep(g) }
            try s.save(); touched(p)
        } else { held[box * Self.perBox + slot] = e; try keep() }
        load()
    }
    func release(box: Int, slot: Int) throws { try drop(box, slot); load() }
    /// A Wonder Card, or one Pokémon's file. Goes into the bank. Returns what arrived.
    func add(file d: Data) throws -> (Mon, String) {
        var m = BankMon(), t = [CChar](repeating: 0, count: 200)
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date())
        let r = d.withUnsafeBytes { b -> Int32 in b.count > 0 ? bank_file(b.bindMemory(to: UInt8.self).baseAddress!, b.count, .random(in: 1...UInt32.max), Int32(c.year ?? 2026), Int32(c.month ?? 1), Int32(c.day ?? 1), &m, &t, 200) : 0 }
        switch r {
        case Int32(BANK_CARD_OK): _ = try hold(m, nil); load(); return (Mon(m), String(cString: t))
        case Int32(BANK_CARD_ITEM): throw Failure(errorDescription: "That card gives an item or something else, not a Pokémon. The bank can only use Pokémon cards.")
        case Int32(BANK_CARD_EGG): throw Failure(errorDescription: "That card gives an egg. The bank can't use egg cards from Black and White yet.")
        default: throw Failure(errorDescription: "That isn't a Wonder Card or Pokémon file the bank knows. It reads .pcd, .pgt, .pgf and .pk1 to .pk5 files.")
        }
    }
    /// A whole save file, such as one full of event Pokémon. Nil if it isn't one. The bank keeps its own copy.
    func keep(save d: Data, name: String) throws -> Place? {
        guard d.count >= 0x8000, d.count <= 1 << 20 else { return nil }
        try? fm.createDirectory(at: saves, withIntermediateDirectories: true)
        let clean = String((name as NSString).deletingPathExtension.map { "/\\:".contains($0) ? "-" : $0 }.prefix(60)), base = clean.isEmpty || clean.hasPrefix(".") ? "Save" : clean
        var n = 1, u = saves.appendingPathComponent(base + ".sav")
        while fm.fileExists(atPath: u.path) { n += 1; u = saves.appendingPathComponent("\(base) \(n).sav") }
        do { try d.write(to: u, options: .atomic) } catch { throw Vault.Problem.disk }
        guard (try? SaveBox(u)) != nil else { try? fm.removeItem(at: u); return nil }
        load()
        return places.first { $0.id == "save:" + u.lastPathComponent }
    }
    func remove(_ p: Place) { if p.loose, let u = p.url { try? fm.removeItem(at: u); load() } }
    static let tickets = ["Eon Ticket", "MysticTicket", "AuroraTicket", "Old Sea Map", "GS Ball"]
    static let ticketFor = ["Southern Island: Latios or Latias", "Navel Rock: Ho-Oh and Lugia", "Birth Island: Deoxys", "Faraway Island: Mew", "Ilex Forest: Celebi"]
    func ticket(_ i: Int, _ p: Place) -> Int { p.url.flatMap { try? SaveBox($0) }?.ticket(i, give: false) ?? Int(BANK_TICKET_NO) }
    func give(_ i: Int, _ p: Place) throws {
        guard let u = p.url else { return }
        let s = try SaveBox(u)
        guard s.ticket(i, give: true) == Int(BANK_TICKET_HAS) else { throw Failure(errorDescription: "There's no room for it in the Key Items pocket.") }
        if let g = p.game { Vault.keep(g) }
        try s.save(); touched(p); load()
    }
    /// Practice only: put everything back how it was.
    func startAgain() { guard practice else { return }; try? fm.removeItem(at: dir); load() }

    // MARK: files
    private func touched(_ p: Place) { if let g = p.game { Vault.forget(g) } }
    private func hold(_ m: BankMon, _ box: Int?) throws -> Int {
        let r = box.map { $0 * Self.perBox..<($0 + 1) * Self.perBox } ?? 0..<Self.perBox * Self.bankBoxes
        while held.count < Self.perBox * Self.bankBoxes { held.append(BankMon()) }
        guard let i = r.first(where: { held[$0].gen == 0 }) else { throw Failure(errorDescription: "The bank is full.") }
        held[i] = m
        do { try keep() } catch { held[i] = BankMon(); throw error }
        return i / Self.perBox
    }
    private func drop(_ box: Int, _ slot: Int) throws { let i = box * Self.perBox + slot; guard i < held.count else { return }; held[i] = BankMon(); try keep() }
    private func keep() throws {
        var d = Data("GSB1".utf8)
        for m in held { withUnsafeBytes(of: m) { d.append(contentsOf: $0) } }
        let old = dir.appendingPathComponent("bank.old")
        if fm.fileExists(atPath: file.path) { try? fm.removeItem(at: old); try? fm.copyItem(at: file, to: old) }
        do { try d.write(to: file, options: .atomic) } catch { throw Vault.Problem.disk }
    }
    static func unpack(_ d: Data) -> [BankMon] {
        guard d.starts(with: Data("GSB1".utf8)) else { return [] }
        let b = Data(d.dropFirst(4)), n = Mon.size
        return (0..<min(b.count / n, perBox * bankBoxes)).map { Mon.read(b.subdata(in: $0 * n..<($0 + 1) * n)) ?? BankMon() }
    }
}

/// What there is to know about one kind of Pokémon.
struct DexPage: Identifiable {
    let id: Int, name: String, types: [String], from: Int, how: String, to: [Int], gen: Int
    static let all: [DexPage] = (1...649).map { n in
        var t = [CChar](repeating: 0, count: 300); let g = bank_species(Int32(n), &t, 300), l = String(cString: t).components(separatedBy: "\n")
        return DexPage(id: n, name: l[0], types: [l[1], l[2]].filter { !$0.isEmpty }, from: Int(l[3]) ?? 0, how: l[4], to: l.dropFirst(5).compactMap { Int($0) }, gen: Int(g))
    }
    static func at(_ n: Int) -> DexPage { all[n - 1] }
}

/// A save, opened. Only changes the file when told to save.
final class SaveBox {
    private let b: OpaquePointer, url: URL, size: Int
    init(_ u: URL) throws {
        guard let d = try? Data(contentsOf: u), let p = d.withUnsafeBytes({ r in r.bindMemory(to: UInt8.self).baseAddress.flatMap { bank_open($0, r.count) } }) else { throw PokeBank.Failure(errorDescription: "That save can't be read.") }
        b = p; url = u; size = d.count
    }
    deinit { bank_close(b) }
    var about: (kind: Int, boxes: Int, slots: Int, party: Int, trainer: String, current: Int) {
        var a = BankAbout(); bank_about(b, &a)
        let t = withUnsafePointer(to: &a.trainer) { $0.withMemoryRebound(to: CChar.self, capacity: 48) { String(cString: $0) } }
        return (Int(a.game), Int(a.boxes), Int(a.slots), Int(a.party), t, Int(a.current))
    }
    func get(_ box: Int, _ i: Int) -> BankMon? { var m = BankMon(); return bank_get(b, Int32(box), Int32(i), &m) ? m : nil }
    func put(_ box: Int, _ m: BankMon, at: Int = -1) -> Int { var m = m; return Int(bank_put(b, Int32(box), Int32(at), &m)) }
    var dex: [UInt8] { var d = [UInt8](repeating: 0, count: 650); bank_dex(b, &d); return d }
    func take(_ box: Int, _ i: Int) -> Bool { bank_take(b, Int32(box), Int32(i)) }
    func ticket(_ i: Int, give: Bool) -> Int { Int(bank_ticket(b, Int32(i), give)) }
    /// Reads the result back before trusting it.
    func save() throws {
        var d = Data(count: size)
        d.withUnsafeMutableBytes { _ = bank_save(b, $0.bindMemory(to: UInt8.self).baseAddress!) }
        guard let t = d.withUnsafeBytes({ bank_open($0.bindMemory(to: UInt8.self).baseAddress!, size) }) else { throw PokeBank.Failure(errorDescription: "Something didn't add up, so nothing was changed.") }
        bank_close(t)
        do { try d.write(to: url, options: .atomic) } catch { throw Vault.Problem.disk }
    }
}
