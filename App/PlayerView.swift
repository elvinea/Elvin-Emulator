import SwiftUI

struct PlayerView: View {
    let launch: LibraryView.Launch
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
    @AppStorage(Pref.smooth) private var smooth = false
    @AppStorage(Pref.padOpacity) private var opacity = 0.6
    @AppStorage(Pref.fastSpeed) private var speed = 3
    @AppStorage(Pref.dsScreens) private var dsMode = 0

    init(launch: LibraryView.Launch) {
        self.launch = launch
        _cheats = StateObject(wrappedValue: CheatList(game: launch.game, rom: launch.rom))
    }

    var body: some View {
        GeometryReader { g in
            let full = CGSize(width: g.size.width + g.safeAreaInsets.leading + g.safeAreaInsets.trailing, height: g.size.height + g.safeAreaInsets.top + g.safeAreaInsets.bottom)
            let insets = UIEdgeInsets(top: g.safeAreaInsets.top, left: g.safeAreaInsets.leading, bottom: g.safeAreaInsets.bottom, right: g.safeAreaInsets.trailing)
            let layout = launch.rom.isDS ? PadLayout(dsSize: full, insets: insets, mode: dsMode, pad: !pads.inUse) : PadLayout(size: full, insets: insets, isGBA: launch.rom.system == "GBA", pad: !pads.inUse)
            ZStack(alignment: .topLeading) {
                Color(white: 0.07)
                if let e = emulator {
                    ScreenView(emulator: e, smooth: smooth, frames: layout.screens)
                    PadHost(layout: layout, strength: full.width > full.height ? opacity : 1, fast: $fast, keys: { touch = $0; send() }, menu: { menu = true }, touched: { pads.screenTouched() },
                            swap: { dsMode = (dsMode + 1) % 3 }, stylus: { e.touch($0) })
                }
            }
            .frame(width: full.width, height: full.height)
            .ignoresSafeArea()
        }
        .background(Color(white: 0.07).ignoresSafeArea())
        .persistentSystemOverlays(.hidden).statusBarHidden()
        .defersSystemGestures(on: .all)
        .preferredColorScheme(.dark)
        .onAppear(perform: begin)
        .onChange(of: fast) { emulator?.setSpeed(fast ? speed : 1) }
        .onChange(of: speed) { emulator?.setSpeed(fast ? speed : 1) }
        .onChange(of: menu) { if menu { hold() } else { go() } }
        .onChange(of: phase) {
            if phase == .active { go() } else { hold() }
            if phase == .background { keep() }
        }
        .sheet(isPresented: $menu) {
            if let e = emulator { GameMenu(game: launch.game, emulator: e, cheats: cheats, fast: $fast, close: { menu = false }, quit: quit) }
        }
        .alert("This game won't start", isPresented: $failed) { Button("Back to games") { dismiss() } } message: { Text("The engine couldn't read it. Try copying the game again.") }
    }

    private func begin() {
        guard emulator == nil else { return }
        guard let e = Emulator(game: launch.game, rom: launch.rom, cheats: cheats.text) else { failed = true; return }
        let auto = StateSlot.auto(launch.game)
        if launch.resume, auto.exists { _ = e.load(from: auto) }
        emulator = e
        cheats.changed = { [weak e] in e?.setCheats($0) }
        pads.onKeys = { pad = $0; send() }
        pads.onMenu = { menu.toggle() }
        pads.onFast = { fast = $0 }
        pads.isDS = e.isDS
        pads.start()
        UIApplication.shared.isIdleTimerDisabled = true
        e.play()
    }
    private func send() { emulator?.setKeys(touch | pad) }
    private func go() { if phase == .active, !menu { emulator?.play() } }
    private func hold() { emulator?.pause(); touch = 0; pad = 0 }
    private func keep() { if let e = emulator { try? e.save(to: .auto(launch.game)) } }
    private func quit() {
        hold(); keep()
        pads.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        let e = emulator
        emulator = nil
        menu = false
        e?.close()
        dismiss()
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
                    NavigationLink { CheatsList(list: cheats) } label: {
                        HStack { Label("Cheats", systemImage: "wand.and.stars"); Spacer(); if cheats.onCount > 0 { Text("\(cheats.onCount) on").foregroundStyle(.secondary) } }
                    }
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
                    Button(action: quit) { Label("Back to games", systemImage: "square.grid.2x2") }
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
