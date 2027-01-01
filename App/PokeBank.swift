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
        /// Which games it counts as on an event's list. Diamond is 10, Platinum 12, HeartGold 7, White 20.
        var games: Int = 0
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
    private var named: URL { dir.appendingPathComponent("names.json") }
    private var names: [String: String] = [:]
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
        names = ((try? JSONSerialization.jsonObject(with: Data(contentsOf: named))) as? [String: String]) ?? [:]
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
        return Place(id: id, title: title, url: u, game: game, kind: a.kind, boxes: a.boxes, slots: a.slots, party: a.party, trainer: a.trainer, current: a.current, games: a.kind == Int(BANK_DP) ? 0xC00 : a.kind == Int(BANK_PT) ? 0x1000 : a.kind == Int(BANK_HGSS) ? 0x180 : a.kind < Int(BANK_BW) ? 0 : (20...23).contains(s.version) ? 1 << s.version : a.kind == Int(BANK_BW) ? 0x300000 : 0xC00000)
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

    // MARK: sorting boxes out
    /// One that's been picked up, and where it was.
    struct Carry { let mon: Mon, box: Int, slot: Int }
    enum Order: String, CaseIterable, Identifiable { case number = "Pokédex number", name = "Name", level = "Level", gen = "Generation", type = "Type"; var id: String { rawValue } }
    func boxName(_ p: Place, _ box: Int) -> String { box < 0 ? "Party" : p.isBank ? names["\(box)"] ?? "Box \(box + 1)" : "Box \(box + 1)" }
    /// Only the bank's own boxes can be named. An empty name puts the number back.
    func rename(_ box: Int, _ name: String) throws {
        let n = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24)); names["\(box)"] = n.isEmpty ? nil : n
        do { try JSONSerialization.data(withJSONObject: names, options: .sortedKeys).write(to: named, options: .atomic) } catch { throw Vault.Problem.disk }
        objectWillChange.send()
    }
    /// How many are in each box.
    func counts(_ p: Place) -> [Int] {
        guard let u = p.url else { return (0..<p.boxes).map { b in (0..<Self.perBox).filter { let i = b * Self.perBox + $0; return i < held.count && held[i].gen > 0 }.count } }
        guard let s = try? SaveBox(u) else { return [] }
        return (0..<p.boxes).map { b in (0..<p.slots).filter { s.get(b, $0) != nil }.count }
    }
    /// What would happen to these on the way: the ones that can go, what they'd lose or gain, and why any can't.
    func check(_ l: [Carry], to: Place) -> (go: [(Carry, BankMon)], changes: [String], stay: [String]) {
        var go: [(Carry, BankMon)] = [], changes: [String] = [], stay: [String] = []
        for c in l { do { let p = try plan(c.mon, to: to); go.append((c, p.mon)); changes += p.notes.map { "\(c.mon.title): \($0)." } } catch { stay.append("\(c.mon.title): \(error.localizedDescription)") } }
        return (go, changes, stay)
    }
    /// Puts them down from a space onwards, filling free spaces and running on into the next boxes. Any that can't go stay where they were.
    /// Everything's worked out before anything is written. Returns how many moved.
    @discardableResult func arrange(_ l: [Carry], from: Place, to: Place, box: Int, slot: Int = 0) throws -> Int {
        let same = from == to, go = same ? l.map { ($0, $0.mon.raw) } : check(l, to: to).go
        guard !go.isEmpty, box >= 0 else { return 0 }
        let source = try from.url.map { try SaveBox($0) }
        var store = held; while store.count < Self.perBox * Self.bankBoxes { store.append(BankMon()) }
        // Last place first, because Game Boy boxes close up when one's taken out
        for c in go.map(\.0).sorted(by: { $0.box != $1.box ? $0.box < $1.box : $0.slot > $1.slot }) {
            let i = c.box * Self.perBox + c.slot
            guard let now = source != nil ? source!.get(c.box, c.slot) : i < store.count && store[i].gen > 0 ? store[i] : nil, Mon(now).data == c.mon.data else { throw Failure(errorDescription: "That box has changed since. Go back and open the bank again.") }
            if let source { guard source.take(c.box, c.slot) else { throw Failure(errorDescription: c.box < 0 ? "The party needs at least one that can battle, so they can't all go." : "\(c.mon.title) couldn't be taken out.") } } else { store[i] = BankMon() }
        }
        let there = same ? source : try to.url.map { try SaveBox($0) }
        var b = box, s = slot, seen = 0
        for (_, m) in go {
            var done = false
            while !done {
                if let there, to.gen <= 2 { done = there.put(b, m) >= 0 }
                while !done, to.isBank || to.gen > 2, s < to.slots {
                    if let there { done = there.put(b, m, at: s) >= 0 } else if store[b * Self.perBox + s].gen == 0 { store[b * Self.perBox + s] = m; done = true }
                    s += 1
                }
                if !done { b = (b + 1) % to.boxes; s = 0; seen += 1; if seen > to.boxes { throw Failure(errorDescription: "There isn't enough room in \(to.title), so nothing was moved.") } }
            }
        }
        // Where they're going is written first
        if let there { if let g = to.game { Vault.keep(g) }; try there.save(); touched(to) }
        if from.isBank || to.isBank { let was = held; held = store; do { try keep() } catch { held = was; throw error } }
        if let source, !same { if let g = from.game { Vault.keep(g) }; try source.save(); touched(from) }
        load()
        return go.count
    }
    /// One box, or every box run together from the first. Eggs go last.
    func sort(_ p: Place, box: Int?, by o: Order) throws {
        let range = box.map { $0...$0 } ?? 0...(p.boxes - 1)
        let s = try p.url.map { try SaveBox($0) }
        var all: [(mon: Mon, words: String, n: Int)] = []
        for b in range { for i in 0..<p.slots {
            let k = b * Self.perBox + i
            guard let r = s != nil ? s!.get(b, i) : k < held.count && held[k].gen > 0 ? held[k] : nil else { continue }
            let m = Mon(r), d = (1...649).contains(m.species) ? DexPage.at(m.species) : nil
            all.append((m, o == .name ? m.name.lowercased() : o == .type ? d?.types.first ?? "" : "", o == .level ? -m.level : o == .gen ? m.gen * 1000 + m.species : m.species))
        } }
        let sorted = all.enumerated().sorted { x, y in
            let a = x.element, b = y.element
            if a.mon.egg != b.mon.egg { return b.mon.egg }
            if a.words != b.words { return a.words < b.words }
            if a.n != b.n { return a.n < b.n }
            if a.mon.species != b.mon.species { return a.mon.species < b.mon.species }
            if a.mon.level != b.mon.level { return a.mon.level > b.mon.level }
            return x.offset < y.offset
        }.map(\.element.mon.raw)
        guard !sorted.isEmpty else { return }
        if let s {
            for b in range { for i in (0..<p.slots).reversed() { _ = s.take(b, i) } }
            var b = range.lowerBound
            for m in sorted { while s.put(b, m) < 0 { b += 1; guard b <= range.upperBound else { throw Failure(errorDescription: "Something didn't add up, so nothing was changed.") } } }
            if let g = p.game { Vault.keep(g) }
            try s.save(); touched(p)
        } else {
            let was = held; while held.count < Self.perBox * Self.bankBoxes { held.append(BankMon()) }
            for i in range.lowerBound * Self.perBox..<(range.upperBound + 1) * Self.perBox { let k = i - range.lowerBound * Self.perBox; held[i] = k < sorted.count ? sorted[k] : BankMon() }
            do { try keep() } catch { held = was; throw error }
        }
        load()
    }
    func release(_ l: [Carry]) throws {
        let was = held
        for c in l { let i = c.box * Self.perBox + c.slot; if i >= 0, i < held.count { held[i] = BankMon() } }
        do { try keep() } catch { held = was; throw error }
        load()
    }
    /// A Wonder Card, or one Pokémon's file. Goes into the bank. Returns what arrived.
    func add(file d: Data) throws -> (Mon, String) {
        var m = BankMon(), t = [CChar](repeating: 0, count: 200)
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date())
        let r = d.withUnsafeBytes { b -> Int32 in b.count > 0 ? bank_file(b.bindMemory(to: UInt8.self).baseAddress!, b.count, .random(in: 1...UInt32.max), Int32(c.year ?? 2026), Int32(c.month ?? 1), Int32(c.day ?? 1), &m, &t, 200) : 0 }
        switch r {
        case Int32(BANK_CARD_OK): _ = try hold(m, nil); load(); return (Mon(m), String(cString: t))
        case Int32(BANK_CARD_ITEM): throw Failure(errorDescription: "That card gives an item, not a Pokémon. Pick it from the event list instead, so it goes into your game's Mystery Gift.")
        case Int32(BANK_CARD_EGG): throw Failure(errorDescription: "That card gives an egg. Pick it from the event list instead, so it goes into your game's Mystery Gift.")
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
    // MARK: Wonder Cards in the game's own Mystery Gift
    struct Gift: Identifiable { let id: Int, waiting: Bool, title: String }
    func gifts(_ p: Place) -> (cards: [Gift], room: Int) {
        guard p.games != 0, let u = p.url, let s = try? SaveBox(u) else { return ([], 0) }
        let l = s.gifts
        return (l.enumerated().compactMap { i, t in t.hasPrefix("0") ? nil : Gift(id: i, waiting: t.hasPrefix("1"), title: String(t.dropFirst())) }, l.count)
    }
    func gift(_ d: Data, to p: Place) throws {
        guard let u = p.url else { return }
        let s = try SaveBox(u)
        switch s.gift(d) {
        case Int(BANK_GIFT_OK): break
        case Int(BANK_GIFT_FULL): throw Failure(errorDescription: "Mystery Gift is full in \(p.title). Collect a gift in the game, delete its card, then try again.")
        case Int(BANK_GIFT_HAS): throw Failure(errorDescription: "That card is already in \(p.title).")
        case Int(BANK_GIFT_GAME): throw Failure(errorDescription: "That event wasn't for \(p.title).")
        default: throw Failure(errorDescription: "That card couldn't be read.")
        }
        if let g = p.game { Vault.keep(g) }
        try s.save(); touched(p); load()
    }
    func removeGift(_ i: Int, from p: Place) throws {
        guard let u = p.url else { return }
        let s = try SaveBox(u); guard s.removeGift(i) else { return }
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

/// A real giveaway. The list comes with the app. The file is fetched from Project Pokémon's public gallery when it's picked.
struct GameEvent: Identifiable {
    let id: Int, gen: Int, games: Int, name: String, note: String, path: String, canBank: Bool
    private static let loaded: (base: String, all: [GameEvent]) = {
        guard let u = Bundle.main.url(forResource: "events", withExtension: "json"), let d = try? Data(contentsOf: u), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let l = j["events"] as? [[Any]] else { return ("", []) }
        return (j["base"] as? String ?? "", l.enumerated().compactMap { i, e in
            guard e.count == 6, let g = e[0] as? Int, let v = e[1] as? Int, let n = e[2] as? String, let t = e[3] as? String, let p = e[4] as? String, let b = e[5] as? Int else { return nil }
            return GameEvent(id: i, gen: g, games: v, name: n, note: t, path: p, canBank: b == 1)
        })
    }()
    static var all: [GameEvent] { loaded.all }
    /// "Diamond, Pearl, Platinum"
    var forGames: String { [(0xC00, "Diamond, Pearl"), (0x1000, "Platinum"), (0x180, "HeartGold, SoulSilver"), (0x200000, "Black"), (0x100000, "White"), (0x800000, "Black 2"), (0x400000, "White 2")].filter { games & $0.0 != 0 }.map(\.1).joined(separator: ", ") }
    var about: String { [note, forGames].filter { !$0.isEmpty }.joined(separator: "\n") }
    func fits(_ p: PokeBank.Place) -> Bool { games & p.games != 0 }
    func fetch() async throws -> Data {
        guard let u = URL(string: Self.loaded.base + (path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path)) else { throw PokeBank.Failure(errorDescription: "That event couldn't be found.") }
        let got: (Data, URLResponse)
        do { got = try await URLSession.shared.data(for: URLRequest(url: u, timeoutInterval: 30)) } catch { throw PokeBank.Failure(errorDescription: "That event couldn't be downloaded. Check your connection.") }
        guard (got.1 as? HTTPURLResponse)?.statusCode == 200, got.0.count < 4096 else { throw PokeBank.Failure(errorDescription: "The events gallery didn't have that file. Try again later.") }
        return got.0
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
    var version: Int { Int(bank_version(b)) }
    var gifts: [String] { var t = [CChar](repeating: 0, count: 4000); let n = Int(bank_gifts(b, &t, 4000)); return n == 0 ? [] : String(cString: t).components(separatedBy: "\n") }
    func gift(_ d: Data) -> Int {
        let day = Int32(Date().timeIntervalSince(DateComponents(calendar: Calendar(identifier: .gregorian), year: 2000, month: 1, day: 1).date!) / 86400)
        return d.withUnsafeBytes { r in r.bindMemory(to: UInt8.self).baseAddress.map { Int(bank_gift(b, $0, r.count, day)) } ?? 0 }
    }
    func removeGift(_ i: Int) -> Bool { bank_gift_remove(b, Int32(i)) }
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
