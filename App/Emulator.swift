import AVFoundation
import EmuCore
import SwiftUI

/// Runs a game: a thread that steps the engine in real time, plus sound. It can also run two games joined by a link cable.
final class Emulator {
    /// How the linking part went, told once on the main thread when it's over.
    var onLinkEnd: ((Int) -> Void)?
    /// True while a linked game is waiting to hear from the other phone.
    var onWaiting: ((Bool) -> Void)?
    let game: Game
    /// The second game, when two on this phone are linked.
    let partner: Game?
    let isGBA: Bool
    let isDS: Bool
    var isPair: Bool { partner != nil }
    var isLinked: Bool { isPair || net != nil }
    /// Called on the main thread with each new picture.
    var onFrame: ((CGImage) -> Void)?

    private let core: OpaquePointer?     // one game
    private let pair: OpaquePointer?     // two on this phone
    private let net: NetBox?             // two phones
    private var fps: Double
    private let lock = NSLock()          // held while the engine is stepping or being changed
    private let gate = NSCondition()     // guards everything from here to rate
    private var paused = true
    private var stopped = false
    private var finished = false
    private var speed = 1
    private var drawing = false
    private var rate: Int?
    private var keys: UInt32 = 0
    private var active = 0
    private var ended = false
    private var pairSaves: UInt32 = 0
    private var ear: OpaquePointer?      // the pair whose sound is playing
    private let audio = AVAudioEngine()
    private var watchers: [NSObjectProtocol] = []

    /// One game on its own, or a DS game with wireless to another phone.
    init?(game: Game, rom: Rom, cheats: String, wireless: NetBox? = nil) {
        if wireless != nil { emu_ds_identity(Emulator.identity) }
        let c: OpaquePointer? = rom.isDS ? emu_open_file(game.url.path, game.saveURL.path, 48000) : rom.data.withUnsafeBytes { emu_open($0.baseAddress!, rom.data.count, game.saveURL.path, 48000) }
        emu_ds_identity(0)
        guard let c else { return nil }
        self.game = game; core = c; pair = nil; net = wireless; partner = nil
        isGBA = emu_is_gba(c); isDS = emu_is_ds(c); fps = emu_fps(c)
        _ = emu_set_cheats(c, cheats)
        wireless?.use { emu_net_start_ds($0, c) }
        begin()
    }
    /// Your side of a game linked to another phone.
    init?(game: Game, net: NetBox) {
        guard let l = net.use({ emu_net_link($0) }) ?? nil, let side = net.use({ emu_net_side($0) }) else { return nil }
        self.game = game; core = nil; pair = nil; self.net = net; partner = nil; ear = l
        var w: UInt32 = 0, h: UInt32 = 0
        _ = emu_link_pixels(l, side, &w, &h)
        isGBA = w == 240; isDS = false; fps = emu_link_fps(l)
        begin()
    }
    /// Two games on this phone, joined by a cable.
    init?(_ a: Game, _ ra: Rom, with b: Game, _ rb: Rom) {
        let l = emu_link_new(48000)
        func put(_ side: Int32, _ g: Game, _ r: Rom) -> Bool {
            let save = (try? Data(contentsOf: g.saveURL)) ?? Data(), state = (try? Data(contentsOf: StateSlot.auto(g).url)) ?? Data(), now = Date()
            let clock = Int64(now.timeIntervalSince1970) + (r.system == "GBA" ? Int64(TimeZone.current.secondsFromGMT(for: now)) : 0)
            return r.data.withUnsafeBytes { d in save.withUnsafeBytes { s in state.withUnsafeBytes { t in emu_link_load(l, side, d.baseAddress!, d.count, s.baseAddress, s.count, t.baseAddress, t.count, clock) } } }
        }
        guard put(0, a, ra), put(1, b, rb), emu_link_start(l) else { emu_link_close(l); return nil }
        game = a; partner = b; core = nil; pair = l; net = nil; ear = l
        isGBA = ra.system == "GBA"; isDS = false; fps = emu_link_fps(l)
        begin()
    }
    private static var identity: UInt32 {
        let k = "dsIdentity", old = UserDefaults.standard.integer(forKey: k)
        if old != 0 { return UInt32(old) }
        let n = Int.random(in: 1...0xFFFFFE)
        UserDefaults.standard.set(n, forKey: k)
        return UInt32(n)
    }
    private func begin() {
        setUpAudio()
        let t = Thread { [weak self] in Emulator.loop { self } }
        t.name = "emulator"; t.qualityOfService = .userInteractive; t.stackSize = 1 << 20
        t.start()
    }

    /// Stops the game and finishes its saves. Call once when leaving.
    func close() {
        audio.stop()
        watchers.forEach { NotificationCenter.default.removeObserver($0) }
        watchers = []
        gate.lock()
        stopped = true
        gate.broadcast()
        while !finished { gate.wait() }
        gate.unlock()
        if let net { net.use { emu_net_leave($0, Int32(EMU_NET_OK)) } }
        if let core {
            if net != nil { emu_ds_link(core, nil, nil) }
            emu_close(core)
        } else if let net {
            net.use { emu_net_finish($0) }
            storeNet()
            net.use { n in if let l = emu_net_link(n) { store(l, emu_net_side(n), game) } }
        } else if let pair {
            // Let a save that's under way settle first
            for i in 0..<900 where i < 90 || emu_link_saving(pair) { emu_link_frame(pair, 0, 0, false) }
            storePair()
            store(pair, 0, game); store(pair, 1, partner!)
            emu_link_close(pair)
        }
    }

    var running: Bool { gate.lock(); defer { gate.unlock() }; return !paused }

    func play() {
        gate.lock(); paused = false; gate.broadcast(); gate.unlock()
        startAudio()
    }
    func pause() {
        gate.lock(); paused = true; gate.unlock()
        audio.pause()
        setKeys(0)
        touch(nil)
        lock.lock(); if let core { emu_flush(core) }; lock.unlock()   // waits for the current frame, and writes out any DS save
    }

    func setKeys(_ k: UInt32) { if let core { emu_set_keys(core, k) } else { gate.lock(); keys = k; gate.unlock() } }
    /// Which of two linked games the buttons work, and which you hear.
    var chosen: Int {
        get { gate.lock(); defer { gate.unlock() }; return active }
        set { lock.lock(); if let pair { emu_link_listen(pair, Int32(newValue)) }; lock.unlock(); gate.lock(); active = newValue; gate.unlock() }
    }
    /// Stylus on the DS's bottom screen, 0-1 each way. nil lifts it.
    func touch(_ p: CGPoint?) { if let core { emu_touch(core, p != nil, Int32((p?.x ?? 0) * 256), Int32((p?.y ?? 0) * 192)) } }
    func blow() { if let core { emu_blow(core, 120) } }
    func shutLid() { if let core { emu_shut_lid(core, 90) } }
    /// How fast the game has been running, as a percentage of a real console.
    var measured: Int? { gate.lock(); defer { gate.unlock() }; return rate }
    func setSpeed(_ s: Int) { gate.lock(); speed = isLinked ? 1 : max(1, s); gate.unlock() }
    func reset() { guard let core else { return }; lock.lock(); emu_reset(core); lock.unlock() }
    func setCheats(_ text: String) { guard let core else { return }; lock.lock(); _ = emu_set_cheats(core, text); lock.unlock() }

    func save(to slot: StateSlot) throws {
        guard let core else { return }
        lock.lock()
        var n = 0
        let p = emu_save_state(core, &n)
        let whole = snapshot()
        let picture = isDS ? whole?.cropping(to: CGRect(x: 0, y: 0, width: 256, height: 192)) : whole
        lock.unlock()
        guard let p else { throw CocoaError(.fileWriteUnknown) }
        defer { emu_free(p) }
        try slot.write(Data(bytes: p, count: n), picture.flatMap { UIImage(cgImage: $0).pngData() })
    }

    func load(from slot: StateSlot) -> Bool {
        guard let core, let d = try? Data(contentsOf: slot.url), !d.isEmpty else { return false }
        lock.lock(); defer { lock.unlock() }
        return d.withUnsafeBytes { emu_load_state(core, $0.baseAddress!, d.count) }
    }

    // MARK: saves from linked games

    private func storeNet() {
        net?.use { n in
            var size = 0
            guard let p = emu_net_save(n, &size) else { return }
            defer { emu_free(p) }
            if size > 0 { try? Data(bytes: p, count: size).write(to: game.saveURL, options: .atomic) }
        }
    }
    private func storePair() {
        guard let pair, let partner, emu_link_saves(pair) != pairSaves else { return }
        pairSaves = emu_link_saves(pair)
        for (i, g) in [game, partner].enumerated() {
            var size = 0
            guard let p = emu_link_save(pair, Int32(i), &size) else { continue }
            defer { emu_free(p) }
            if size > 0 { try? Data(bytes: p, count: size).write(to: g.saveURL, options: .atomic) }
        }
    }
    /// Where each game had got to, so it carries on from there next time.
    private func store(_ l: OpaquePointer, _ side: Int32, _ g: Game) {
        var n = 0
        guard let p = emu_link_state(l, side, &n) else { return }
        defer { emu_free(p) }
        try? StateSlot.auto(g).write(Data(bytes: p, count: n), picture(l, side).flatMap { UIImage(cgImage: $0).pngData() })
    }

    // MARK: the loop

    /// Runs the next picture's worth. False if there was nothing to do yet.
    private func step(_ speed: Int) -> Bool {
        gate.lock(); let k = keys, who = active; gate.unlock()
        if let core {
            if let net, !ended, net.use({ emu_net_frame($0, 0, true) }) ?? 2 == 2 { over(net) }
            for i in 0..<speed { emu_run_frame(core, i == speed - 1) }
            return true
        }
        if let pair {
            emu_link_frame(pair, who == 0 ? k : 0, who == 1 ? k : 0, true)
            storePair()
            return true
        }
        guard let net, !ended else { return false }
        switch net.use({ emu_net_frame($0, k, true) }) ?? 2 {
        case 1: storeNet(); return true
        case 2: over(net); return false
        default: return false
        }
    }
    private func over(_ n: NetBox) {
        ended = true
        let why = n.reason
        DispatchQueue.main.async { [weak self] in self?.onLinkEnd?(why) }
    }

    private static func loop(_ me: () -> Emulator?) {
        var next = CACurrentMediaTime(), mark = next, count = 0, idle = 0.0, told = false
        while true {
            guard let e = me() else { return }
            e.gate.lock()
            if e.paused && !e.stopped {
                e.gate.wait(until: Date(timeIntervalSinceNow: 0.25))
                next = CACurrentMediaTime(); mark = next; count = 0
                e.gate.unlock()
                e.net?.use { emu_net_idle($0, true) }
                continue
            }
            let stop = e.stopped, speed = e.speed
            if stop { e.finished = true; e.gate.broadcast(); e.gate.unlock(); return }
            e.gate.unlock()

            e.lock.lock()
            let ran = e.step(speed)
            if ran { e.show() }
            e.lock.unlock()
            if !ran {
                // Waiting for the other phone
                let now = CACurrentMediaTime()
                if idle == 0 { idle = now }
                if now - idle > 0.6, !told { told = true; DispatchQueue.main.async { [weak e] in e?.onWaiting?(true) } }
                Thread.sleep(forTimeInterval: 0.001)
                continue
            }
            idle = 0
            if told { told = false; DispatchQueue.main.async { [weak e] in e?.onWaiting?(false) } }

            count += 1
            if count == 120 {
                let now = CACurrentMediaTime(), r = Int((120 / (now - mark) / e.fps * 100).rounded())
                e.gate.lock(); e.rate = min(r, 100); e.gate.unlock()
                mark = now; count = 0
            }
            next += 1 / e.fps
            let wait = next - CACurrentMediaTime()
            if wait > 0 { Thread.sleep(forTimeInterval: wait) } else if wait < -0.1 { next = CACurrentMediaTime() }
        }
    }

    private func image(_ data: Data, _ w: Int, _ h: Int) -> CGImage? {
        guard let p = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: Int(EMU_STRIDE) * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: p, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
    private func pixels(_ l: OpaquePointer, _ side: Int32) -> (Data, Int, Int) {
        var w: UInt32 = 0, h: UInt32 = 0
        let px = emu_link_pixels(l, side, &w, &h)
        return (Data(bytes: px, count: Int(EMU_STRIDE) * 4 * Int(h)), Int(w), Int(h))
    }
    private func picture(_ l: OpaquePointer, _ side: Int32) -> CGImage? { let (d, w, h) = pixels(l, side); return image(d, w, h) }
    private func snapshot() -> CGImage? {
        if let core {
            var w: UInt32 = 0, h: UInt32 = 0
            let px = emu_pixels(core, &w, &h)
            return image(Data(bytes: px, count: Int(EMU_STRIDE) * 4 * Int(h)), Int(w), Int(h))
        }
        if let pair { let a = pixels(pair, 0), b = pixels(pair, 1); return image(a.0 + b.0, a.1, a.2 * 2) }   // one above the other, like a DS
        return net?.use { n in emu_net_link(n).flatMap { picture($0, emu_net_side(n)) } } ?? nil
    }

    private func show() {
        gate.lock()
        let busy = drawing
        drawing = true
        gate.unlock()
        guard !busy else { return }
        guard let img = snapshot() else { gate.lock(); drawing = false; gate.unlock(); return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.onFrame?(img)
            self.gate.lock(); self.drawing = false; self.gate.unlock()
        }
    }

    // MARK: sound

    private func setUpAudio() {
        guard Pref.bool(Pref.sound, true), let fmt = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2) else { return }
        let core = core, ear = ear
        let node = AVAudioSourceNode(format: fmt) { _, _, frames, list in
            let b = UnsafeMutableAudioBufferListPointer(list)
            guard b.count == 2, let l = b[0].mData, let r = b[1].mData else { return noErr }
            let x = l.assumingMemoryBound(to: Float.self), y = r.assumingMemoryBound(to: Float.self)
            if let core { emu_read_audio(core, x, y, Int(frames)) } else if let ear { emu_link_read_audio(ear, x, y, Int(frames)) }
            return noErr
        }
        audio.attach(node)
        audio.connect(node, to: audio.mainMixerNode, format: fmt)
        audio.prepare()
        let nc = NotificationCenter.default
        watchers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            if raw == AVAudioSession.InterruptionType.ended.rawValue, self?.running == true { self?.startAudio() }
        })
        watchers.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: audio, queue: .main) { [weak self] _ in
            if self?.running == true { self?.startAudio() }
        })
    }

    private func startAudio() {
        guard Pref.bool(Pref.sound, true), !audio.attachedNodes.isEmpty else { return }
        let s = AVAudioSession.sharedInstance()
        let silentToo = Pref.bool(Pref.silent, true)
        try? s.setCategory(silentToo ? .playback : .ambient, options: silentToo ? [.mixWithOthers] : [])
        try? s.setPreferredIOBufferDuration(0.008)
        try? s.setActive(true)
        if !audio.isRunning { try? audio.start() }
    }
}

/// Shows the picture with hard or soft pixels. DS games are one tall picture, cut into two screens.
struct ScreenView: UIViewRepresentable {
    let emulator: Emulator
    let smooth: Bool
    let frames: [CGRect]
    final class Screen: UIView {
        var parts: [CALayer] = []
        func show(_ i: CGImage) {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            parts.forEach { $0.contents = i }
            CATransaction.commit()
        }
    }
    func makeUIView(context: Context) -> Screen {
        let v = Screen()
        v.backgroundColor = .clear
        v.isUserInteractionEnabled = false
        for n in frames.indices {
            let l = CALayer()
            l.backgroundColor = UIColor.black.cgColor
            l.contentsGravity = .resize
            if frames.count == 2 { l.contentsRect = CGRect(x: 0, y: Double(n) / 2, width: 1, height: 0.5) }
            v.layer.addSublayer(l)
            v.parts.append(l)
        }
        v.isAccessibilityElement = true
        v.accessibilityLabel = "Game screen"
        v.accessibilityIdentifier = "screen"
        emulator.onFrame = { [weak v] in v?.show($0) }
        return v
    }
    func updateUIView(_ v: Screen, context: Context) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (l, f) in zip(v.parts, frames) { l.frame = f; l.magnificationFilter = smooth ? .linear : .nearest }
        CATransaction.commit()
    }
}
