import Foundation

/// Builds the wall that macOS puts around a command. Inside it an agent is free. It can't be talked around,
/// because the system refuses the action itself and never reads the command's words.
enum Wall {
    static func quote(_ s: String) -> String { s.utf8.contains { $0 == 92 || $0 == 34 } ? "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" : "\"\(s)\"" }

    /// System services that ordinary command-line tools need. Screen, clipboard, keychain and app control aren't here.
    private static let services = ["com.apple.system.opendirectoryd.libinfo", "com.apple.system.opendirectoryd.membership", "com.apple.system.logger",
        "com.apple.system.notification_center", "com.apple.logd", "com.apple.logd.events", "com.apple.diagnosticd", "com.apple.SystemConfiguration.configd",
        "com.apple.SystemConfiguration.DNSConfiguration", "com.apple.networkd", "com.apple.nehelper", "com.apple.nesessionmanager", "com.apple.dnssd.service",
        "com.apple.TrustEvaluationAgent", "com.apple.trustd", "com.apple.trustd.agent", "com.apple.ocspd", "com.apple.bsd.dirhelper", "com.apple.cfprefsd.agent", "com.apple.cfprefsd.daemon",
        "com.apple.FSEvents", "com.apple.fonts", "com.apple.FontObjectsServer", "com.apple.MTLCompilerService", "com.apple.CoreServices.coreservicesd",
        "com.apple.analyticsd", "com.apple.PowerManagement.control", "com.apple.dyld.shared_cache_builder", "com.apple.xpc.activity.unmanaged"]

    static func profile(_ p: Places, writable: [String], internet: Bool) -> String {
        let secrets = p.secretFolders.map { "(subpath \(quote($0)))" }.joined(separator: " ")
        let library = p.home + "/Library"
        let open = Places.openLibrary.map { "(subpath \(quote(library + "/" + $0)))" }.joined(separator: " ")
        let loose = writable + ["/private/tmp", p.full(NSTemporaryDirectory())], write = loose.map { "(subpath \(quote($0)))" }.joined(separator: " ")      // the last two are for throwaway files, macOS empties them by itself
        let protected = p.closed + p.hidden + p.readOnly + [p.support, p.trash]
        let guarded = (p.guarded.map(\.path) + protected).map { "(subpath \(quote($0)))" }.joined(separator: " ")
        // Moving a folder would carry a guarded one inside it away, so the folders above guarded ones stay put. Outside the loose folders nothing can be moved anyway.
        var up = Set(writable)
        for path in p.guarded.map(\.path) + p.secretFolders + protected + p.assigned { for root in loose where Places.inside(path, root) { var at = path[...]; while at.count > root.count, let cut = at.lastIndex(of: "/") { up.insert(String(at)); at = at[..<cut] }; up.insert(root) } }
        let above = up.sorted().map { "(literal \(quote($0)))" }.joined(separator: " ")
        let closed = p.closed.map { " (subpath \(quote($0)))" }.joined()
        let names = "(regex #\"\(Places.secretPattern)\")"
        // The last matching rule wins, so what must stay closed comes last.
        var rules = """
        (version 1)
        (allow default)
        (deny file-write* file-link)
        (allow file-write* \(write) (literal "/dev/null") (literal "/dev/zero") (literal "/dev/tty") (literal "/dev/dtracehelper") (regex #"^/dev/fd/"))
        (deny file-write* \(guarded) \(secrets) \(names) (regex #"/\\.git/hooks(/|$)"))
        (deny file-write-unlink \(above))
        (deny file-read-data file-read-xattr (subpath \(quote(library))))
        (allow file-read-data file-read-xattr \(open) (literal \(quote(library))))
        (deny file-read-data file-read-xattr \(secrets) \(names) (subpath \(quote(p.support)))\(closed))
        (deny mach-lookup)
        (allow mach-lookup \(services.map { "(global-name \(quote($0)))" }.joined(separator: " ")))
        (deny mach-register mach-priv-task-port mach-task-name appleevent-send lsopen job-creation authorization-right-obtain system-privilege)
        (deny signal) (allow signal (target self) (target same-sandbox))
        (deny process-exec* (literal "/usr/bin/sudo") (literal "/usr/bin/su") (literal "/usr/bin/crontab") (literal "/usr/bin/at"))
        (deny network*)
        (allow network-bind network-inbound (local ip "localhost:*"))
        (allow network-outbound (remote ip "localhost:*"))
        (deny network-outbound (remote ip "localhost:18789") (remote ip "localhost:18790"))
        """
        if !p.hidden.isEmpty {
            let privatePaths = p.hidden.map { "(subpath \(quote($0)))" }.joined(separator: " ")
            rules += "\n(deny file-read* process-exec* \(privatePaths))"
        }
        if internet {
            rules += """

            (allow network-outbound (remote ip "*:80") (remote ip "*:443") (remote ip "*:53"))
            (allow network-outbound (literal "/private/var/run/mDNSResponder"))
            """
        }
        return rules
    }
}

/// A running or finished command.
final class Job: @unchecked Sendable {
    enum State: Sendable, Equatable { case running, done(Int32), stopped(String) }
    let id: String, agent: String
    private let lock = NSLock()
    private var pid: pid_t = 0, head = Data(), tail = Data(), dropped = 0, _state = State.running
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(id: String, agent: String) { self.id = id; self.agent = agent }
    var state: State { lock.withLock { _state } }

    var output: String {
        lock.withLock {
            let h = String(decoding: head, as: UTF8.self), t = String(decoding: tail, as: UTF8.self)
            return dropped > 0 ? "\(h)\n… \(dropped) bytes left out …\n\(t)" : h + t
        }
    }
    private func take(_ d: Data) {
        lock.withLock {
            let room = 24_000 - head.count
            if room > 0 { head += d.prefix(room) }
            if d.count > max(room, 0) { tail += d.dropFirst(max(room, 0)) }
            if tail.count > 40_000 { dropped += tail.count - 40_000; tail = Data(tail.suffix(40_000)) }
        }
    }
    private func finish(_ s: State) {
        let all = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            if case .running = _state { _state = s }
            defer { waiters = [] }; return waiters
        }
        all.forEach { $0.resume() }
    }
    private func ended() async {
        await withCheckedContinuation { c in
            let now = lock.withLock { () -> Bool in
                if case .running = _state { waiters.append(c); return false }; return true
            }
            if now { c.resume() }
        }
    }
    /// Waits for the end, but not longer than `seconds`.
    func wait(_ seconds: Double) async {
        await withTaskGroup(of: Void.self) { g in
            g.addTask { await self.ended() }
            g.addTask { try? await Task.sleep(for: .seconds(seconds)); self.poke() }
            await g.next(); g.cancelAll()
        }
    }
    private func poke() { let w = lock.withLock { defer { waiters = [] }; return waiters }; w.forEach { $0.resume() } }

    /// The process group of the command, or 0 when it isn't running.
    var group: pid_t { lock.withLock { pid } }
    /// Freezes or wakes the command and everything it started, for when the gate shuts and opens.
    func freeze(_ on: Bool) { let p = lock.withLock { pid }; if p > 0, state == .running { kill(-p, on ? SIGSTOP : SIGCONT) } }
    func stop(_ why: String) {
        let p = lock.withLock { () -> pid_t in if case .running = _state { _state = .stopped(why) }; return pid }
        guard p > 0 else { return }
        kill(-p, SIGCONT); kill(-p, SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { if self.group == p { kill(-p, SIGKILL) } }      // by then the number may be somebody else's
    }

    /// Starts `arguments[0]` in its own process group. `after` runs once it has ended.
    func start(_ arguments: [String], folder: String, env: [String: String], seconds: Double, after: @escaping @Sendable () -> Void) throws {
        var ends: [Int32] = [0, 0]
        guard pipe(&ends) == 0 else { throw Refusal("Couldn't start the command.") }
        var files: posix_spawn_file_actions_t?, how: posix_spawnattr_t?
        posix_spawn_file_actions_init(&files); posix_spawnattr_init(&how)
        defer { posix_spawn_file_actions_destroy(&files); posix_spawnattr_destroy(&how) }
        posix_spawn_file_actions_addopen(&files, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&files, ends[1], 1)
        posix_spawn_file_actions_adddup2(&files, ends[1], 2)
        posix_spawn_file_actions_addchdir_np(&files, folder)
        posix_spawnattr_setflags(&how, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT))
        posix_spawnattr_setpgroup(&how, 0)
        let argv = arguments.map { strdup($0) } + [nil], envp = env.map { strdup("\($0)=\($1)") } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
        var spawned: pid_t = 0
        let e = posix_spawn(&spawned, arguments[0], &files, &how, argv, envp)
        close(ends[1])
        guard e == 0 else { close(ends[0]); throw Refusal("Couldn't start the command: \(String(cString: strerror(e))).") }
        let child = spawned
        lock.withLock { pid = child }
        let read = ends[0], done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while true {
                let n = Darwin.read(read, &buffer, buffer.count)
                if n > 0 { self.take(Data(buffer[0..<n])) } else if n == 0 || errno != EINTR { break }
            }
            done.signal()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [weak self] in
            if let self, self.state == .running { self.stop("It ran past its time limit.") }
        }
        DispatchQueue.global().async {
            var status: Int32 = 0
            while waitpid(child, &status, 0) < 0, errno == EINTR {}
            _ = done.wait(timeout: .now() + 1)          // a helper left behind may still hold the output open
            kill(-child, SIGKILL); shutdownRead(read)
            self.lock.withLock { self.pid = 0 }
            after()
            self.finish(.done(status & 0x7f == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)))
        }
    }
}
private func shutdownRead(_ fd: Int32) { close(fd) }

/// A plain-words answer for the agent when something isn't allowed or didn't work.
public struct Refusal: Error, Sendable, CustomStringConvertible {
    public let description: String
    public init(_ say: String) { description = say }
}
