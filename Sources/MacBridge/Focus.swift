import AppKit
import ApplicationServices
import Bridge
import Carbon

/// Keeps agents out of the owner's way. Whatever the owner is using stays in front and keeps the keyboard, and whatever the owner clicks comes to the front.
@MainActor final class Focus {
    static let shared = Focus()
    private(set) var chromeVisits = 0
    private var owners: NSRunningApplication?                 // the app the owner is really using
    private var front = Front(), click: (at: Date, app: pid_t)?, command = Date.distantPast, enter = Date.distantPast, swiped = Date.distantPast, commandDown = false

    private init() {
        owners = NSWorkspace.shared.frontmostApplication
        let c = NSWorkspace.shared.notificationCenter
        c.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { Focus.shared.came(app) }
        }
        c.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Focus.shared.swiped = .now } }
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { e in MainActor.assumeIsolated { Focus.shared.saw(e) } }
    }
    private var keys: Any?
    /// Only whether Command came up or Return was pressed. What's typed is never looked at. It starts when an agent first works in an app,
    /// and only once the owner allowed "Press buttons in apps", so macOS never has to ask about it.
    private func watchKeys() {
        if keys == nil, AXIsProcessTrusted() { keys = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { e in MainActor.assumeIsolated { Focus.shared.saw(e) } } }
    }
    private func saw(_ e: NSEvent) {
        guard e.cgEvent.map({ $0.getIntegerValueField(.eventSourceUnixProcessID) == 0 }) ?? true else { return }      // sent by a program, not by a hand
        switch e.type {
        case .flagsChanged: let down = e.modifierFlags.contains(.command); if commandDown, !down { command = .now }; commandDown = down
        case .keyDown: if [36, 76].contains(e.keyCode) { enter = .now }
        case .leftMouseDown: click = (.now, Focus.app(under: e.locationInWindow))
        default: if let c = click { click = (.now, c.app) }        // the Dock opens an app when the button comes up again
        }
    }
    /// Whose window is at a place on the screen.
    private static func app(under p: NSPoint) -> pid_t {
        let at = CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - p.y)
        for w in CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [] {
            guard let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b), r.contains(at), (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.01 else { continue }
            return w[kCGWindowOwnerPID as String] as? pid_t ?? 0
        }
        return 0
    }

    /// An agent starts working in this app. If it jumps to the front by itself in the next moments, it goes back.
    func hold(_ id: String, _ seconds: Double) { watchKeys(); front.hold(id, seconds) }

    static func needed(_ pid: pid_t) -> Refusal {
        let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "the app"
        let note = "Click \(name) to continue."
        ChromeMark.notice(note)
        return Refusal(note + " Wait for the owner, then check the target again.")
    }

    private func came(_ app: NSRunningApplication?) {
        guard let app, let id = app.bundleIdentifier else { return }
        if id == "com.google.Chrome" { chromeVisits += 1 }
        var s = Front.Signs(); func ago(_ d: Date) -> Double { -d.timeIntervalSinceNow }
        if let c = click { if c.app == owners?.processIdentifier { s.clickedInside = ago(c.at) } else { s.clickedAway = ago(c.at) } }
        s.command = ago(command); s.enter = ago(enter); s.swiped = ago(swiped)
        guard AXIsProcessTrusted(), let back = owners, back != app, !back.isTerminated, !front.isOwners(id, s) else {
            owners = app; click = nil; command = .distantPast; enter = .distantPast      // this click brought this app, so it can't also bring the next one
            return
        }
        back.activate()
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(back.processIdentifier), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }

    /// A real key or click. What agents send to apps doesn't count as one.
    static func ownerActed(within seconds: Double) -> Bool {
        [CGEventType.keyDown, .leftMouseDown, .rightMouseDown].contains { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) < seconds }
    }
    /// Typing, dictating, or in a password field: a bad moment to take the keyboard.
    static var ownerIsBusy: Bool {
        if IsSecureEventInputEnabled() || NSEvent.pressedMouseButtons != 0 || ownerActed(within: 0.8) { return true }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { ["Siri", "Spotlight", "DictationIM", "Emoji & Symbols"].contains($0[kCGWindowOwnerName as String] as? String ?? "") }
    }
}
