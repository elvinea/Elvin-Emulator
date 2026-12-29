import AVFoundation
import EmuCore
import SwiftUI

/// Runs one game: a thread that steps the engine in real time, plus sound.
final class Emulator {
    let game: Game
    let isGBA: Bool
    let isDS: Bool
    /// Called on the main thread with each new picture.
    var onFrame: ((CGImage) -> Void)?

    private let core: OpaquePointer
    private let fps: Double
    private let lock = NSLock()          // held while the engine is stepping or being changed
    private let gate = NSCondition()     // guards paused / stopped
    private var paused = true
    private var stopped = false
    private var finished = false
    private var speed = 1
    private var drawing = false
    private var rate: Int?
    private let audio = AVAudioEngine()
    private var watchers: [NSObjectProtocol] = []

    init?(game: Game, rom: Rom, cheats: String) {
        let c: OpaquePointer? = rom.isDS ? emu_open_file(game.url.path, game.saveURL.path, 48000) : rom.data.withUnsafeBytes { emu_open($0.baseAddress!, rom.data.count, game.saveURL.path, 48000) }
        guard let c else { return nil }
        self.game = game; core = c
        isGBA = emu_is_gba(c); isDS = emu_is_ds(c); fps = emu_fps(c)
        _ = emu_set_cheats(c, cheats)
        setUpAudio()
        let t = Thread { [weak self] in Emulator.loop { self } }
        t.name = "emulator"; t.qualityOfService = .userInteractive; t.stackSize = 1 << 20
        t.start()
    }

    /// Stops the game and closes the save file. Call once when leaving.
    func close() {
        audio.stop()
        watchers.forEach { NotificationCenter.default.removeObserver($0) }
        watchers = []
        gate.lock()
        stopped = true
        gate.broadcast()
        while !finished { gate.wait() }
        gate.unlock()
        emu_close(core)
    }

    var running: Bool { gate.lock(); defer { gate.unlock() }; return !paused }

    func play() {
        gate.lock(); paused = false; gate.broadcast(); gate.unlock()
        startAudio()
    }
    func pause() {
        gate.lock(); paused = true; gate.unlock()
        audio.pause()
        emu_set_keys(core, 0)
        emu_touch(core, false, 0, 0)
        lock.lock(); emu_flush(core); lock.unlock()   // waits for the current frame, and writes out any DS save
    }

    func setKeys(_ k: UInt32) { emu_set_keys(core, k) }
    /// Stylus on the DS's bottom screen, 0-1 each way. nil lifts it.
    func touch(_ p: CGPoint?) { emu_touch(core, p != nil, Int32((p?.x ?? 0) * 256), Int32((p?.y ?? 0) * 192)) }
    func blow() { emu_blow(core, 120) }
    func shutLid() { emu_shut_lid(core, 90) }
    /// How fast the game has been running, as a percentage of a real console.
    var measured: Int? { gate.lock(); defer { gate.unlock() }; return rate }
    func setSpeed(_ s: Int) { gate.lock(); speed = max(1, s); gate.unlock() }
    func reset() { lock.lock(); emu_reset(core); lock.unlock() }
    func setCheats(_ text: String) { lock.lock(); _ = emu_set_cheats(core, text); lock.unlock() }

    func save(to slot: StateSlot) throws {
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
        guard let d = try? Data(contentsOf: slot.url), !d.isEmpty else { return false }
        lock.lock(); defer { lock.unlock() }
        return d.withUnsafeBytes { emu_load_state(core, $0.baseAddress!, d.count) }
    }

    // MARK: the loop

    private static func loop(_ me: () -> Emulator?) {
        var next = CACurrentMediaTime(), mark = next, count = 0
        while true {
            guard let e = me() else { return }
            e.gate.lock()
            if e.paused && !e.stopped {
                e.gate.wait(until: Date(timeIntervalSinceNow: 0.25))
                next = CACurrentMediaTime(); mark = next; count = 0
                e.gate.unlock()
                continue
            }
            let stop = e.stopped, speed = e.speed
            if stop { e.finished = true; e.gate.broadcast(); e.gate.unlock(); return }
            e.gate.unlock()

            e.lock.lock()
            for i in 0..<speed { emu_run_frame(e.core, i == speed - 1) }
            e.show()
            e.lock.unlock()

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

    private func snapshot() -> CGImage? {
        var w: UInt32 = 0, h: UInt32 = 0
        let px = emu_pixels(core, &w, &h)
        let row = Int(EMU_STRIDE) * 4
        guard let p = CGDataProvider(data: Data(bytes: px, count: row * Int(h)) as CFData) else { return nil }
        return CGImage(width: Int(w), height: Int(h), bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: p, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private func show() {
        gate.lock()
        let busy = drawing
        drawing = true
        gate.unlock()
        guard !busy, let img = snapshot() else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.onFrame?(img)
            self.gate.lock(); self.drawing = false; self.gate.unlock()
        }
    }

    // MARK: sound

    private func setUpAudio() {
        guard Pref.bool(Pref.sound, true), let fmt = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2) else { return }
        let core = core
        let node = AVAudioSourceNode(format: fmt) { _, _, frames, list in
            let b = UnsafeMutableAudioBufferListPointer(list)
            guard b.count == 2, let l = b[0].mData, let r = b[1].mData else { return noErr }
            emu_read_audio(core, l.assumingMemoryBound(to: Float.self), r.assumingMemoryBound(to: Float.self), Int(frames))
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
