import CryptoKit
import EmuCore
import SwiftUI

enum Folders {
    static let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static let games = docs.appendingPathComponent("Games", isDirectory: true)
    static let saves = docs.appendingPathComponent("Saves", isDirectory: true)
    static let cheats = docs.appendingPathComponent("Cheats", isDirectory: true)
    static let states = docs.appendingPathComponent("States", isDirectory: true)
    static func make() {
        for d in [games, saves, cheats, states] { try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        // Games can be copied again, so don't fill an iCloud backup with them. Saves are still backed up.
        var g = games, v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? g.setResourceValues(v)
    }
}

/// A game file on the phone. Zips stay zipped and are unpacked in memory when you play.
struct Game: Identifiable, Hashable {
    let file: String
    var id: String { file }
    var base: String { (file as NSString).deletingPathExtension }
    var url: URL { Folders.games.appendingPathComponent(file) }
    var saveURL: URL { Folders.saves.appendingPathComponent(base + ".sav") }
    var cheatURL: URL { Folders.cheats.appendingPathComponent(base + ".cheats") }
    var stateFolder: URL { Folders.states.appendingPathComponent(base, isDirectory: true) }

    /// "Pokemon_ FireRed Version (USA).zip" reads better as "Pokemon: FireRed Version".
    var title: String {
        var t = base.replacingOccurrences(of: "_ ", with: ": ").replacingOccurrences(of: "_", with: " ")
        t = t.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
        // GitHub turns spaces into dots in Release file names
        if !base.contains(" ") { t = t.replacingOccurrences(of: #"\.(?!\d)|(?<!\d)\."#, with: " ", options: .regularExpression) }
        t = t.trimmingCharacters(in: .whitespaces)
        for article in [", The", ", A"] {
            if let r = t.range(of: article + ":") ?? t.range(of: article + " -") {
                let sep = String(t[r].dropFirst(article.count))
                t = String(article.dropFirst(2)) + " " + t[..<r.lowerBound] + sep + t[r.upperBound...]
            }
        }
        return t.isEmpty ? base : t
    }
    static let extensions: Set<String> = ["gba", "gb", "gbc", "nds", "zip"]
    static func all() -> [Game] {
        ((try? FileManager.default.contentsOfDirectory(atPath: Folders.games.path)) ?? [])
            .filter { isGame($0) && !$0.hasPrefix(".") }.map(Game.init(file:)).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    static func isGame(_ name: String) -> Bool { extensions.contains((name as NSString).pathExtension.lowercased()) }
}

/// What a game's header says it is, plus the ROM itself. DS games can be 512 MB, so for those `data` is empty and the engine reads the file.
struct Rom {
    let data: Data
    let system: String
    let info: [String: Any]

    enum Problem: LocalizedError {
        case unreadable, notInZip, notARom
        var errorDescription: String? {
            switch self {
            case .unreadable: return "The file couldn't be read. Try copying it again."
            case .notInZip: return "There's no .gba, .gb, .gbc or .nds game in this zip, or the zip is damaged."
            case .notARom: return "This doesn't look like a Game Boy or DS game."
            }
        }
    }

    var isDS: Bool { system == "NDS" }
    /// Pokemon only moves in four directions, so a slightly slanted push shouldn't count as two.
    var fourWay: Bool {
        if isDS { return (info["title"] as? String ?? "").uppercased().hasPrefix("POKEMON") }
        let at = system == "GBA" ? 0xA0 : 0x134
        guard data.count > at + 16 else { return false }
        return String(decoding: data.subdata(in: (data.startIndex + at)..<(data.startIndex + at + 12)), as: UTF8.self).uppercased().hasPrefix("POKEMON")
    }

    static func load(_ game: Game) throws -> Rom {
        var head = [UInt8](repeating: 0, count: 512)
        if emu_identify(game.url.path, &head) == 3 { return Rom(dsHeader: head, name: game.file) }
        guard let raw = try? Data(contentsOf: game.url), !raw.isEmpty else { throw Problem.unreadable }
        guard raw.starts(with: [0x50, 0x4B, 3, 4]) else { return try Rom(raw, name: game.file) }
        var size = 0
        var name = [CChar](repeating: 0, count: 512)
        let p = raw.withUnsafeBytes { emu_unzip_rom($0.baseAddress!, raw.count, &size, &name, 512) }
        guard let p else { throw Problem.notInZip }
        defer { emu_free(p) }
        return try Rom(Data(bytes: p, count: size), name: game.file)
    }

    private init(dsHeader b: [UInt8], name: String) {
        data = Data()
        system = "NDS"
        info = ["sys": "NDS", "name": name, "title": String(decoding: b[0..<12].prefix { $0 != 0 }.filter { $0 < 0x80 }, as: UTF8.self),
                "code": String(decoding: b[12..<16].filter { $0 > 0x20 && $0 < 0x80 }, as: UTF8.self), "rev": String(b[0x1E]), "crc": "", "sha1": ""]
    }

    init(_ d: Data, name: String) throws {
        guard d.count >= 0x150 else { throw Problem.notARom }
        let b = [UInt8](d.prefix(0x150))
        func text(_ at: Int, _ n: Int) -> String { String(decoding: b[at..<(at + n)].prefix { $0 != 0 }.filter { $0 < 0x80 }, as: UTF8.self) }
        let isGB = b[0x104] == 0xCE && b[0x105] == 0xED && b[0x106] == 0x66 && b[0x107] == 0x66
        data = d
        system = isGB ? (b[0x143] & 0x80 != 0 ? "GBC" : "GB") : "GBA"
        var i: [String: Any] = ["sys": system, "name": name, "code": "", "rev": "", "title": "", "crc": ""]
        if isGB {
            i["title"] = text(0x134, 15)
            i["crc"] = Rom.crc32(d)
        } else {
            i["code"] = text(0xAC, 4)
            i["rev"] = String(b[0xBC])
        }
        i["sha1"] = Insecure.SHA1.hash(data: d).map { String(format: "%02x", $0) }.joined()
        info = i
    }

    /// Reads a 16-bit value at a cartridge address.
    func half(at address: Int) -> Int {
        let o = address - 0x0800_0000
        guard o >= 0, o + 1 < data.count else { return 0 }
        return Int(data[data.startIndex + o]) | Int(data[data.startIndex + o + 1]) << 8
    }

    private static func crc32(_ d: Data) -> String {
        var table = [UInt32](repeating: 0, count: 256)
        for n in 0..<256 {
            var c = UInt32(n)
            for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
            table[n] = c
        }
        var c: UInt32 = 0xFFFF_FFFF
        for x in d { c = table[Int((c ^ UInt32(x)) & 0xFF)] ^ (c >> 8) }
        return String(format: "%08X", c ^ 0xFFFF_FFFF)
    }
}

@MainActor
final class Library: ObservableObject {
    @Published private(set) var games: [Game] = []
    /// GB, GBC, GBA or NDS for each game file.
    @Published private(set) var systems: [String: String] = [:]
    /// Bumped whenever a picture on the shelf may have changed.
    @Published private(set) var version = 0

    init() { Folders.make(); refresh() }

    func refresh() {
        games = Game.all()
        for g in games where systems[g.file] == nil { systems[g.file] = Library.system(g) }
        version += 1
    }
    func system(_ g: Game) -> String { systems[g.file] ?? "GBA" }
    /// The last game played, for the "carry on" bar.
    func latest(ds: Bool) -> Game? {
        games.filter { (system($0) == "NDS") == ds }.compactMap { g in StateSlot.auto(g).date.map { (g, $0) } }.max { $0.1 < $1.1 }?.0
    }
    nonisolated static func system(_ g: Game) -> String {
        var head = [UInt8](repeating: 0, count: 512)
        switch emu_identify(g.url.path, &head) {
        case 3: return "NDS"
        case 1: return head[0x143] & 0x80 != 0 ? "GBC" : "GB"
        case 2: return "GBA"
        default: let e = (g.file as NSString).pathExtension.uppercased(); return e == "ZIP" ? "GBA" : e
        }
    }
    /// Your copy of the game another phone is playing. Fingerprints are remembered, so only the first look is slow.
    nonisolated static func find(sha1: String, like system: String) -> Rom? {
        let same = system == "GBA" ? ["GBA"] : ["GB", "GBC"]
        for f in ((try? FileManager.default.contentsOfDirectory(atPath: Folders.games.path)) ?? []).sorted() where Game.isGame(f) && !f.hasPrefix(".") {
            let g = Game(file: f)
            guard same.contains(Library.system(g)), let a = try? FileManager.default.attributesOfItem(atPath: g.url.path) else { continue }
            let key = "print:\(f):\(a[.size] ?? 0):\((a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
            if let known = UserDefaults.standard.string(forKey: key), known != sha1 { continue }
            guard let r = try? Rom.load(g), let mine = r.info["sha1"] as? String else { continue }
            UserDefaults.standard.set(mine, forKey: key)
            if mine == sha1 { return r }
        }
        return nil
    }

    /// Copies games, saves and mGBA cheat files picked in the Files app. Returns a message if something was left out.
    func add(_ urls: [URL]) -> String? {
        var left: [String] = []
        for u in urls {
            let ok = u.startAccessingSecurityScopedResource()
            defer { if ok { u.stopAccessingSecurityScopedResource() } }
            let name = u.lastPathComponent
            guard let to = Library.destination(for: name) else { left.append(name); continue }
            if FileManager.default.fileExists(atPath: to.path), !Game.isGame(name) { left.append(name + " (already here)"); continue }
            do { try Library.put(copyOf: u, at: to) } catch { left.append(name) }
        }
        refresh()
        return left.isEmpty ? nil : "Not added: " + left.joined(separator: ", ")
    }

    /// Copies beside the target first, then swaps, so a full phone never leaves half a file. Never loads the file into memory.
    nonisolated static func put(copyOf from: URL, at to: URL) throws {
        let fm = FileManager.default, side = to.deletingLastPathComponent().appendingPathComponent(".new-" + UUID().uuidString)
        defer { try? fm.removeItem(at: side) }
        try fm.copyItem(at: from, to: side)
        if fm.fileExists(atPath: to.path) { _ = try fm.replaceItemAt(to, withItemAt: side) } else { try fm.moveItem(at: side, to: to) }
    }

    nonisolated static func destination(for name: String) -> URL? {
        switch (name as NSString).pathExtension.lowercased() {
        case "gba", "gb", "gbc", "nds", "zip": return Folders.games.appendingPathComponent(name)
        case "sav": return Folders.saves.appendingPathComponent(name)
        case "cheats": return Folders.cheats.appendingPathComponent(name)
        default: return nil
        }
    }

    /// Removes the game file. The save, states and cheats stay, so copying the game again picks up where you were.
    func remove(_ g: Game) {
        try? FileManager.default.removeItem(at: g.url)
        refresh()
    }
}

/// Save states: "auto" is written whenever you leave a game, 1 to 4 are yours.
struct StateSlot {
    let game: Game, name: String
    var url: URL { game.stateFolder.appendingPathComponent(name + ".state") }
    var picture: URL { game.stateFolder.appendingPathComponent(name + ".png") }
    var exists: Bool { FileManager.default.fileExists(atPath: url.path) }
    var date: Date? { (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date }
    var image: UIImage? { (try? Data(contentsOf: picture)).flatMap(UIImage.init(data:)) }
    static func auto(_ g: Game) -> StateSlot { StateSlot(game: g, name: "auto") }
    func write(_ d: Data, _ png: Data?) throws {
        try FileManager.default.createDirectory(at: game.stateFolder, withIntermediateDirectories: true)
        try d.write(to: url, options: .atomic)
        if let png { try? png.write(to: picture, options: .atomic) }
    }
}
