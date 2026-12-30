import EmuCore
import SwiftUI

/// What to open: a game on its own, linked to another on this phone, or linked to another phone.
struct Launch: Identifiable {
    enum Link { case none, pair(Game, Rom), phone(LinkSession) }
    let id = UUID()
    let game: Game, rom: Rom
    /// Where to start from. nil is the title screen.
    var from: StateSlot?
    var link = Link.none
}

struct PlayerView: View {
    let launch: Launch
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var cheats: CheatList
    @StateObject private var pads = Controllers()
    @State private var emulator: Emulator?
    @State private var failed = false
    @State private var menu = false
    @State private var fast = false
    @State private var touch: UInt32 = 0
    @State private var pad: UInt32 = 0
    @State private var chosen = 0
    @State private var waiting = false
    @State private var over: String?
    @AppStorage(Pref.smooth) private var smooth = false
    @AppStorage(Pref.padOpacity) private var opacity = 0.6
    @AppStorage(Pref.fastSpeed) private var speed = 3
    @AppStorage(Pref.dsScreens) private var dsMode = 0

    init(launch: Launch) {
        self.launch = launch
        _cheats = StateObject(wrappedValue: CheatList(game: launch.game, rom: launch.rom))
    }
    /// Whether a game's on the screen.
    @MainActor static var playing = false
    private var session: LinkSession? { if case .phone(let s) = launch.link { return s }; return nil }
    private var isPair: Bool { if case .pair = launch.link { return true }; return false }
    private var linked: Bool { isPair || session != nil }
    private var gba: Bool { launch.rom.system == "GBA" }

    var body: some View {
        GeometryReader { g in
            let full = CGSize(width: g.size.width + g.safeAreaInsets.leading + g.safeAreaInsets.trailing, height: g.size.height + g.safeAreaInsets.top + g.safeAreaInsets.bottom)
            let insets = UIEdgeInsets(top: g.safeAreaInsets.top, left: g.safeAreaInsets.leading, bottom: g.safeAreaInsets.bottom, right: g.safeAreaInsets.trailing)
            let plain = isPair ? PadLayout(dsSize: full, insets: insets, mode: 0, pad: !pads.inUse, pair: gba ? 2 / 3 : 0.9, shoulders: gba)
                : launch.rom.isDS ? PadLayout(dsSize: full, insets: insets, mode: dsMode, pad: !pads.inUse) : PadLayout(size: full, insets: insets, isGBA: gba, pad: !pads.inUse)
            let layout = linked ? plain.without(.fast) : plain   // linked games can't be sped up
            ZStack(alignment: .topLeading) {
                Look.ink
                if let e = emulator {
                    ScreenView(emulator: e, smooth: smooth, frames: layout.screens)
                    if isPair, layout.screens.indices.contains(chosen) {
                        let r = layout.screens[chosen]
                        Rectangle().strokeBorder(Look.lime, lineWidth: 3).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY).allowsHitTesting(false)
                    }
                    PadHost(layout: layout, strength: full.width > full.height ? opacity : 1, fast: $fast, keys: { touch = $0; send() }, menu: { menu = true }, touched: { pads.screenTouched() },
                            swap: { if isPair { choose(1 - chosen) } else { dsMode = (dsMode + 1) % 3 } }, stylus: { e.touch($0) }, pick: isPair ? { choose($0) } : nil, fourWay: launch.rom.fourWay)
                    if waiting, !menu {
                        Text("Waiting for \(session?.box?.peer(0) ?? "the other phone")…").font(Look.font(17)).foregroundStyle(.white).padding(.horizontal, 18).padding(.vertical, 12)
                            .background(Look.ink.opacity(0.9), in: Capsule()).position(x: layout.screen.midX, y: layout.screen.midY).allowsHitTesting(false)
                    }
                }
            }
            .frame(width: full.width, height: full.height)
            .ignoresSafeArea()
        }
        .background(Look.ink.ignoresSafeArea())
        .persistentSystemOverlays(.hidden).statusBarHidden()
        .defersSystemGestures(on: .all)
        .preferredColorScheme(.dark)
        .onAppear(perform: begin)
        .onChange(of: fast) { if linked, fast { fast = false } else { emulator?.setSpeed(fast ? speed : 1) } }
        .onChange(of: speed) { emulator?.setSpeed(fast ? speed : 1) }
        .onChange(of: menu) { if menu { hold() } else { go() } }
        .onChange(of: phase) {
            if phase == .active { go() } else { hold() }
            if phase == .background { keep() }
        }
        .sheet(isPresented: $menu) {
            if let e = emulator {
                if linked { LinkMenu(launch: launch, close: { menu = false }, quit: quit) }
                else { GameMenu(game: launch.game, emulator: e, cheats: cheats, fast: $fast, close: { menu = false }, quit: quit) }
            }
        }
        .alert("This game won't start", isPresented: $failed) { Button("Back to games") { PlayerView.playing = false; session?.finish(nil); dismiss() } } message: { Text("The engine couldn't read it. Try copying the game again.") }
        .alert("The link has ended", isPresented: Binding(get: { over != nil }, set: { if !$0 { over = nil } })) {
            Button("OK") { if launch.rom.isDS { over = nil } else { quit() } }
        } message: { Text((over ?? "") + (launch.rom.isDS ? " Your game carries on." : " Anything you saved in the game is safe.")) }
    }

    private func begin() {
        guard emulator == nil else { return }
        PlayerView.playing = true
        let made: Emulator?
        switch launch.link {
        case .none: made = Emulator(game: launch.game, rom: launch.rom, cheats: Pref.bool(Pref.cheats, false) ? cheats.text : "")
        case .pair(let g, let r): Vault.keep(launch.game); Vault.keep(g); made = Emulator(launch.game, launch.rom, with: g, r)
        case .phone(let s):
            if launch.rom.isDS { Vault.keep(launch.game) }
            made = s.box.flatMap { launch.rom.isDS ? Emulator(game: launch.game, rom: launch.rom, cheats: "", wireless: $0) : Emulator(game: launch.game, net: $0) }
        }
        guard let e = made else { failed = true; return }
        if let from = launch.from, from.exists, !linked || launch.rom.isDS { _ = e.load(from: from) }
        emulator = e
        if !linked, Pref.bool(Pref.cheats, false) { cheats.changed = { [weak e] in e?.setCheats($0) } }
        e.onWaiting = { waiting = $0 }
        let box = session?.box
        e.onLinkEnd = { why in menu = false; over = LinkSession.why(why, box?.peer(0) ?? "", "") }
        pads.onKeys = { pad = $0; send() }
        pads.onMenu = { menu.toggle() }
        pads.onFast = { fast = $0 }
        pads.isDS = e.isDS; pads.fourWay = launch.rom.fourWay
        pads.start()
        UIApplication.shared.isIdleTimerDisabled = true
        e.play()
    }
    private func choose(_ n: Int) { emulator?.setKeys(0); emulator?.chosen = n; chosen = n; send() }
    private func send() { emulator?.setKeys(touch | pad) }
    private func go() { if phase == .active, !menu { emulator?.play() } }
    private func hold() { emulator?.pause(); touch = 0; pad = 0 }
    private func keep() { if let e = emulator, !linked || launch.rom.isDS { try? e.save(to: .auto(launch.game)) } }
    private func quit() {
        PlayerView.playing = false
        hold(); keep()
        pads.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        let e = emulator
        emulator = nil
        menu = false; over = nil
        e?.close()
        session?.finish(nil)
        dismiss()
    }
}

/// The menu while two games are linked. States, cheats and fast forward would put the two out of step.
private struct LinkMenu: View {
    let launch: Launch, close: () -> Void, quit: () -> Void
    @State private var sure = false
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button(action: close) { Label("Keep playing", systemImage: "play.fill") }
                } footer: {
                    if case .pair = launch.link { Text("Tap a picture, or the arrows between the top buttons, to pick which game the buttons work.") } else { Text("The other phone waits while this menu is open.") }
                }
                Section {
                    Button { sure = true } label: { Label("Unplug and go back", systemImage: "xmark.circle") }
                } footer: { Text("Finish any trade first, and save inside the game if you want to keep what you've done. Save states, cheats and fast forward are off while you're linked.") }
            }
            .navigationTitle(launch.game.title).navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
        .confirmationDialog("Stop linking?", isPresented: $sure, titleVisibility: .visible) { Button("Unplug", role: .destructive, action: quit) }
    }
}

struct GameMenu: View {
    let game: Game, emulator: Emulator
    @ObservedObject var cheats: CheatList
    @Binding var fast: Bool
    let close: () -> Void, quit: () -> Void
    @AppStorage(Pref.fastSpeed) private var speed = 3
    @State private var slots: [StateSlot] = []
    @State private var tick = 0
    @State private var note: String?
    @State private var overwrite: StateSlot?
    @State private var restarting = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button(action: close) { Label("Keep playing", systemImage: "play.fill") }
                    if Pref.bool(Pref.cheats, false) { NavigationLink { CheatsList(list: cheats) } label: {
                        HStack { Label("Cheats", systemImage: "star.fill"); Spacer(); if cheats.onCount > 0 { Text("\(cheats.onCount) on").foregroundStyle(.secondary) } }
                    } }
                    Toggle(isOn: $fast) { Label("Fast forward \(speed)×", systemImage: "forward.fill") }
                }
                if emulator.isDS {
                    Section {
                        Button { emulator.blow(); close() } label: { Label("Blow into the microphone", systemImage: "wind") }
                        Button { emulator.shutLid(); close() } label: { Label("Close and open the DS", systemImage: "laptopcomputer") }
                    } footer: { if let r = emulator.measured { Text(r >= 97 ? "Running at full speed." : "Running at \(r)% speed.") } }
                }
                Section {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 14) {
                        ForEach(slots, id: \.name) { SlotCard(slot: $0, save: ask, load: load) }
                    }
                    .id(tick).padding(.vertical, 6)
                } header: { Text("Save states") } footer: { Text(note ?? "These are snapshots of this exact moment. Saving inside the game works as normal too.") }
                Section {
                    Button { restarting = true } label: { Label("Restart game", systemImage: "arrow.counterclockwise") }
                    Button(action: quit) { Label("Leave game", systemImage: "square.grid.2x2") }
                }
            }
            .navigationTitle(game.title).navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.large])
        .onAppear { slots = (1...4).map { StateSlot(game: game, name: "\($0)") } }
        .confirmationDialog("Replace this save state?", isPresented: Binding(get: { overwrite != nil }, set: { if !$0 { overwrite = nil } }), titleVisibility: .visible, presenting: overwrite) { s in
            Button("Replace", role: .destructive) { save(s) }
        }
        .confirmationDialog("Restart the game?", isPresented: $restarting, titleVisibility: .visible) {
            Button("Restart", role: .destructive) { emulator.reset(); close() }
        } message: { Text("Anything you haven't saved will be lost.") }
    }
    private func ask(_ s: StateSlot) { if s.exists { overwrite = s } else { save(s) } }
    private func save(_ s: StateSlot) {
        do { try emulator.save(to: s); note = "Saved to slot \(s.name)." } catch { note = "That didn't save. Check the iPhone has free space." }
        tick += 1
    }
    private func load(_ s: StateSlot) { if emulator.load(from: s) { close() } else { note = "That save state couldn't be opened." } }
}

private struct SlotCard: View {
    let slot: StateSlot, save: (StateSlot) -> Void, load: (StateSlot) -> Void
    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(.quaternary)
                if let i = slot.image { Image(uiImage: i).resizable().interpolation(.none).aspectRatio(contentMode: .fit) } else { Text("Empty").foregroundStyle(.secondary) }
            }
            .aspectRatio(1.5, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 10))
            Text(slot.date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Slot \(slot.name)").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button("Save") { save(slot) }.frame(maxWidth: .infinity).accessibilityIdentifier("save-\(slot.name)")
                Button("Load") { load(slot) }.frame(maxWidth: .infinity).disabled(!slot.exists).accessibilityIdentifier("load-\(slot.name)")
            }
            .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
        }
    }
}
