import AppKit
import Bridge

/// The question a new owner gets when MacBridge is opened from Downloads. It's also how a newer version replaces an older one.
@MainActor enum Settle {
    /// True when MacBridge can carry on from where it is.
    static func down() -> Bool {
        let here = Bundle.main.bundlePath
        guard !Home.isRight(here) else { return true }
        let mine = Home.version(here) ?? "", step = Home.step(installed: Home.version(Home.place), mine: mine)
        let (title, text, button) = switch step {
        case .move: ("Move MacBridge to Applications?", "Your AI apps look for it in the same place every time. It moves there and opens by itself.", "Move")
        case .replace(let old): ("Replace the MacBridge in Applications?", "Version \(old) makes room for \(mine). Your team, folders and history stay as they are. In Setup you can go back to the old one.", "Replace")
        case .open(let there): ("MacBridge is already in Applications", "Version \(there) is there and ready, so you can delete this copy.", "Open it")
        }
        let a = NSAlert(); a.messageText = title; a.informativeText = text; a.addButton(withTitle: button); a.addButton(withTitle: "Not now")
        NSApp.activate()
        guard a.runModal() == .alertFirstButtonReturn else { return false }
        if case .open = step { openThere(); return false }
        guard othersClosed() else { return sorry("The other MacBridge is still open", "It may be waiting for you in a card. Close it, then open this one again.") }
        do { if case .replace = step { try Release.store(Home.place, folder: Gate.home); try Home.put(here) { try FileManager.default.removeItem(at: $0) } } else { try Home.put(here) } } catch { return sorry("macOS didn't allow the move", "Drag MacBridge into your Applications folder yourself, then open it there.") }
        openThere(); return false
    }
    /// MacBridge closes itself while another one is open, so the one in Applications starts once this one is gone.
    private static func openThere() {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while /bin/kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do /bin/sleep 0.1; done; exec /usr/bin/open \"$0\"", Home.place]
        try? p.run()
    }
    /// Another version is in place now, so that one takes over.
    static func reopen() { openThere(); NSApp.terminate(nil) }
    private static func othersClosed() -> Bool {
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").filter { $0 != .current }
        others.forEach { $0.terminate() }
        let limit = Date.now.addingTimeInterval(8)
        while others.contains(where: { !$0.isTerminated }), limit > .now { RunLoop.current.run(until: .now.addingTimeInterval(0.1)) }
        return !others.contains { !$0.isTerminated }
    }
    private static func sorry(_ what: String, _ then: String) -> Bool {
        let a = NSAlert(); a.messageText = what; a.informativeText = then; a.runModal(); return false
    }
}
