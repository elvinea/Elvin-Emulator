import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var library: Library
    @State private var playing: Launch?
    @State private var cheatsFor: Launch?
    @State private var showRepo = false
    @State private var showSettings = false
    @State private var picking = false
    @State private var removing: Game?
    @State private var problem: String?

    struct Launch: Identifiable { let id = UUID(); let game: Game, rom: Rom, resume: Bool }

    var body: some View {
        NavigationStack {
            Group {
                if library.games.isEmpty { empty } else { shelf }
            }
            .navigationTitle("Games")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { showRepo = true } label: { Label("Copy from my repo", systemImage: "arrow.down.circle") }
                        Button { picking = true } label: { Label("Add from Files", systemImage: "folder") }
                    } label: { Image(systemName: "plus") }.accessibilityLabel("Add games")
                }
            }
        }
        .sheet(isPresented: $showRepo) { RepoView() }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(item: $cheatsFor) { l in CheatsView(list: CheatList(game: l.game, rom: l.rom)) }
        .fullScreenCover(item: $playing, onDismiss: library.refresh) { l in PlayerView(launch: l) }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data, .zip], allowsMultipleSelection: true) { r in
            if case .success(let u) = r { problem = library.add(u) }
        }
        .onOpenURL { problem = library.add([$0]) }
        .alert("Couldn't do that", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button("OK") {} } message: { Text(problem ?? "") }
        .confirmationDialog("Remove \(removing?.title ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { g in
            Button("Remove game", role: .destructive) { library.remove(g) }
        } message: { _ in Text("Your save and cheats stay on the phone.") }
    }

    private var shelf: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 158), spacing: 16)], spacing: 22) {
                ForEach(library.games) { g in
                    Button { open(g) } label: { Tile(game: g, version: library.version) }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button { open(g) } label: { Label("Play", systemImage: "play.fill") }
                            if StateSlot.auto(g).exists {
                                Button { open(g, resume: false) } label: { Label("Start from title screen", systemImage: "arrow.counterclockwise") }
                            }
                            Button { load(g) { cheatsFor = Launch(game: g, rom: $0, resume: true) } } label: { Label("Cheats", systemImage: "wand.and.stars") }
                            Button(role: .destructive) { removing = g } label: { Label("Remove", systemImage: "trash") }
                        }
                }
            }
            .padding(16)
        }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Text("No games yet").font(.title2.bold())
            Text("Copy them from your GitHub repo, or pick files already on this iPhone.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button { showRepo = true } label: { Text("Copy from my repo").frame(maxWidth: 260).padding(.vertical, 6) }.buttonStyle(.borderedProminent)
            Button("Add from Files") { picking = true }.padding(.top, 2)
        }
        .padding(32).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func load(_ g: Game, _ then: (Rom) -> Void) {
        do { then(try Rom.load(g)) } catch { problem = error.localizedDescription }
    }
    private func open(_ g: Game, resume: Bool = true) { load(g) { playing = Launch(game: g, rom: $0, resume: resume) } }
}

/// A game on the shelf: the last thing you saw in it, or its name on a coloured card.
private struct Tile: View {
    let game: Game, version: Int
    @State private var picture: UIImage?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                if let picture {
                    Image(uiImage: picture).resizable().interpolation(.none).aspectRatio(contentMode: .fill)
                } else {
                    let h = Double(game.title.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF } % 360) / 360
                    Rectangle().fill(Color(hue: h, saturation: 0.45, brightness: 0.42))
                    Text(game.title).font(.headline).foregroundStyle(.white).multilineTextAlignment(.center).padding(10).minimumScaleFactor(0.7)
                }
            }
            .frame(maxWidth: .infinity).aspectRatio(1.5, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.08)))
            Text(game.title).font(.subheadline.weight(.medium)).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore).accessibilityLabel(game.title).accessibilityAddTraits(.isButton)
        .task(id: version) { picture = StateSlot.auto(game).image }
    }
}

struct RepoView: View {
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @StateObject private var sync = RepoSync()
    @AppStorage(Pref.owner) private var owner = "elvinea"
    @AppStorage(Pref.repo) private var name = "gba-roms"
    @State private var key = ""
    @State private var savedKey = ""
    @State private var editing = false

    private var repo: GameRepo { GameRepo(owner: owner.trimmingCharacters(in: .whitespaces), name: name.trimmingCharacters(in: .whitespaces), token: savedKey) }

    var body: some View {
        NavigationStack {
            List {
                if let e = sync.error { Section { Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(.red) } }
                if let l = sync.listing {
                    if l.isPublic {
                        Section { Label("This repo is public, so anyone can download what's in it. Make it private in the repo's settings on GitHub.", systemImage: "lock.open").foregroundStyle(.orange) }
                    }
                    files(l)
                } else if sync.busy {
                    Section { HStack(spacing: 12) { ProgressView(); Text("Looking in \(name)…") } }
                }
                Section {
                    if editing || savedKey.isEmpty {
                        TextField("GitHub user name", text: $owner).textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("Repo name", text: $name).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Access key (needed for a private repo)", text: $key)
                        Button(sync.listing == nil ? "Connect" : "Save and check again") { connect() }.disabled(sync.busy)
                    } else {
                        LabeledContent("Repo", value: "\(owner)/\(name)")
                        Button("Change repo or key") { editing = true }
                        Button("Forget the key", role: .destructive) { KeyStore.write(""); savedKey = ""; key = ""; sync.listing = nil }
                    }
                } header: { Text("Your repo") } footer: {
                    if editing || savedKey.isEmpty {
                        Text("Make a key on GitHub: Settings, Developer settings, Fine-grained tokens. Choose only this repo and give it Contents: Read-only. It's kept in this iPhone's Keychain.")
                    }
                }
            }
            .navigationTitle("My repo").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(sync.copying != nil) }
                ToolbarItem(placement: .topBarLeading) {
                    Button { Task { await sync.check(repo) } } label: { Image(systemName: "arrow.clockwise") }.disabled(sync.busy).accessibilityLabel("Check again")
                }
            }
            .interactiveDismissDisabled(sync.copying != nil)
            .task {
                savedKey = KeyStore.read()
                if !savedKey.isEmpty { await sync.check(repo) }
            }
        }
    }

    @ViewBuilder private func files(_ l: RepoListing) -> some View {
        let waiting = sync.waiting
        Section {
            if l.files.isEmpty { Text("There are no games in this repo yet. It looks for .gba, .gb, .gbc and .zip files, plus .sav and .cheats.").foregroundStyle(.secondary) }
            if !waiting.isEmpty {
                Button { Task { await sync.copy(waiting, from: repo, into: library) } } label: {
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
                    if sync.copying == f.name { ProgressView() } else {
                        switch sync.status(f) {
                        case .here: Image(systemName: "checkmark").foregroundStyle(.green).accessibilityLabel("On this iPhone")
                        case .new, .changed:
                            Button(sync.status(f) == .new ? "Copy" : "Update") { Task { await sync.copy([f], from: repo, into: library) } }
                                .buttonStyle(.bordered).buttonBorderShape(.capsule).disabled(sync.busy)
                        }
                    }
                }
            }
        } header: { Text("Games in \(name)") } footer: { if l.truncated { Text("This repo is too big for GitHub to list in full, so some files are missing here.") } }
    }

    private func connect() {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !k.isEmpty { savedKey = k; if !KeyStore.write(k) { sync.error = "The key works for now but couldn't be stored, so you'll need to paste it again next time." }; key = "" }
        Task { await sync.check(repo); if sync.error == nil { editing = false } }
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Pref.sound) private var sound = true
    @AppStorage(Pref.silent) private var silent = true
    @AppStorage(Pref.haptics) private var haptics = true
    @AppStorage(Pref.smooth) private var smooth = false
    @AppStorage(Pref.padOpacity) private var opacity = 0.6
    @AppStorage(Pref.fastSpeed) private var speed = 3
    var body: some View {
        NavigationStack {
            Form {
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
                Section("Fast forward") {
                    Picker("Speed", selection: $speed) { ForEach([2, 3, 4, 6], id: \.self) { Text("\($0)×").tag($0) } }.pickerStyle(.segmented)
                }
                Section {
                    LabeledContent("Version", value: "\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))")
                    Link("mGBA 0.10.5 by Jeffrey Pfau (MPL 2.0)", destination: URL(string: "https://github.com/mgba-emu/mgba")!)
                    Link("Published codes: libretro database", destination: URL(string: "https://github.com/libretro/libretro-database")!)
                } header: { Text("About") } footer: { Text("Your games, saves, cheats and save states are in the Files app under On My iPhone, Elvin Emulator.") }
            }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
