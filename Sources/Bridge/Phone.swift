import CryptoKit
import Foundation

/// A phone that may answer for the owner. Its key lives in the phone behind Face ID, and only the public half is here.
/// So a yes can't be made up by the address in between: MacBridge checks the phone's signature on every one.
public struct Phone: Codable, Sendable, Equatable, Identifiable {
    public let id: String            // a fingerprint of the word it shows to see requests
    public let name: String, made: Date
    let passkey: Data                // the public half
    var place: Push.Place?           // where its notifications go
}

/// The code on the Mac's screen while a new phone may join.
public struct Pairing: Sendable, Equatable { public let code: String, until: Date; var tries = 0 }

extension Gate {
    /// Lets one new phone ask to join for ten minutes, or stops that.
    public func expectPhone(_ on: Bool) { pairing = on ? Pairing(code: String(format: "%06d", Int.random(in: 0..<1_000_000)), until: time.now().addingTimeInterval(600)) : nil; onOutside?(false) }
    public func remove(_ p: Phone) { phones.removeAll { $0.id == p.id }; save(); onOutside?(false) }

    /// Everything a phone can say. It can see requests and answer them, see who's working, and shut the gate. It can't open it.
    func hear(_ m: JSON) async -> JSON {
        guard let address = settings.address else { return ["out": true] }
        if let code = m["code"].string {
            guard var p = pairing, p.until > time.now() else { return ["no": "Press Add a phone on your Mac again."] }
            guard code == p.code else { p.tries += 1; if p.tries < 5 { pairing = p } else { expectPhone(false) }; return ["no": "That isn't the code on your Mac."] }
            if m["do"].string == "hello" { return ["push": .string(Push.key(folder) ?? ""), "challenge": .string(Ask.word())] }
            guard let key = m["key"].string, key.count >= 43, let passkey = Data(web: m["public"].string), (try? P256.Signing.PublicKey(derRepresentation: passkey)) != nil else { return ["no": "This phone's key can't be used."] }
            let name = Plain.clean(m["name"].string ?? "Phone", 20)
            guard !shut else { return ["no": "Open the gate on your Mac first."] }
            guard await ask(name, title: "answer for you", quote: "See every request, and say yes with Face ID", note: "Only allow this for the phone in your hand.", why: "", here: true, lasts: Ask.short) == .yes, pairing != nil else { return ["no": "It was turned away on your Mac."] }
            let new = Phone(id: Phone.mark(key), name: name, made: time.now(), passkey: passkey, place: Push.Place(m["push"]))
            pairing = nil; phones.append(new); save(); onOutside?(false)
            Task { await self.tell(new, "You're set", "This is how requests will reach you.") }
            return ["yes": true]
        }
        guard let i = phones.firstIndex(where: { $0.id == Phone.mark(m["key"].string ?? "") }) else { return ["out": true] }
        switch m["do"].string {
        case "list":
            // A page that can't show all of a request yet says so by not asking for it. Then the yes has to come from the Mac.
            return ["shut": .bool(shut), "push": .string(Push.key(folder) ?? ""), "team": .array(here()), "asks": .array(((trump.map { [$0] } ?? []) + asks).enumerated().map { i, a in
                let who = agent(a.agent), new = m["full"].bool == true
                return ["full": .string(new && i == 0 ? a.full : ""), "id": .string(a.word), "agent": .string(a.agent), "color": .string(who?.color ?? "#F0AE55"), "title": .string(a.title), "quote": .string(a.quote), "plain": .string(a.plain), "note": .string(a.note), "why": .string(a.why), "here": .bool(a.here || a.isLong && !new), "until": a.until.map { .number(($0.timeIntervalSince1970 * 1000).rounded()) } ?? .null]
            })]
        case "shut":
            if !shut { setShut(true); done("MacBridge", "shut the gate from your \(phones[i].name)") }
            return ["ok": true]
        case "push":
            if let p = Push.Place(m["push"]), p != phones[i].place { phones[i].place = p; save() }
            return ["ok": true]
        case "face":
            guard let f = agent(m["agent"].string ?? "")?.photo, let d = FileManager.default.contents(atPath: folder + "/Photos/" + (f as NSString).lastPathComponent), d.count < 1_000_000 else { return [:] }
            return ["face": .string("data:image/jpeg;base64," + d.base64EncodedString())]
        case "answer":
            guard let a = ((trump.map { [$0] } ?? []) + asks).first(where: { $0.word == m["id"].string }) else { return shut ? ["no": "The gate is shut, so nothing was allowed."] : ["late": true, "no": "It was answered on your Mac, or it ran out of time."] }
            let yes = m["yes"].bool == true
            guard !yes || !a.here && phones[i].signed(m, a.word, address) else { return ["no": "Face ID didn't check out, so nothing was allowed."] }
            guard !yes || !a.isLong || m["full"].bool == true else { return ["no": "This page can't show all of it. Say yes on your Mac."] }
            answer(a, yes ? .yes : .no, phone: true); done(a.agent, "got your \(yes ? "yes" : "no") from your \(phones[i].name)", "To \(a.title)\n\(a.quote)")
            return ["ok": true]
        default: return ["out": true]
        }
    }

    /// The agents that have a way in, as the phone shows them: who works now first, then who was here last.
    private func here() -> [JSON] {
        team.filter { !$0.makers.isEmpty }.map { ($0, working[$0.name]) }.sorted { ($0.1?.last ?? .distantPast) > ($1.1?.last ?? .distantPast) }.prefix(12).map { a, w in
            let busy = !a.resting && w.map { $0.last > time.now().addingTimeInterval(-900) } == true
            return ["agent": .string(a.name), "color": .string(a.color), "busy": .bool(busy), "photo": .string(a.photo ?? ""), "doing": .string(a.resting ? "Paused by you" : busy ? w?.doing ?? "" : "Not here right now")]
        }
    }

    // MARK: Buzzing

    /// Buzzes the phones about a request. Several within a few seconds make one message, and messages stay 20 seconds apart.
    func buzz(_ a: Ask) {
        guard !a.here, !a.buzzed, phones.contains(where: { $0.place != nil }) else { return }
        a.buzzed = true; toBuzz.append(a)
        guard toBuzz.count == 1 else { return }
        Task {
            await time.wait(max(1, 20 - time.now().timeIntervalSince(lastBuzz)))
            let new = toBuzz.filter { $0.answer == nil }; toBuzz = []; lastBuzz = time.now()
            guard let one = new.first else { return }
            let names = new.reduce(into: [String]()) { if !$0.contains($1.agent) { $0.append($1.agent) } }
            for p in phones {
                if new.count == 1 { await tell(p, "\(one.agent) needs your OK", "\(one.agent) wants to \(one.title)") }
                else { await tell(p, "\(new.count) requests are waiting", "From \(names.formatted(.list(type: .and).locale(Locale(identifier: "en_GB"))))") }
            }
        }
    }
    private func tell(_ p: Phone, _ title: String, _ body: String) async {
        guard let place = p.place, let address = settings.address else { return }
        let words: JSON = ["web_push": 8030, "notification": ["title": .string(title), "body": .string(Plain.clean(body, 160)), "navigate": .string("https://\(address)/phone"), "tag": .string(UUID().uuidString)]]
        let there: Bool
        if let onPush { there = await onPush(words, place) } else { there = await Push.send(words, place, address, folder) }
        if !there, let i = phones.firstIndex(where: { $0.id == p.id }), phones[i].place == place { phones[i].place = nil; save() }      // it gives a new place when it's next opened
    }
}

extension Phone {
    static func mark(_ key: String) -> String { Proof.print(Data(key.utf8)) }

    /// True only for a fresh yes from this phone, given with Face ID or a fingerprint, on this address, to this very request.
    func signed(_ m: JSON, _ word: String, _ address: String) -> Bool {
        guard let client = Data(web: m["client"].string), let auth = Data(web: m["auth"].string), let sign = Data(web: m["sign"].string), let c = JSON.parse(client) else { return false }
        let host = address.split(separator: ":").first.map(String.init) ?? "", site = (host == "localhost" ? "http://" : "https://") + address
        guard c["type"].string == "webauthn.get", c["challenge"].string == word, c["origin"].string == site, c["crossOrigin"].bool != true else { return false }
        guard auth.count >= 37, Data(auth.prefix(32)) == Data(SHA256.hash(data: Data(host.utf8))), [UInt8](auth)[32] & 5 == 5 else { return false }      // 1: somebody was there. 4: it was the owner.
        guard let k = try? P256.Signing.PublicKey(derRepresentation: passkey), let s = try? P256.Signing.ECDSASignature(derRepresentation: sign) else { return false }
        return k.isValidSignature(s, for: auth + Data(SHA256.hash(data: client)))
    }
}

/// Notifications, straight from this Mac to Apple or Google. They're sealed for one phone, so nobody on the way can read them.
public enum Push {
    public struct Place: Codable, Sendable, Equatable {
        let url: String, key: Data, auth: Data
        init?(_ j: JSON) {
            guard let u = j["endpoint"].string, u.count < 1000, let k = Data(web: j["keys"]["p256dh"].string), let a = Data(web: j["keys"]["auth"].string), a.count == 16, (try? P256.KeyAgreement.PublicKey(x963Representation: k)) != nil, Push.isKnown(u) else { return nil }
            url = u; key = k; auth = a
        }
    }
    /// Only the services that phones really use, so a phone can't make this Mac send things anywhere else.
    static func isKnown(_ u: String) -> Bool {
        guard let c = URLComponents(string: u), c.scheme == "https", c.port == nil, c.user == nil, let h = c.host else { return false }
        return h == "fcm.googleapis.com" || [".push.apple.com", ".push.services.mozilla.com", ".notify.windows.com"].contains(where: h.hasSuffix)
    }
    static func key(_ folder: String) -> String? { Proof.publicKey(folder).flatMap { Data(base64Encoded: $0)?.web } }

    /// The standard way to seal a web notification (RFC 8291).
    static func seal(_ words: Data, for p: Place, with mine: P256.KeyAgreement.PrivateKey = .init(), salt: Data = Data((0..<16).map { _ in UInt8.random(in: 0...255) })) throws -> Data {
        let me = mine.publicKey.x963Representation, shared = try mine.sharedSecretFromKeyAgreement(with: .init(x963Representation: p.key))
        let first = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: p.auth, sharedInfo: Data("WebPush: info\0".utf8) + p.key + me, outputByteCount: 32)
        func part(_ name: String, _ n: Int) -> SymmetricKey { HKDF<SHA256>.deriveKey(inputKeyMaterial: first, salt: salt, info: Data("Content-Encoding: \(name)\0".utf8), outputByteCount: n) }
        let box = try AES.GCM.seal(words + [2], using: part("aes128gcm", 16), nonce: .init(data: part("nonce", 12).withUnsafeBytes { Data($0) }))
        return salt + [0, 0, 16, 0, UInt8(me.count)] + me + box.ciphertext + box.tag
    }
    /// The note that says who's sending, signed by this Mac's own key (RFC 8292).
    static func pass(_ url: URL, _ address: String, _ folder: String) -> String? {
        let claims: JSON = ["aud": .string("https://\(url.host ?? "")"), "exp": .number((Date.now.timeIntervalSince1970 + 40_000).rounded()), "sub": .string("https://\(address)")]
        let words = Data(#"{"typ":"JWT","alg":"ES256"}"#.utf8).web + "." + claims.line.web
        guard let s = Proof.sign(words, folder).flatMap({ Data(base64Encoded: $0) }), let k = key(folder) else { return nil }
        return "vapid t=\(words).\(s.web), k=\(k)"
    }
    /// False when the phone has no such place any more.
    static func send(_ words: JSON, _ p: Place, _ address: String, _ folder: String) async -> Bool {
        guard let url = URL(string: p.url), let pass = pass(url, address, folder), let body = try? seal(words.line, for: p) else { return true }
        var r = URLRequest(url: url, timeoutInterval: 20); r.httpMethod = "POST"; r.httpBody = body
        for (k, v) in ["Authorization": pass, "Content-Encoding": "aes128gcm", "Content-Type": "application/octet-stream", "TTL": "14400", "Urgency": "high"] { r.setValue(v, forHTTPHeaderField: k) }
        guard let (d, a) = try? await URLSession.shared.data(for: r), let code = (a as? HTTPURLResponse)?.statusCode else { return true }
        if code >= 300 { NSLog("A phone's notification service said %d: %@", code, String(decoding: d.prefix(200), as: UTF8.self)) }
        return code != 404 && code != 410
    }
}

extension Data {
    /// The web's own spelling of base64.
    var web: String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
    init?(web s: String?) {
        guard let s, s.count < 20_000 else { return nil }
        let t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: t + String(repeating: "=", count: (4 - t.count % 4) % 4))
    }
}
