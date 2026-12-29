import SwiftUI

/// Choosing who to link with: another game on this phone, or another phone.
struct LinkView: View {
    let game: Game, rom: Rom
    let play: (Launch) -> Void
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @StateObject private var link: LinkSession
    @AppStorage("linkBlue") private var blue = false
    @State private var name = LinkSession.myName
    @State private var address = ""
    @State private var problem: String?
    @State private var started = false

    init(game: Game, rom: Rom, play: @escaping (Launch) -> Void) {
        self.game = game; self.rom = rom; self.play = play
        _link = StateObject(wrappedValue: LinkSession(game: game, rom: rom))
    }
    private var others: [Game] {
        let mine = rom.system == "GBA" ? ["GBA"] : ["GB", "GBC"]
        return library.games.filter { $0 != game && mine.contains(library.system($0)) }
    }

    var body: some View {
        NavigationStack {
            Form {
                switch link.phase {
                case .idle, .ended: choices
                case .hosting: hosting
                case .looking: looking
                case .calling(let n): busy("Connecting to \(n)…")
                case .asked(let n, let t): asked(n, t)
                case .starting(let n): busy("Getting ready with \(n)…")
                case .running: busy("Starting…")
                }
                if let t = link.trouble { Section { Label(t, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } }
            }
            .navigationTitle("Link up").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(link.phase == .idle ? "Close" : "Cancel") { if case .idle = link.phase { dismiss() } else { link.finish(nil) } } } }
        }
        .preferredColorScheme(.dark)
        .onChange(of: link.ready) { if link.ready { started = true; play(Launch(game: game, rom: rom, from: .auto(game), link: .phone(link))) } }
        .onDisappear { if !started { link.finish(nil) } }
        .alert("Couldn't do that", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button("OK") {} } message: { Text(problem ?? "") }
    }

    @ViewBuilder private var choices: some View {
        if case .ended(let why) = link.phase { Section { Label(why, systemImage: "info.circle") } }
        Section {
            TextField("Your name", text: $name).onChange(of: name) { LinkSession.myName = name }.accessibilityIdentifier("link-name")
            Button { link.startHosting(blue: blue) } label: { Label("Host", systemImage: "antenna.radiowaves.left.and.right") }
            Button { link.startLooking(blue: blue) } label: { Label("Join", systemImage: "magnifyingglass") }
            Toggle("Use Bluetooth too", isOn: $blue)
        } header: { Text("With another phone") } footer: {
            Text(rom.isDS ? "DS wireless is an experiment. It needs good Wi-Fi, and some games may not connect or may drop out. One of you hosts, the other joins, then use the game's own wireless menu."
                 : "One of you hosts, the other joins. Use the same Wi-Fi, or one phone's hotspot. Bluetooth is slower, so it's best for trading. You both need a copy of both games, and you both carry on from where you left off.")
        }
        if !rom.isDS {
            Section {
                if others.isEmpty { Text("There's no other \(rom.system == "GBA" ? "GBA" : "Game Boy") game on this phone to link with.").foregroundStyle(.secondary) }
                ForEach(others) { g in
                    Button { do { let r = try Rom.load(g); started = true; play(Launch(game: game, rom: rom, link: .pair(g, r))) } catch { problem = error.localizedDescription } } label: {
                        HStack { Text(g.title); Spacer(); Text(library.system(g)).foregroundStyle(.secondary) }
                    }
                }
            } header: { Text("With another game on this phone") } footer: { Text("Both games show at once, so you can trade with yourself. Tap a picture to pick which one the buttons work.") }
        }
    }
    @ViewBuilder private var hosting: some View {
        Section { HStack(spacing: 12) { ProgressView(); Text("Waiting for someone to join") } } footer: { Text("On the other phone, open their game, then Link up and Join.") }
        if let a = link.address { Section { LabeledContent("This phone's number", value: a).textSelection(.enabled) } footer: { Text("Only needed if the other phone can't see this one.") } }
    }
    @ViewBuilder private var looking: some View {
        Section {
            ForEach(link.peers) { p in Button { link.join(p) } label: { HStack { Text(p.name); Spacer(); Text(p.blue ? "Bluetooth" : "Wi-Fi").foregroundStyle(.secondary) } } }
            HStack(spacing: 12) { ProgressView(); Text(link.peers.isEmpty ? "Looking for phones that are hosting" : "Still looking").foregroundStyle(.secondary) }
        }
        Section {
            TextField("Their phone's number", text: $address).keyboardType(.numbersAndPunctuation).autocorrectionDisabled().accessibilityIdentifier("link-address")
            Button("Connect") { link.join(address: address) }.disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
        } header: { Text("Can't see them?") } footer: { Text("Some networks stop phones finding each other. Type the number shown on the phone that's hosting.") }
    }
    @ViewBuilder private func asked(_ n: String, _ t: String) -> some View {
        Section { Text("\(n) wants to link, playing \(t).").font(.headline); Button("Link up") { link.accept() }; Button("Not now", role: .destructive) { link.refuse() } }
    }
    private func busy(_ t: String) -> some View { Section { HStack(spacing: 12) { ProgressView(); Text(t) } } footer: { Text("The first time can take a moment while the phones check they have the same games.") } }
}
