import EmuCore
import GameController
import SwiftUI

enum PadKey: String, CaseIterable {
    case dpad, a, b, x, y, l, r, start, select, fast, menu, swap
    var mask: UInt32 {
        switch self {
        case .a: return EMU_A
        case .b: return EMU_B
        case .x: return EMU_X
        case .y: return EMU_Y
        case .l: return EMU_L
        case .r: return EMU_R
        case .start: return EMU_START
        case .select: return EMU_SELECT
        default: return 0
        }
    }
    var label: String {
        switch self {
        case .a: return "A"
        case .b: return "B"
        case .x: return "X"
        case .y: return "Y"
        case .l: return "L"
        case .r: return "R"
        case .start: return "START"
        case .select: return "SELECT"
        case .dpad, .fast, .menu, .swap: return ""
        }
    }
    var spoken: String {
        switch self {
        case .dpad: return "Direction pad"
        case .fast: return "Fast forward"
        case .menu: return "Game menu"
        case .swap: return "Change screen sizes"
        case .start: return "Start"
        case .select: return "Select"
        default: return label + " button"
        }
    }
}

/// Where the picture and buttons go for a given screen. Pure maths, so the tests can check every iPhone size.
struct PadLayout {
    var screen = CGRect.zero
    /// The DS's touchscreen. nil for the other consoles.
    var lower: CGRect?
    var screens: [CGRect] { [screen] + (lower.map { [$0] } ?? []) }
    var keys: [PadKey: CGRect] = [:]

    func without(_ k: PadKey) -> PadLayout { var l = self; l.keys[k] = nil; return l }

    init(size: CGSize, insets: UIEdgeInsets, isGBA: Bool, pad: Bool = true) {
        let ratio: CGFloat = isGBA ? 240 / 160 : 160 / 144
        let area = CGRect(origin: .zero, size: size).inset(by: insets)
        func fit(_ r: CGRect) -> CGRect {
            let w = min(r.width, r.height * ratio), h = w / ratio
            return CGRect(x: (r.midX - w / 2).rounded(), y: (r.midY - h / 2).rounded(), width: w.rounded(), height: h.rounded())
        }
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h) }
        if size.height >= size.width {
            let w = area.width
            let full = CGSize(width: size.width, height: size.width / ratio)
            let maxH = pad ? max(area.height - 356, 120) : area.height
            let bar: CGFloat = 52
            if pad {
                let h = min(full.height, maxH)
                screen = CGRect(x: (size.width - h * ratio) / 2, y: area.minY + bar, width: h * ratio, height: h)
            } else { screen = fit(CGRect(x: 0, y: area.minY + bar, width: size.width, height: area.height - bar)) }
            keys[.menu] = box(area.minX + 34, area.minY + bar / 2, 44, 44)
            keys[.fast] = box(area.maxX - 34, area.minY + bar / 2, 44, 44)
            guard pad else { return }
            let bottom = area.maxY - 8, top = screen.maxY
            let room = bottom - top
            let d = min(158, w * 0.40), ab = min(76, w * 0.19)
            if isGBA {
                keys[.l] = CGRect(x: area.minX + 14, y: top + 14, width: w * 0.27, height: 44)
                keys[.r] = CGRect(x: area.maxX - 14 - w * 0.27, y: top + 14, width: w * 0.27, height: 44)
            }
            let low = bottom - 24
            keys[.select] = box(area.midX - 46, low, 80, 40)
            keys[.start] = box(area.midX + 46, low, 80, 40)
            let mid = (top + (isGBA ? 62 : 4) + low - 24) / 2 + min(14, room * 0.02)
            keys[.dpad] = box(area.minX + 16 + d / 2, mid, d, d)
            keys[.a] = box(area.maxX - 18 - ab / 2, mid - ab * 0.42, ab, ab)
            keys[.b] = box(area.maxX - 30 - ab * 1.5, mid + ab * 0.42, ab, ab)
        } else {
            screen = fit(CGRect(x: 0, y: 0, width: size.width, height: size.height - (insets.bottom > 0 ? 8 : 0)))
            keys[.menu] = box(area.minX + 34, area.minY + 34, 44, 44)
            keys[.fast] = box(area.maxX - 34, area.minY + 34, 44, 44)
            guard pad else { return }
            let d = min(150, size.height * 0.40), ab = min(72, size.height * 0.19)
            if isGBA {
                keys[.l] = box(area.minX + 110, area.minY + 34, 92, 44)
                keys[.r] = box(area.maxX - 110, area.minY + 34, 92, 44)
            }
            let mid = area.minY + 34 + (area.height - 34) * 0.46
            keys[.dpad] = box(area.minX + 12 + d / 2, mid, d, d)
            keys[.a] = box(area.maxX - 8 - ab / 2, mid - ab * 0.5, ab, ab)
            keys[.b] = box(area.maxX - 16 - ab * 1.5, mid + ab * 0.42, ab, ab)
            keys[.select] = box(area.minX + 12 + d / 2, area.maxY - 26, 80, 40)
            keys[.start] = box(area.maxX - 12 - ab, area.maxY - 26, 80, 40)
        }
    }

    /// DS: two screens. `mode` 0 makes them equal, 1 the bottom one bigger, 2 the top one bigger.
    /// Two linked games use the same layout: `pair` is their picture's height over its width, and `shoulders` is for GBA.
    init(dsSize size: CGSize, insets: UIEdgeInsets, mode: Int, pad: Bool = true, pair: CGFloat? = nil, shoulders: Bool = true) {
        let shape = pair ?? 0.75
        let area = CGRect(origin: .zero, size: size).inset(by: insets)
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h) }
        func diamond(_ x: CGFloat, _ y: CGFloat, _ s: CGFloat) {   // s: whole width, buttons are 0.36 of it
            if pair != nil {
                let b = s * 0.46
                keys[.a] = box(x + s * 0.25, y - s * 0.16, b, b); keys[.b] = box(x - s * 0.25, y + s * 0.16, b, b)
                return
            }
            let b = s * 0.36, o = s * 0.32
            keys[.a] = box(x + o, y, b, b); keys[.y] = box(x - o, y, b, b)
            keys[.x] = box(x, y - o, b, b); keys[.b] = box(x, y + o, b, b)
        }
        if size.height >= size.width {
            let bar: CGFloat = 50, padH: CGFloat = pad ? 206 : 0
            keys[.menu] = box(area.minX + 34, area.minY + bar / 2, 44, 44)
            keys[.swap] = box(area.midX, area.minY + bar / 2, 44, 44)
            keys[.fast] = box(area.maxX - 34, area.minY + bar / 2, 44, 44)
            let room = area.height - bar - padH - 2, wide = size.width * shape
            let big = min(wide, mode == 0 ? room / 2 : room * 0.64), small = min(big, room - big)
            let hs = mode == 1 ? [small, big] : [big, small]
            let y = area.minY + bar
            screen = CGRect(x: (size.width - hs[0] / shape) / 2, y: y, width: hs[0] / shape, height: hs[0])
            lower = CGRect(x: (size.width - hs[1] / shape) / 2, y: y + hs[0] + 2, width: hs[1] / shape, height: hs[1])
            guard pad else { return }
            // Any spare height goes between the screens and the buttons
            let foot = area.maxY - 6, d: CGFloat = min(140, area.width * 0.37), mid = foot - 72
            if shoulders {
                keys[.l] = CGRect(x: area.minX + 12, y: foot - 194, width: area.width * 0.27, height: 40)
                keys[.r] = CGRect(x: area.maxX - 12 - area.width * 0.27, y: foot - 194, width: area.width * 0.27, height: 40)
            }
            keys[.dpad] = box(area.minX + 10 + d / 2, mid, d, d)
            diamond(area.maxX - 8 - d / 2, mid, d)
            let gap = min(76, area.width - 2 * d - 26)
            keys[.select] = box(area.midX, mid - 25, gap, 40)
            keys[.start] = box(area.midX, mid + 25, gap, 40)
        } else {
            let tall = size.height / shape
            let big = min(tall, area.width * (mode == 0 ? 0.5 : 0.64)), small = min(big, area.width - big)
            let ws = mode == 1 ? [small, big] : [big, small]
            let x = area.midX - (ws[0] + ws[1]) / 2
            screen = CGRect(x: x, y: 0, width: ws[0], height: ws[0] * shape)
            lower = CGRect(x: x + ws[0], y: 0, width: ws[1], height: ws[1] * shape)
            let foot = area.maxY - 6, d: CGFloat = min(136, size.height * 0.40)
            let row = foot - 20, mid = area.midX, span = area.width - 2 * d - 40
            let sel = min(70, max(44, (span - 156) / 2))
            keys[.swap] = box(mid, row, 40, 40)
            keys[.menu] = box(mid - 46, row, 40, 40)
            keys[.fast] = box(mid + 46, row, 40, 40)
            guard pad else { return }
            keys[.select] = box(mid - 72 - sel / 2, row, sel, 38)
            keys[.start] = box(mid + 72 + sel / 2, row, sel, 38)
            keys[.dpad] = box(area.minX + 8 + d / 2, foot - d / 2, d, d)
            diamond(area.maxX - 8 - d / 2, foot - d / 2, d)
            guard shoulders else { return }
            keys[.l] = CGRect(x: area.minX + 8, y: foot - d - 52, width: 84, height: 42)
            keys[.r] = CGRect(x: area.maxX - 92, y: foot - d - 52, width: 84, height: 42)
        }
    }

    /// Where on the touchscreen a point is, 0-1 each way, clamped to its edges.
    func stylus(_ p: CGPoint) -> CGPoint? {
        guard let r = lower else { return nil }
        return CGPoint(x: min(max((p.x - r.minX) / r.width, 0), 0.999), y: min(max((p.y - r.minY) / r.height, 0), 0.999))
    }

    /// Eight-way direction for a touch near the pad, with a small dead zone in the middle.
    static func direction(_ p: CGPoint, in r: CGRect, fourWay: Bool = false, was: UInt32 = 0) -> UInt32 {
        let x = p.x - r.midX, y = p.y - r.midY
        guard hypot(x, y) > r.width * 0.11 else { return 0 }
        return direction(x, y, fourWay: fourWay, was: was)
    }
    /// Thumbs lean, so the straight directions get two thirds of the circle and diagonals only the narrow gaps between.
    /// Once a direction is held it takes a clear change to leave it, so it can't flicker. `y` points down.
    static func direction(_ x: CGFloat, _ y: CGFloat, fourWay: Bool, was: UInt32) -> UInt32 {
        let sides: [(UInt32, CGFloat)] = [(EMU_RIGHT, 0), (EMU_DOWN, 90), (EMU_LEFT, 180), (EMU_UP, 270)]
        let angle = (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        func off(_ a: CGFloat) -> CGFloat { let d = abs(angle - a); return min(d, 360 - d) }
        let near = sides.sorted { off($0.1) < off($1.1) }
        if let held = sides.first(where: { $0.0 == was }), off(held.1) <= (fourWay ? 53 : 36) { return held.0 }
        if fourWay || off(near[0].1) <= 30 { return near[0].0 }
        return near[0].0 | near[1].0
    }

    /// What a finger at `p` is pressing. Between A and B it presses both.
    func keys(at p: CGPoint) -> UInt32 {
        var m: UInt32 = 0
        for (k, r) in keys where k.mask != 0 {
            if [.a, .b, .x, .y].contains(k) {
                if hypot(p.x - r.midX, p.y - r.midY) < r.width * 0.72 { m |= k.mask }
            } else if r.insetBy(dx: -6, dy: -8).contains(p) { m |= k.mask }
        }
        return m
    }
}

/// The on-screen buttons. One UIKit view so several fingers and sliding between buttons work properly.
final class PadView: UIView {
    var layout = PadLayout(size: CGSize(width: 390, height: 844), insets: .zero, isGBA: true) { didSet { if layout.keys != oldValue.keys || accessibilityElements == nil { describe() } } }
    var onKeys: ((UInt32) -> Void)?
    var onMenu: (() -> Void)?
    var onFast: ((Bool) -> Void)?
    var onTouch: (() -> Void)?
    var onSwap: (() -> Void)?
    var onStylus: ((CGPoint?) -> Void)?
    private var pen: UITouch?
    var fastOn = false { didSet { setNeedsDisplay() } }
    var strength: CGFloat = 1 { didSet { setNeedsDisplay() } }
    private var onPad = Set<UITouch>()
    /// Pokemon and other games that only move in four directions.
    var fourWay = false
    private var way: UInt32 = 0
    /// Two linked games: a tap on a picture picks which one the buttons work.
    var onPick: ((Int) -> Void)?
    private(set) var held: UInt32 = 0
    private let tick = UIImpactFeedbackGenerator(style: .light)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        contentMode = .redraw
        isOpaque = false
    }
    required init?(coder: NSCoder) { fatalError() }

    private var live = Set<UITouch>()
    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) {
        onTouch?()
        for x in t {
            let p = x.location(in: self)
            if let r = layout.keys[.menu], r.insetBy(dx: -6, dy: -6).contains(p) { release(); onMenu?(); return }
            if let r = layout.keys[.fast], r.insetBy(dx: -6, dy: -6).contains(p) { fastOn.toggle(); onFast?(fastOn); continue }
            if let r = layout.keys[.swap], r.insetBy(dx: -4, dy: -4).contains(p) { onSwap?(); continue }
            // Thumbs often land just outside, so the pad also takes the space out to the edges of the screen
            let grab: CGFloat = layout.lower == nil ? 22 : 10
            if let r = layout.keys[.dpad], CGRect(x: min(0, r.minX - grab), y: r.minY - grab, width: r.maxX + grab - min(0, r.minX - grab), height: r.height + grab + max(grab, min(40, bounds.maxY - r.maxY))).contains(p), layout.keys(at: p) == 0 { live.insert(x); onPad.insert(x); continue }
            if let onPick, layout.keys(at: p) == 0, let n = layout.screens.firstIndex(where: { $0.contains(p) }) { onPick(n); continue }
            // Buttons come first where they overlap the touchscreen
            if pen == nil, let r = layout.lower, r.contains(p), layout.keys(at: p) == 0 { pen = x; continue }
            live.insert(x)
        }
        work()
    }
    override func touchesMoved(_ t: Set<UITouch>, with e: UIEvent?) { work() }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) { lift(t); live.subtract(t); onPad.subtract(t); work() }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { lift(t); live.subtract(t); onPad.subtract(t); work() }
    private func lift(_ t: Set<UITouch>) { if let p = pen, t.contains(p) { pen = nil; onStylus?(nil) } }
    func release() { if pen != nil { pen = nil; onStylus?(nil) }; live = []; onPad = []; work() }

    private func work() {
        if let pen { onStylus?(layout.stylus(pen.location(in: self))) }
        var m: UInt32 = 0
        for t in live {
            let p = t.location(in: self)
            if onPad.contains(t), let r = layout.keys[.dpad] { way = PadLayout.direction(p, in: r, fourWay: fourWay, was: way); m |= way } else { m |= layout.keys(at: p) }
        }
        if onPad.isEmpty { way = 0 }
        guard m != held else { return }
        if m & ~held != 0, Pref.bool(Pref.haptics, true) { tick.impactOccurred(intensity: 0.7) }
        held = m
        onKeys?(m)
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let g = UIGraphicsGetCurrentContext() else { return }
        let ink = UIColor.white
        func face(_ on: Bool) -> UIColor { UIColor(white: on ? 0.62 : 0.24, alpha: strength * (on ? 0.95 : 0.85)) }
        func write(_ s: String, _ r: CGRect, _ size: CGFloat, _ ink: UIColor = .white) {
            let a: [NSAttributedString.Key: Any] = [.font: (UIFont(name: "ChakraPetch-Bold", size: size) ?? .boldSystemFont(ofSize: size)), .foregroundColor: ink.withAlphaComponent(max(strength, 0.45))]
            let z = (s as NSString).size(withAttributes: a)
            (s as NSString).draw(at: CGPoint(x: r.midX - z.width / 2, y: r.midY - z.height / 2), withAttributes: a)
        }
        func symbol(_ n: String, _ r: CGRect, _ ink: UIColor = .white) {
            let i = UIImage(systemName: n, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))?.withTintColor(ink.withAlphaComponent(max(strength, 0.6)), renderingMode: .alwaysOriginal)
            if let i { i.draw(at: CGPoint(x: r.midX - i.size.width / 2, y: r.midY - i.size.height / 2)) }
        }
        for (k, r) in layout.keys {
            let on = k.mask != 0 && held & k.mask != 0
            switch k {
            case .dpad:
                let arm = r.width * 0.34
                let cross = UIBezierPath(roundedRect: CGRect(x: r.midX - arm / 2, y: r.minY, width: arm, height: r.height), cornerRadius: 9)
                let bar = UIBezierPath(roundedRect: CGRect(x: r.minX, y: r.midY - arm / 2, width: r.width, height: arm), cornerRadius: 9)
                g.saveGState()
                g.setAlpha(strength * 0.85)
                g.beginTransparencyLayer(auxiliaryInfo: nil)
                UIColor(white: 0.24, alpha: 1).setFill()
                cross.fill(); bar.fill()
                for (mask, dx, dy) in [(EMU_UP, 0, -1), (EMU_DOWN, 0, 1), (EMU_LEFT, -1, 0), (EMU_RIGHT, 1, 0)] as [(UInt32, CGFloat, CGFloat)] {
                    let c = CGPoint(x: r.midX + dx * r.width * 0.34, y: r.midY + dy * r.width * 0.34)
                    UIColor(white: held & mask != 0 ? 1 : 0.52, alpha: 1).setFill()
                    let q = arm * 0.2, tri = UIBezierPath()
                    tri.move(to: CGPoint(x: c.x + dx * q, y: c.y + dy * q))
                    tri.addLine(to: CGPoint(x: c.x - dx * q * 0.6 + dy * q, y: c.y - dy * q * 0.6 + dx * q))
                    tri.addLine(to: CGPoint(x: c.x - dx * q * 0.6 - dy * q, y: c.y - dy * q * 0.6 - dx * q))
                    tri.close(); tri.fill()
                }
                g.endTransparencyLayer(); g.restoreGState()
            case .a, .b, .x, .y:
                (on ? face(true) : UIColor(Look.warm).withAlphaComponent(strength * 0.95)).setFill()
                UIBezierPath(ovalIn: r).fill()
                write(k.label, r, r.width * 0.36, UIColor(Look.ink))
            case .swap: symbol(onPick == nil ? "rectangle.split.1x2" : "arrow.up.arrow.down", r)
            case .menu: symbol("line.3.horizontal", r)
            case .fast:
                if fastOn { UIColor(named: "AccentColor")!.setFill(); UIBezierPath(roundedRect: r, cornerRadius: 12).fill() }
                symbol("forward.fill", r, fastOn ? UIColor(Look.ink) : .white)
            default:
                face(on).setFill()
                UIBezierPath(roundedRect: k == .l || k == .r ? r : r.insetBy(dx: 2, dy: 5), cornerRadius: k == .l || k == .r ? 13 : 15).fill()
                write(k.label, r, k == .l || k == .r ? 17 : 11.5)
            }
        }
    }

    // VoiceOver and UI tests see each button on its own. The view has to hold on to the elements, or iOS drops them.
    private func describe() {
        isAccessibilityElement = false
        accessibilityElements = layout.keys.sorted { $0.key.rawValue < $1.key.rawValue }.map { k, r in
            let e = PadElement(accessibilityContainer: self)
            e.accessibilityLabel = k.spoken; e.accessibilityIdentifier = "pad-" + k.rawValue
            e.accessibilityTraits = .button
            e.accessibilityFrameInContainerSpace = r
            e.press = { [weak self] in self?.tap(k) }
            return e
        }
    }
    private func tap(_ k: PadKey) {
        switch k {
        case .menu: release(); onMenu?()
        case .fast: fastOn.toggle(); onFast?(fastOn)
        case .swap: onSwap?()
        default:
            guard k.mask != 0 else { return }
            onKeys?(k.mask)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in self.map { $0.onKeys?($0.held) } }
        }
    }
    private final class PadElement: UIAccessibilityElement {
        var press: (() -> Void)?
        override func accessibilityActivate() -> Bool { press?(); return true }
    }
}

struct PadHost: UIViewRepresentable {
    let layout: PadLayout, strength: Double
    @Binding var fast: Bool
    let keys: (UInt32) -> Void, menu: () -> Void, touched: () -> Void
    var swap: () -> Void = {}, stylus: (CGPoint?) -> Void = { _ in }, pick: ((Int) -> Void)? = nil, fourWay = false
    func makeUIView(context: Context) -> PadView { PadView() }
    func updateUIView(_ v: PadView, context: Context) {
        v.layout = layout
        v.strength = strength
        v.onKeys = keys; v.onMenu = menu; v.onTouch = touched; v.onSwap = swap; v.onStylus = stylus
        v.onPick = pick; v.fourWay = fourWay
        v.onFast = { fast = $0 }
        if v.fastOn != fast { v.fastOn = fast }
        v.setNeedsDisplay()
    }
}

/// Bluetooth, USB-C and clip-on controllers.
@MainActor
final class Controllers: ObservableObject {
    /// True once a controller button is pressed, until the screen is touched or the controller goes away.
    /// Being connected isn't enough: some accessories (and the iPhone simulator) always claim to be a controller.
    @Published private(set) var inUse = false
    func screenTouched() { if inUse { inUse = false } }
    var onKeys: ((UInt32) -> Void)?
    var onMenu: (() -> Void)?
    var onFast: ((Bool) -> Void)?
    var isDS = false
    var fourWay = false
    private var way: UInt32 = 0
    private var watchers: [NSObjectProtocol] = []

    func start() {
        guard watchers.isEmpty else { return }
        for n in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            watchers.append(NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.hook() }
            })
        }
        hook()
    }
    func stop() {
        watchers.forEach { NotificationCenter.default.removeObserver($0) }; watchers = []
        for c in GCController.controllers() { c.extendedGamepad?.valueChangedHandler = nil; c.extendedGamepad?.buttonMenu.pressedChangedHandler = nil }
    }
    private func hook() {
        let pads = GCController.controllers().filter { $0.extendedGamepad != nil }
        if pads.isEmpty { inUse = false; onKeys?(0) }
        for c in pads {
            guard let p = c.extendedGamepad else { continue }
            c.handlerQueue = .main
            p.valueChangedHandler = { [weak self] p, _ in
                MainActor.assumeIsolated { self?.read(p) }
            }
            p.buttonMenu.pressedChangedHandler = { [weak self] _, _, down in
                if down { MainActor.assumeIsolated { self?.onMenu?() } }
            }
        }
    }
    private var fast = false
    private func read(_ p: GCExtendedGamepad) {
        var m: UInt32 = 0
        func add(_ on: Bool, _ k: UInt32) { if on { m |= k } }
        let x = p.leftThumbstick.xAxis.value, y = p.leftThumbstick.yAxis.value
        // The stick gets the same treatment as a thumb on the screen, so leaning a little doesn't count as a diagonal
        way = hypot(x, y) > 0.45 ? PadLayout.direction(CGFloat(x), CGFloat(-y), fourWay: fourWay, was: way) : 0
        m |= way
        add(p.dpad.up.isPressed, EMU_UP); add(p.dpad.down.isPressed, EMU_DOWN); add(p.dpad.left.isPressed, EMU_LEFT); add(p.dpad.right.isPressed, EMU_RIGHT)
        add(p.buttonA.isPressed, EMU_A); add(p.buttonB.isPressed || (!isDS && p.buttonX.isPressed), EMU_B)
        add(p.leftShoulder.isPressed, EMU_L); add(p.rightShoulder.isPressed, EMU_R)
        add(p.leftTrigger.isPressed || (!isDS && p.buttonY.isPressed), EMU_START)
        if isDS { add(p.buttonX.isPressed, EMU_X); add(p.buttonY.isPressed, EMU_Y) }; add(p.buttonOptions?.isPressed ?? false, EMU_SELECT)
        let f = p.rightTrigger.isPressed
        if m != 0 || f, !inUse { inUse = true }
        onKeys?(m)
        if f != fast { fast = f; onFast?(f) }
    }
}
