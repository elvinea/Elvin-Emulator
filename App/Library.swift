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
        t = t.trimmingCharacters(in: .whitespaces)
        for article in [", The", ", A"] {
            if let r = t.range(of: article + ":") ?? t.range(of: article + " -") {
                let sep = String(t[r].dropFirst(article.count))
                t = String(article.dropFirst(2)) + " " + t[..<r.lowerBound] + sep + t[r.upperBound...]
            }
        }
        return t.isEmpty ? base : t
    }
    static let extensions: Set<String> = ["gba", "gb", "gbc", "zip"]
    static func isGame(_ name: String) -> Bool { extensions.contains((name as NSString).pathExtension.lowercased()) }
}

/// The ROM in memory, plus what its header says it is.
struct Rom {
    let data: Data
    let system: String
    let info: [String: Any]

    enum Problem: LocalizedError {
        case unreadable, notInZip, notARom
        var errorDescription: String? {
            switch self {
            case .unreadable: return "The file couldn't be read. Try copying it again."
            case .notInZip: return "There's no .gba, .gb or .gbc game in this zip, or the zip is damaged."
            case .notARom: return "This doesn't look like a Game Boy game."
            }
        }
    }

    static func load(_ game: Game) throws -> Rom {
        guard let raw = try? Data(contentsOf: game.url), !raw.isEmpty else { throw Problem.unreadable }
        guard raw.starts(with: [0x50, 0x4B, 3, 4]) else { return try Rom(raw, name: game.file) }
        var size = 0
        var name = [CChar](repeating: 0, count: 512)
        let p = raw.withUnsafeBytes { emu_unzip_rom($0.baseAddress!, raw.count, &size, &name, name.count) }
        guard let p else { throw Problem.notInZip }
        defer { emu_free(p) }
        return try Rom(Data(bytes: p, count: size), name: game.file)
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
    /// Bumped whenever a picture on the shelf may have changed.
    @Published private(set) var version = 0

    init() { Folders.make(); refresh() }

    func refresh() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: Folders.games.path)) ?? []
        games = names.filter { Game.isGame($0) && !$0.hasPrefix(".") }.map(Game.init(file:))
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        version += 1
    }

    /// Copies games, saves and mGBA cheat files picked in the Files app. Returns a message if something was left out.
    func add(_ urls: [URL]) -> String? {
        var left: [String] = []
        for u in urls {
            let ok = u.startAccessingSecurityScopedResource()
            defer { if ok { u.stopAccessingSecurityScopedResource() } }
            let name = u.lastPathComponent
            guard let to = Library.destination(for: name), let d = try? Data(contentsOf: u) else { left.append(name); continue }
            if FileManager.default.fileExists(atPath: to.path), !Game.isGame(name) { left.append(name + " (already here)"); continue }
            do { try d.write(to: to, options: .atomic) } catch { left.append(name) }
        }
        refresh()
        return left.isEmpty ? nil : "Not added: " + left.joined(separator: ", ")
    }

    nonisolated static func destination(for name: String) -> URL? {
        switch (name as NSString).pathExtension.lowercased() {
        case "gba", "gb", "gbc", "zip": return Folders.games.appendingPathComponent(name)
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
