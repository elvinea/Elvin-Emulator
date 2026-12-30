import EmuCore
import Foundation
import JavaScriptCore

struct Cheat: Codable, Identifiable, Hashable { let n: String, c: String, d: String, l: [String], t: String; var p: Int?; var id: String { c + n } }
/// One entry in the game's mGBA .cheats file.
struct CheatSet: Codable, Identifiable, Hashable { var n: String, on: Bool, t: String, l: [String]; var id: String { n } }
struct NamedID: Decodable, Hashable, Identifiable {
    let id: Int, name: String
    init(from d: Decoder) throws { var c = try d.unkeyedContainer(); id = try c.decode(Int.self); name = try c.decode(String.self) }
}
struct CheatMatch: Decodable {
    let title: String, kind: String, note: String, cheats: [Cheat], items: [NamedID], species: [NamedID], itemMax: Int, wildLevel: Bool, wildHelp: String
}

/// The cheat library and the mGBA cheat-file code. It's the same JavaScript as the desktop cheat loader, so both write identical files.
final class CheatEngine {
    static let shared = CheatEngine()
    private let js = JSContext()!
    private let lock = NSLock()
    private init() {
        for f in ["cheatlib", "cheatapp"] {
            if let u = Bundle.main.url(forResource: f, withExtension: "js"), let s = try? String(contentsOf: u, encoding: .utf8) { js.evaluateScript(s) }
        }
        if let u = Bundle.main.url(forResource: "cheats", withExtension: "json"), let s = try? String(contentsOf: u, encoding: .utf8) {
            js.setObject(s, forKeyedSubscript: "RAW" as NSString)
            js.evaluateScript("load(RAW);RAW=null")
        }
    }
    private func call(_ f: String, _ a: [Any]) -> String {
        lock.lock(); defer { lock.unlock() }
        js.exception = nil
        // Function declarations and consts both resolve through evaluateScript.
        guard let fn = js.evaluateScript(f), let r = fn.call(withArguments: a), js.exception == nil, !r.isUndefined else { return "" }
        return r.toString() ?? ""
    }
    private static func text(_ v: Any) -> String { (try? JSONSerialization.data(withJSONObject: v)).map { String(decoding: $0, as: UTF8.self) } ?? "{}" }
    private static func text(_ s: [CheatSet]) -> String { (try? JSONEncoder().encode(s)).map { String(decoding: $0, as: UTF8.self) } ?? "[]" }
    private func decode<T: Decodable>(_ s: String) -> T? { try? JSONDecoder().decode(T.self, from: Data(s.utf8)) }

    func match(_ rom: Rom) -> CheatMatch? {
        var info = rom.info
        let at: [Int] = decode(call("probes", [CheatEngine.text(info)])) ?? []
        info["probe"] = at.map(rom.half(at:))
        if rom.isDS { info.merge(dsCheats(rom)) { $1 } }
        return decode(call("match", [CheatEngine.text(info)]))
    }
    /// Finds this game's chunk in cheats-ds.bin and unpacks just that.
    private func dsCheats(_ rom: Rom) -> [String: Any] {
        guard let u = Bundle.main.url(forResource: "cheats-ds", withExtension: "bin"), let f = try? Data(contentsOf: u, options: .mappedIfSafe), f.count > 8 else { return [:] }
        func u32(_ o: Int) -> Int { (0..<4).reduce(0) { $0 | Int(f[o + $1]) << (8 * $1) } }
        func unpack(_ at: Int, _ n: Int, _ size: Int) -> String? {
            guard at >= 0, n > 0, at + n <= f.count, let p = f.subdata(in: at..<(at + n)).withUnsafeBytes({ emu_inflate($0.baseAddress!, n, size) }) else { return nil }
            defer { emu_free(p) }
            return String(decoding: Data(bytes: p, count: size), as: UTF8.self)
        }
        struct Pick: Decodable { let at: [Int]; let title: String; let exact: Bool }
        guard let index = unpack(8, u32(0), u32(4)), let k: Pick = decode(call("dsPick", [index, rom.info["code"] ?? "", rom.info["rev"] ?? "0"])), k.at.count == 3,
              let text = unpack(8 + u32(0) + k.at[0], k.at[1], k.at[2]) else { return [:] }
        return ["ds": text, "dsTitle": k.title, "dsExact": k.exact]
    }
    func parse(_ text: String, _ sys: String) -> [CheatSet]? { decode(call("parse", [text, sys])) }
    func write(_ sets: [CheatSet]) -> String { sets.isEmpty ? "" : call("write", [CheatEngine.text(sets)]) }
    func toggle(_ sets: [CheatSet], _ c: Cheat, _ sys: String) -> [CheatSet] {
        let one = (try? JSONEncoder().encode(c)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return decode(call("toggle", [CheatEngine.text(sets), one, sys])) ?? sets
    }
    struct Added: Decodable { let sets: [CheatSet]?; let error: String? }
    func addOwn(_ sets: [CheatSet], name: String, code: String, sys: String) -> Added { decode(call("addOwn", [CheatEngine.text(sets), name, code, sys])) ?? Added(sets: nil, error: "Couldn't read that code.") }
    struct Found: Codable, Hashable { let n: String, l: [String] }
    func find(_ text: String, sys: String) -> [Found] { decode(call("findCodes", [text, sys])) ?? [] }
    func addFound(_ sets: [CheatSet], _ f: [Found], sys: String) -> Added {
        let t = (try? JSONEncoder().encode(f)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        return decode(call("addFound", [CheatEngine.text(sets), t, sys])) ?? Added(sets: nil, error: "Couldn't add those codes.")
    }
    func searchLink(_ title: String, sys: String) -> URL? { URL(string: call("searchFor", [title, sys])) }
    func fileLink(_ typed: String) -> URL? { URL(string: call("fileLink", [typed])) }
    func addItem(_ sets: [CheatSet], _ rom: Rom, _ item: NamedID, _ qty: Int) -> Added { decode(call("addItem", [CheatEngine.text(sets), CheatEngine.text(rom.info), item.id, item.name, qty])) ?? Added(sets: nil, error: "Couldn't add that item.") }
    func addWild(_ sets: [CheatSet], _ rom: Rom, _ mon: NamedID, _ level: Int) -> Added { decode(call("addWild", [CheatEngine.text(sets), CheatEngine.text(rom.info), mon.id, mon.name, level])) ?? Added(sets: nil, error: "Couldn't add that Pokémon.") }
}

/// The cheat list from an R4 card. Kept once it's been picked, so every DS game can use it.
enum R4Cheats {
    static let file = Folders.docs.appendingPathComponent("usrcheat.dat"), limit = 64 << 20
    static var kept: Bool { FileManager.default.fileExists(atPath: file.path) }
    struct Problem: LocalizedError { let errorDescription: String? }
    static func isOne(_ d: Data) -> Bool { d.starts(with: Data("R4 CheatCode".utf8)) }
    static func codes(_ d: Data, for g: Game) throws -> [CheatEngine.Found] {
        var head = [UInt8](repeating: 0, count: 512), r: Int32 = 0
        guard emu_identify(g.url.path, &head) == 3 else { throw Problem(errorDescription: "An R4 cheat file only has codes for DS games.") }
        let p = d.withUnsafeBytes { b in b.bindMemory(to: UInt8.self).baseAddress.flatMap { cheat_pack($0, b.count, head, &r) } }
        guard let p else {
            switch r {
            case Int32(PACK_NO_GAME): throw Problem(errorDescription: "That R4 file has no codes for this game.")
            case Int32(PACK_OTHER): throw Problem(errorDescription: "That R4 file has this game, but not your exact version, so its codes wouldn't work.")
            case Int32(PACK_SCRAMBLED): throw Problem(errorDescription: "That R4 file is scrambled. Look for one that isn't encrypted.")
            default: throw Problem(errorDescription: "That isn't an R4 cheat file, or it's damaged.")
            }
        }
        defer { free(p) }
        var out: [CheatEngine.Found] = [], seen = Set<CheatEngine.Found>(), name = "", lines: [String] = []
        func finish() { let f = CheatEngine.Found(n: name, l: lines); if !lines.isEmpty, seen.insert(f).inserted { out.append(f) } }
        for l in String(cString: p).split(separator: "\n") { if l.hasPrefix("=") { finish(); name = String(l.dropFirst()); lines = [] } else { lines.append(String(l)) } }
        finish()
        return out
    }
}

/// The cheats for the game being played. Every change is saved to its .cheats file straight away.
@MainActor
final class CheatList: ObservableObject {
    @Published private(set) var sets: [CheatSet] = []
    @Published private(set) var match: CheatMatch? { didSet { known = Set(match?.cheats.map(\.n) ?? []) } }
    private(set) var known = Set<String>()
    @Published var error: String?
    let game: Game, rom: Rom
    var changed: ((String) -> Void)?
    /// False if an existing file couldn't be read, so it is never overwritten by accident.
    private var safeToSave = true

    init(game: Game, rom: Rom) {
        self.game = game; self.rom = rom
        if let d = try? Data(contentsOf: game.cheatURL) {
            if let s = CheatEngine.shared.parse(String(decoding: d, as: UTF8.self), rom.system) { sets = s }
            else { safeToSave = false; error = "The cheat file for this game couldn't be read, so it has been left alone. Changes here won't be saved." }
        }
    }
    func findMatch() async {
        guard match == nil else { return }
        let rom = rom
        match = await Task.detached(priority: .userInitiated) { CheatEngine.shared.match(rom) }.value
    }
    var text: String { CheatEngine.shared.write(sets) }
    var onCount: Int { sets.filter(\.on).count }
    func isOn(_ c: Cheat) -> Bool { sets.contains { $0.n == c.n && $0.on } }
    func toggle(_ c: Cheat) { apply(CheatEngine.shared.toggle(sets, c, rom.system)) }
    func set(_ s: CheatSet, on: Bool) { apply(sets.map { $0.n == s.n ? CheatSet(n: $0.n, on: on, t: $0.t, l: $0.l) : $0 }) }
    func remove(_ s: CheatSet) { apply(sets.filter { $0.n != s.n }) }
    func allOff() { apply(sets.map { CheatSet(n: $0.n, on: false, t: $0.t, l: $0.l) }) }
    @discardableResult func take(_ a: CheatEngine.Added) -> Bool {
        if let s = a.sets { apply(s); return true }
        error = a.error; return false
    }
    private func apply(_ s: [CheatSet]) {
        sets = s
        let t = text
        if safeToSave { try? Data(t.utf8).write(to: game.cheatURL, options: .atomic) }
        changed?(t)
    }
}
