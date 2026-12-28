import AppKit
import ApplicationServices
@preconcurrency import LocalAuthentication
import LocalAuthenticationEmbeddedUI
import SwiftUI

/// SwiftUI content that also reacts to the first click while the window is in the background.
final class Host<V: View>: NSHostingView<V> { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }

/// A small window without a title bar, for the pop-up and the menu.
final class Panel: NSPanel {
    init<V: View>(_ view: V, size: NSSize?, corner: CGFloat) {
        let host = Host(rootView: view.clipShape(.rect(cornerRadius: corner)).overlay { RoundedRectangle(cornerRadius: corner).strokeBorder(.white.opacity(0.09)) })
        super.init(contentRect: NSRect(origin: .zero, size: size ?? host.fittingSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        contentView = host; isOpaque = false; backgroundColor = .clear; hasShadow = true; level = .statusBar; collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; hidesOnDeactivate = false; isReleasedWhenClosed = false; animationBehavior = .none
        title = "MacBridge"
    }
    override var canBecomeKey: Bool { true }
    var onKey: (Bool) -> Void = { _ in }
    /// Keys typed while this is up belong to the app underneath. They go straight there and are never kept.
    var passesKeysOn = false
    override func sendEvent(_ e: NSEvent) {
        if passesKeysOn, [.keyDown, .keyUp, .flagsChanged].contains(e.type) {
            if let app = NSWorkspace.shared.frontmostApplication, app != .current, AXIsProcessTrusted() { e.cgEvent?.copy()?.postToPid(app.processIdentifier) } else { giveKeysBack() }
            return
        }
        super.sendEvent(e)
    }
    func giveKeysBack() { orderOut(nil); orderFrontRegardless() }
    override func becomeKey() { super.becomeKey(); onKey(true) }
    override func resignKey() { super.resignKey(); onKey(false) }
}

struct Reader: NSViewRepresentable {
    let context: LAContext
    func makeNSView(context c: Context) -> LAAuthenticationView { LAAuthenticationView(context: context, controlSize: .small) }
    func updateNSView(_ v: LAAuthenticationView, context c: Context) {}
    static func dismantleNSView(_ view: LAAuthenticationView, coordinator: ()) { view.context.invalidate() }
}

/// Use a fresh context for each attempt. The caller keeps it on the card until the attempt ends.
@MainActor func embeddedTouch(_ context: LAContext, reason: String, animate: () -> Void = {}) async -> Bool {
    func reader(in view: NSView) -> LAAuthenticationView? {
        if let sensor = view as? LAAuthenticationView, sensor.context === context { return sensor }
        for child in view.subviews { if let sensor = reader(in: child) { return sensor } }
        return nil
    }
    func attached(to window: NSWindow) -> LAAuthenticationView? {
        guard window.isKeyWindow, window.isVisible, !window.isMiniaturized, window.occlusionState.contains(.visible),
              let root = window.contentView, let sensor = reader(in: root), sensor.window === window,
              !sensor.isHiddenOrHasHiddenAncestor, !sensor.visibleRect.isEmpty else { return nil }
        return sensor
    }
    guard !reason.isEmpty, !Task.isCancelled, !context.interactionNotAllowed else { return false }
    context.localizedFallbackTitle = ""
    context.touchIDAuthenticationAllowableReuseDuration = 0
    guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return false }
    // SwiftUI may still be mounting the reader. Only its actual attachment can start a read.
    let limit = ContinuousClock.now + .seconds(2)
    while !Task.isCancelled, ContinuousClock.now < limit {
        if let window = NSApp?.windows.first(where: { $0.isKeyWindow }), let sensor = attached(to: window) {
            let ok = await withTaskCancellationHandler {
                // Start on the main actor, in the same turn as the attachment check.
                await withCheckedContinuation { reply in
                    context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { yes, _ in
                        reply.resume(returning: yes)
                    }
                }
            } onCancel: { context.invalidate() }
            guard ok, !Task.isCancelled, attached(to: window) === sensor else { return false }
            animate()
            do { try await Task.sleep(for: .seconds(0.7)) } catch { return false } // the ridges fill in
            return !Task.isCancelled && attached(to: window) === sensor
        }
        do { try await Task.sleep(for: .milliseconds(20)) } catch { return false }
    }
    return false
}

struct TouchCard: View {
    let what: String, sensor: LAContext?, done: Bool, missed: Bool
    let press: () -> Void, cancel: () -> Void
    static let size = CGSize(width: 580, height: 268)
    var body: some View {
        HStack(spacing: 40) {
            VStack(spacing: 16) {
                ZStack {
                    if let c = sensor { Reader(context: c).id(ObjectIdentifier(c)).frame(width: 40, height: 40).accessibilityHidden(true) }
                    Button(action: press) { Finger(on: done).scaleEffect(1.55).frame(width: 143, height: 143) }.buttonStyle(.plain).pressable().accessibilityLabel("Use Touch ID")
                }
                Text(done ? " " : missed ? "Press the moon" : "Touch to allow").type(16, .medium)
            }.frame(width: 150)
            VStack(alignment: .leading, spacing: 0) {
                Text(what.prefix(1).uppercased() + what.dropFirst()).type(25, .medium).lineLimit(3).minimumScaleFactor(0.75).fixedSize(horizontal: false, vertical: true)
                Text("Only your finger can do this.").aside().padding(.top, 8)
                Spacer(minLength: 12)
                Button("Cancel", action: cancel).buttonStyle(Quiet()).keyboardShortcut(.cancelAction)
            }.padding(.vertical, 6)
        }.padding(.init(top: 32, leading: 38, bottom: 32, trailing: 34)).frame(width: Self.size.width, height: Self.size.height).background(Look.night).preferredColorScheme(.dark)
    }
}

/// The moon with a fingerprint in it. The ridges fill in while macOS reads the finger.
struct Finger: View {
    let on: Bool
    var body: some View {
        ZStack {
            Circle().fill(Look.night)
            Circle().fill(Look.moonlight).padding(5.5)
            ZStack {
                Ridges().stroke(Color(hex: "#A98BEA"), style: .init(lineWidth: 2.3, lineCap: .round))
                Ridges().trim(from: 0, to: on ? 1 : 0).stroke(Color(hex: "#5A1DB8"), style: .init(lineWidth: 2.6, lineCap: .round)).animation(.timingCurve(0.4, 0, 0.3, 1, duration: 1), value: on)
            }.clipShape(Circle().inset(by: 7.5))
        }.frame(width: 92, height: 92).contentShape(Circle())
    }
}
struct Ridges: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path(); let c = CGPoint(x: r.midX, y: r.midY + 2)
        // Rings that never quite close, each opening somewhere else, like the whorl of a thumb.
        for (i, gap) in [200.0, 35, 300, 120, 245, 60, 180, 330].enumerated() {
            let radius = 3.2 + Double(i) * 5, wide = i == 0 ? 90.0 : 200 / radius + 12
            var first = true
            for s in stride(from: gap + wide / 2, through: gap + 360 - wide / 2, by: 4) {
                let a = s * .pi / 180, wobble = radius + sin(a * 2 + Double(i)) * 0.7
                let q = CGPoint(x: c.x + cos(a) * wobble * 0.94, y: c.y + sin(a) * wobble * 1.08)
                if first { p.move(to: q); first = false } else { p.addLine(to: q) }
            }
        }
        return p
    }
}
