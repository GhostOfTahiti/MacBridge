import Foundation
import Synchronization

/// Where agents knock. Each AI app starts a small helper (`MacBridge connect Ada`), and the helper talks to
/// this private socket. Nothing listens on the network, so web pages and other computers can't reach it.
public final class Door: Sendable {
    public static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    let gate: Gate, tools: Toolbox, version: String
    /// Most AI apps give up on a call after a minute, so a slower one gets a ticket before that.
    let patience: Double
    public init(gate: Gate, tools: Toolbox, version: String, patience: Double = 45) { self.gate = gate; self.tools = tools; self.version = version; self.patience = patience }
    public static func address(_ folder: String) -> String { folder + "/door" }

    /// Nil when the path is too long for macOS. It's never cut off: a shorter one could be somebody else's.
    static func socketAddress<T>(_ path: String, _ use: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T? {
        var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX); guard path.utf8.count < MemoryLayout.size(ofValue: a.sun_path) else { errno = ENAMETOOLONG; return nil }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: path.utf8) }
        return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { use($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    }

    public func open() throws {
        let path = Door.address(gate.folder); if path.utf8.count < 104 { unlink(path) }
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0, Door.socketAddress(path, { bind(s, $0, $1) }) == 0, chmod(path, 0o600) == 0, listen(s, 64) == 0 else { throw Refusal("MacBridge couldn't open its door: \(String(cString: strerror(errno))).") }
        Thread.detachNewThread {
            while true {
                let c = accept(s, nil, nil)
                if c < 0 { if errno == EINTR || errno == ECONNABORTED { continue }; break }
                var on: Int32 = 1; setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                let maker = Identity.maker(of: c)
                Thread.detachNewThread { Visit(socket: c, maker: maker, door: self).listen() }
            }
        }
    }

    /// One call, from this Mac or from the internet. True means it failed.
    func serve(_ tool: String, _ a: JSON, as me: String, from maker: Maker) async -> ([Content], Bool) {
        let mine = me + "|" + maker.mark + "|"
        let ticket: String, task: Task<[Content], Error>
        if tool == "wait" {
            ticket = a["ticket"].string ?? ""
            if a["stop"].bool != true, await gate.shut { return ([.text("The gate is shut. \(await gate.settings.owner) stopped all agents. Ask for this ticket again when it's open.")], true) }
            guard let t = await gate.held(mine + ticket) else { return ([.text("There's no open ticket called \(ticket).")], true) }
            if a["stop"].bool == true { await gate.jobs[ticket]?.stop("You stopped it.") }
            task = t
        } else {
            ticket = await gate.newTicket()
            task = Task { try await tools.call(tool, a, as: me, from: maker, ticket: ticket) }
        }
        guard let r = await within(patience, task) else {
            await gate.hold(mine + ticket, task)
            if let j = await gate.jobs[ticket] { return ([.text("Still running. Ticket \(ticket). Output so far:\n\(j.output.suffix(2000))")], false) }
            let who = await gate.settings.owner
            return ([.text("Waiting for \(who) to answer\(await gate.away ? ", who's away from the Mac" : ""). Ticket \(ticket). Carry on with other work and call wait later.")], false)
        }
        await gate.hold(mine + ticket, nil)
        switch r {
        case .success(let c): return (c, false)
        case .failure(let e): return ([.text((e as? Refusal)?.description ?? e.localizedDescription)], true)
        }
    }
    static func result(_ content: [Content], _ failed: Bool) -> JSON {
        ["content": .array(content.map { switch $0 {
            case .text(let t): ["type": "text", "text": .string(t)]
            case .image(let d, let k): ["type": "image", "data": .string(d.base64EncodedString()), "mimeType": .string(k)] } }), "isError": .bool(failed)]
    }
}

/// One connected AI app, speaking MCP: one JSON message a line.
private final class Visit: @unchecked Sendable {
    let socket: Int32, maker: Maker?, door: Door
    private let lock = NSLock(); private var name = "", gone = false
    init(socket: Int32, maker: Maker?, door: Door) { self.socket = socket; self.maker = maker; self.door = door }

    func listen() {
        defer { lock.withLock { gone = true; close(socket) } }      // an answer that comes later must not land in somebody else's connection
        Connect.lines(from: socket, most: 64_000_000) { line in
            guard let m = JSON.parse(line) else { return }
            if let hello = m["hello"].string { name = Plain.clean(hello, 24) } else { Task { await self.answer(m) } }
        }
    }
    private func send(_ j: JSON) { let d = j.line + [10]; lock.withLock { if !gone { _ = Connect.write(d, to: socket) } } }

    private func answer(_ m: JSON) async {
        let id = m["id"]
        guard id != .null, let method = m["method"].string else { return }
        func reply(_ r: JSON) { send(["jsonrpc": "2.0", "id": id, "result": r]) }
        switch method {
        case "initialize":
            let asked = m["params"]["protocolVersion"].string ?? ""
            let guide = await Toolbox.guide(door.gate.settings.owner, name, door.gate.places(for: name))
            reply(["protocolVersion": .string(Door.versions.contains(asked) ? asked : Door.versions[0]), "capabilities": ["tools": [:]],
                   "serverInfo": ["name": "MacBridge", "version": .string(door.version)], "instructions": .string(guide)])
        case "ping": reply([:])
        case "tools/list": reply(["tools": .array(Toolbox.all)])
        case "tools/call":
            guard let maker, !name.isEmpty else { return reply(Door.result([.text("MacBridge couldn't tell which app you are. Connect with: MacBridge connect <your name>")], true)) }
            let (content, failed) = await door.serve(m["params"]["name"].string ?? "", m["params"]["arguments"], as: name, from: maker)
            reply(Door.result(content, failed))
        default: send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "MacBridge doesn't know that request."]])
        }
    }
}

/// Says yes the first time it's asked, and no ever after. A class, because an older Swift doesn't let two tasks share a bare `Mutex`.
final class Once: Sendable {
    private let fresh = Mutex(true)
    func take() -> Bool { fresh.withLock { f in defer { f = false }; return f } }
}
/// The task's result, or nil if it takes longer than `seconds`. The task carries on either way.
func within<T: Sendable>(_ seconds: Double, _ task: Task<T, Error>) async -> Result<T, Error>? {
    let first = Once()
    return await withCheckedContinuation { c in
        @Sendable func give(_ r: Result<T, Error>?) { if first.take() { c.resume(returning: r) } }
        let late = Task { try? await Task.sleep(for: .seconds(seconds)); give(nil) }
        Task { give(await task.result); late.cancel() }
    }
}
extension Gate {
    func held(_ key: String) -> Task<[Content], Error>? { held[key] }
    func hold(_ key: String, _ t: Task<[Content], Error>?) { held[key] = t }
}
