import AppKit
import Bridge

/// The question a new owner gets when MacBridge is opened from Downloads. It's also how a newer version replaces an older one.
@MainActor enum Settle {
    /// True when MacBridge can carry on from where it is.
    static func down() -> Bool {
        let here = Bundle.main.bundlePath
        guard !Home.isRight(here) else { return true }
        let old = Home.version(Home.place), mine = Home.version(here) ?? ""
        let a = NSAlert()
        a.messageText = old == nil ? "Move MacBridge to Applications?" : "Replace the MacBridge in Applications?"
        a.informativeText = old.map { "Version \($0) makes room for \(mine). Your team, folders and history stay as they are. The old one goes to the Trash." }
            ?? "Your AI apps look for it in the same place every time. It moves there and opens by itself."
        a.addButton(withTitle: old == nil ? "Move" : "Replace"); a.addButton(withTitle: "Not now")
        NSApp.activate()
        guard a.runModal() == .alertFirstButtonReturn else { return false }
        guard othersClosed() else { return sorry("The other MacBridge is still open", "It may be waiting for you in a card. Close it, then open this one again.") }
        do { try Home.put(here) } catch { return sorry("macOS didn't allow the move", "Drag MacBridge into your Applications folder yourself, then open it there.") }
        // The new one closes itself while another is open, so it starts once this one is gone.
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while /bin/kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do /bin/sleep 0.1; done; exec /usr/bin/open \"$0\"", Home.place]
        try? p.run()
        return false
    }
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
