import SwiftUI

@main
struct ElvinEmulatorApp: App {
    @StateObject private var library = Library()
    init() { Demo.seedIfAsked() }
    var body: some Scene {
        WindowGroup {
            LibraryView().environmentObject(library).tint(.accentColor).preferredColorScheme(.dark)
        }
    }
}

/// Settings shared between screens. Plain UserDefaults keys so @AppStorage can use them.
enum Pref {
    static let cheats = "showCheats", sound = "soundOn", silent = "soundInSilentMode", haptics = "haptics"
    static let padOpacity = "padOpacity", smooth = "smoothPicture", fastSpeed = "fastSpeed", dsScreens = "dsScreens"
    static func bool(_ k: String, _ d: Bool) -> Bool { UserDefaults.standard.object(forKey: k) as? Bool ?? d }
    static func double(_ k: String, _ d: Double) -> Double { UserDefaults.standard.object(forKey: k) as? Double ?? d }
    static func int(_ k: String, _ d: Int) -> Int { UserDefaults.standard.object(forKey: k) as? Int ?? d }
}

/// Fills the app with the built-in test program, for the automated screenshots only.
enum Demo {
    static let on = ProcessInfo.processInfo.arguments.contains("-demo")
    static func seedIfAsked() {
        guard on, let url = Bundle.main.url(forResource: "testrom", withExtension: "gba"), let rom = try? Data(contentsOf: url) else { return }
        for d in [Folders.games, Folders.saves, Folders.cheats, Folders.states, PokeBank.folder] { try? FileManager.default.removeItem(at: d) }
        Folders.make()
        for (name, code) in [("Button Test", "TEST"), ("Kanto Demo", "BPRE"), ("Hyrule Demo", "BZME"), ("Mushroom Demo", "AA2E")] {
            var r = rom
            r.replaceSubrange(0xAC..<0xB0, with: Array(code.utf8))
            try? r.write(to: Folders.games.appendingPathComponent(name + ".gba"))
        }
        if let u = Bundle.main.url(forResource: "practice-e", withExtension: "sav") { try? FileManager.default.copyItem(at: u, to: Folders.saves.appendingPathComponent("Mushroom Demo.sav")) }
        UserDefaults.standard.set(true, forKey: Pref.cheats)
        UserDefaults.standard.set(false, forKey: "shelfDS"); UserDefaults.standard.set("James", forKey: "linkName")
        if let u = Bundle.main.url(forResource: "testrom", withExtension: "nds"), var r = try? Data(contentsOf: u) {
            r.replaceSubrange(0x0C..<0x10, with: Array("CPUE".utf8))
            try? r.write(to: Folders.games.appendingPathComponent("Sinnoh Demo.nds"))
        }
    }
}
