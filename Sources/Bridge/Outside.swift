import CryptoKit
import Foundation

/// An app in the cloud that the owner let in, such as ChatGPT. Every agent that speaks through it is still approved by name.
public struct Link: Codable, Sendable, Equatable, Identifiable {
    public var id: String, app: String, host: String, made: Date
    public init(id: String = UUID().uuidString, app: String, host: String, made: Date = .now) { self.id = id; self.app = app; self.host = host; self.made = made }
    var maker: Maker { Maker(name: host, app: app, mark: Maker.web + id, signed: true) }
}

/// The way in for agents that don't live on this Mac. MacBridge calls out to the owner's own web address and waits on the line,
/// so nothing here listens to the internet. The address (`relay/worker.js`) only passes messages on: every call goes through the gate.
extension Outside {
    /// The host Setup should keep: no scheme, no path, no spaces.
    public static func host(_ typed: String) -> String {
        var a = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for p in ["https://", "http://", "wss://", "ws://"] where a.hasPrefix(p) { a = String(a.dropFirst(p.count)) }
        if let i = a.firstIndex(of: "/") { a = String(a[..<i]) }
        return a.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
    }
}

public actor Outside {
    private let door: Door, gate: Gate, session: URLSession
    private var line: URLSessionWebSocketTask?, nap: Task<Void, Never>?, heard = Date.now, wait = 1.0
    public init(door: Door) {
        self.door = door; gate = door.gate
        let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 20; c.waitsForConnectivity = false
        session = URLSession(configuration: c)
    }

    /// Stays on the line for as long as MacBridge is open.
    public func run() async {
        while !Task.isCancelled {
            if let address = await gate.settings.address { await call(address) }
            await gate.reach(false)
            let pause = wait; wait = min(wait * 2, 30)
            nap = Task { try? await Task.sleep(for: .seconds(pause)) }; await nap?.value
        }
    }
    /// After the Mac wakes up, or when the address changes.
    public func again() { wait = 1; line?.cancel(); nap?.cancel() }

    private func call(_ address: String) async {
        guard let url = URL(string: "\(address.hasPrefix("localhost:") ? "ws" : "wss")://\(address)/mac") else { return }
        let l = session.webSocketTask(with: url); l.maximumMessageSize = 32 << 20; line = l; heard = .now; l.resume()
        // A line can go dead without a word, so MacBridge says something every 25 seconds and expects an answer.
        let pulse = Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(25)); if heard.timeIntervalSinceNow < -60 { l.cancel() } else { try? await l.send(.string("ping")) } } }
        defer { pulse.cancel(); l.cancel(); line = nil }
        while let m = try? await l.receive() {
            heard = .now
            guard case .string(let s) = m, let j = JSON.parse(Data(s.utf8)) else { continue }
            switch j["t"].string {
            case "prove":
                guard let nonce = j["nonce"].string, let sign = Proof.sign("macbridge|\(address)|\(nonce)", gate.folder) else { return }
                await send(["t": "mac", "sign": .string(sign)])
            case "welcome":
                wait = 1; await gate.reach(true, phones: j["phones"].bool == true)
                await send(["t": "menu", "version": .string(door.version), "guide": .string(Toolbox.guide(await gate.settings.owner, nil, await gate.places(for: "[your name]"))), "tools": .array(Toolbox.outside)])
                await sync()
            case "join", "call", "phone": Task { await self.answer(j) }
            default: break
            }
        }
    }
    private func send(_ j: JSON) async { try? await line?.send(.string(String(decoding: j.line, as: UTF8.self))) }

    /// Tells the address who's still allowed, and until when somebody new or a new phone may ask.
    public func sync() async {
        await send(["t": "links", "links": .array(await gate.links.map { .string($0.id) })])
        await send(["t": "phones", "known": .array(await gate.phones.map { .string($0.id) }), "until": .number((await gate.pairing?.until.timeIntervalSince1970 ?? 0).rounded() * 1000)])
        await send(["t": "open", "until": .number((await gate.expecting?.timeIntervalSince1970 ?? 0).rounded() * 1000)])
    }

    private func answer(_ j: JSON) async {
        var out: [String: JSON] = ["t": "answer", "id": j["id"]]
        if j["t"].string == "join" {
            let link = await gate.join(Plain.clean(j["app"].string ?? "", 40), Plain.clean(j["host"].string ?? "", 60), number: Plain.clean(j["number"].string ?? "", 4))
            out["yes"] = .bool(link != nil); out["link"] = link.map { .string($0.id) } ?? .null
        } else { out["result"] = j["t"].string == "phone" ? await gate.hear(j["say"]) : await result(j) }
        await send(.object(out))
    }
    private func result(_ j: JSON) async -> JSON {
        guard let link = await gate.links.first(where: { $0.id == j["link"].string }) else { return Door.result([.text("The owner removed this connection.")], true) }
        let name = Plain.called(j["args"]["agent"].string ?? "")
        guard !name.isEmpty else { return Door.result([.text("Say who you are: put your own name in `agent`.")], true) }
        let (content, failed) = await door.serve(j["tool"].string ?? "", j["args"], as: name, from: link.maker), r = Door.result(content, failed)
        return r.line.count > 24 << 20 ? Door.result([.text("That's too big to send. Ask for a part of it.")], true) : r
    }
}

/// How this Mac proves itself to its address: a key made inside the Mac's security chip, which it can never leave.
/// The file only holds a wrapped copy that's useless on any other computer.
public enum Proof {
    private static let lock = NSLock()
    private static func key(_ folder: String) -> SecureEnclave.P256.Signing.PrivateKey? {
        lock.withLock {
            let file = folder + "/address.key"
            if let d = FileManager.default.contents(atPath: file) { return try? .init(dataRepresentation: d) }
            // It has to work while the screen is locked, so it's ready from the first login on.
            guard let when = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, nil), let k = try? SecureEnclave.P256.Signing.PrivateKey(accessControl: when),
                  FileManager.default.createFile(atPath: file, contents: k.dataRepresentation, attributes: [.posixPermissions: 0o600]) else { return nil }
            return k
        }
    }
    /// A fingerprint of a file.
    static func print(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
    static func sign(_ words: String, _ folder: String) -> String? { try? key(folder)?.signature(for: Data(words.utf8)).rawRepresentation.base64EncodedString() }
    /// The public half. The address uses it to recognise this Mac. It isn't a secret.
    public static func publicKey(_ folder: String = Gate.home) -> String? { key(folder)?.publicKey.x963Representation.base64EncodedString() }
}
