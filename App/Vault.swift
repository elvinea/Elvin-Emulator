import EmuCore
import Foundation

/// Backing saves up, putting them back, and keeping the old one whenever something replaces it.
enum Vault {
    enum Problem: LocalizedError, Equatable {
        case none, notASave, badZip, nothing, disk
        var errorDescription: String? {
            switch self {
            case .none: return "There's no save for this game yet. Save inside the game first."
            case .notASave: return "That doesn't look like a save file. It needs to be a .sav, or a backup made by this app."
            case .badZip: return "That zip is damaged, or it isn't a backup made by this app."
            case .nothing: return "That backup doesn't have a save for this game."
            case .disk: return "That couldn't be written. Check the iPhone has free space."
            }
        }
    }
    static let folder = Folders.docs.appendingPathComponent("Backups", isDirectory: true)
    private static let fm = FileManager.default
    private static func own(_ g: Game) -> URL { folder.appendingPathComponent(g.base, isDirectory: true) }

    static func hasSave(_ g: Game) -> Bool { ((try? fm.attributesOfItem(atPath: g.saveURL.path)[.size]) as? Int ?? 0) > 0 }

    /// Copies the save, and where you'd got to, before something changes them. Keeps the last ten.
    @discardableResult static func keep(_ g: Game) -> URL? {
        guard hasSave(g) || StateSlot.auto(g).exists else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH.mm.ss.SSS"
        let to = own(g).appendingPathComponent(f.string(from: Date()), isDirectory: true)
        do {
            try fm.createDirectory(at: to, withIntermediateDirectories: true)
            if hasSave(g) { try fm.copyItem(at: g.saveURL, to: to.appendingPathComponent(g.base + ".sav")) }
            for u in [StateSlot.auto(g).url, StateSlot.auto(g).picture] where fm.fileExists(atPath: u.path) { try fm.copyItem(at: u, to: to.appendingPathComponent(u.lastPathComponent)) }
        } catch { return nil }
        for old in kept(g).dropFirst(10) { try? fm.removeItem(at: old) }
        return to
    }
    /// Newest first.
    static func kept(_ g: Game) -> [URL] {
        ((try? fm.contentsOfDirectory(at: own(g), includingPropertiesForKeys: nil)) ?? []).filter { !$0.lastPathComponent.hasPrefix(".") }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
    static func when(_ u: URL) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH.mm.ss.SSS"
        return f.date(from: u.lastPathComponent)
    }
    /// Goes back to a copy made by `keep`.
    static func goBack(_ g: Game, to u: URL) throws {
        let save = try? Data(contentsOf: u.appendingPathComponent(g.base + ".sav"))
        let state = try? Data(contentsOf: u.appendingPathComponent("auto.state")), png = try? Data(contentsOf: u.appendingPathComponent("auto.png"))
        keep(g)
        do {
            if let save { try save.write(to: g.saveURL, options: .atomic) } else { try? fm.removeItem(at: g.saveURL) }
            forget(g)
            if let state { try StateSlot.auto(g).write(state, png) }
        } catch { throw Problem.disk }
    }
    /// "Where you'd got to" holds the old save in memory, so it has to go when the save changes, or it would bring the old one back.
    static func forget(_ g: Game) { for u in [StateSlot.auto(g).url, StateSlot.auto(g).picture] { try? fm.removeItem(at: u) } }

    /// Puts a save file in place for a game. Takes a plain save, or a backup zip.
    static func restore(_ d: Data, name: String, to g: Game) throws {
        if d.starts(with: [0x50, 0x4B, 3, 4]) {
            let files = try Zip.read(d)
            let saves = files.filter { ($0.name as NSString).pathExtension.lowercased() == "sav" }
            guard let s = saves.first(where: { (($0.name as NSString).lastPathComponent as NSString).deletingPathExtension == g.base }) ?? (saves.count == 1 ? saves[0] : nil) else { throw Problem.nothing }
            try restore(s.data, name: s.name, to: g)
            return
        }
        let save = try plain(d)
        keep(g)
        do { try save.write(to: g.saveURL, options: .atomic) } catch { throw Problem.disk }
        forget(g)
    }
    /// Checks it could be a save, and trims what the DeSmuME emulator adds to the end of its own.
    static func plain(_ d: Data) throws -> Data {
        var s = d
        if d.count > 122, d.suffix(122).range(of: Data("|<--Snip above here".utf8)) != nil || d.suffix(16) == Data("|-DESMUME SAVE-|".utf8) { s = d.prefix(d.count - 122) }
        let start = String(decoding: s.prefix(300), as: UTF8.self).lowercased()
        guard s.count >= 512, s.count <= 64 << 20, !start.contains("<html"), !start.contains("<!doctype"), !start.hasPrefix("rar!"), !s.starts(with: [0x37, 0x7A, 0xBC, 0xAF]), !s.starts(with: [0x89, 0x50, 0x4E, 0x47]) else { throw Problem.notASave }
        let t = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: t) }
        try s.write(to: t)
        var head = [UInt8](repeating: 0, count: 512)
        guard emu_identify(t.path, &head) == 0 else { throw Problem.notASave }   // that's a game, not a save
        return Data(s)
    }

    /// The game's own save, ready to share. Other emulators can read it too.
    static func export(_ g: Game) throws -> URL {
        guard hasSave(g) else { throw Problem.none }
        return try out(g.base + ".sav") { try fm.copyItem(at: g.saveURL, to: $0) }
    }
    /// Save, save states and cheats, in one zip. nil means every game.
    static func exportAll(_ g: Game?) throws -> URL {
        var files: [Zip.File] = []
        func add(_ dir: URL, _ prefix: String) {
            for u in ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey])) ?? []).sorted(by: { $0.path < $1.path }) where !u.lastPathComponent.hasPrefix(".") {
                if (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    if prefix == "States/", g == nil || u.lastPathComponent == g!.base { add(u, prefix + u.lastPathComponent + "/") }
                } else if prefix.hasPrefix("States/") || g == nil || u.deletingPathExtension().lastPathComponent == g!.base, let d = try? Data(contentsOf: u), !d.isEmpty { files.append(.init(name: prefix + u.lastPathComponent, data: d)) }
            }
        }
        add(Folders.saves, "Saves/"); add(Folders.states, "States/"); add(Folders.cheats, "Cheats/")
        if g == nil, let b = try? Data(contentsOf: PokeBank.folder.appendingPathComponent("bank.dat")) { files.append(.init(name: "Bank/bank.dat", data: b)) }
        if g == nil, let b = try? Data(contentsOf: PokeBank.folder.appendingPathComponent("names.json")) { files.append(.init(name: "Bank/names.json", data: b)) }
        if g == nil { add(PokeBank.folder.appendingPathComponent("Saves"), "Bank/Saves/") }
        guard !files.isEmpty else { throw Problem.none }
        return try out((g?.base ?? "Game Shelf") + " backup.zip") { try Zip.write(files).write(to: $0) }
    }
    /// Puts back everything in a backup of every game. Returns how many games had a save in it.
    static func restoreAll(_ d: Data) throws -> Int {
        let files = try Zip.read(d).compactMap { f -> (Zip.File, URL)? in
            let p = f.name.split(separator: "/", omittingEmptySubsequences: false).map(String.init), ext = (f.name as NSString).pathExtension
            guard p.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") && !$0.contains("\\") }) else { return nil }
            if p.count == 2, p[0] == "Saves", ext == "sav" { return (f, Folders.saves.appendingPathComponent(p[1])) }
            if p.count == 2, p[0] == "Cheats", ext == "cheats" { return (f, Folders.cheats.appendingPathComponent(p[1])) }
            if p == ["Bank", "bank.dat"], f.data.starts(with: Data("GSB1".utf8)) { return (f, PokeBank.folder.appendingPathComponent("bank.dat")) }
            if p == ["Bank", "names.json"], (try? JSONSerialization.jsonObject(with: f.data)) is [String: String] { return (f, PokeBank.folder.appendingPathComponent("names.json")) }
            if p.count == 3, p[0] == "Bank", p[1] == "Saves", ext == "sav" { return (f, PokeBank.folder.appendingPathComponent("Saves").appendingPathComponent(p[2])) }
            if p.count == 3, p[0] == "States", ["state", "png"].contains(ext) { return (f, Folders.states.appendingPathComponent(p[1]).appendingPathComponent(p[2])) }
            return nil
        }
        guard !files.isEmpty else { throw Problem.badZip }
        let bases = Set(files.filter { !$0.0.name.hasPrefix("Bank/") }.map { (f, u) in f.name.hasPrefix("States/") ? u.deletingLastPathComponent().lastPathComponent : u.deletingPathExtension().lastPathComponent })
        for b in bases { let g = Game(file: b + ".gba"); keep(g); if files.contains(where: { $0.0.name == "Saves/\(b).sav" }) { forget(g) } }
        let now = PokeBank.folder.appendingPathComponent("bank.dat"), was = PokeBank.folder.appendingPathComponent("bank before restore.dat")
        if files.contains(where: { $0.0.name == "Bank/bank.dat" }), fm.fileExists(atPath: now.path) { try? fm.removeItem(at: was); try? fm.copyItem(at: now, to: was) }
        do {
            for (f, u) in files { try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try f.data.write(to: u, options: .atomic) }
        } catch { throw Problem.disk }
        return files.filter { $0.0.name.hasPrefix("Saves/") }.count
    }
    private static func out(_ name: String, _ fill: (URL) throws -> Void) throws -> URL {
        let dir = fm.temporaryDirectory.appendingPathComponent("Share", isDirectory: true)
        try? fm.removeItem(at: dir)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let u = dir.appendingPathComponent(name)
        do { try fill(u) } catch { throw Problem.disk }
        return u
    }
}

/// Just enough of the zip format to write backups and read them back.
enum Zip {
    struct File { let name: String, data: Data }
    static func crc(_ d: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        d.withUnsafeBytes { for x in $0 { c = table[Int((c ^ UInt32(x)) & 0xFF)] ^ (c >> 8) } }
        return c ^ 0xFFFF_FFFF
    }
    private static let table: [UInt32] = (0..<256).map { n in (0..<8).reduce(UInt32(n)) { c, _ in c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 } }
    static func write(_ files: [File]) -> Data {
        var out = Data(), list = Data()
        func put(_ d: inout Data, _ v: Int, _ n: Int) { for i in 0..<n { d.append(UInt8(truncatingIfNeeded: v >> (8 * i))) } }
        for f in files {
            let name = Data(f.name.utf8), at = out.count, c = Int(crc(f.data))
            var head = Data()
            put(&head, 20, 2); put(&head, 0x800, 2); put(&head, 0, 2); put(&head, 0, 2); put(&head, 0x21, 2)   // stored, names in UTF-8
            put(&head, c, 4); put(&head, f.data.count, 4); put(&head, f.data.count, 4); put(&head, name.count, 2); put(&head, 0, 2)
            put(&out, 0x04034B50, 4); out += head; out += name; out += f.data
            put(&list, 0x02014B50, 4); put(&list, 20, 2); list += head; put(&list, 0, 2); put(&list, 0, 2); put(&list, 0, 2); put(&list, 0, 4); put(&list, at, 4); list += name
        }
        let at = out.count
        out += list
        put(&out, 0x06054B50, 4); put(&out, 0, 4); put(&out, files.count, 2); put(&out, files.count, 2); put(&out, list.count, 4); put(&out, at, 4); put(&out, 0, 2)
        return out
    }
    static func read(_ data: Data) throws -> [File] {
        let z = [UInt8](data)
        func u(_ o: Int, _ n: Int) -> Int { o >= 0 && o + n <= z.count ? (0..<n).reduce(0) { $0 | Int(z[o + $1]) << (8 * $1) } : 0 }
        var e = z.count - 22
        while e >= 0, e > z.count - 65558, u(e, 4) != 0x06054B50 { e -= 1 }
        guard e >= 0, u(e, 4) == 0x06054B50 else { throw Vault.Problem.badZip }
        var p = u(e + 16, 4), files: [File] = [], total = 0
        for _ in 0..<u(e + 10, 2) {
            guard u(p, 4) == 0x02014B50 else { throw Vault.Problem.badZip }
            let how = u(p + 10, 2), sum = UInt32(u(p + 16, 4)), packed = u(p + 20, 4), size = u(p + 24, 4), nl = u(p + 28, 2), at = u(p + 42, 4)
            guard p + 46 + nl <= z.count else { throw Vault.Problem.badZip }
            let name = String(decoding: z[(p + 46)..<(p + 46 + nl)], as: UTF8.self), from = at + 30 + u(at + 26, 2) + u(at + 28, 2)
            p += 46 + nl + u(p + 30, 2) + u(p + 32, 2)
            if name.hasSuffix("/") { continue }
            total += size
            guard u(at, 4) == 0x04034B50, from + packed <= z.count, total <= 1 << 30 else { throw Vault.Problem.badZip }
            let d: Data
            if how == 0, packed == size { d = Data(z[from..<(from + size)]) }
            else if how == 8, size > 0, let r = z.withUnsafeBytes({ emu_inflate($0.baseAddress! + from, packed, size) }) { d = Data(bytes: r, count: size); emu_free(r) }
            else { throw Vault.Problem.badZip }
            guard crc(d) == sum else { throw Vault.Problem.badZip }
            files.append(File(name: name, data: d))
        }
        return files
    }
}
