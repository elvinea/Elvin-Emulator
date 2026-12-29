import CoreBluetooth
import EmuCore
import Network
import SwiftUI
import UIKit

/// The engine's side of a conversation with another phone. Safe to call after it's closed.
final class NetBox {
    private let lock = NSLock()
    private var net: OpaquePointer?
    private var users = 0
    init(_ n: OpaquePointer) { net = n }
    @discardableResult func use<T>(_ f: (OpaquePointer) -> T) -> T? {
        lock.lock(); guard let n = net else { lock.unlock(); return nil }; users += 1; lock.unlock()
        defer { lock.lock(); users -= 1; lock.unlock() }
        return f(n)
    }
    func close() {
        lock.lock(); let n = net; net = nil; lock.unlock()
        guard let n else { return }
        while true { lock.lock(); let busy = users > 0; lock.unlock(); if !busy { break }; usleep(1000) }
        emu_net_close(n)
    }
    var status: Int { use { Int(emu_net_status($0)) } ?? EMU_NET_ENDED }
    var reason: Int { use { Int(emu_net_reason($0)) } ?? EMU_NET_LOST }
    func peer(_ what: Int32) -> String {
        var b = [CChar](repeating: 0, count: 130)
        use { emu_net_peer($0, what, &b, 130) }
        return String(cString: b)
    }
}

/// Carries bytes between this phone and the other one.
protocol Wire: AnyObject { func run(_ box: NetBox); func stop() }

/// Over the network. Two iPhones can also do this with no Wi-Fi network at all.
final class NetWire: Wire {
    private let link: NWConnection
    private let queue = DispatchQueue(label: "link", qos: .userInteractive)
    init(_ c: NWConnection) { link = c }
    static var options: NWParameters {
        let t = NWProtocolTCP.Options()
        t.noDelay = true; t.connectionTimeout = 8
        let p = NWParameters(tls: nil, tcp: t)
        p.includePeerToPeer = true; p.serviceClass = .interactiveVideo
        return p
    }
    func run(_ box: NetBox) {
        link.stateUpdateHandler = { s in
            switch s {
            case .failed, .cancelled: box.use { emu_net_drop($0) }
            default: break
            }
        }
        listen(box)
        link.start(queue: queue)
        let t = Thread { [link] in
            var buf = [UInt8](repeating: 0, count: 16384)
            let turn = DispatchSemaphore(value: 8)
            while let n = box.use({ emu_net_take($0, &buf, 16384, 200) }), n >= 0 {
                if n == 0 { continue }
                turn.wait()
                link.send(content: Data(buf[0..<Int(n)]), completion: .contentProcessed { _ in turn.signal() })
            }
            // Let the goodbye out before hanging up
            link.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
            Thread.sleep(forTimeInterval: 0.5)
            link.cancel()
        }
        t.name = "link out"; t.qualityOfService = .userInteractive
        t.start()
    }
    private func listen(_ box: NetBox) {
        link.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] d, _, done, err in
            if let d, !d.isEmpty { box.use { n in d.withUnsafeBytes { emu_net_feed(n, $0.baseAddress!, d.count) } } }
            if done || err != nil { box.use { emu_net_drop($0) } } else { self?.listen(box) }
        }
    }
    func stop() { link.cancel() }
}

/// Over Bluetooth.
final class BlueWire: Wire {
    private let channel: CBL2CAPChannel, owner: AnyObject
    private var over = false
    init(_ c: CBL2CAPChannel, owner: AnyObject) { channel = c; self.owner = owner }
    func run(_ box: NetBox) {
        let t = Thread { [self] in
            guard let i = channel.inputStream, let o = channel.outputStream else { box.use { emu_net_drop($0) }; return }
            let loop = RunLoop.current
            for s in [i, o] as [Stream] { s.schedule(in: loop, forMode: .default); s.open() }
            var inn = [UInt8](repeating: 0, count: 4096), out = [UInt8](repeating: 0, count: 1024), have = 0, sent = 0, ended = false
            while !over {
                loop.run(mode: .default, before: Date(timeIntervalSinceNow: 0.002))
                while i.hasBytesAvailable {
                    let n = i.read(&inn, maxLength: inn.count)
                    if n <= 0 { break }
                    box.use { emu_net_feed($0, inn, n) }
                }
                if [.error, .atEnd, .closed].contains(i.streamStatus) || o.streamStatus == .error { box.use { emu_net_drop($0) }; break }
                while o.hasSpaceAvailable {
                    if sent == have {
                        guard let n = box.use({ emu_net_take($0, &out, 1024, 0) }), n >= 0 else { ended = true; break }
                        have = Int(n); sent = 0
                        if have == 0 { break }
                    }
                    let n = out.withUnsafeBufferPointer { o.write($0.baseAddress! + sent, maxLength: have - sent) }
                    if n <= 0 { break }
                    sent += n
                }
                if ended { Thread.sleep(forTimeInterval: 0.5); break }
            }
            i.close(); o.close()
        }
        t.name = "link bluetooth"; t.qualityOfService = .userInteractive
        t.start()
    }
    func stop() { over = true }
}

/// Over the internet, straight from phone to phone.
final class FarWire: Wire {
    private let lock = NSLock()
    private var w: OpaquePointer?
    /// nil `invite` to host. Fails if the invite makes no sense.
    init?(invite: String?, gateway: String, system: Int32, name: String) {
        guard let p = emu_wire_open(invite, gateway, system, name) else { return nil }
        w = p
    }
    private func use<T>(_ d: T, _ f: (OpaquePointer) -> T) -> T { lock.lock(); defer { lock.unlock() }; return w.map(f) ?? d }
    var connected: Bool { use(false) { emu_wire_status($0) == Int32(EMU_WIRE_CONNECTED) } }
    var doors: Int { use(0) { Int(emu_wire_doors($0)) } }
    /// What to send to the other person, once it's ready.
    var code: String? { use(nil) { var b = [CChar](repeating: 0, count: 700); return emu_wire_code($0, &b, 700) > 0 ? String(cString: b) : nil } }
    func reply(_ t: String) -> Int { use(0) { Int(emu_wire_reply($0, t)) } }
    func wake() { use(()) { emu_wire_wake($0) } }
    func run(_ box: NetBox) { use(()) { w in box.use { emu_wire_run(w, $0) } } }
    /// Waits for the line to close, and the router's door with it, so not for the main thread.
    func stop() { lock.lock(); let p = w; w = nil; lock.unlock(); emu_wire_close(p) }

    struct Note { let reply: Bool, system: String, name: String }
    static func read(_ t: String) -> Note? {
        var sys: Int32 = 0, n = [CChar](repeating: 0, count: 40)
        let k = emu_wire_read(t, &sys, &n, 40)
        return k == 0 ? nil : Note(reply: k == 2, system: sys == 2 ? "GBA" : sys == 1 ? "GB" : "NDS", name: String(cString: n))
    }
    static func link(_ code: String) -> String { "https://elvinea.github.io/Elvin-Emulator/join.html#" + code }
}

/// Finding the other phone, agreeing to link, and swapping what each needs.
@MainActor
final class LinkSession: ObservableObject {
    struct Peer: Identifiable, Hashable { let id: String, name: String, blue: Bool }
    enum Phase: Equatable { case idle, hosting, inviting, looking, calling(String), asked(String, String), starting(String), running, ended(String) }

    static let service = "_gameshelf._tcp", port: UInt16 = 47815
    static let blueService = CBUUID(string: "7A1C0E52-3D7B-4B0A-9C55-6E6F5D1B2A10"), bluePSM = CBUUID(string: "7A1C0E52-3D7B-4B0A-9C55-6E6F5D1B2A11")
    static var myName: String {
        get { UserDefaults.standard.string(forKey: "linkName") ?? "" }
        set { UserDefaults.standard.set(String(newValue.prefix(20)), forKey: "linkName") }
    }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var peers: [Peer] = []
    @Published private(set) var address: String?
    @Published private(set) var trouble: String?
    /// Over the internet: the link to send, how good the way in looks, and whether the other phone's taking a while.
    @Published private(set) var link: String?
    @Published private(set) var doors = 0
    @Published private(set) var slow = false
    @Published private(set) var replied = false
    /// Set when the player's own game should start.
    @Published var ready = false

    let game: Game, rom: Rom
    private(set) var box: NetBox?
    private(set) var host = false
    private var wire: Wire?
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var ends: [String: NWEndpoint] = [:]
    private var blue: Blue?
    private var timer: Timer?
    private var far: FarWire?
    private var farTimer: Timer?
    private var farSince = Date()
    private var network: NWPathMonitor?
    private var spare = UIBackgroundTaskIdentifier.invalid
    private var watching: [NSObjectProtocol] = []
    /// The one waiting for a reply link, if any.
    private(set) static weak var inviting: LinkSession?
    private var isDS: Bool { rom.isDS }

    init(game: Game, rom: Rom) { self.game = game; self.rom = rom }

    // MARK: finding each other

    func startHosting(blue useBlue: Bool) {
        stopLooking(); host = true; phase = .hosting; trouble = nil
        do {
            let l: NWListener
            if let p = NWEndpoint.Port(rawValue: LinkSession.port), let fixed = try? NWListener(using: NetWire.options, on: p) { l = fixed } else { l = try NWListener(using: NetWire.options) }
            l.service = NWListener.Service(name: name, type: LinkSession.service)
            l.newConnectionHandler = { [weak self] c in Task { @MainActor in self?.met(NetWire(c), stray: { c.cancel() }) } }
            l.stateUpdateHandler = { [weak self] s in
                Task { @MainActor in
                    guard let self, case .hosting = self.phase else { return }
                    switch s {
                    case .ready: self.address = LinkSession.localAddress().map { a in l.port.map { $0.rawValue == LinkSession.port ? a : "\(a):\($0.rawValue)" } ?? a }
                    case .failed, .waiting: self.trouble = "The network isn't available. Check Wi-Fi is on, and that this app is allowed to use your local network in Settings."
                    default: break
                    }
                }
            }
            l.start(queue: .main)
            listener = l
        } catch { trouble = "The network isn't available. Check Wi-Fi is on." }
        if useBlue { startBlue() }
    }
    func startLooking(blue useBlue: Bool) {
        stopLooking(); host = false; phase = .looking; trouble = nil
        let p = NWParameters()
        p.includePeerToPeer = true
        let b = NWBrowser(for: .bonjour(type: LinkSession.service, domain: nil), using: p)
        b.browseResultsChangedHandler = { [weak self] found, _ in
            Task { @MainActor in
                guard let self else { return }
                var ends: [String: NWEndpoint] = [:]
                for r in found { if case .service(let n, _, _, _) = r.endpoint { ends[n] = r.endpoint } }
                self.ends = ends
                self.peers = ends.keys.sorted().map { Peer(id: $0, name: $0, blue: false) } + self.peers.filter(\.blue)
            }
        }
        b.stateUpdateHandler = { [weak self] s in
            if case .waiting = s { Task { @MainActor in self?.trouble = "This app isn't allowed to look at your local network. You can change that in Settings, Privacy & Security, Local Network." } }
        }
        b.start(queue: .main)
        browser = b
        if useBlue { startBlue() }
    }
    private func startBlue() {
        let b = Blue(host: host, name: name)
        b.found = { [weak self] id, n in
            guard let self, case .looking = self.phase, !self.peers.contains(where: { $0.id == id }) else { return }
            self.peers.append(Peer(id: id, name: n, blue: true))
        }
        b.opened = { [weak self] c, b in self?.met(BlueWire(c, owner: b), stray: {}) }
        b.trouble = { [weak self] in self?.trouble = $0 }
        b.failed = { [weak self] in if case .calling = self?.phase { self?.finish("Couldn't connect over Bluetooth. Move the phones closer and try again.") } }
        blue = b
    }
    func join(_ p: Peer) {
        phase = .calling(p.name)
        if p.blue { blue?.connect(p.id) } else if let e = ends[p.id] { met(NetWire(NWConnection(to: e, using: NetWire.options)), stray: {}) }
    }
    /// For networks that stop phones finding each other: the number shown on the host's screen.
    func join(address: String) {
        let t = address.trimmingCharacters(in: .whitespaces), parts = t.split(separator: ":").map(String.init)
        guard let h = parts.first, IPv4Address(h) != nil, let p = NWEndpoint.Port(rawValue: parts.count > 1 ? UInt16(parts[1]) ?? 0 : LinkSession.port), p.rawValue > 0 else { trouble = "Type the number exactly as it's shown on the other phone, like 192.168.1.20."; return }
        phase = .calling(h)
        met(NetWire(NWConnection(host: NWEndpoint.Host(h), port: p, using: NetWire.options)), stray: {})
    }
    // MARK: over the internet

    func startInviting() { stopLooking(); host = true; trouble = nil; phase = .inviting; LinkSession.inviting = self; reach(nil) }
    func join(invite: String) {
        guard let n = FarWire.read(invite) else { trouble = "There's no invite in that. Copy the whole link they sent."; return }
        guard !n.reply else { trouble = "That's a reply, not an invite. Ask them to tap Host online and send you the link."; return }
        guard n.system == (isDS ? "NDS" : rom.system == "GBA" ? "GBA" : "GB") else { trouble = "\(n.name.isEmpty ? "They" : n.name)'s game is for a different console, so the two can't link. Pick another game."; return }
        stopLooking(); host = false; trouble = nil; phase = .calling(n.name.isEmpty ? "the other phone" : n.name); reach(invite)
    }
    private func reach(_ invite: String?) {
        link = nil; doors = 0; slow = false; replied = false; farSince = Date()
        let m = NWPathMonitor()
        network = m
        // The router's address, so the app can ask it to let the other phone in
        m.pathUpdateHandler = { [weak self] p in
            let gate = p.gateways.lazy.compactMap { e -> String? in if case .hostPort(.ipv4(let a), _) = e { return "\(a)".components(separatedBy: "%")[0] }; return nil }.first ?? ""
            Task { @MainActor in
                guard let self, self.network === m else { return }
                if self.far != nil { self.far?.wake(); return }
                guard let f = FarWire(invite: invite, gateway: gate, system: self.isDS ? 3 : self.rom.system == "GBA" ? 2 : 1, name: self.name) else { self.finish("That invite couldn't be read. Ask for a new one."); return }
                self.far = f; self.farSince = Date()
            }
        }
        m.start(queue: .main)
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.lookFar() } }
        RunLoop.main.add(t, forMode: .common)
        farTimer = t
        UIApplication.shared.isIdleTimerDisabled = true
        // Going off to WhatsApp and back shouldn't lose the line
        watching = [
            NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.hang() } },
            NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.far?.wake(); self?.letGo() } },
        ]
    }
    private func hang() { guard spare == .invalid else { return }; spare = UIApplication.shared.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?.letGo() } } }
    private func letGo() { if spare != .invalid { UIApplication.shared.endBackgroundTask(spare); spare = .invalid } }
    private func lookFar() {
        guard let f = far, box == nil else { return }
        if f.connected { farTimer?.invalidate(); farTimer = nil; met(f, stray: {}); return }
        let l = f.code.map(FarWire.link), d = f.doors, late = Date().timeIntervalSince(farSince)
        if l != link { link = l }
        if d != doors { doors = d }
        if late > 8, !slow { slow = true }
        if late > 1800 { finish("Nobody joined, so the invite was closed.") }
    }
    /// The link the other person sent back. Says what's wrong with it, if anything.
    @discardableResult func reply(_ t: String) -> Bool {
        guard case .inviting = phase, let f = far else { return false }
        switch f.reply(t) {
        case 1: replied = true; trouble = nil; return true
        case 2: trouble = "That reply is for an older invite. Send them this one."
        default: trouble = FarWire.read(t) == nil ? "There's no reply in that. Copy the whole link they sent back." : "That's an invite, not a reply."
        }
        return false
    }

    private var name: String { LinkSession.myName.trimmingCharacters(in: .whitespaces).isEmpty ? "Player" : LinkSession.myName.trimmingCharacters(in: .whitespaces) }

    // MARK: agreeing

    private func met(_ w: Wire, stray: () -> Void) {
        guard box == nil else { stray(); return }   // one friend at a time
        let sys: Int32 = isDS ? 3 : rom.system == "GBA" ? 2 : 1
        let b = NetBox(emu_net_new(host, name, sys, rom.info["sha1"] as? String ?? "", game.title))
        box = b; wire = w
        w.run(b)
        let t = Timer(timeInterval: 0.02, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    private func look() {
        guard let b = box else { return }
        b.use { emu_net_idle($0, false) }
        let s = b.status
        if s == EMU_NET_ENDED { finish(LinkSession.why(b.reason, b.peer(0), b.peer(1))); return }
        if s == EMU_NET_MET {
            switch phase {
            case .hosting, .inviting: phase = .asked(b.peer(0), b.peer(1))
            case .calling: accept()
            default: break
            }
        }
        if s == EMU_NET_RUNNING, phase != .running { timer?.invalidate(); timer = nil; stopFinding(); phase = .running; ready = true }
    }
    func accept() {
        guard let b = box else { return }
        let who = b.peer(0), title = b.peer(1), sha = b.peer(2)
        phase = .starting(who)
        if isDS { ready = true; timer?.invalidate(); timer = nil; stopFinding(); return }   // the DS game opens first, then says it's ready
        let g = game, mine = rom, hot = StateSlot.auto(game)
        Task {
            let other: Rom? = sha == mine.info["sha1"] as? String ? mine : await Task.detached { Library.find(sha1: sha, like: mine.system) }.value
            guard let other else { b.use { emu_net_leave($0, Int32(EMU_NET_NO_GAME)) }; finish("\(who) is playing \(title), and this phone doesn't have the same version of it. You both need a copy of both games."); return }
            Vault.keep(g)
            let save = (try? Data(contentsOf: g.saveURL)) ?? Data(), state = (try? Data(contentsOf: hot.url)) ?? Data()
            b.use { n in
                mine.data.withUnsafeBytes { a in other.data.withUnsafeBytes { o in save.withUnsafeBytes { s in state.withUnsafeBytes { t in
                    emu_net_start(n, a.baseAddress!, a.count, s.baseAddress, s.count, t.baseAddress, t.count, o.baseAddress!, o.count, 48000)
                } } } }
            }
        }
    }
    func refuse() { box?.use { emu_net_leave($0, Int32(EMU_NET_REFUSED)) }; finish(nil) }
    /// Back to the start. `why` is shown to the player.
    func finish(_ why: String?) {
        timer?.invalidate(); timer = nil
        let b = box, w = wire
        if b != nil { far = nil; watching.forEach(NotificationCenter.default.removeObserver); watching = []; letGo() }
        box = nil; wire = nil; ready = false
        stopFinding()
        b?.use { emu_net_leave($0, Int32(EMU_NET_OK)) }
        // Give the goodbye a moment to leave
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.7) { w?.stop(); b?.close() }
        phase = why.map { .ended($0) } ?? .idle
    }
    private func stopFinding() {
        network?.cancel(); network = nil; farTimer?.invalidate(); farTimer = nil; link = nil; slow = false; replied = false
        if LinkSession.inviting === self { LinkSession.inviting = nil }
        if let f = far, box == nil { DispatchQueue.global().async { f.stop() } }   // it never became a conversation
        if box == nil { far = nil; watching.forEach(NotificationCenter.default.removeObserver); watching = []; letGo(); UIApplication.shared.isIdleTimerDisabled = false }
        listener?.cancel(); listener = nil; browser?.cancel(); browser = nil; blue?.stopFinding(); if box == nil { blue = nil } ; peers = []; ends = [:]; address = nil }
    private func stopLooking() { if box != nil { finish(nil) } else { stopFinding() } }

    static func why(_ r: Int, _ who: String, _ title: String) -> String {
        let w = who.isEmpty ? "The other phone" : who
        switch r {
        case EMU_NET_LEFT, EMU_NET_OK: return "\(w) left."
        case EMU_NET_VERSION: return "The two phones have different versions of this app. Update both, then try again."
        case EMU_NET_SYSTEM: return "\(w)'s game is for a different console, so the two can't link."
        case EMU_NET_NO_GAME: return "\(w) doesn't have a copy of your game. You both need a copy of both games."
        case EMU_NET_DRIFT: return "The two phones stopped agreeing, so the link was stopped to protect your saves."
        case EMU_NET_REFUSED: return "\(w) said no."
        case EMU_NET_FAILED: return "The link couldn't start. Try again."
        default: return "The connection to \(w == "The other phone" ? "the other phone" : w) was lost."
        }
    }
    nonisolated static func localAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?, best: String?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var p = list
        while let i = p {
            defer { p = i.pointee.ifa_next }
            guard let a = i.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET) else { continue }
            let n = String(cString: i.pointee.ifa_name)
            guard n.hasPrefix("en") || n.hasPrefix("bridge") else { continue }
            var h = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(a, socklen_t(a.pointee.sa_len), &h, socklen_t(h.count), nil, 0, NI_NUMERICHOST) == 0 { let s = String(cString: h); if !s.hasPrefix("169.254"), best == nil || n == "en0" { best = s } }
        }
        return best
    }
}

/// Finding and opening a Bluetooth channel. The host advertises, the other phone looks.
private final class Blue: NSObject, CBPeripheralManagerDelegate, CBCentralManagerDelegate, CBPeripheralDelegate {
    var found: ((String, String) -> Void)?, opened: ((CBL2CAPChannel, Blue) -> Void)?, trouble: ((String) -> Void)?, failed: (() -> Void)?
    private let name: String
    private var out: CBPeripheralManager?, look: CBCentralManager?
    private var seen: [String: CBPeripheral] = [:], chosen: CBPeripheral?
    init(host: Bool, name: String) {
        self.name = name
        super.init()
        if host { out = CBPeripheralManager(delegate: self, queue: .main) } else { look = CBCentralManager(delegate: self, queue: .main) }
    }
    func stopFinding() { out?.stopAdvertising(); look?.stopScan() }
    private func say(_ s: CBManagerState) {
        if s == .unauthorized { trouble?("This app isn't allowed to use Bluetooth. You can change that in Settings, Privacy & Security, Bluetooth.") }
        if s == .poweredOff { trouble?("Bluetooth is off. Turn it on to link that way.") }
    }
    func peripheralManagerDidUpdateState(_ m: CBPeripheralManager) { if m.state == .poweredOn { m.publishL2CAPChannel(withEncryption: false) } else { say(m.state) } }
    func peripheralManager(_ m: CBPeripheralManager, didPublishL2CAPChannel psm: CBL2CAPPSM, error: Error?) {
        guard error == nil else { trouble?("Bluetooth couldn't start."); return }
        let s = CBMutableService(type: LinkSession.blueService, primary: true)
        s.characteristics = [CBMutableCharacteristic(type: LinkSession.bluePSM, properties: .read, value: Data([UInt8(psm & 255), UInt8(psm >> 8)]), permissions: .readable)]
        m.add(s)
    }
    func peripheralManager(_ m: CBPeripheralManager, didAdd s: CBService, error: Error?) { m.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [LinkSession.blueService], CBAdvertisementDataLocalNameKey: String(name.prefix(8))]) }
    func peripheralManager(_ m: CBPeripheralManager, didOpen c: CBL2CAPChannel?, error: Error?) { if let c { opened?(c, self) } }

    func centralManagerDidUpdateState(_ m: CBCentralManager) { if m.state == .poweredOn { m.scanForPeripherals(withServices: [LinkSession.blueService]) } else { say(m.state) } }
    func centralManager(_ m: CBCentralManager, didDiscover p: CBPeripheral, advertisementData a: [String: Any], rssi: NSNumber) {
        let id = p.identifier.uuidString
        seen[id] = p
        let plain = (a[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data])?[LinkSession.blueService].map { String(decoding: $0, as: UTF8.self) }
        found?(id, plain ?? a[CBAdvertisementDataLocalNameKey] as? String ?? p.name ?? "Another phone")
    }
    func connect(_ id: String) { guard let p = seen[id] else { failed?(); return }; chosen = p; p.delegate = self; look?.stopScan(); look?.connect(p) }
    func centralManager(_ m: CBCentralManager, didConnect p: CBPeripheral) { p.discoverServices([LinkSession.blueService]) }
    func centralManager(_ m: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) { failed?() }
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) { if let s = p.services?.first(where: { $0.uuid == LinkSession.blueService }) { p.discoverCharacteristics([LinkSession.bluePSM], for: s) } else { failed?() } }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) { if let c = s.characteristics?.first { p.readValue(for: c) } else { failed?() } }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) { if let v = c.value, v.count >= 2 { p.openL2CAPChannel(CBL2CAPPSM(v[v.startIndex]) | CBL2CAPPSM(v[v.startIndex + 1]) << 8) } else { failed?() } }
    func peripheral(_ p: CBPeripheral, didOpen c: CBL2CAPChannel?, error: Error?) { if let c { opened?(c, self) } else { failed?() } }
}
