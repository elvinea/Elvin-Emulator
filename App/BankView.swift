import EmuCore
import SwiftUI
import UniformTypeIdentifiers

/// The bank: pick a place, look through its boxes, tap a Pokémon to move it.
struct BankView: View {
    @StateObject private var bank: PokeBank
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    private let start: Game?
    @State private var at: PokeBank.Place?
    @State private var box = 0
    @State private var mons: [Mon?] = []
    @State private var picked: Spot?
    @State private var events = false
    @State private var dex = false
    @State private var practising = false
    @State private var removing = false
    @State private var why = false
    @State private var note: String?
    private struct Spot: Identifiable { let mon: Mon, slot: Int; var id: UUID { mon.id } }

    init(start: Game? = nil, practice: Bool = false) { self.start = start; _bank = StateObject(wrappedValue: PokeBank(practice: practice)) }

    var body: some View {
        VStack(spacing: 14) {
            header
            dexBar
            places
            if let at { pager(at); grid(at) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Look.wall(bank.practice).ignoresSafeArea())
        .onAppear { if at == nil { go(bank.places.first { start != nil && $0.game == start } ?? bank.places[0]) } }
        .sheet(item: $picked) { s in
            if let at { MonView(bank: bank, mon: s.mon, place: at, box: box, slot: s.slot) { said in picked = nil; look(); if let said { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { note = said } } } }
        }
        .sheet(isPresented: $dex) { DexView(bank: bank) { s in dex = false; go(s.place); box = s.box; look() } }
        .sheet(isPresented: $events, onDismiss: look) { EventsView(bank: bank) }
        .fullScreenCover(isPresented: $practising) { BankView(practice: true).environmentObject(library) }
        .alert("Bank", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) { Button("OK") {} } message: { Text(note ?? "") }
        .confirmationDialog("Remove \(at?.title ?? "")?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { if let p = at { bank.remove(p); go(bank.places[0]) } }
        } message: { Text("Any Pokémon still in it go too. The file you added it from isn't touched.") }
        .alert("Games the bank can't use", isPresented: $why) { Button("OK") {} } message: { Text(bank.others.prefix(8).map { "\($0.game.title): \($0.why)" }.joined(separator: "\n\n")) }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: { RoundButton(symbol: "chevron.left", name: bank.practice ? "Leave practice" : "Leave the bank") }
            Text(bank.practice ? "Practice bank" : "Bank").font(Look.font(27)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Button { events = true } label: { RoundButton(symbol: "gift.fill", name: "Events") }.accessibilityIdentifier("events")
            Menu {
                if bank.practice { Button { bank.startAgain(); if let f = bank.places.first { go(f) } } label: { Label("Put the practice saves back", systemImage: "arrow.counterclockwise") } }
                else {
                    if let at, at.loose { Button(role: .destructive) { removing = true } label: { Label("Remove \(at.title)", systemImage: "trash") } }
                    Button { practising = true } label: { Label("Practise with pretend saves", systemImage: "graduationcap") }
                    if !bank.others.isEmpty { Button { why = true } label: { Label("Where are my other games?", systemImage: "questionmark.circle") } }
                }
            } label: { RoundButton(symbol: "ellipsis", name: "More") }.accessibilityLabel("More")
        }
        .padding(.horizontal, 16).padding(.top, 8)
    }
    private var dexBar: some View {
        Button { dex = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "book.closed.fill").font(.system(size: 17, weight: .bold)).foregroundStyle(Look.lime)
                Text("Pokédex").font(Look.font(17)); Spacer()
                Text("\(bank.dexCount) of \(DexPage.all.count)").font(Look.font(15, .medium))
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold))
            }
            .foregroundStyle(.white).padding(.horizontal, 16).frame(height: 48).background(Look.ink, in: RoundedRectangle(cornerRadius: 16)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.horizontal, 16).accessibilityIdentifier("dex")
    }
    private var places: some View {
        ScrollViewReader { row in ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(bank.places) { p in
                    Button { go(p) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(p.title).font(Look.font(17)).lineLimit(1)
                            Text(p.isBank ? "\(bank.count) kept" : p.trainer.isEmpty ? "Gen \(p.gen)" : "Gen \(p.gen), \(p.trainer)").font(Look.font(13, .medium)).lineLimit(1)
                        }
                        .foregroundStyle(p == at ? Look.ink : .white).padding(.horizontal, 16).frame(minHeight: 56).background(p == at ? Look.lime : Look.ink, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("place-\(p.id)").accessibilityAddTraits(p == at ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        .onChange(of: at?.id) { _, id in if let id { withAnimation { row.scrollTo(id) } } } }
    }
    private func pager(_ p: PokeBank.Place) -> some View {
        HStack {
            Button { turn(-1, p) } label: { RoundButton(symbol: "arrow.left", name: "Previous box") }
            Spacer()
            Text(box < 0 ? "Party" : "Box \(box + 1)").font(Look.font(21)).foregroundStyle(.white).contentTransition(.numericText())
            Spacer()
            Button { turn(1, p) } label: { RoundButton(symbol: "arrow.right", name: "Next box") }
        }
        .padding(.horizontal, 16)
    }
    private func grid(_ p: PokeBank.Place) -> some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(Array(mons.enumerated()), id: \.offset) { i, m in
                    if let m { Button { picked = Spot(mon: m, slot: i) } label: { MonTile(mon: m) }.buttonStyle(.plain) }
                    else { RoundedRectangle(cornerRadius: 14).fill(Look.under(bank.practice)).frame(height: 74).accessibilityHidden(true) }
                }
            }
            .padding(.horizontal, 16)
            if mons.allSatisfy({ $0 == nil }) { Text(p.isBank && bank.count == 0 ? "Nothing here yet. Pick a game above, then tap a Pokémon to move it." : "This one's empty.").font(Look.font(16, .medium)).foregroundStyle(.white).multilineTextAlignment(.center).padding(20) }
            Text(bank.practice ? "These saves are pretend, so nothing here touches your games." : "The bank reads each game's own save. Save inside the game before you come here.").font(Look.font(14, .medium)).foregroundStyle(Look.soft).multilineTextAlignment(.center).padding(16)
        }
        .scrollIndicators(.hidden)
    }
    private func go(_ p: PokeBank.Place) { at = p; box = p.isBank ? 0 : p.current; look() }
    private func turn(_ by: Int, _ p: PokeBank.Place) { let low = p.isBank ? 0 : -1, n = p.boxes - low; box = low + (box - low + by + n) % n; look() }
    private func look() {
        guard let p = at, let now = bank.places.first(where: { $0 == p }) ?? bank.places.first else { return }
        at = now; mons = bank.mons(now, box: box)
    }
}

struct MonTile: View {
    let mon: Mon
    private static let colours = [0xFF9D5C, 0x8FE08A, 0xFFD35C, 0x8FD8FF, 0xD5D0E6, 0xFF8FB8, 0xC3B2FF, 0x8DF0C4]
    static func colour(_ m: Mon) -> Color { Color(hex: colours[(m.species * 5 + m.species / 8) % colours.count]) }
    var body: some View {
        VStack(spacing: 2) {
            Text(mon.title).font(Look.font(15)).lineLimit(1).minimumScaleFactor(0.6)
            HStack(spacing: 3) {
                Text("Lv \(mon.level)").font(Look.font(13, .semibold))
                if mon.gender < 2 { Text(mon.gender == 0 ? "♂" : "♀").font(.system(size: 13, weight: .bold)) }
                if mon.shiny { Image(systemName: "sparkles").font(.system(size: 12, weight: .bold)) }
            }
            if !mon.item.isEmpty { Capsule().fill(Look.ink.opacity(0.7)).frame(width: 18, height: 4) }
        }
        .foregroundStyle(Look.ink).padding(.horizontal, 5).frame(maxWidth: .infinity).frame(height: 74).background(Self.colour(mon), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .ignore).accessibilityLabel("\(mon.title), level \(mon.level)\(mon.shiny ? ", shiny" : "")").accessibilityAddTraits(.isButton)
    }
}

/// One Pokémon: what it is, where it can go, and evolving it.
struct MonView: View {
    @ObservedObject var bank: PokeBank
    let mon: Mon, place: PokeBank.Place, box: Int, slot: Int
    let done: (String?) -> Void
    @State private var asking: Ask?
    @State private var problem: String?
    @State private var releasing = false
    private struct Ask: Identifiable { let to: PokeBank.Place?, title: String, text: String; var id: String { title } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Pokémon", value: kind)
                    LabeledContent("Level", value: "\(mon.level)")
                    if !mon.nature.isEmpty { LabeledContent("Nature", value: mon.nature); LabeledContent("Ability", value: mon.ability) }
                    if !mon.item.isEmpty { LabeledContent("Holding", value: mon.item) }
                    LabeledContent("Trainer", value: "\(mon.trainer), \(String(format: "%05d", mon.number))")
                    LabeledContent("Moves", value: mon.moves.joined(separator: ", "))
                }
                if !mon.evolves.isEmpty || !mon.needs.isEmpty {
                    Section {
                        if mon.evolves.isEmpty { Text("Needs to hold \(mon.needs) first").foregroundStyle(.secondary) }
                        else { Button { ask(nil) } label: { Label("Evolve into \(mon.evolves)", systemImage: "sparkles") }.accessibilityIdentifier("evolve") }
                    } header: { Text("Trade evolution") } footer: { Text(mon.evolves.isEmpty ? "Give it the item in its game, save, then come back." : "Just as if you'd traded it. If it's holding the item it needs, that gets used up.") }
                }
                Section {
                    ForEach(bank.places.filter { $0 != place }) { p in row(p) }
                } header: { Text("Move to") } footer: { Text("Gen 1 to 5 games count, one generation up or down at a time. To go further, move it into a game in between first.") }
                if place.isBank { Section { Button("Release", role: .destructive) { releasing = true } } }
            }
            .navigationTitle(mon.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { done(nil) } } }
            .alert(asking?.title ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { a in
                Button(a.to == nil ? "Evolve" : "Move") { act(a) }
                Button("Cancel", role: .cancel) {}
            } message: { Text($0.text) }
            .alert("Couldn't do that", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button("OK") {} } message: { Text(problem ?? "") }
            .confirmationDialog("Release \(mon.title)?", isPresented: $releasing, titleVisibility: .visible) {
                Button("Release", role: .destructive) { attempt { try bank.release(box: box, slot: slot); done("\(mon.title) was released.") } }
            } message: { Text("It can't be brought back.") }
        }
        .preferredColorScheme(.dark)
    }
    private var kind: String { let sex = ["♂", "♀"]; return mon.name + (mon.gender < 2 ? " " + sex[mon.gender] : "") + (mon.shiny ? ", shiny" : "") }
    private func row(_ p: PokeBank.Place) -> some View {
        let r = Result { try bank.plan(mon, to: p) }
        var no: String?; if case .failure(let e) = r { no = e.localizedDescription }
        return Button { if no == nil { ask(p) } } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(p.title).foregroundStyle(no == nil ? Color.accentColor : .secondary)
                if let no { Text(no).font(.subheadline).foregroundStyle(Color(white: 0.7)) } else if !p.isBank, p.gen != mon.gen { Text("Gen \(mon.gen) to Gen \(p.gen)").font(.subheadline).foregroundStyle(.secondary) }
            }
        }
        .accessibilityRemoveTraits(no == nil ? [] : .isButton).accessibilityIdentifier("to-\(p.id)")
    }
    /// Says everything that'll change before anything does.
    private func ask(_ p: PokeBank.Place?) {
        var t: [String] = []
        if let p { t = ((try? bank.plan(mon, to: p))?.notes ?? []).map { $0 + "." } }
        let games = [place, p].compactMap { $0?.game }
        if games.contains(where: { StateSlot.auto($0).exists }) { t.append((games.count > 1 ? "Both games" : games[0].title) + " will start from the last save made inside the game. Anything you've done since then is lost.") }
        if !games.isEmpty { t.append("Loading an older save state would undo this. A copy of each save is kept under Restore.") }
        asking = Ask(to: p, title: p.map { "Move \(mon.title) to \($0.title)?" } ?? "Evolve \(mon.title)?", text: t.joined(separator: "\n\n"))
    }
    private func act(_ a: Ask) {
        attempt {
            if let p = a.to { let b = try bank.move(mon, from: place, box: box, slot: slot, to: p); done("\(mon.title) is in \(p.title), Box \(b + 1).") }
            else { try bank.evolve(mon, in: place, box: box, slot: slot); done("\(mon.title) evolved into \(mon.evolves).") }
        }
    }
    private func attempt(_ f: () throws -> Void) { do { try f() } catch { problem = error.localizedDescription } }
}

/// Event Pokémon, three ways: cards, tickets and codes.
struct EventsView: View {
    @ObservedObject var bank: PokeBank
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Pref.cheats) private var codes = false
    @State private var picking = false
    @State private var dropping: (place: PokeBank.Place, card: PokeBank.Gift)?
    @State private var cheats: Launch?
    @State private var note: String?
    private func ticketHelp(_ p: PokeBank.Place) -> String { p.gen == 2 ? "You catch it yourself. Give the ball to Kurt in Azalea Town, come back a day later, then take it to the shrine in Ilex Forest." : p.kind == 5 ? "You catch it yourself. Go to the harbour in Lilycove City once you've beaten the game." : p.kind == 6 ? "You catch these yourself. Go to the harbour in Lilycove City. The Old Sea Map works as soon as you get there. The others need you to beat the game first." : "You catch these yourself. Go to the harbour in Vermilion City once you have the Rainbow Pass." }
    private var hoenn: [PokeBank.Place] { bank.places.filter { $0.gen == 3 || $0.kind == Int(BANK_C) } }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { EventList(bank: bank) } label: { Label("Event list", systemImage: "gift") }.accessibilityIdentifier("event-list")
                } footer: { Text("Real giveaways from Gen 1 to 5. Gen 4 and 5 cards go into your game's Mystery Gift, and you collect them there. Older ones go into the bank.") }
                ForEach(bank.places.filter { $0.games != 0 }) { p in
                    let g = bank.gifts(p)
                    if !g.cards.isEmpty {
                        Section {
                            ForEach(g.cards) { c in
                                Button { dropping = (p, c) } label: { HStack { VStack(alignment: .leading, spacing: 2) { Text(c.title).foregroundStyle(.primary); Text(c.waiting ? "Waiting for you in the game" : "Collected").font(.subheadline).foregroundStyle(.secondary) }; Spacer(); Image(systemName: "trash") } }
                            }
                        } header: { Text("Mystery Gift in \(p.title): \(g.cards.count) of \(g.room)") } footer: { Text(p.gen == 4 ? "Collect them from the delivery man in any Poké Mart." : "Collect them from the delivery man in any Pokémon Center.") }
                    }
                }
                Section {
                    Button { picking = true } label: { Label("Add a card, Pokémon or save file", systemImage: "doc.badge.plus") }
                } header: { Text("From a file") } footer: { Text("For files you already have: .pk1 to .pk5, .wc4, .pcd, .pgt and .pgf. The Pokémon goes into the bank. A whole save (.sav) full of event Pokémon gets its own place in the bank, so you can move out the ones you want.") }
                if hoenn.isEmpty { Section { Text("Add a Crystal, Ruby, Sapphire, Emerald, FireRed or LeafGreen save first.").foregroundStyle(.secondary) } header: { Text("Event tickets") } }
                ForEach(hoenn) { p in
                    Section {
                        ForEach(0..<PokeBank.tickets.count, id: \.self) { i in
                            let has = bank.ticket(i, p)
                            if has != Int(BANK_TICKET_NO) {
                                Button { do { try bank.give(i, p); note = i == 4 ? "The GS Ball is waiting. Walk into Goldenrod City's Pokémon Center and you'll be given it." : "\(PokeBank.tickets[i]) is in the Key Items pocket. Take it to the ferry." } catch { note = error.localizedDescription } } label: {
                                    HStack { VStack(alignment: .leading, spacing: 2) { Text(PokeBank.tickets[i]); Text(PokeBank.ticketFor[i]).font(.subheadline).foregroundStyle(.secondary) }; Spacer(); if has == Int(BANK_TICKET_HAS) { Image(systemName: "checkmark").accessibilityLabel("You have it") } }
                                }
                                .disabled(has != Int(BANK_TICKET_CAN)).accessibilityIdentifier("ticket-\(i)-\(p.id)")
                            }
                        }
                    } header: { Text("Tickets for \(p.title)") } footer: { Text(ticketHelp(p)) }
                }
                Section {
                    Toggle("Allow cheat codes", isOn: $codes)
                    if codes { ForEach(library.games) { g in Button(g.title) { do { cheats = Launch(game: g, rom: try Rom.load(g)) } catch { note = error.localizedDescription } } } }
                } header: { Text("Codes") } footer: { Text("For event codes from an Action Replay, GameShark or R4 list. Pick the game, then Codes from the web. A DS game can read an R4's usrcheat.dat there. This is the same switch as the one in Settings.") }
            }
            .navigationTitle("Events").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.data], allowsMultipleSelection: true) { r in
                guard case .success(let us) = r else { return }
                var said: [String] = []
                for u in us {
                    let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
                    guard let d = try? Data(contentsOf: u) else { said.append("\(u.lastPathComponent) couldn't be read."); continue }
                    do { if let p = try bank.keep(save: d, name: u.lastPathComponent) { said.append("\(p.title) is now in the row at the top of the bank."); continue }; let (m, _) = try bank.add(file: d); said.append("\(m.title), level \(m.level), is in the bank.") } catch { said.append("\(u.lastPathComponent): \(error.localizedDescription)") }
                }
                note = said.joined(separator: "\n\n")
            }
            .sheet(item: $cheats) { CheatsView(list: CheatList(game: $0.game, rom: $0.rom)) }
            .alert("Delete this card?", isPresented: Binding(get: { dropping != nil }, set: { if !$0 { dropping = nil } }), presenting: dropping) { x in
                Button("Delete", role: .destructive) { do { try bank.removeGift(x.card.id, from: x.place) } catch { note = error.localizedDescription } }
                Button("Cancel", role: .cancel) {}
            } message: { x in Text(x.card.waiting ? "You haven't collected \(x.card.title) yet. Deleting the card deletes the gift too." : "You've already collected this one, so you'll only lose the card.") }
            .alert("Events", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) { Button("OK") {} } message: { Text(note ?? "") }
        }
        .preferredColorScheme(.dark)
    }
}

/// Every giveaway the app knows. Picking one fetches it and puts it where it goes.
struct EventList: View {
    @ObservedObject var bank: PokeBank
    @State private var gen = 4
    @State private var search = ""
    @State private var picked: GameEvent?
    @State private var busy: Int?
    @State private var note: String?
    private var found: [GameEvent] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return GameEvent.all.filter { q.isEmpty ? $0.gen == gen : $0.name.localizedCaseInsensitiveContains(q) || $0.note.localizedCaseInsensitiveContains(q) }
    }
    var body: some View {
        List {
            if search.isEmpty { Section { Picker("Generation", selection: $gen) { ForEach(1..<6, id: \.self) { Text("Gen \($0)").tag($0) } }.pickerStyle(.segmented) } }
            Section {
                ForEach(found) { e in
                    Button { choose(e) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) { Text(e.name); if !e.about.isEmpty { Text(e.about).font(.subheadline).foregroundStyle(.secondary) } }
                            Spacer()
                            if busy == e.id { ProgressView() } else if !search.isEmpty { Text("Gen \(e.gen)").font(.subheadline).foregroundStyle(.secondary) }
                        }
                    }
                    .disabled(busy != nil).accessibilityIdentifier("event-\(e.name)")
                }
            } footer: { Text(found.isEmpty ? "No match." : "The files come from Project Pokémon's public events gallery, so you need to be online.") }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Pokémon, item or event")
        .navigationTitle("Event list").navigationBarTitleDisplayMode(.inline)
        .alert(picked?.name ?? "", isPresented: Binding(get: { picked != nil }, set: { if !$0 { picked = nil } }), presenting: picked) { e in
            ForEach(bank.places.filter(e.fits)) { p in Button("Mystery Gift in \(p.title)") { get(e, p) } }
            if e.canBank { Button("Straight into the bank") { get(e, nil) } }
            Button("Cancel", role: .cancel) {}
        } message: { e in
            let g = bank.places.filter(e.fits).compactMap(\.game).filter { StateSlot.auto($0).exists }
            Text(g.isEmpty ? "Where should it go?" : "Where should it go? A game you put it in will start from the last save made inside it. Anything you've done since then is lost.")
        }
        .alert("Event list", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) { Button("OK") {} } message: { Text(note ?? "") }
    }
    private func choose(_ e: GameEvent) {
        if bank.places.contains(where: e.fits) { picked = e }
        else if e.canBank { get(e, nil) }
        else { note = "This one has to be collected in the game. It needs a save from \(e.forGames)." }
    }
    private func get(_ e: GameEvent, _ p: PokeBank.Place?) {
        busy = e.id
        Task { @MainActor in
            do {
                let d = try await e.fetch()
                if let p { try bank.gift(d, to: p); note = "It's in Mystery Gift in \(p.title). Open the game and talk to the delivery man in any \(p.gen == 4 ? "Poké Mart" : "Pokémon Center") to collect it." }
                else { let (m, _) = try bank.add(file: d); note = "\(m.title), level \(m.level), is in the bank." }
            } catch { note = error.localizedDescription }
            busy = nil
        }
    }
}

/// Every Pokémon up to Gen 5, and which you've got across the bank and all your games.
struct DexView: View {
    @ObservedObject var bank: PokeBank
    let show: (PokeBank.Spot) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var which = 0
    @State private var gen = 0
    @State private var search = ""
    private var pages: [DexPage] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return DexPage.all.filter { p in
            (gen == 0 || p.gen == gen) && (which == 0 || (which == 1) == bank.has(p.id)) && (q.isEmpty || p.name.localizedCaseInsensitiveContains(q) || "\(p.id)" == q)
        }
    }
    var body: some View {
        NavigationStack {
            let found = pages, all = DexPage.all.filter { gen == 0 || $0.gen == gen }
            ScrollView {
                VStack(spacing: 14) {
                    Picker("Show", selection: $which) { Text("All").tag(0); Text("Caught").tag(1); Text("Missing").tag(2) }.pickerStyle(.segmented)
                    Picker("Generation", selection: $gen) { Text("All").tag(0); ForEach(1..<6, id: \.self) { Text("Gen \($0)").tag($0) } }.pickerStyle(.segmented)
                    Text("\(all.filter { bank.has($0.id) }.count) of \(all.count) caught").font(Look.font(17)).foregroundStyle(.white)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                        ForEach(found) { p in NavigationLink(value: p.id) { DexTile(page: p, bank: bank) }.buttonStyle(.plain) }
                    }
                    if found.isEmpty { Text(search.isEmpty ? "Nothing here." : "No match.").font(Look.font(16, .medium)).foregroundStyle(.white).padding(20) }
                    Text("Counts the bank and every game it can read. A lighter outline means a game says you've caught it, but you don't have one now.").font(Look.font(14, .medium)).foregroundStyle(Look.soft).multilineTextAlignment(.center).padding(.vertical, 12)
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden).background(Look.wall(bank.practice).ignoresSafeArea())
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Name or number")
            .navigationTitle("Pokédex").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .navigationDestination(for: Int.self) { DexPageView(page: .at($0), bank: bank, show: show) }
        }
        .preferredColorScheme(.dark)
    }
}

struct DexTile: View {
    let page: DexPage
    let bank: PokeBank
    var body: some View {
        let have = bank.yours[page.id] != nil, was = bank.caught[page.id] != nil
        VStack(spacing: 2) {
            Text(String(format: "%03d", page.id)).font(Look.font(13, .medium))
            Text(page.name).font(Look.font(15)).lineLimit(1).minimumScaleFactor(0.6)
        }
        .foregroundStyle(have ? Look.ink : .white).padding(.horizontal, 5).frame(maxWidth: .infinity).frame(height: 62)
        .background(have ? Look.lime : Look.under(bank.practice), in: RoundedRectangle(cornerRadius: 14))
        .overlay { if was && !have { RoundedRectangle(cornerRadius: 14).strokeBorder(Look.lime, lineWidth: 2) } }
        .accessibilityElement(children: .ignore).accessibilityLabel("\(page.name), number \(page.id), \(have ? "you have it" : was ? "caught before" : "missing")").accessibilityAddTraits(.isButton)
    }
}

struct DexPageView: View {
    let page: DexPage
    @ObservedObject var bank: PokeBank
    let show: (PokeBank.Spot) -> Void
    var body: some View {
        let have = bank.yours[page.id] ?? [], got = bank.caught[page.id] ?? []
        Form {
            Section {
                LabeledContent("Number", value: "\(page.id)")
                LabeledContent("Type", value: page.types.joined(separator: ", "))
                LabeledContent("First seen in", value: "Gen \(page.gen)")
                if have.isEmpty && got.isEmpty { LabeledContent("Status", value: bank.seen.contains(page.id) ? "Seen, not caught" : "Missing") }
            }
            if !have.isEmpty {
                Section { ForEach(have, id: \.self) { s in Button { show(s) } label: { LabeledContent(s.place.title, value: s.box < 0 ? "Party" : "Box \(s.box + 1)") } } } header: { Text("Where yours are") } footer: { Text("Tap one to open that box.") }
            }
            if !got.isEmpty { Section("Caught in") { ForEach(got) { Text($0.title) } } }
            if page.from > 0 { Section("Evolves from") { other(page.from, page.how) } }
            if !page.to.isEmpty { Section { ForEach(page.to, id: \.self) { other($0, DexPage.at($0).how) } } header: { Text("Evolves into") } footer: { Text("These are the Black and White rules. Older games can differ.") } }
        }
        .navigationTitle(page.name).navigationBarTitleDisplayMode(.inline)
    }
    private func other(_ n: Int, _ how: String) -> some View {
        NavigationLink(value: n) {
            VStack(alignment: .leading, spacing: 2) {
                Text(DexPage.at(n).name); Text(how).font(.subheadline).foregroundStyle(.secondary)
                if bank.yours[n] != nil { Text("You have one").font(.subheadline).foregroundStyle(Look.lime) }
            }
        }
    }
}
