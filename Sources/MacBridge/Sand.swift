import AppKit
import Bridge
import Metal
import QuartzCore
import SwiftUI

/// An agent's own look: a line of neon sand that flows by in its colour. The background stays as it is.
struct Sand: NSViewRepresentable {
    let agent: Agent
    var strength: Float = 1
    func makeNSView(context: Context) -> Flow { Flow(frame: .zero) }
    func updateNSView(_ v: Flow, context: Context) { v.show(agent, strength) }

    final class Flow: NSView {
        /// Compiled once, for every line.
        private static let kit: (gpu: MTLDevice, queue: MTLCommandQueue, pipe: MTLRenderPipelineState)? = {
            guard let gpu = MTLCreateSystemDefaultDevice(), let text = try? String(contentsOf: Look.file("sand.metal"), encoding: .utf8), let code = try? gpu.makeLibrary(source: text, options: nil), let q = gpu.makeCommandQueue() else { return nil }
            let d = MTLRenderPipelineDescriptor(); d.vertexFunction = code.makeFunction(name: "sheet"); d.fragmentFunction = code.makeFunction(name: "sand"); d.colorAttachments[0].pixelFormat = .bgra8Unorm
            return (try? gpu.makeRenderPipelineState(descriptor: d)).map { (gpu, q, $0) }
        }()
        private let sheet = CAMetalLayer(), born = CACurrentMediaTime()
        private var link: CADisplayLink?, tint = SIMD3<Float>(1, 1, 1), me = SIMD4<Float>(0, 0, 0, 0), strength: Float = 1
        private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

        override init(frame: NSRect) {
            super.init(frame: frame)
            layer = sheet; wantsLayer = true; layerContentsRedrawPolicy = .never
            sheet.device = Flow.kit?.gpu; sheet.pixelFormat = .bgra8Unorm; sheet.colorspace = CGColorSpace(name: CGColorSpace.sRGB); sheet.isOpaque = false; sheet.backgroundColor = .clear
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }         // it's only there to look at
        override func isAccessibilityElement() -> Bool { false }

        func show(_ a: Agent, _ strength: Float) {
            // The name decides the bends, so an agent keeps its own line, also with another colour.
            var h: UInt64 = 14_695_981_039_346_656_037; for b in a.name.lowercased().utf8 { h = (h ^ UInt64(b)) &* 1_099_511_628_211 }
            me = SIMD4(Float(h & 0xFFF), Float(h >> 12 & 0xFFF), Float(h >> 24 & 0xFFF), Float(h >> 36 & 0xFFF)) / 4095
            tint = Color.parts(a.color); self.strength = strength; draw()
        }
        override func viewDidMoveToWindow() {
            link?.invalidate(); link = nil
            guard window != nil else { return }
            fit(); guard !still else { return draw() }
            link = displayLink(target: self, selector: #selector(tick)); link?.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 40, preferred: 30); link?.add(to: .main, forMode: .common)
        }
        override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); fit(); draw() }
        private func fit() {
            let s = window?.backingScaleFactor ?? 2
            sheet.contentsScale = s; sheet.drawableSize = CGSize(width: max(1, bounds.width * s), height: max(1, bounds.height * s))
        }
        @objc private func tick() { if window?.occlusionState.contains(.visible) == true { draw() } }
        private func draw() {
            guard window != nil, bounds.width > 8, bounds.height > 8, let k = Flow.kit, let target = sheet.nextDrawable(), let b = k.queue.makeCommandBuffer() else { return }
            let u: [Float] = [Float(bounds.width), Float(bounds.height), Float(sheet.contentsScale), Float(still ? 40 : CACurrentMediaTime() - born + 40), tint.x, tint.y, tint.z, strength, me.x, me.y, me.z, me.w]
            let d = MTLRenderPassDescriptor(); d.colorAttachments[0].texture = target.texture; d.colorAttachments[0].loadAction = .clear; d.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0); d.colorAttachments[0].storeAction = .store
            guard let e = b.makeRenderCommandEncoder(descriptor: d) else { return }
            e.setRenderPipelineState(k.pipe); e.setFragmentBytes(u, length: u.count * 4, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding(); b.present(target); b.commit()
        }
    }
}
