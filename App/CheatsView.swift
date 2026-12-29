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

    /// Entries in the file that aren't a library cheat: items, wild Pokémon, pasted codes, imports.
    private var mine: [CheatSet] {
        let known = Set(list.match?.cheats.map(\.n) ?? [])
        return list.sets.filter { !known.contains($0.n) }
    }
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
                    if !mine.isEmpty {
                        Section("Added by you") {
                            ForEach(mine) { s in
                                Toggle(s.n.isEmpty ? "Unnamed cheat" : s.n, isOn: Binding(get: { s.on }, set: { list.set(s, on: $0) }))
                            }
                            .onDelete { i in i.map { mine[$0] }.forEach(list.remove) }
                        }
                    }
                }
                ForEach(groups, id: \.0) { name, cheats in
                    Section {
                        ForEach(cheats) { c in
                            Toggle(isOn: Binding(get: { list.isOn(c) }, set: { _ in list.toggle(c) })) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(c.n)
                                    if !c.d.isEmpty { Text(c.d).font(.caption).foregroundStyle(.secondary) }
                                }
                            }
                        }
                    } header: { Text(name) } footer: { if name == "Published codes" { Text("These come from public code lists. They load in the engine, but nobody has checked what each one does, so make a save state first.") } }
                }
                if search.isEmpty { Section { Button { showCode = true } label: { Label("Add your own code", systemImage: "plus") } } }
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
        .alert("Cheats", isPresented: Binding(get: { list.error != nil && !showCode }, set: { if !$0 { list.error = nil } })) { Button("OK") {} } message: { Text(list.error ?? "") }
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
                    if let e = list.error { Text(e).foregroundStyle(.red) } else { Text("Paste it as you found it. GameShark, Action Replay, Code Breaker and Game Genie codes are recognised for you.") }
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
