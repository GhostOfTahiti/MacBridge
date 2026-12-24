import Foundation

/// The helper that an AI app starts. It passes lines between the AI app and MacBridge, and when MacBridge
/// closes or updates, it waits and connects again, so the AI app never notices.
public enum Connect {
    public static func run(as name: String, folder: String = NSHomeDirectory() + "/Library/Application Support/MacBridge") -> Never {
        signal(SIGPIPE, SIG_IGN)
        let link = Link(name: name, folder: folder)
        Thread.detachNewThread { link.listenToMacBridge() }
        lines(from: 0) { link.send($0) }
        exit(0)     // the AI app closed
    }

    /// Reads `file` until it ends and hands over one line at a time, however it arrives. Stops at a line that's too long.
    static func lines(from file: Int32, most: Int = .max, _ each: (Data) -> Void) {
        var rest = Data(); let size = 1 << 18, b = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16); defer { b.deallocate() }
        while rest.count < most {
            let n = read(file, b, size); if n < 0, errno == EINTR { continue }; guard n > 0 else { return }
            var at = 0
            while at < n, let e = memchr(b + at, 10, n - at) { let end = b.distance(to: e) + 1; rest.append((b + at).assumingMemoryBound(to: UInt8.self), count: end - at); each(rest); rest = Data(); at = end }
            if at < n { rest.append((b + at).assumingMemoryBound(to: UInt8.self), count: n - at) }
        }
    }
    static func write(_ d: Data, to file: Int32) -> Bool {
        d.withUnsafeBytes { p in var at = 0; while at < d.count { let n = Darwin.write(file, p.baseAddress! + at, d.count - at); if n <= 0 { if errno == EINTR { continue }; return false }; at += n }; return true }
    }

    final class Link: @unchecked Sendable {
        private let name: String, folder: String, out: Int32, lock = NSCondition()
        private var socket: Int32 = -1, hello: Data?, open: [JSON] = []      // requests still waiting for an answer
        private let opener: @Sendable () -> Void
        init(name: String, folder: String, out: Int32 = 1, opener: @escaping @Sendable () -> Void = Link.openApp) { self.name = name; self.folder = folder; self.out = out; self.opener = opener }

        /// From the AI app. If MacBridge isn't open, opens it and waits up to ten seconds.
        func send(_ line: Data) {
            let m = JSON.parse(line), id = m?["id"] ?? .null, asks = id != .null && m?["method"].string != nil
            lock.lock(); defer { lock.unlock() }
            if m?["method"].string == "initialize" { hello = line }
            if socket < 0 {
                // It's usually open and only a moment away. Opening it when it's already open would bring its window up.
                let soon = Date.now.addingTimeInterval(1.5), limit = Date.now.addingTimeInterval(11)
                while socket < 0, lock.wait(until: soon) {}
                if socket < 0 { opener(); while socket < 0, lock.wait(until: limit) {} }
            }
            if socket >= 0 { if asks { open.append(id) }; if Connect.write(line, to: socket) { return }; open.removeAll { $0 == id } }
            if asks { fail(id, "MacBridge isn't open.") }
        }

        /// From MacBridge. Runs for as long as the AI app does.
        func listenToMacBridge() {
            var first = true
            while true {
                guard let s = knock() else { usleep(200_000); continue }
                _ = Connect.write(JSON.object(["hello": .string(name)]).line + [10], to: s)
                lock.lock()
                // After a restart MacBridge has to be greeted again. The AI app was already answered, so this answer stays here.
                if !first, let hello, var m = JSON.parse(hello).flatMap({ if case .object(let o) = $0 { o } else { nil } }) { m["id"] = "again"; _ = Connect.write(JSON.object(m).line + [10], to: s) }
                first = false; socket = s; lock.broadcast(); lock.unlock()
                Connect.lines(from: s) { line in
                    let id = JSON.parse(line)?["id"] ?? .null
                    lock.lock(); open.removeAll { $0 == id }; if id != "again" { _ = Connect.write(line, to: out) }; lock.unlock()
                }
                lock.lock(); socket = -1; close(s)
                open.forEach { fail($0, "MacBridge restarted before this finished. Check what was done, then try again.") }; open = []
                lock.unlock(); usleep(400_000)
            }
        }
        private func fail(_ id: JSON, _ why: String) { _ = Connect.write(JSON.object(["jsonrpc": "2.0", "id": id, "result": ["content": [["type": "text", "text": .string(why)]], "isError": true]]).line + [10], to: out) }
        private func knock() -> Int32? {
            let s = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            if s >= 0, Door.socketAddress(Door.address(folder), { connect(s, $0, $1) }) == 0 { return s }
            close(s); return nil
        }
        private static let openApp: @Sendable () -> Void = {
            let app = Bundle.main.bundlePath
            if app.hasSuffix(".app") { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-g", app, "--args", "quiet"]; try? p.run() }
        }
    }
}
