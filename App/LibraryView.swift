import SwiftUI
import UniformTypeIdentifiers

/// The shelf: Game Boy games in one tab, DS in the other.
struct LibraryView: View {
    @EnvironmentObject private var library: Library
    @AppStorage("shelfDS") private var ds = false
    @State private var opened: Game?
    @State private var playing: Launch?
    @State private var showRepo = false
    @State private var showLink = false
    @State private var showSettings = false
    @State private var showBank = false
    @State private var picking = false
    @State private var problem: String?

    private var games: [Game] { library.games.filter { (library.system($0) == "NDS") == ds } }

    var body: some View {
        GeometryReader { g in
            VStack(spacing: 0) {
                header
                if library.games.isEmpty { empty } else { shelves(max(2, Int(g.size.width / 185))) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Look.wall(ds).ignoresSafeArea())
        .safeAreaInset(edge: .bottom) { if let g = library.latest(ds: ds) { carryOn(g) } }
        .animation(.easeOut(duration: 0.2), value: ds)
        .sheet(isPresented: $showRepo) { ReposView() }
        .sheet(isPresented: $showLink) { WebGameView() }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .fullScreenCover(item: $opened, onDismiss: library.refresh) { GameView(game: $0) }
        .fullScreenCover(item: $playing, onDismiss: library.refresh) { PlayerView(launch: $0) }
        .fullScreenCover(isPresented: $showBank, onDismiss: library.refresh) { BankView() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data, .zip], allowsMultipleSelection: true) { r in
            if case .success(let u) = r { problem = library.add(u) }
        }
        .onOpenURL { u in problem = u.scheme == "gameshelf" ? Invites.open(u.absoluteString, library: library) : library.add([u]) }
        .alert("Couldn't do that", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button("OK") {} } message: { Text(problem ?? "") }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            tab("Game Boy", false).padding(.trailing, 8); tab("DS", true)
            Spacer(minLength: 0)
            Button { showBank = true } label: { RoundButton(symbol: "archivebox.fill", name: "Bank") }.accessibilityIdentifier("bank")
            Button { showSettings = true } label: { RoundButton(symbol: "slider.horizontal.3", name: "Settings") }
            Menu {
                Button { showRepo = true } label: { Label("Copy from a repo", systemImage: "arrow.down.circle") }
                Button { showLink = true } label: { Label("Download from a link", systemImage: "link") }
                Button { picking = true } label: { Label("Add from Files", systemImage: "folder") }
            } label: { RoundButton(symbol: "plus", name: "Add games", fill: Look.lime, ink: Look.ink) }.accessibilityLabel("Add games")
        }
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 16)
    }
    private func tab(_ name: String, _ isDS: Bool) -> some View {
        Button { ds = isDS } label: {
            Text(name).font(Look.font(ds == isDS ? 25 : 20)).foregroundStyle(.white).lineLimit(1).fixedSize()
                .padding(.bottom, 6).overlay(alignment: .bottom) { Capsule().fill(ds == isDS ? Look.lime : .clear).frame(height: 5) }.frame(minHeight: 46)
        }
        .buttonStyle(.plain).accessibilityAddTraits(ds == isDS ? .isSelected : []).accessibilityIdentifier(isDS ? "tab-ds" : "tab-gb")
    }

    private func shelves(_ across: Int) -> some View {
        ScrollView {
            LazyVStack(spacing: 18) {
                ForEach(Array(stride(from: 0, to: games.count, by: across)), id: \.self) { i in
                    VStack(spacing: 0) {
                        HStack(alignment: .bottom, spacing: 18) {
                            ForEach(0..<across, id: \.self) { k in
                                if i + k < games.count {
                                    let g = games[i + k]
                                    Button { opened = g } label: { Cartridge(game: g, system: library.system(g), version: library.version) }.buttonStyle(.plain)
                                } else { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                            }
                        }
                        .padding(.horizontal, 24)
                        Look.plank(ds).frame(height: 14)
                        Look.under(ds).frame(height: 6)
                    }
                }
            }
            if games.isEmpty {
                Text(ds ? "No DS games yet. Tap + to add some." : "No Game Boy games yet. Tap + to add some.").font(Look.font(17, .medium)).foregroundStyle(.white).padding(.top, 40)
            }
        }
        .scrollIndicators(.hidden)
    }

    private func carryOn(_ g: Game) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text("Carry on playing").font(Look.font(15, .medium)).foregroundStyle(Look.soft)
                Text(g.title).font(Look.font(19)).foregroundStyle(.white).lineLimit(1)
            }
            Spacer()
            PlayButton(size: 52) { load(g) { playing = Launch(game: g, rom: $0, from: .auto(g)) } }.accessibilityIdentifier("carry-on")
        }
        .padding(.leading, 24).padding(.trailing, 10).frame(height: 72).background(Look.ink, in: Capsule())
        .padding(.horizontal, 20).padding(.bottom, 8).frame(maxWidth: 560)
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Text("Your shelf is empty").font(Look.font(28)).foregroundStyle(.white)
            Text("Copy games from a GitHub repo, download one from a link, or pick files already on this iPhone.")
                .font(Look.font(17, .medium)).foregroundStyle(.white).multilineTextAlignment(.center)
            Button("Copy from a repo") { showRepo = true }.buttonStyle(SlabStyle(fill: Look.lime, ink: Look.ink)).padding(.top, 6)
            Button("Download from a link") { showLink = true }.buttonStyle(SlabStyle())
            Button("Add from Files") { picking = true }.buttonStyle(SlabStyle())
        }
        .frame(maxWidth: 340).padding(32).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func load(_ g: Game, _ then: (Rom) -> Void) { do { then(try Rom.load(g)) } catch { problem = error.localizedDescription } }
}

/// One game: play it, link it, and look after its cheats and saves.
struct GameView: View {
    let game: Game
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var playing: Launch?
    @State private var cheats: Launch?
    @State private var linking: Launch?
    @State private var picture: UIImage?
    @State private var onCount = 0
    @AppStorage(Pref.cheats) private var showCheats = false
    @State private var bankable = false
    @State private var banking = false
    @State private var slots: [StateSlot] = []
    @State private var slot: StateSlot?
    @State private var removing = false
    @State private var backing = false
    @State private var restoring = false
    @State private var picking = false
    @State private var web = false
    @State private var webLink = ""
    @State private var share: Shared?
    @State private var note: String?
    @State private var tick = 0
    private struct Shared: Identifiable { let url: URL; var id: URL { url } }
    private var system: String { library.system(game) }
    private var ds: Bool { system == "NDS" }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                screen
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(game.title).font(Look.font(31)).lineLimit(3).minimumScaleFactor(0.6)
                        Text(played).font(Look.font(16, .semibold))
                    }
                    .foregroundStyle(.white)
                    Spacer(minLength: 0)
                    PlayButton { play(.auto(game)) }.accessibilityIdentifier("play")
                }
                HStack(spacing: 12) {
                    Button { load { linking = Launch(game: game, rom: $0) } } label: { slab("link", Look.lime, "Link up", ds ? "Experimental" : "Trade, battle") }.accessibilityIdentifier("link")
                    if bankable { Button { banking = true } label: { slab("archivebox.fill", Look.warm, "Bank", "Move Pokémon") }.accessibilityIdentifier("game-bank") }
                }
                .buttonStyle(.plain)
                if showCheats {
                    Button { load { cheats = Launch(game: game, rom: $0) } } label: { slab("star.fill", Look.gold, "Cheats", onCount == 0 ? "None on" : "\(onCount) switched on") }.accessibilityIdentifier("cheats").buttonStyle(.plain)
                }
                saves
            }
            .padding(.horizontal, 20).padding(.bottom, 24).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .background(Look.wall(ds).ignoresSafeArea())
        .ignoresSafeArea(edges: .top)
        .onAppear(perform: look)
        .fullScreenCover(item: $playing, onDismiss: look) { PlayerView(launch: $0) }
        .fullScreenCover(isPresented: $banking, onDismiss: look) { BankView(start: game) }
        .sheet(item: $cheats, onDismiss: look) { CheatsView(list: CheatList(game: $0.game, rom: $0.rom)) }
        .sheet(item: $linking) { l in LinkView(game: l.game, rom: l.rom) { go in linking = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { playing = go } } }
        .sheet(item: $share) { ShareSheet(url: $0.url) }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data, .zip]) { r in
            guard case .success(let u) = r else { return }
            let ok = u.startAccessingSecurityScopedResource()
            defer { if ok { u.stopAccessingSecurityScopedResource() } }
            guard let d = try? Data(contentsOf: u) else { note = "That file couldn't be read."; return }
            restore(d, u.lastPathComponent)
        }
        .confirmationDialog("Slot \(slot?.name ?? "")", isPresented: Binding(get: { slot != nil }, set: { if !$0 { slot = nil } }), titleVisibility: .visible, presenting: slot) { s in
            Button("Play from here") { play(s) }
        } message: { s in Text(s.date.map { "Saved " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "") }
        .confirmationDialog("Remove \(game.title)?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove game", role: .destructive) { library.remove(game); dismiss() }
        } message: { Text("Your save and cheats stay on the phone.") }
        .confirmationDialog("Back up", isPresented: $backing, titleVisibility: .visible) {
            Button("The game's save (.sav)") { hand { try Vault.export(game) } }
            Button("Save, save states and cheats (.zip)") { hand { try Vault.exportAll(game) } }
        } message: { Text("The .sav works in other emulators too.") }
        .confirmationDialog("Restore a save", isPresented: $restoring, titleVisibility: .visible) {
            Button("From Files") { picking = true }
            Button("From a link") { webLink = ""; web = true }
            ForEach(Vault.kept(game).prefix(3), id: \.self) { u in
                Button("Go back to " + (Vault.when(u)?.formatted(date: .abbreviated, time: .shortened) ?? u.lastPathComponent)) { attempt("Your save is back to how it was then.") { try Vault.goBack(game, to: u) } }
            }
        } message: { Text("Your save now is kept, so you can go back to it from here.") }
        .alert("Save from a link", isPresented: $web) {
            TextField("Link to the .sav file", text: $webLink).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Restore") { Task { do { let (d, n) = try await WebGame().fetch(webLink); restore(d, n) } catch { note = error.localizedDescription } } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Saves", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) { Button("OK") {} } message: { Text(note ?? "") }
    }

    /// The cartridge pushed into the top of the screen, with the last thing you saw.
    private var screen: some View {
        ZStack {
            Look.ink
            if let picture { Image(uiImage: picture).resizable().interpolation(.none).aspectRatio(contentMode: .fit) }
            else { Image(systemName: Look.sign(game)).font(.system(size: 96)).foregroundStyle(Look.body(game)) }
        }
        .aspectRatio(system == "GBA" ? 1.5 : ds ? 4 / 3 : 10 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .padding(EdgeInsets(top: top + 22, leading: 12, bottom: 22, trailing: 12))
        .background {
            UnevenRoundedRectangle(bottomLeadingRadius: 34, bottomTrailingRadius: 34).fill(Look.body(game))
                .overlay(alignment: .bottom) { Color.black.opacity(0.18).frame(height: 10) }
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 34, bottomTrailingRadius: 34))
        }
        .overlay(alignment: .topLeading) { Button { dismiss() } label: { RoundButton(symbol: "chevron.left", name: "Back to games", fill: Look.ink) }.padding(.leading, 22).padding(.top, top + 32) }
        .overlay(alignment: .topTrailing) {
            Menu {
                Button { play(nil) } label: { Label("Start from the title screen", systemImage: "arrow.counterclockwise") }
                Button(role: .destructive) { removing = true } label: { Label("Remove game", systemImage: "trash") }
            } label: { RoundButton(symbol: "ellipsis", name: "More", fill: Look.ink) }.accessibilityLabel("More").padding(.trailing, 22).padding(.top, top + 32)
        }
    }
    private var top: CGFloat { max(20, (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.safeAreaInsets.top ?? 20) }

    private var saves: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Saves").font(Look.font(21)).foregroundStyle(.white)
            HStack(spacing: 10) {
                ForEach(slots, id: \.name) { s in
                    Button { slot = s } label: {
                        VStack(spacing: 2) { Text(s.name).font(Look.font(22)); Text(short(s.date)).font(Look.font(14, .semibold)).lineLimit(1).minimumScaleFactor(0.7) }
                            .foregroundStyle(s.exists ? Look.ink : .white).frame(maxWidth: .infinity, minHeight: 78)
                            .background(s.exists ? Look.warm : Look.under(ds), in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain).allowsHitTesting(s.exists).accessibilityLabel("Slot \(s.name), \(short(s.date))")
                }
            }
            .id(tick)
            HStack(spacing: 10) {
                Button("Back up") { backing = true }.buttonStyle(SlabStyle(fill: Look.under(ds)))
                Button("Restore") { restoring = true }.buttonStyle(SlabStyle(fill: Look.under(ds)))
            }
        }
    }
    private func slab(_ symbol: String, _ tint: Color, _ title: String, _ under: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 24, weight: .bold)).foregroundStyle(tint).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) { Text(title).font(Look.font(19)).foregroundStyle(.white); Text(under).font(Look.font(14, .medium)).foregroundStyle(Look.soft).lineLimit(1).minimumScaleFactor(0.8) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).frame(minHeight: 84).background(Look.ink, in: RoundedRectangle(cornerRadius: 20)).contentShape(Rectangle())
    }
    private var played: String {
        let s = ds ? "DS" : system
        guard let d = StateSlot.auto(game).date else { return s + ", not played yet" }
        return s + ", played " + (Calendar.current.isDateInToday(d) ? "today" : Calendar.current.isDateInYesterday(d) ? "yesterday" : d.formatted(.dateTime.day().month()))
    }
    private func short(_ d: Date?) -> String {
        guard let d else { return "Empty" }
        if Calendar.current.isDateInToday(d) { return d.formatted(date: .omitted, time: .shortened) }
        return Date().timeIntervalSince(d) < 6 * 86400 ? d.formatted(.dateTime.weekday(.abbreviated)) : d.formatted(.dateTime.day().month(.abbreviated))
    }
    private func look() {
        library.refresh()
        picture = StateSlot.auto(game).image
        slots = (1...4).map { StateSlot(game: game, name: "\($0)") }
        bankable = (try? SaveBox(game.saveURL)) != nil
        load(quiet: true) { onCount = CheatList(game: game, rom: $0).onCount }
        tick += 1
    }
    private func load(quiet: Bool = false, _ then: (Rom) -> Void) { do { then(try Rom.load(game)) } catch { if !quiet { note = error.localizedDescription } } }
    private func play(_ from: StateSlot?) { load { playing = Launch(game: game, rom: $0, from: from) } }
    private func hand(_ f: () throws -> URL) { do { share = Shared(url: try f()) } catch { note = error.localizedDescription } }
    private func attempt(_ good: String, _ f: () throws -> Void) { do { try f(); note = good } catch { note = error.localizedDescription }; look() }
    private func restore(_ d: Data, _ name: String) { attempt("That save is in place. The one you had is under Restore if you want it back.") { try Vault.restore(d, name: name, to: game) } }
}

/// The system's own share sheet: save to Files, AirDrop, Messages and so on.
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ v: UIActivityViewController, context: Context) {}
}

/// The repos you've added. Everything copied from them stays on the phone, whatever happens to the repo later.
struct ReposView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var repos = SavedRepo.all()
    @State private var link = ""
    @State private var key = ""
    @State private var problem: String?
    @State private var path: [SavedRepo] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if !repos.isEmpty {
                    Section {
                        ForEach(repos) { r in
                            NavigationLink(value: r) {
                                VStack(alignment: .leading, spacing: 2) { Text(r.name); Text(r.owner).font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                        .onDelete { i in
                            i.forEach { KeyStore.write("", for: repos[$0].id) }
                            repos.remove(atOffsets: i); SavedRepo.store(repos)
                        }
                    } header: { Text("Your repos") } footer: { Text("Swipe left to take a repo off this list. Games you've copied stay.") }
                }
                Section {
                    TextField("Repo link, or owner/name", text: $link).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL).accessibilityIdentifier("repo-link")
                    SecureField("Access key, if it's private", text: $key).accessibilityIdentifier("repo-key")
                    Button("Add repo") { add() }.disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
                    if let problem { Text(problem).font(.subheadline).foregroundStyle(.red) }
                } header: { Text("Add a repo") } footer: {
                    Text("For files over 25 MB, attach them to a Release in the repo. The app finds those too.\n\nGames are copied onto this iPhone, so you can delete the repo afterwards and they'll still play.\n\nFor a private repo, make a key on GitHub: Settings, Developer settings, Fine-grained tokens. Choose only that repo, with Contents: Read-only. It's kept in this iPhone's Keychain.")
                }
            }
            .navigationTitle("Repos").navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: SavedRepo.self) { RepoFilesView(repo: $0) }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func add() {
        guard let r = SavedRepo(link) else { problem = "That doesn't look like a GitHub repo. Try something like github.com/name/games."; return }
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !k.isEmpty, !KeyStore.write(k, for: r.id) { problem = "The key couldn't be stored in the Keychain, so the repo wasn't added."; return }
        if !repos.contains(where: { $0.id == r.id }) { repos.append(r); SavedRepo.store(repos) }
        link = ""; key = ""; problem = nil
        path = [r]
    }
}

struct RepoFilesView: View {
    let repo: SavedRepo
    @EnvironmentObject private var library: Library
    @StateObject private var sync = RepoSync()
    @State private var key = ""
    @State private var hasKey = false

    private var name: String { repo.name }
    private var remote: GameRepo { GameRepo(owner: repo.owner, name: repo.name, token: KeyStore.read(repo.id)) }

    var body: some View {
        List {
            if let e = sync.error { Section { Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(.red) } footer: { Text("Games already copied to this iPhone aren't affected.") } }
            if let l = sync.listing {
                if l.isPublic {
                    Section { Label("This repo is public, so anyone can download what's in it. If these are your games, make it private on GitHub and add an access key here.", systemImage: "lock.open").foregroundStyle(.orange) }
                }
                files(l)
            } else if sync.busy {
                Section { HStack(spacing: 12) { ProgressView(); Text("Looking in \(name)…") } }
            }
            Section {
                SecureField(hasKey ? "Paste a new key to replace it" : "Access key, if it's private", text: $key)
                Button("Save key and check again") {
                    let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !KeyStore.write(k, for: repo.id) { sync.error = "The key couldn't be stored in the Keychain."; return }
                    key = ""; hasKey = true
                    Task { await sync.check(remote) }
                }.disabled(sync.busy || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if hasKey { Button("Forget the key", role: .destructive) { KeyStore.write("", for: repo.id); hasKey = false } }
            } header: { Text("Access key") } footer: { if hasKey { Text("A key is saved for this repo.") } }
        }
        .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(sync.copying != nil)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await sync.check(remote) } } label: { Image(systemName: "arrow.clockwise") }.disabled(sync.busy).accessibilityLabel("Check again")
            }
        }
        .interactiveDismissDisabled(sync.copying != nil)
        .task { hasKey = !KeyStore.read(repo.id).isEmpty; if sync.listing == nil { await sync.check(remote) } }
    }

    @ViewBuilder private func files(_ l: RepoListing) -> some View {
        let waiting = sync.waiting
        Section {
            if l.files.isEmpty { Text("There are no games in this repo yet. It looks for .gba, .gb, .gbc, .nds and .zip files, here and in its Releases, plus .sav and .cheats.").foregroundStyle(.secondary) }
            if !waiting.isEmpty {
                Button { Task { await sync.copy(waiting, from: remote, into: library) } } label: {
                    HStack {
                        Text(waiting.count == 1 ? "Copy 1 new file" : "Copy \(waiting.count) new files").fontWeight(.semibold)
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: Int64(waiting.reduce(0) { $0 + $1.size }), countStyle: .file)).foregroundStyle(.secondary)
                    }
                }.disabled(sync.busy)
            }
            ForEach(l.files) { f in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Game.isGame(f.name) ? Game(file: f.name).title : f.name)
                        Text(ByteCountFormatter.string(fromByteCount: Int64(f.size), countStyle: .file)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if sync.copying == f.name {
                        if f.size > 5_000_000 { Text("\(Int(sync.fraction * 100))%").monospacedDigit().foregroundStyle(.secondary) } else { ProgressView() }
                    } else {
                        switch sync.status(f) {
                        case .here: Image(systemName: "checkmark").foregroundStyle(.green).accessibilityLabel("On this iPhone")
                        case .new, .changed:
                            Button(sync.status(f) == .new ? "Copy" : "Update") { Task { await sync.copy([f], from: remote, into: library) } }
                                .buttonStyle(.bordered).buttonBorderShape(.capsule).disabled(sync.busy)
                        }
                    }
                }
            }
        } header: { Text("Games in \(name)") } footer: { if l.truncated { Text("This repo is too big for GitHub to list in full, so some files are missing here.") } }
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Pref.cheats) private var cheats = false
    @AppStorage(Pref.sound) private var sound = true
    @AppStorage(Pref.silent) private var silent = true
    @AppStorage(Pref.haptics) private var haptics = true
    @AppStorage(Pref.smooth) private var smooth = false
    @AppStorage(Pref.padOpacity) private var opacity = 0.6
    @AppStorage(Pref.fastSpeed) private var speed = 3
    @EnvironmentObject private var library: Library
    @State private var picking = false
    @State private var note: String?
    @State private var zip: URL?
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button("Back up every save") { do { zip = try Vault.exportAll(nil) } catch { note = error.localizedDescription } }
                    Button("Restore a backup") { picking = true }
                } header: { Text("Saves") } footer: { Text("One zip with the bank and every game's save, save states and cheats. It works on the iPhone and Android versions of this app.") }
                Section {
                    Toggle("Game sound", isOn: $sound)
                    Toggle("Play sound in Silent Mode", isOn: $silent).disabled(!sound)
                } header: { Text("Sound") } footer: { Text("Takes effect the next time you open a game.") }
                Section("Screen and buttons") {
                    Toggle("Smooth pixels", isOn: $smooth)
                    Toggle("Vibrate on button press", isOn: $haptics)
                    VStack(alignment: .leading) {
                        Text("Button strength when sideways")
                        Slider(value: $opacity, in: 0.2...1) { Text("Button strength when sideways") }
                    }
                }
                Section { Toggle("Show cheats", isOn: $cheats) } footer: { Text("Adds Cheats to each game and its menu. While this is off, no cheats run, even ones you've switched on before.") }
                Section("Fast forward") {
                    Picker("Speed", selection: $speed) { ForEach([2, 3, 4, 6], id: \.self) { Text("\($0)×").tag($0) } }.pickerStyle(.segmented)
                }
                Section {
                    LabeledContent("Version", value: "\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))")
                    Link("mGBA 0.10.5 by Jeffrey Pfau (MPL 2.0)", destination: URL(string: "https://github.com/mgba-emu/mgba")!)
                    Link("melonDS 1.1 by Arisotura and team (GPL 3)", destination: URL(string: "https://github.com/melonDS-emu/melonDS")!)
                    Link("Pokémon pictures downloaded from PokeAPI", destination: URL(string: "https://github.com/PokeAPI/sprites")!)
                    Link("Pokémon save formats from PKHeX (GPL 3)", destination: URL(string: "https://github.com/kwsch/PKHeX")!)
                    Link("This app's source code (GPL 3)", destination: URL(string: "https://github.com/elvinea/Elvin-Emulator")!)
                    Link("Lettering: Chakra Petch by Cadson Demak (OFL)", destination: URL(string: "https://fonts.google.com/specimen/Chakra+Petch")!)
                    Link("Published codes: libretro database", destination: URL(string: "https://github.com/libretro/libretro-database")!)
                } header: { Text("About") } footer: { Text("Your games, saves, cheats and save states are in the Files app under On My iPhone, Game Shelf.") }
            }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: Binding(get: { zip != nil }, set: { if !$0 { zip = nil } })) { if let zip { ShareSheet(url: zip) } }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.zip]) { r in
                guard case .success(let u) = r else { return }
                let ok = u.startAccessingSecurityScopedResource()
                defer { if ok { u.stopAccessingSecurityScopedResource() } }
                do { let n = try Vault.restoreAll(try Data(contentsOf: u)); library.refresh(); note = "Restored saves for \(n) game\(n == 1 ? "" : "s"). The ones you had are still under each game's Restore button." } catch { note = error.localizedDescription }
            }
            .alert("Saves", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) { Button("OK") {} } message: { Text(note ?? "") }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
