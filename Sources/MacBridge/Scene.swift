import AppKit
import Bridge
import Metal
import QuartzCore
import SwiftUI

/// What the scene shows. The window sets it, the scene animates towards it.
struct Shown: Equatable {
    var shut = false
    var asking: String?                 // the agent who waits in front of the bar
    var picked: String?                 // whose share of the lines is lit
    var lines: [String: [Int]] = [:]    // things done per five minutes, newest first
}

/// Moon, gate, water and the agents walking in. One loop draws it all, so the reflections always match.
final class Stage: NSView {
    struct Walk { enum Kind { case pass, come, wait, through, back }; var kind: Kind, start: Double; var x: CGFloat = -400, size: CGFloat = 1, light: CGFloat = 0 }

    var shown = Shown() { didSet { if shown != oldValue { change(oldValue) } } }
    var team: [Agent] = []
    var photo: (Agent) -> NSImage? = { _ in nil }
    var onHover: (Int?) -> Void = { _ in }

    private let moon = CALayer(), shade = CALayer(), gate = CALayer(), bar = CALayer(), water = CAMetalLayer()
    private var coins: [String: CALayer] = [:], walks: [String: Walk] = [:]
    private var queue: MTLCommandQueue?, pipe: MTLRenderPipelineState?, texture: MTLTexture?
    private var link: CADisplayLink?, born = CACurrentMediaTime(), last = 0.0
    private var changed = 0.0, shut: Float = 0, barDown: Float = 0, picked: Float = 0, widths = [Float](repeating: 56, count: 12), ripples: [SIMD4<Float>] = [], hover = -1, lastPoke = 0.0
    private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var now: Double { CACurrentMediaTime() - born + 12 }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let root = CALayer(); root.isGeometryFlipped = true; layer = root; wantsLayer = true
        let sky = CALayer(); sky.frame = CGRect(x: 0, y: 0, width: 720, height: 470); sky.masksToBounds = true
        moon.frame = CGRect(x: 149, y: 87, width: 422, height: 422); moon.cornerRadius = 211; moon.masksToBounds = true
        let face = CAGradientLayer(); face.frame = moon.bounds.insetBy(dx: 1.5, dy: 1.5); face.cornerRadius = 209.5
        face.colors = [NSColor(Color(hex: "#F0E9FF")).cgColor, NSColor(Color(hex: "#C6AFFB")).cgColor]
        shade.frame = CGRect(x: -2, y: -2, width: 426, height: 426); shade.cornerRadius = 213; shade.backgroundColor = NSColor(Color(hex: "#0B0912")).cgColor
        moon.addSublayer(face); moon.addSublayer(shade); sky.addSublayer(moon)
        water.frame = CGRect(x: 0, y: 470, width: 720, height: 290)
        gate.frame = CGRect(x: 141, y: 112, width: 438, height: 370); gate.contents = Look.torii
        bar.frame = CGRect(x: 150, y: 366, width: 420, height: 34); bar.contents = Look.bar
        for l in [sky, water, gate, bar] { root.addSublayer(l) }
        setUpWater()
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 720, height: 760) }

    private func setUpWater() {
        guard let gpu = MTLCreateSystemDefaultDevice(), let text = try? String(contentsOf: Look.file("water.metal"), encoding: .utf8),
              let code = try? gpu.makeLibrary(source: text, options: nil), let q = gpu.makeCommandQueue() else { return }
        water.device = gpu; water.pixelFormat = .bgra8Unorm; water.colorspace = CGColorSpace(name: CGColorSpace.sRGB); water.isOpaque = true
        let d = MTLRenderPipelineDescriptor(); d.vertexFunction = code.makeFunction(name: "plane"); d.fragmentFunction = code.makeFunction(name: "water")
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipe = try? gpu.makeRenderPipelineState(descriptor: d); queue = q
        // The gate's shape, for its reflection.
        let n = 1024
        guard let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let art = Look.torii.cgImage(forProposedRect: nil, context: nil, hints: nil), let bytes = c.data else { return }
        c.draw(art, in: CGRect(x: 0, y: 0, width: n, height: n))
        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: n, height: n, mipmapped: true)
        texture = gpu.makeTexture(descriptor: t); texture?.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: bytes, bytesPerRow: n * 4)
        if let b = q.makeCommandBuffer(), let m = b.makeBlitCommandEncoder(), let texture { m.generateMipmaps(for: texture); m.endEncoding(); b.commit() }
    }

    override func viewDidMoveToWindow() {
        link?.invalidate(); link = nil; changed = now
        guard let window else { return }
        let s = window.backingScaleFactor
        water.contentsScale = s; water.drawableSize = CGSize(width: 720 * s, height: 290 * s)
        link = displayLink(target: self, selector: #selector(tick)); link?.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 60)
        link?.add(to: .main, forMode: .common)
    }

    // MARK: Agents walking

    /// An agent finished something: it walks in and leaves a ripple.
    func pass(_ name: String) {
        guard !still, shown.asking == nil, !shown.shut, walks[name] == nil, walks.count < 5 else { return }
        walks[name] = Walk(kind: .pass, start: now)
    }
    private func change(_ old: Shown) {
        changed = now
        if let a = shown.asking, a != old.asking { walks[a] = Walk(kind: still ? .wait : .come, start: now) }
        if let a = old.asking, shown.asking != a { walks[a] = still ? nil : Walk(kind: shown.shut || lastNo ? .back : .through, start: now) }
        if shown.shut, !old.shut { walks = walks.filter { $0.key == shown.asking } }
    }
    /// Set just before a request closes, so the agent knows which way to walk.
    var lastNo = false

    private func coin(_ name: String) -> CALayer {
        if let c = coins[name] { return c }
        let a = person(name) ?? Agent(name: name, role: "", group: "", color: "#A366FF"), c = CALayer()
        c.bounds = CGRect(x: 0, y: 0, width: 40, height: 40); c.anchorPoint = CGPoint(x: 0.5, y: 1); c.cornerRadius = 20; c.masksToBounds = true
        c.backgroundColor = NSColor(Look.button).cgColor; c.borderColor = NSColor(Color(hex: a.color)).cgColor; c.borderWidth = 2.5; c.contentsScale = 4
        if let p = photo(a) { c.contents = p; c.contentsGravity = .resizeAspectFill } else {
            let t = CATextLayer(); t.string = NSAttributedString(string: String(a.name.prefix(1)).uppercased(), attributes: [.font: NSFont(name: "ZenKakuGothicNew-Medium", size: 18) ?? .systemFont(ofSize: 18), .foregroundColor: NSColor(Color(hex: a.color))])
            t.alignmentMode = .center; t.frame = CGRect(x: 0, y: 7, width: 40, height: 28); t.contentsScale = 4; c.addSublayer(t)
        }
        layer?.addSublayer(c); coins[name] = c
        return c
    }
    /// Two agents may share a name. The one that's connected is the one that walks.
    private func person(_ name: String) -> Agent? { team.first { $0.name == name && !$0.makers.isEmpty } ?? team.first { $0.name == name } }
    func forgetCoins() { coins.values.forEach { $0.removeFromSuperlayer() }; coins = [:] }

    private func step(_ t: Double) {
        func ease(_ v: Double) -> CGFloat { let q = min(1, max(0, v)); return CGFloat(q * q * (3 - 2 * q)) }
        for (name, w) in walks {
            var w = w; let u = t - w.start; var over = false
            switch w.kind {
            case .pass:
                let q = u / 3.6; w.x = -345 + 345 * CGFloat(q); w.light = CGFloat(min(1, q * 7, (1 - q) * 9)); w.size = 1 - 0.4 * ease((q - 0.8) / 0.2)
                if q >= 1 { over = true; ripple(0, 58, 0.16) }
            case .come, .wait: let q = w.kind == .wait ? 1 : ease(u / 1.3); w.x = -345 + 87 * q; w.light = min(1, q * 3); w.size = 1 + 0.6 * q
            case .through: let q = ease(u / 1.5); w.x = -258 + 258 * q; w.light = min(1, (1 - q) * 6); w.size = 1.6 - q; if q >= 1 { over = true; ripple(0, 58, 0.2) }
            case .back: let q = ease(u); w.x = -258 - 87 * q; w.light = 1 - q; w.size = 1.6 - 0.6 * q; over = q >= 1
            }
            walks[name] = over ? nil : w
            let c = coin(name); c.position = CGPoint(x: 360 + w.x, y: 470); c.opacity = over ? 0 : Float(max(0, w.light)); c.transform = CATransform3DMakeScale(w.size, w.size, 1)
        }
        for (name, c) in coins where walks[name] == nil { c.opacity = 0 }
    }
    private func ripple(_ x: Double, _ d: Double, _ height: Float) {
        ripples.append(SIMD4(Float(1.6 * x / d), Float(-1440 / d), Float(now), height)); if ripples.count > 8 { ripples.removeFirst() }
    }

    // MARK: Drawing

    @objc private func tick() {
        guard let window else { return }
        let t = now
        // Nothing is drawn while the window is hidden, except just after a change, so it's right when it comes back.
        guard window.occlusionState.contains(.visible) || t - changed < 2 else { return }
        // Smooth while someone walks or something changes, half speed when it's only the water moving.
        if t - last < (walks.isEmpty && abs(barDown - barGoal) < 0.01 && abs(shut - (shown.shut ? 1 : 0)) < 0.01 ? 0.03 : 0.012) { return }
        let ease = still ? 1 : Float(1 - pow(0.05, min(t - last, 0.1) / 0.5)); last = t
        shut += ((shown.shut ? 1 : 0) - shut) * ease; barDown += (barGoal - barDown) * ease; picked += ((shown.picked == nil ? 0 : 1) - picked) * ease
        CATransaction.begin(); CATransaction.setDisableActions(true)
        shade.position = CGPoint(x: 211 - 426 * CGFloat(1.04 - 0.95 * shut), y: 211)
        bar.position = CGPoint(x: 360, y: 383 - 190 * CGFloat(1 - barDown)); bar.opacity = min(1, barDown * 1.6)
        step(t); CATransaction.commit()
        drawWater(t)
    }
    private var barGoal: Float { shown.shut || shown.asking != nil ? 1 : 0 }

    private func drawWater(_ t: Double) {
        guard let pipe, let queue, let texture, let target = water.nextDrawable(), let b = queue.makeCommandBuffer() else { return }
        var sum = [Int](repeating: 0, count: 12)
        for l in shown.lines.values { for i in 0..<12 { sum[i] += l[i] } }
        for i in 0..<12 { let n = Float(sum[i]), to = (56 + 330 * n / (n + 18)) * (1 + Float(i) * 0.025); widths[i] += (to - widths[i]) * (still ? 1 : 0.09) }
        let mine = shown.picked.flatMap { shown.lines[$0] } ?? sum.map { _ in 0 }
        var u: [Float] = [720, 290, Float(water.contentsScale), still ? 12 : Float(t), shut, barDown, picked, Float(hover)]
        let c = Color.parts(person(shown.picked ?? lastPicked)?.color ?? "#A366FF"); if let p = shown.picked { lastPicked = p }
        u += [c.x, c.y, c.z, 1]; u += widths; u += zip(mine, sum).map { $1 == 0 ? 0 : Float($0) / Float($1) }
        for i in 0..<8 { let r = i < ripples.count ? ripples[i] : .zero; u += [r.x, r.y, r.z, r.w] }
        let list = walks.sorted { $0.key < $1.key }.prefix(6)
        for i in 0..<6 { if i < list.count { let w = list[i].value; u += [Float(w.x), Float(20 * w.size), Float(20 * w.size), Float(w.light)] } else { u += [0, 0, 1, 0] } }
        for i in 0..<6 { let k = Color.parts(i < list.count ? person(list[i].key)?.color ?? "#A366FF" : "#000000"); u += [k.x, k.y, k.z, 1] }
        let d = MTLRenderPassDescriptor(); d.colorAttachments[0].texture = target.texture; d.colorAttachments[0].loadAction = .dontCare; d.colorAttachments[0].storeAction = .store
        guard let e = b.makeRenderCommandEncoder(descriptor: d) else { return }
        e.setRenderPipelineState(pipe); e.setFragmentBytes(u, length: u.count * 4, index: 0); e.setFragmentTexture(texture, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding(); b.present(target); b.commit()
    }
    private var lastPicked = ""

    // MARK: Pointer on the water

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: NSRect(x: 0, y: 470, width: 720, height: 290), options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self))
    }
    override func mouseMoved(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil), d = p.y - 470
        var y = 8.0, line = -1
        for i in 0..<12 { let h = 13 + Double(i) * 1.6; if d >= y, d < y + h, abs(p.x - 360) < 260 { line = i }; y += h }
        if line != hover { hover = line; onHover(line < 0 ? nil : line) }
        if !still, now - lastPoke > 0.28 { lastPoke = now; ripple(Double(p.x - 360), max(50, Double(d)), 0.07) }
    }
    override func mouseExited(with e: NSEvent) { hover = -1; onHover(nil) }
}

struct SceneView: NSViewRepresentable {
    @Environment(Gate.self) private var gate
    let shown: Shown, stage: Stage, hover: (Int?) -> Void
    func makeNSView(context: Context) -> Stage { stage }
    func updateNSView(_ v: Stage, context: Context) {
        if v.team != gate.team { v.team = gate.team; v.forgetCoins() }
        v.photo = { [gate] in Photos.image($0.photo, gate) }; v.onHover = hover; v.shown = shown
    }
    func sizeThatFits(_ p: ProposedViewSize, nsView: Stage, context: Context) -> CGSize? { CGSize(width: 720, height: 760) }
}
