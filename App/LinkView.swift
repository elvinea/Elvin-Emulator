import EmuCore
import SwiftUI

/// Choosing who to link with: another game on this phone, or another phone.
struct LinkView: View {
    let game: Game, rom: Rom
    var invite: String?
    let play: (Launch) -> Void
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @StateObject private var link: LinkSession
    @AppStorage("linkBlue") private var blue = false
    @State private var name = LinkSession.myName
    @State private var address = ""
    @State private var problem: String?
    @State private var started = false

    init(game: Game, rom: Rom, invite: String? = nil, play: @escaping (Launch) -> Void) {
        self.game = game; self.rom = rom; self.invite = invite; self.play = play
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
                case .inviting: inviting
                case .looking: looking
                case .calling(let n): busy("Connecting to \(n)…"); if link.slow, let l = link.link { sendBack(n, l) }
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
        .onAppear { if let invite, case .idle = link.phase { link.join(invite: invite) } }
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
                Button { link.startInviting() } label: { Label("Host online", systemImage: "globe") }
                PasteRow(title: "Join with a link") { link.join(invite: $0) }
            } header: { Text("Over the internet") } footer: { Text("For a friend somewhere else. You send them a link, they tap it, and your phones connect straight to each other. Home Wi-Fi works best for whoever hosts. If you're joining, copy their link first.") }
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
    @ViewBuilder private var inviting: some View {
        Section {
            if let l = link.link, let u = URL(string: l) {
                ShareLink(item: u, message: Text("Link up with me on Game Shelf.")) { Label("Send the link", systemImage: "square.and.arrow.up") }.accessibilityIdentifier("send-link")
                Button { UIPasteboard.general.string = l } label: { Label("Copy the link", systemImage: "doc.on.doc") }
                HStack(spacing: 12) { ProgressView(); Text(link.replied ? "Got their reply. Connecting…" : "Waiting for them to tap it") }
            } else { HStack(spacing: 12) { ProgressView(); Text("Getting your link ready") } }
        } footer: { if link.link != nil { Text(way) } }
        if link.link != nil {
            Section { PasteRow(title: "Use their reply") { link.reply($0) } } header: { Text("If they send a link back") } footer: { Text("Some routers need this. Tap the link they send, or copy it and use it here. Keep this screen open until you're connected.") }
        }
    }
    private var way: String {
        let d = link.doors
        if d & EMU_WIRE_ONLINE == 0 { return "This phone doesn't seem to be on the internet, so only someone on your own network could join." }
        if d & EMU_WIRE_DOOR != 0 { return "Your router will let them in, so one tap should be enough. The link works once, and stops working when you leave this screen." }
        if d & (EMU_WIRE_STRICT | EMU_WIRE_SHARED) != 0 { return "This looks like mobile data or a strict network, which often blocks hosting. If it doesn't connect, try home Wi-Fi, or ask them to host. The link works once." }
        return "The link works once, and stops working when you leave this screen. They may need to send you one back."
    }
    @ViewBuilder private func sendBack(_ n: String, _ l: String) -> some View {
        Section {
            if let u = URL(string: l) { ShareLink(item: u, message: Text("Tap this so our phones can connect.")) { Label("Send a link back", systemImage: "square.and.arrow.up") }.accessibilityIdentifier("send-back") }
            Button { UIPasteboard.general.string = l } label: { Label("Copy the link", systemImage: "doc.on.doc") }
        } header: { Text("Not through yet") } footer: { Text("Their router needs to know you're coming. Send this link back to \(n), then keep this screen open. They need Game Shelf open too. If it still won't connect, swap round so you host.") }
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

/// A row that takes whatever link was last copied. The system's own paste button, so there's no permission question.
struct PasteRow: View {
    let title: String
    let use: (String) -> Void
    var body: some View {
        HStack {
            Text(title); Spacer()
            PasteButton(payloadType: String.self) { t in Task { @MainActor in use(t.first ?? "") } }.labelStyle(.titleOnly).buttonBorderShape(.capsule).tint(Color(red: 0.36, green: 0.24, blue: 0.85))
        }
    }
}

/// What to do with a link that opened the app.
@MainActor enum Invites {
    /// Says what's wrong, if it can't be used right now.
    static func open(_ text: String, library: Library) -> String? {
        guard let n = FarWire.read(text) else { return "That link isn't one this app knows. Ask them to send a new one." }
        if n.reply {
            guard let s = LinkSession.inviting else { return "That link is a reply to an invite that's closed. Tap Host online again and send a new one." }
            return s.reply(text) ? nil : s.trouble
        }
        if PlayerView.playing { return "\(n.name.isEmpty ? "Someone" : n.name) wants to link up. Leave the game you're in, then tap their link again." }
        if LinkSession.inviting != nil { return "You're hosting at the moment. Cancel that first, then tap their link again." }
        guard var top = (UIApplication.shared.connectedScenes.first { $0 is UIWindowScene } as? UIWindowScene)?.keyWindow?.rootViewController else { return nil }
        while let p = top.presentedViewController, !p.isBeingDismissed { top = p }
        let page = UIHostingController(rootView: JoinView(code: text, note: n).environmentObject(library).tint(.accentColor))
        page.overrideUserInterfaceStyle = .dark
        top.present(page, animated: true)
        return nil
    }
}

/// Someone's invite: which of your games do you want to link with?
struct JoinView: View {
    let code: String, note: FarWire.Note
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var linking: Launch?
    @State private var playing: Launch?
    @State private var problem: String?
    private var who: String { note.name.isEmpty ? "Someone" : note.name }
    private var games: [Game] { library.games.filter { let s = library.system($0); return note.system == "GB" ? s == "GB" || s == "GBC" : s == note.system } }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if games.isEmpty { Text("There's no \(note.system == "GBA" ? "GBA" : "Game Boy") game on this phone to link with.").foregroundStyle(.secondary) }
                    ForEach(games) { g in
                        Button { do { linking = Launch(game: g, rom: try Rom.load(g)) } catch { problem = error.localizedDescription } } label: { HStack { Text(g.title); Spacer(); Text(library.system(g)).foregroundStyle(.secondary) } }
                    }
                } header: { Text("Which game are you playing?") } footer: { Text("\(who) wants to link up. You both need a copy of both games, and you both carry on from where you left off.") }
            }
            .navigationTitle("Link up with \(who)").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
        .sheet(item: $linking) { l in LinkView(game: l.game, rom: l.rom, invite: code) { go in linking = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { playing = go } } }
        .fullScreenCover(item: $playing, onDismiss: { library.refresh(); dismiss() }) { PlayerView(launch: $0) }
        .alert("Couldn't do that", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button("OK") {} } message: { Text(problem ?? "") }
    }
}
