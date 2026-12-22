import AppKit
import ApplicationServices
import Carbon

/// Keeps agents out of the owner's way. Whatever the owner is using stays in front and keeps the keyboard.
@MainActor final class Focus {
    static let shared = Focus()
    private var owners: NSRunningApplication?                 // the app the owner is really using
    private var held: [String: Date] = [:]                    // apps an agent is working in, and until when they must stay back

    private init() {
        owners = NSWorkspace.shared.frontmostApplication
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { Focus.shared.came(app) }
        }
    }

    /// An agent starts working in this app. If it jumps to the front by itself, it goes back.
    func hold(_ id: String) { held[id] = .now.addingTimeInterval(12) }

    private func came(_ app: NSRunningApplication?) {
        guard let app, let id = app.bundleIdentifier else { return }
        guard let until = held[id], until > .now, !Focus.ownerActed(within: 0.7), let back = owners, back != app, !back.isTerminated else {
            owners = app; return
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
