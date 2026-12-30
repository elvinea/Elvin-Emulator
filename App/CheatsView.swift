import SwiftUI

/// Cheats opened from the shelf, without the game running.
struct CheatsView: View {
    @StateObject var list: CheatList
    @Environment(\.dismiss) private var dismiss
    init(list: CheatList) { _list = StateObject(wrappedValue: list) }
    var body: some View {
        NavigationStack {
            CheatsList(list: list).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct CheatsList: View {
    @ObservedObject var list: CheatList
    @State private var search = ""
    @State private var showCode = false
    @State private var showWeb = false

    /// Entries in the file that aren't a library cheat: items, wild Pokémon, pasted codes, imports.
    private var mine: [CheatSet] {
        list.sets.filter { !list.known.contains($0.n) }
    }
    /// DS games can have thousands, so those get a short list of the best ones and a folder for each kind.
    private var isBig: Bool { (list.match?.cheats.count ?? 0) > 150 }
    private var groups: [(String, [Cheat])] {
        let all = (list.match?.cheats ?? []).filter { search.isEmpty || ($0.n + " " + $0.d + " " + $0.c).localizedCaseInsensitiveContains(search) }
        var order: [String] = [], by: [String: [Cheat]] = [:]
        for c in all { if by[c.c] == nil { order.append(c.c) }; by[c.c, default: []].append(c) }
        order.sort { a, b in a != "Published codes" && b == "Published codes" }
        return order.map { ($0, by[$0]!) }
    }

    var body: some View {
        List {
            if let m = list.match {
                if !m.note.isEmpty && search.isEmpty {
                    Section { Label(m.note, systemImage: m.kind == "exact" ? "checkmark.seal" : m.kind.hasPrefix("hack") ? "exclamationmark.triangle" : "info.circle").font(.subheadline).foregroundStyle(m.kind == "exact" ? .green : m.kind.hasPrefix("hack") ? .orange : .secondary) }
                }
                if search.isEmpty {
                    if !m.items.isEmpty || !m.species.isEmpty {
                        Section {
                            if !m.items.isEmpty { NavigationLink { ItemPicker(list: list, match: m) } label: { Label("Give me any item", systemImage: "bag") } }
                            if !m.species.isEmpty { NavigationLink { WildPicker(list: list, match: m) } label: { Label("Choose the next wild Pokémon", systemImage: "leaf") } }
                        }
                    }
                    Section {
                        Button { showWeb = true } label: { Label("Get codes from the web", systemImage: "globe") }
                        Button { showCode = true } label: { Label("Add your own code", systemImage: "plus") }
                    }
                    if !mine.isEmpty {
                        Section("Added by you") {
                            ForEach(mine) { s in
                                Toggle(s.n.isEmpty ? "Unnamed cheat" : s.n, isOn: Binding(get: { s.on }, set: { list.set(s, on: $0) }))
                            }
                            .onDelete { i in i.map { mine[$0] }.forEach(list.remove) }
                        }
                    }
                }
                if isBig {
                    if search.isEmpty {
                        let on = m.cheats.filter(list.isOn)
                        if !on.isEmpty { Section("Switched on") { ForEach(on) { CheatRow(list: list, cheat: $0) } } }
                        let best = m.cheats.filter { ($0.p ?? 0) > 0 }.sorted { ($0.p ?? 0) < ($1.p ?? 0) }
                        if !best.isEmpty {
                            Section { ForEach(best) { CheatRow(list: list, cheat: $0) } } header: { Text("Most useful") } footer: { Text("Where it says Press, the cheat waits until you press those buttons in the game.") }
                        }
                        Section("Everything") {
                            ForEach(groups, id: \.0) { name, cheats in
                                NavigationLink { CheatFolder(list: list, name: name, cheats: cheats) } label: { LabeledContent(name, value: "\(cheats.count)") }
                            }
                        }
                        Section {} footer: { Text("These come from public code lists. Nobody has checked every one, so make a save state before trying a new one.") }
                    } else {
                        let found = groups.flatMap(\.1)
                        Section { ForEach(found.prefix(200)) { CheatRow(list: list, cheat: $0, showGroup: true) } } footer: { if found.count > 200 { Text("Showing the first 200 of \(found.count). Type more to narrow it down.") } }
                    }
                } else {
                    ForEach(groups, id: \.0) { name, cheats in
                        Section {
                            ForEach(cheats) { CheatRow(list: list, cheat: $0) }
                        } header: { Text(name) } footer: { if name == "Published codes" { Text("These come from public code lists. They load in the engine, but nobody has checked what each one does, so make a save state first.") } }
                    }
                }
            } else {
                HStack(spacing: 12) { ProgressView(); Text("Finding cheats for this game…") }
            }
        }
        .searchable(text: $search, prompt: "Search cheats")
        .overlay { if !search.isEmpty && groups.isEmpty && list.match != nil { ContentUnavailableView.search(text: search) } }
        .navigationTitle("Cheats").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { if list.onCount > 0 { Button("All off") { list.allOff() } } } }
        .task { await list.findMatch() }
        .sheet(isPresented: $showCode) { OwnCode(list: list) }
        .sheet(isPresented: $showWeb) { WebCodes(list: list) }
        .alert("Cheats", isPresented: Binding(get: { list.error != nil && !showCode && !showWeb }, set: { if !$0 { list.error = nil } })) { Button("OK") {} } message: { Text(list.error ?? "") }
    }
}

private struct CheatRow: View {
    @ObservedObject var list: CheatList
    let cheat: Cheat
    var showGroup = false
    var body: some View {
        let help = [showGroup ? cheat.c : "", cheat.d].filter { !$0.isEmpty }.joined(separator: " · ")
        Toggle(isOn: Binding(get: { list.isOn(cheat) }, set: { _ in list.toggle(cheat) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(cheat.n)
                if !help.isEmpty { Text(help).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}

private struct CheatFolder: View {
    @ObservedObject var list: CheatList
    let name: String, cheats: [Cheat]
    var body: some View {
        List(cheats) { CheatRow(list: list, cheat: $0) }.navigationTitle(name).navigationBarTitleDisplayMode(.inline)
    }
}

private struct ItemPicker: View {
    @ObservedObject var list: CheatList
    let match: CheatMatch
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var amount = 99
    private var gba: Bool { list.rom.system == "GBA" }
    var body: some View {
        List {
            Section { Picker("How many", selection: $amount) { ForEach([1, 10, 99, 999].filter { $0 <= match.itemMax }, id: \.self) { Text("\($0)").tag($0) } }.pickerStyle(.segmented) } header: { Text("How many") } footer: {
                Text(gba ? "The item goes into your PC's item storage, replacing whatever is in that slot. Take it out, then switch the cheat off." : "The item goes into your bag, replacing the one in that slot. You need at least that many items already for it to show.")
            }
            Section {
                ForEach(match.items.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { i in
                    Button { if list.take(CheatEngine.shared.addItem(list.sets, list.rom, i, amount)) { dismiss() } } label: { Text(i.name).foregroundStyle(.primary) }
                }
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search \(match.items.count) items")
        .navigationTitle("Give me any item").navigationBarTitleDisplayMode(.inline)
    }
}

private struct WildPicker: View {
    @ObservedObject var list: CheatList
    let match: CheatMatch
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var level = 50.0
    var body: some View {
        List {
            Section {
                if match.wildLevel {
                    HStack { Text("Level \(Int(level))").monospacedDigit().frame(width: 84, alignment: .leading); Slider(value: $level, in: 2...100, step: 1) { Text("Level") } }
                }
            } footer: { Text(match.wildHelp) }
            Section {
                ForEach(match.species.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { m in
                    Button { if list.take(CheatEngine.shared.addWild(list.sets, list.rom, m, Int(level))) { dismiss() } } label: { Text(m.name).foregroundStyle(.primary) }
                }
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Pokémon")
        .navigationTitle("Next wild Pokémon").navigationBarTitleDisplayMode(.inline)
    }
}

private struct OwnCode: View {
    @ObservedObject var list: CheatList
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var code = ""
    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                Section {
                    TextEditor(text: $code).font(.body.monospaced()).frame(minHeight: 130).autocorrectionDisabled().textInputAutocapitalization(.characters).accessibilityLabel("Code")
                } header: { Text("Code") } footer: {
                    if let e = list.error { Text(e).foregroundStyle(.red) } else { Text("Paste it as you found it. " + (list.rom.isDS ? "DS games use Action Replay codes: pairs of 8 letters and numbers." : "GameShark, Action Replay, Code Breaker and Game Genie codes are recognised for you.")) }
                }
            }
            .navigationTitle("Your own code").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { list.error = nil; dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { list.error = nil; if list.take(CheatEngine.shared.addOwn(list.sets, name: name, code: code, sys: list.rom.system)) { dismiss() } }.disabled(code.isEmpty)
                }
            }
        }
    }
}

/// Finds codes on a web page, in a file or in copied text, and adds the ones you tick.
private struct WebCodes: View {
    @ObservedObject var list: CheatList
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var link = ""
    @State private var busy = false
    @State private var picking = false
    @State private var problem: String?
    @State private var r4 = R4Cheats.kept
    @State private var found: [CheatEngine.Found] = []
    @State private var ticked = Set<CheatEngine.Found>()
    @State private var search = ""

    private var title: String { list.match?.title.isEmpty == false ? list.match!.title.replacingOccurrences(of: #"\s*\(.*"#, with: "", options: .regularExpression) : list.game.title }
    private var shown: [CheatEngine.Found] { search.isEmpty ? found : found.filter { $0.n.localizedCaseInsensitiveContains(search) } }

    var body: some View {
        NavigationStack {
            Group { if found.isEmpty { ways } else { results } }
                .navigationTitle(found.isEmpty ? "Codes from the web" : "\(found.count) found").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { if found.isEmpty { Button("Close") { dismiss() } } else { Button("Back") { found = []; ticked = []; search = "" } } }
                    ToolbarItem(placement: .confirmationAction) {
                        if !found.isEmpty { Button(ticked.isEmpty ? "Add" : "Add \(ticked.count)") { if list.take(CheatEngine.shared.addFound(list.sets, found.filter(ticked.contains), sys: list.rom.system)) { dismiss() } }.disabled(ticked.isEmpty) }
                    }
                }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data, .text]) { r in
            guard case .success(let u) = r else { return }
            let ok = u.startAccessingSecurityScopedResource()
            defer { if ok { u.stopAccessingSecurityScopedResource() } }
            if let d = try? Data(contentsOf: u), d.count <= (R4Cheats.isOne(d) ? R4Cheats.limit : WebCodes.limit) { use(d) } else { problem = "That file couldn't be read, or it's too big to be a list of codes." }
        }
    }

    private var ways: some View {
        Form {
            if let problem { Section { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red) } }
            Section {
                Button { if let u = CheatEngine.shared.searchLink(title, sys: list.rom.system) { openURL(u) } } label: { Label("Search for \(title) codes", systemImage: "magnifyingglass") }
            } footer: { Text("Opens in your browser. When you find a page with codes, copy its link, or copy the codes themselves, and come back here.") }
            if list.rom.isDS {
                Section {
                    if r4 { Button { if let d = try? Data(contentsOf: R4Cheats.file) { use(d) } } label: { Label("Look in your R4 file", systemImage: "sdcard") } }
                    Button { picking = true } label: { Label(r4 ? "Choose a different R4 file" : "Choose usrcheat.dat", systemImage: "folder") }
                } header: { Text("From an R4 card") } footer: { Text("The file is in the __rpg or _rpg folder on the card, under cheats. You only need to pick it once.") }
            }
            Section("Use a link") {
                TextField("Link to the page or file", text: $link).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                Button { Task { await fetch() } } label: { HStack { Text("Get codes"); if busy { Spacer(); ProgressView() } } }.disabled(busy || link.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Section {
                PasteButton(payloadType: String.self) { t in Task { @MainActor in use(Data((t.first ?? "").utf8)) } }
                Button { picking = true } label: { Label("Choose a file", systemImage: "folder") }
            } header: { Text("Or use copied text or a file") } footer: { Text("Works with web pages, plain lists, RetroArch .cht files, mGBA .cheats files and R4 usrcheat.dat files.") }
        }
    }

    private var results: some View {
        List {
            Section {
                Button(ticked.count == shown.count ? "Untick all" : "Tick all") { ticked = ticked.count == shown.count ? [] : Set(shown) }
                ForEach(shown, id: \.self) { c in
                    Button { if ticked.remove(c) == nil { ticked.insert(c) } } label: {
                        HStack {
                            Image(systemName: ticked.contains(c) ? "checkmark.circle.fill" : "circle").foregroundStyle(ticked.contains(c) ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.n.isEmpty ? "Unnamed code" : c.n).foregroundStyle(.primary)
                                Text(c.l.prefix(2).joined(separator: "  ") + (c.l.count > 2 ? "  and \(c.l.count - 2) more" : "")).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                    }.accessibilityAddTraits(ticked.contains(c) ? .isSelected : [])
                }
            } footer: { Text("They're added switched off. Check the page was for your version of the game, and make a save state before trying one.") }
        }
        .searchable(text: $search, prompt: "Search these codes")
    }

    private static let limit = 8 << 20
    private func use(_ d: Data) {
        if R4Cheats.isOne(d) {
            do {
                found = try R4Cheats.codes(d, for: list.game); ticked = []; problem = nil
            } catch { problem = error.localizedDescription }
            // Worth keeping even if this game isn't in it
            try? d.write(to: R4Cheats.file, options: .atomic); r4 = R4Cheats.kept
            return
        }
        let text = String(data: d, encoding: .utf8) ?? String(decoding: d, as: UTF8.self)
        let f = CheatEngine.shared.find(text, sys: list.rom.system)
        problem = f.isEmpty ? "No \(list.rom.isDS ? "Action Replay" : "cheat") codes for this kind of game were found there." : nil
        ticked = f.count == 1 ? Set(f) : []
        found = f
    }
    private func fetch() async {
        guard let u = CheatEngine.shared.fileLink(link), u.host != nil, u.scheme == "https" else { problem = "That doesn't look like a link."; return }
        busy = true; defer { busy = false }
        problem = nil
        do {
            var r = URLRequest(url: u, timeoutInterval: 30)
            r.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) GameShelf", forHTTPHeaderField: "User-Agent")
            let (d, resp) = try await URLSession.shared.data(for: r)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { problem = code == 404 ? "There's nothing at that link." : "That site wouldn't let the app read the page. Open it in your browser, copy the codes and use Paste instead."; return }
            guard d.count <= WebCodes.limit else { problem = "That page is too big to be a list of codes."; return }
            use(d)
        } catch { problem = "Couldn't open that link. Check it and your connection." }
    }
}
