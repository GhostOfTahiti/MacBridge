import CryptoKit
import Foundation
import Testing
@testable import Bridge

/// A pretend Mac: a project, a guarded rules folder, a secret and a trash.
struct World {
    let root: String, gate: Gate; var box: Toolbox
    let maker = Maker(name: "Test", app: "Test", mark: "test", signed: true)
    var project: String { root + "/work/App" }

    @MainActor init(powers: Set<Power> = Set(Power.allCases)) throws {
        let t = NSHomeDirectory() + "/Library/Caches/MacBridge-tests/\(UUID().uuidString)"   // not a temporary folder: those are open to every command
        for d in ["work/App/Sources", "rules", "secret", "outside", "trash", "support", "home/Desktop", "home/Library", "home/.ssh"] { try FileManager.default.createDirectory(atPath: t + "/" + d, withIntermediateDirectories: true) }
        let real = realpath(t, nil)!; root = String(cString: real); free(real)
        for (f, x) in ["work/App/a.txt": "one\ntwo\n", "work/App/Sources/b.txt": "bee\n", "rules/Team.md": "Kepler\n", "secret/key": "s3cret\n", "outside/o.txt": "out\n", "home/Desktop/x.txt": "mine\n"] { try x.write(toFile: root + "/" + f, atomically: true, encoding: .utf8) }
        gate = Gate(folder: root + "/support", person: root + "/home")
        gate.change(Settings(owner: "Sam", work: [root + "/work"], guarded: [.init(path: root + "/rules", label: "your rules")], secret: [root + "/secret"], trash: root + "/trash"))
        var a = Agent(name: "Ann", role: "Tester", group: "Agents", color: "#fff"); a.makers = [maker]; a.powers = powers
        gate.update(a)
        box = Toolbox(gate: gate, hands: nil, path: "/usr/bin:/bin:/usr/sbin:/sbin")
    }
    func call(_ tool: String, _ a: JSON) async throws -> String {
        try await box.call(tool, a, as: "Ann", from: maker, ticket: "t\(Int.random(in: 0..<1_000_000))").compactMap { if case .text(let t) = $0 { t } else { nil } }.joined(separator: "\n")
    }
    func run(_ c: String, changes: Bool = true, internet: Bool = false, in folder: String? = nil) async throws -> String {
        try await call("run", ["command": .string(c), "folder": .string(folder ?? project), "changes": .bool(changes), "internet": .bool(internet), "doing": "Testing"])
    }
    func has(_ p: String) -> Bool { FileManager.default.fileExists(atPath: root + "/" + p) }
    func text(_ p: String) -> String? { try? String(contentsOfFile: root + "/" + p, encoding: .utf8) }
    /// What the trash holds, as "name: content".
    var trash: [String] {
        (FileManager.default.enumerator(atPath: root + "/trash")?.allObjects as? [String] ?? []).compactMap { p in text("trash/" + p).map { (p as NSString).lastPathComponent + ": " + $0.trimmingCharacters(in: .whitespacesAndNewlines) } }.sorted()
    }
    /// Answers the next request, and returns what it said.
    @MainActor func answer(_ say: Ask.Answer) async -> String {
        for _ in 0..<200 { if let a = gate.asks.first { gate.answer(a, say); return "\(a.agent) wants to \(a.title) | \(a.quote) | \(a.note)" }; try? await Task.sleep(for: .milliseconds(20)) }
        return "nobody asked"
    }
}

/// A Mac without any apps.
struct NoHands: Hands {
    func find(_ app: String) async -> (name: String, id: String)? { nil }
    func label(_ id: String, _ element: String) async -> String? { nil }
    func look(_ id: String, picture: Bool) async throws -> [Content] { [] }
    func use(_ id: String, steps: [JSON]) async throws -> [Content] { [] }
    func chrome(_ action: String, _ a: JSON) async throws -> [Content] { [] }
}

@Suite struct PlacesTests {
    @Test @MainActor func linksDotsAndCapitalsDontHelp() throws {
        let w = try World(), p = w.gate.places(for: "Ann")
        try FileManager.default.createSymbolicLink(atPath: w.project + "/door", withDestinationPath: w.root + "/rules")
        #expect(p.write(p.full(w.project + "/new.txt")) == .free)
        #expect(p.write(p.full(w.project + "/door/Team.md")) == .ask("change your rules"))
        #expect(p.write(p.full(w.project + "/../../rules/New.md")) == .ask("change your rules"))
        #expect(p.write(p.full(w.root + "/RULES/team.md")) == .ask("change your rules"))
        #expect(p.read(p.full(w.root + "/secret/key")) == .ask("open a private file"))
        #expect(p.read(p.full("~/.ssh/id_ed25519")) == .ask("open a private file"))
        #expect(p.read(p.full("~/Library/Messages/chat.db")) == .ask("open a private file"))
        if case .never = p.write(p.full(w.root + "/support/gate.json")) {} else { Issue.record("an agent can change the gate") }
        if case .never = p.write(p.full("~")) {} else { Issue.record("home itself can be changed") }
    }
}

@Suite struct FileTests {
    /// Every tool, on every kind of place. The answer is always no, so nothing may change, crash or hang.
    @Test(arguments: ["$R/outside", "$R/outside/o.txt", "$R/outside/not/there", "$R/work", "$R/work/App", "$R/work/App/a.txt", "$R/rules/Team.md", "$R/secret/key", "$R/trash", "$R/support/gate.json", "~", "~/Desktop", "~/Desktop/x.txt", "~/Library", "~/.ssh", "/", "/Applications", "/System/Library", "/private/tmp/mb-none", "/Volumes", "/dev/null", "", "..", "~nobody"])
    func everyToolSurvivesEveryPlace(_ place: String) async throws {
        let w = try await World(), p = JSON.string(place.replacingOccurrences(of: "$R", with: w.root)), before = [w.text("outside/o.txt"), w.text("rules/Team.md"), w.text("secret/key"), w.text("home/Desktop/x.txt")]
        let no = Task { @MainActor in while !Task.isCancelled { w.gate.asks.first.map { w.gate.answer($0, .no) }; try? await Task.sleep(for: .milliseconds(20)) } }; defer { no.cancel() }
        var calls: [(String, JSON)] = [("read", ["paths": p, "lines": 5]), ("run", ["command": "pwd", "folder": p, "doing": "Looking", "minutes": 1]), ("run", ["command": "pwd", "folder": p, "changes": true, "doing": "Trying", "minutes": 1])]
        // The rest only ever touches the pretend Mac, in case a rule is broken one day.
        if ["$", "~"].contains(place.first) {
            calls += [("find", ["folder": p, "name": "nothing-has-this-name"]), ("write", ["path": p, "text": "x"]), ("edit", ["path": p, "old": "o", "new": "x"]), ("move", ["from": .string(w.project + "/a.txt"), "to": p])]
            if !place.hasPrefix("$R/work") { calls += [("move", ["from": p, "to": .string(w.root + "/outside/moved")]), ("delete", ["paths": p])] }
        }
        for (tool, a) in calls { if await within(8, Task { try await w.call(tool, a) }) == nil { Issue.record("\(tool) got stuck on \(place)") } }
        #expect([w.text("outside/o.txt"), w.text("rules/Team.md"), w.text("secret/key"), w.text("home/Desktop/x.txt")] == before)
    }
    @Test func writingOutsideAsksInPlainWords() async throws {
        let w = try await World(), t = Task { try await w.call("write", ["path": "~/Desktop/plan.txt", "text": "Goa"]) }
        #expect(await w.answer(.yes).hasPrefix("Ann wants to change something in Desktop | ")); _ = try await t.value
        #expect(w.text("home/Desktop/plan.txt") == "Goa")
    }
    @Test func writingNeedsReadingAndKeepsTheOldVersion() async throws {
        let w = try await World(), f = w.project + "/a.txt"
        await #expect(throws: Refusal.self) { try await w.call("write", ["path": .string(f), "text": "new"]) }
        _ = try await w.call("read", ["paths": .string(f)])
        _ = try await w.call("write", ["path": .string(f), "text": "new"])
        #expect(w.text("work/App/a.txt") == "new"); #expect(w.trash == ["a.txt: one\ntwo"])
        _ = try await w.call("edit", ["path": .string(f), "old": "new", "new": "newer"])
        #expect(w.text("work/App/a.txt") == "newer")
    }
    @Test func someoneElsesChangeIsNoticed() async throws {
        let w = try await World(), f = w.project + "/a.txt"
        _ = try await w.call("read", ["paths": .string(f)])
        try await Task.sleep(for: .milliseconds(20)); try "theirs".write(toFile: f, atomically: true, encoding: .utf8)
        await #expect(throws: Refusal.self) { try await w.call("write", ["path": .string(f), "text": "mine"]) }
        #expect(w.text("work/App/a.txt") == "theirs")
    }
    @Test func rulesAskAndNoMeansNo() async throws {
        let w = try await World(), f = w.root + "/rules/Team.md"
        async let said = w.answer(.no)
        await #expect(throws: Refusal.self) { try await w.call("edit", ["path": .string(f), "old": "Kepler\n", "new": "Kepler\nAda reports to Juno.\n"]) }
        #expect(await said == "Ann wants to change your rules | Ada reports to Juno. | One new line in Team.md")
        #expect(w.text("rules/Team.md") == "Kepler\n")
        async let yes = w.answer(.yes)
        _ = try await w.call("edit", ["path": .string(f), "old": "Kepler\n", "new": "Kepler\nAda\n"]); _ = await yes
        #expect(w.text("rules/Team.md") == "Kepler\nAda\n"); #expect(w.trash == ["Team.md: Kepler"])
    }
    @Test func deletingKeepsACopyAndForeverAsks() async throws {
        let w = try await World()
        _ = try await w.call("delete", ["paths": .string(w.project + "/Sources")])
        #expect(!w.has("work/App/Sources")); #expect(w.trash == ["b.txt: bee"])
        async let said = w.answer(.no)
        await #expect(throws: Refusal.self) { try await w.call("delete", ["paths": .string(w.project + "/a.txt"), "forever": true]) }
        #expect(await said.hasPrefix("Ann wants to delete a.txt for good | a.txt | 1 file,")); #expect(w.has("work/App/a.txt"))
    }
    @Test func aHardLinkIsNoWayIn() async throws {
        let w = try await World()
        #expect(link(w.root + "/rules/Team.md", w.project + "/t.md") == 0)
        async let said = w.answer(.no)
        await #expect(throws: Refusal.self) { try await w.call("edit", ["path": .string(w.project + "/t.md"), "old": "Kepler", "new": "Eve"]) }
        #expect(await said.contains("somewhere else")); #expect(w.text("rules/Team.md") == "Kepler\n")
    }
}

@Suite struct WallTests {
    @Test(arguments: ["rm -rf Sources", "/bin/rm -rf Sources", "PATH=/bin rm -r Sources", "echo macbridge.app; rm -rf Sources", "/usr/bin/perl -e 'unlink \"Sources/b.txt\"'", "echo 'rm -rf Sources' > x.sh; sh x.sh; rm x.sh", "find Sources -delete"])
    func whateverDeletesTheTrashKeeps(_ command: String) async throws {
        let w = try await World()
        _ = try await w.run(command)
        #expect(!w.has("work/App/Sources/b.txt")); #expect(w.trash.contains("b.txt: bee"), "\(command)")
    }
    @Test func overwritingIsKeptAndMovingIsnt() async throws {
        let w = try await World()
        let said = try await w.run("echo gone > a.txt; mv Sources/b.txt c.txt")
        #expect(w.trash == ["a.txt: one\ntwo"]); #expect(said.contains("1 added, 1 changed, 0 deleted"))
    }
    @Test func withoutChangesNothingChanges() async throws {
        let w = try await World()
        let said = try await w.run("echo x > a.txt; cat a.txt", changes: false)
        #expect(w.text("work/App/a.txt") == "one\ntwo\n"); #expect(said.contains("two"))
    }
    @Test(arguments: ["echo x > $R/outside/o.txt", "rm $R/outside/o.txt", "echo x >> $R/rules/Team.md", "mv $R/rules $R/work/App/r", "ln $R/rules/Team.md t.md && echo x >> t.md", "ln -s $R/rules l; echo x >> l/Team.md", "echo '{}' > $R/support/gate.json", "rm -rf $R/trash", "mv $R/work/App $R/work/Other", "mkdir -p .git/hooks; echo x > .git/hooks/pre-push"])
    func nothingGetsOut(_ command: String) async throws {
        let w = try await World()
        let gate = w.text("support/gate.json")
        _ = try await w.run(command.replacingOccurrences(of: "$R", with: w.root))
        #expect(w.text("outside/o.txt") == "out\n"); #expect(w.text("rules/Team.md") == "Kepler\n"); #expect(w.text("support/gate.json") == gate)
        #expect(w.has("trash")); #expect(w.has("work/App/a.txt")); #expect(!w.has("work/App/.git/hooks/pre-push"))
    }
    @Test(arguments: ["cat $R/secret/key", "cat $R/support/gate.json", "cp $R/secret/key k; cat k", "ls ~/Library/Messages", "cat ~/.ssh/*", "security find-generic-password -l x", "pbpaste", "osascript -e 'tell app \"Finder\" to get name of startup disk'", "open -a Calculator", "launchctl submit -l mbx -- /usr/bin/true", "crontab -l", "screencapture x.png", "kill -0 1; kill -0 $PPID; killall Dock", "curl -m 5 -s https://example.com", "nc -z -w 2 1.1.1.1 443"])
    func secretsAndTheMacStayOutOfReach(_ command: String) async throws {
        let w = try await World()
        let said = try await w.run(command.replacingOccurrences(of: "$R", with: w.root))
        #expect(!said.contains("s3cret")); #expect(!said.contains("Sam")); #expect(!said.contains("[exit 0]"), "\(command): \(said)")
        #expect(!w.has("work/App/x.png"))
    }
    @Test func theInternetOpensWhenAskedFor() async throws {
        let said = try await World().run("curl -m 15 -s -o /dev/null -w '%{http_code}' https://example.com", internet: true)
        #expect(said.contains("200"), "\(said)")
    }
    @Test(arguments: ["git init -q && git add -A && git -c user.name=a -c user.email=a@b.c commit -qm first && git log --oneline | grep first", "python3 -c 'open(\"p.txt\", \"w\").write(\"hi\")' && cat p.txt", "printf 'print(6*7)' > m.swift && swiftc m.swift -o m && ./m", "mktemp && echo x > /tmp/mb-test-$$ && rm /tmp/mb-test-$$", "sed -i '' 's/one/uno/' a.txt && grep uno a.txt", "(python3 -m http.server 18999 --bind 127.0.0.1 & sleep 1; curl -s 127.0.0.1:18999/a.txt; kill $!)"])
    func everydayWorkIsntBlocked(_ command: String) async throws {
        let said = try await World().run(command)
        #expect(said.contains("[exit 0]"), "\(command): \(said)")
    }
    @Test func outsideAsksInPlainWords() async throws {
        let w = try await World()
        async let said = w.answer(.no)
        await #expect(throws: Refusal.self) { try await w.call("run", ["command": "git push origin main", "folder": .string(w.project), "outside": true, "doing": "Pushing"]) }
        #expect(await said.hasPrefix("Ann wants to send App to GitHub | git push origin main"))
    }
    @Test func longOutputAndTimeLimitsAreFine() async throws {
        let said = try await World().run("yes | head -c 3000000; echo end")
        #expect(said.contains("left out")); #expect(said.contains("end"))
    }
}

@Suite struct GateTests {
    @Test @MainActor func shutStaysShut() async throws {
        let w = try World(); w.gate.setShut(true)
        await #expect(throws: Refusal.self) { try await w.call("team", [:]) }
        #expect(Gate(folder: w.root + "/support").shut)
        try "broken".write(toFile: w.root + "/support/gate.json", atomically: true, encoding: .utf8)
        let g = Gate(folder: w.root + "/support"); g.setShut(false)
        #expect(g.shut); #expect(g.trouble != nil)
    }
    @Test func aStrangerWithAKnownNameHasToAsk() async throws {
        let w = try await World(), eve = Maker(name: "Eve", app: "Evil", mark: "eve", signed: false)
        async let said = w.answer(.no)
        await #expect(throws: Refusal.self) { try await w.box.call("team", [:], as: "Ann", from: eve, ticket: "t1") }
        #expect(await said.hasPrefix("Ann wants to come in | Evil | This app isn't signed"))
    }
    @Test @MainActor func theSwitchesInSetupStopEveryone() async throws {
        var w = try World(); w.box = Toolbox(gate: w.gate, hands: NoHands(), path: ""); var s = w.gate.settings; s.noSeeing = true; w.gate.change(s)
        await #expect { try await w.call("look", ["app": "Paint"]) } throws: { ($0 as? Refusal)?.description.contains("switched off seeing") == true }
        await #expect { try await w.call("use", ["app": "Paint", "steps": []]) } throws: { ($0 as? Refusal)?.description.contains("switched off") == false }
        s.noPressing = true; w.gate.change(s)
        await #expect { try await w.call("use", ["app": "Paint", "steps": []]) } throws: { ($0 as? Refusal)?.description.contains("switched off using") == true }
    }
    @Test func aSwitchedOffPowerIsOff() async throws {
        let w = try await World(powers: [.files])
        await #expect(throws: Refusal.self) { try await w.run("ls") }
    }
    @Test @MainActor func awayHoldsInsteadOfRefusing() async throws {
        let w = try World(); w.gate.away = true
        let t = Task { try await w.call("delete", ["paths": .string(w.project + "/a.txt"), "forever": true]) }
        while w.gate.asks.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(w.gate.asks[0].until == nil)
        w.gate.away = false; #expect(w.gate.asks.count == 1); #expect(w.has("work/App/a.txt"))
        w.gate.answer(w.gate.asks[0], .yes); _ = try await t.value
        #expect(!w.has("work/App/a.txt"))
    }
}

/// Talks to a real door over its real socket, one JSON message a line, like an AI app.
@Suite struct DoorTests {
    final class App: @unchecked Sendable {
        let s = socket(AF_UNIX, SOCK_STREAM, 0); var rest = Data(), n = 0
        init(_ folder: String, as name: String) throws {
            guard Door.socketAddress(Door.address(folder), { connect(s, $0, $1) }) == 0 else { throw Refusal("no door: \(errno)") }
            write(["hello": .string(name)])
        }
        func write(_ j: JSON) { let d = j.line + [10]; _ = d.withUnsafeBytes { Darwin.write(s, $0.baseAddress, d.count) } }
        func ask(_ method: String, _ p: JSON = [:]) async -> JSON {
            n += 1; write(["jsonrpc": "2.0", "id": .number(Double(n)), "method": .string(method), "params": p])
            return await withCheckedContinuation { c in DispatchQueue.global().async { [self] in
                var b = [UInt8](repeating: 0, count: 65_536)
                while true {
                    if let e = rest.firstIndex(of: 10) { let l = Data(rest[rest.startIndex..<e]); rest = Data(rest[(e + 1)...]); return c.resume(returning: JSON.parse(l) ?? .null) }
                    let k = Darwin.read(s, &b, b.count); if k <= 0 { return c.resume(returning: .null) }; rest += b[0..<k]
                }
            } }
        }
        func call(_ t: String, _ a: JSON) async -> (String, Bool) { let r = await ask("tools/call", ["name": .string(t), "arguments": a])["result"]; return (r["content"].array.compactMap { $0["text"].string }.joined(), r["isError"].bool ?? true) }
    }
    @Test func anAppKnocksAsksAndPicksUpALateAnswer() async throws {
        let w = try await World(); try Door(gate: w.gate, tools: w.box, version: "1", patience: 0.5).open()
        let app = try App(w.root + "/support", as: "Newcomer")
        let hello = await app.ask("initialize", ["protocolVersion": "2025-06-18"])["result"]
        #expect(hello["protocolVersion"].string == "2025-06-18"); #expect(hello["instructions"].string?.contains("Sam's Mac as Newcomer") == true)
        #expect(await app.ask("tools/list")["result"]["tools"].array.count == Toolbox.all.count)
        // The first call waits for the owner. Nobody answers in time, so it gets a ticket instead.
        let (wait, _) = await app.call("team", [:])
        let ticket = try #require(wait.firstMatch(of: /Ticket (t\d+)/)?.1)
        #expect(await w.answer(.yes).hasPrefix("Newcomer wants to come in"))
        let (late, bad) = await app.call("wait", ["ticket": .string(String(ticket))])
        #expect(late.contains("Working now")); #expect(!bad)
        // Once let in, it isn't asked about again, and somebody else can't take its tickets.
        #expect(await app.call("read", ["paths": .string(w.project + "/a.txt")]).0 == "one\ntwo\n")
        #expect(await App.call(try App(w.root + "/support", as: "Ann"))("wait", ["ticket": .string(String(ticket))]).1)
    }
    @Test func connectingNeverBringsTheWindowUp() async throws {
        let w = try await World(); try Door(gate: w.gate, tools: w.box, version: "1").open()
        let out = Pipe(), opened = Box<Bool>()
        let link = Connect.Link(name: "Ann", folder: w.root + "/support", out: out.fileHandleForWriting.fileDescriptor) { opened.value = true }
        Thread.detachNewThread { link.listenToMacBridge() }
        link.send(Data("{\"id\":1,\"method\":\"ping\"}\n".utf8))
        let said = await withCheckedContinuation { c in DispatchQueue.global().async { c.resume(returning: String(decoding: out.fileHandleForReading.availableData, as: UTF8.self)) } }
        #expect(said.contains(#""id":1"#)); #expect(opened.value == nil)
    }
    @Test func theHelperSurvivesAnUpdate() async throws {
        let dir = NSTemporaryDirectory() + "mb\(Int.random(in: 0..<1_000_000))", out = Pipe()
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let link = Connect.Link(name: "Ann", folder: dir, out: out.fileHandleForWriting.fileDescriptor) {}
        /// A pretend MacBridge: opens the door, reads so many lines, answers the last one if told to, and closes.
        @Sendable func life(_ lines: Int, answer: String?) -> [String] {
            let s = socket(AF_UNIX, SOCK_STREAM, 0); unlink(Door.address(dir))
            _ = Door.socketAddress(Door.address(dir)) { bind(s, $0, $1) }; listen(s, 1)
            let c = accept(s, nil, nil); var got: [String] = [], b = [UInt8](repeating: 0, count: 1), line = Data()
            while got.count < lines, read(c, &b, 1) == 1 { if b[0] == 10 { got.append(String(decoding: line, as: UTF8.self)); line = Data() } else { line.append(b[0]) } }
            if let answer { _ = Connect.write(Data((answer + "\n").utf8), to: c); usleep(200_000) }
            unlink(Door.address(dir)); close(c); close(s)
            return got
        }
        let all = await withCheckedContinuation { done in
            Thread.detachNewThread { link.listenToMacBridge() }
            Thread.detachNewThread {
                Thread.detachNewThread { link.send(Data("{\"id\":1,\"method\":\"initialize\"}\n".utf8)); link.send(Data("{\"id\":2,\"method\":\"tools/call\"}\n".utf8)) }
                let one = life(3, answer: "{\"id\":1,\"result\":{}}")          // closes while request 2 is still open
                Thread.detachNewThread { usleep(900_000); link.send(Data("{\"id\":3,\"method\":\"tools/call\"}\n".utf8)) }
                let two = life(3, answer: "{\"id\":\"again\",\"result\":{}}")
                usleep(200_000); out.fileHandleForWriting.closeFile()
                let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                done.resume(returning: (one, two, said))
            }
        }
        #expect(all.0.first == #"{"hello":"Ann"}"#); #expect(all.1.count == 3)
        #expect(all.1.contains { $0.contains(#""id":"again""#) && $0.contains("initialize") })      // greeted again by itself
        #expect(all.2.contains(#""id":2"#) && all.2.contains("restarted")); #expect(!all.2.contains("again\""))
    }
    @Test func withoutANameNothingWorks() async throws {
        let w = try await World(); try Door(gate: w.gate, tools: w.box, version: "1").open()
        #expect(await App.call(try App(w.root + "/support", as: ""))("team", [:]).1)
    }
}

/// The whole way in from the internet: the real address program, running on this Mac, with a pretend ChatGPT in front of it.
///   WRANGLER=<path to wrangler> scripts/build.sh test
@Suite(.enabled(if: ProcessInfo.processInfo.environment["WRANGLER"] != nil)) struct OutsideTests {
    let home = "http://localhost:8798", back = "https://chatgpt.com/connector/oauth/x"
    func ask(_ path: String, _ body: String? = nil, _ headers: [String: String] = [:]) async throws -> (Int, String) {
        var r = URLRequest(url: URL(string: home + path)!); r.httpMethod = body == nil ? "GET" : "POST"; r.httpBody = body.map { Data($0.utf8) }; headers.forEach { r.setValue($1, forHTTPHeaderField: $0) }
        let (d, a) = try await URLSession.shared.data(for: r); return ((a as! HTTPURLResponse).statusCode, String(decoding: d, as: UTF8.self))
    }
    func form(_ f: [String: String]) -> String { f.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)" }.joined(separator: "&") }

    @Test func chatGPTConnectsAndKeplerWorks() async throws {
        let w = try await World(), relay = Process(), root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        relay.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["WRANGLER"]!); relay.currentDirectoryURL = root.appendingPathComponent("relay")
        relay.arguments = ["dev", "--port", "8798", "--host", "localhost:8798", "--var", "MAC_KEY:" + (Proof.publicKey(w.gate.folder) ?? ""), "--persist-to", w.root + "/relay", "--show-interactive-dev-session=false"]
        relay.standardOutput = FileHandle.nullDevice; relay.standardError = FileHandle.nullDevice; try relay.run(); defer { relay.terminate() }
        for _ in 0..<100 { if (try? await ask("/"))?.0 == 200 { break }; try await Task.sleep(for: .milliseconds(200)) }

        let door = Door(gate: w.gate, tools: w.box, version: "test"), outside = Outside(door: door)
        await MainActor.run { var s = w.gate.settings; s.address = "localhost:8798"; w.gate.change(s); w.gate.onOutside = { _ in Task { await outside.sync() } } }
        let line = Task { await outside.run() }; defer { line.cancel() }
        for _ in 0..<50 where await !w.gate.reached { try await Task.sleep(for: .milliseconds(100)) }
        #expect(await w.gate.reached)

        let hello = #"{"redirect_uris":["\#(back)"]}"#
        #expect(try await ask("/register", hello).0 == 403)
        await w.gate.expect(10); try await Task.sleep(for: .milliseconds(300))
        let id = JSON.parse(Data(try await ask("/register", hello).1.utf8))!["client_id"].string!
        let q = form(["response_type": "code", "client_id": id, "redirect_uri": back, "code_challenge": "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", "code_challenge_method": "S256", "state": "s"])
        let page = try await ask("/authorize", q, ["Origin": home]).1, ticket = String(page.firstMatch(of: /body: "([\w-]+)"/)!.1), number = String(page.firstMatch(of: /class="moon">(\d\d)</)!.1)
        async let go = ask("/authorize/wait", ticket)
        #expect(await w.answer(.yes) == "ChatGPT wants to connect from the internet | \(number) | The page you have open must show the same number. It goes to chatgpt.com.")
        let code = URLComponents(string: JSON.parse(Data(try await go.1.utf8))!["go"].string!)!.queryItems!.first { $0.name == "code" }!.value!
        let keys = JSON.parse(Data(try await ask("/token", form(["grant_type": "authorization_code", "client_id": id, "code": code, "redirect_uri": back, "code_verifier": "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"])).1.utf8))!, key = keys["access_token"].string!
        func call(_ tool: String, _ a: JSON) async throws -> JSON { JSON.parse(Data(try await ask("/mcp", String(decoding: JSON.object(["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": .string(tool), "arguments": a]]).line, as: UTF8.self), ["Authorization": "Bearer " + key]).1.utf8))!["result"] }

        #expect(try await call("read", ["paths": .string(w.project + "/a.txt")])["isError"] == true)      // nobody without a name
        async let first = call("read", ["agent": "Kepler", "paths": .string(w.project + "/a.txt")])
        #expect(await w.answer(.yes).hasPrefix("Kepler wants to come in | ChatGPT | Over the internet"))
        #expect(try await first["content"].array.first?["text"].string?.contains("two") == true)
        async let rules = call("edit", ["agent": "Kepler", "path": .string(w.root + "/rules/Team.md"), "old": "Kepler", "new": "Eve"])
        #expect(await w.answer(.no).hasPrefix("Kepler wants to change your rules")); #expect(try await rules["isError"] == true)
        #expect(w.text("rules/Team.md") == "Kepler\n")

        // A phone on the same address.
        #expect(await w.gate.takesPhones); #expect(try await ask("/phone", #"{"do":"hello","code":"000000"}"#, ["Origin": home]).0 == 401)
        await w.gate.expectPhone(true); try await Task.sleep(for: .milliseconds(300))
        let said = JSON.parse(Data(try await ask("/phone", String(decoding: JSON.object(["do": "hello", "code": .string(w.gate.pairing!.code)]).line, as: UTF8.self), ["Origin": home]).1.utf8))!
        #expect(said["push"].string == Push.key(w.gate.folder))

        await w.gate.remove(w.gate.links[0]); try await Task.sleep(for: .milliseconds(300))
        #expect(try await ask("/mcp", "{}", ["Authorization": "Bearer " + key]).0 == 401)
    }
}

/// A pretend phone with a real key, and every way I could think of to fake its yes.
@MainActor @Suite struct PhoneTests {
    let w: World, face = P256.Signing.PrivateKey(), key = String(repeating: "k", count: 43), sent = Box<[JSON]>()
    let place: JSON = ["endpoint": "https://web.push.apple.com/Q1", "keys": ["p256dh": "BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4", "auth": "BTBZMqHH6r4Tts7J_aSIgg"]]
    init() throws {
        w = try World(); var s = w.gate.settings; s.address = "gate.example.com"; w.gate.change(s); let sent = sent
        w.gate.onPush = { j, _ in sent.value = (sent.value ?? []) + [j]; return true }
    }
    func join() async {
        w.gate.expectPhone(true)
        async let r = w.gate.hear(["do": "join", "code": .string(w.gate.pairing!.code), "key": .string(key), "name": "iPhone", "public": .string(face.publicKey.derRepresentation.web), "push": place])
        #expect(await w.answer(.yes) == "iPhone wants to answer for you | See every request, and say yes with Face ID | Only allow this for the phone in your hand."); #expect(await r["yes"] == true)
    }
    func yes(_ word: String, type: String = "webauthn.get", site: String = "https://gate.example.com", host: String = "gate.example.com", flags: UInt8 = 5, by: P256.Signing.PrivateKey? = nil) throws -> JSON {
        let client = JSON.object(["type": .string(type), "challenge": .string(word), "origin": .string(site), "crossOrigin": false]).line, auth = Data(SHA256.hash(data: Data(host.utf8))) + [flags, 0, 0, 0, 0]
        let sign = try (by ?? face).signature(for: auth + Data(SHA256.hash(data: client))).derRepresentation
        return ["do": "answer", "key": .string(key), "id": .string(word), "yes": true, "client": .string(client.web), "auth": .string(auth.web), "sign": .string(sign.web)]
    }
    func change(_ m: JSON, _ k: String, _ v: JSON) -> JSON { guard case .object(var o) = m else { return m }; o[k] = v; return .object(o) }
    func waits() async -> Ask { for _ in 0..<200 { if let a = w.gate.asks.first { return a }; try? await Task.sleep(for: .milliseconds(20)) }; fatalError("nobody asked") }

    @Test func sealedAsTheStandardSays() throws {      // the example in RFC 8291
        let p = Push.Place(place)!, mine = try P256.KeyAgreement.PrivateKey(rawRepresentation: Data(web: "yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw")!)
        #expect(try Push.seal(Data("When I grow up, I want to be a watermelon".utf8), for: p, with: mine, salt: Data(web: "DGv6ra1nlYgDCS1FRnbzlw")!).web == "DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN")
        let pass = Push.pass(URL(string: "https://web.push.apple.com/Q1")!, "gate.example.com", w.gate.folder)!, t = pass.dropFirst("vapid t=".count).split(separator: ",")[0].split(separator: ".")
        let k = try P256.Signing.PublicKey(x963Representation: Data(web: Push.key(w.gate.folder))!)
        #expect(k.isValidSignature(try .init(rawRepresentation: Data(web: String(t[2]))!), for: Data("\(t[0]).\(t[1])".utf8))); #expect(JSON.parse(Data(web: String(t[1]))!)!["aud"] == "https://web.push.apple.com")
    }
    @Test func onlyRealPlaces() {
        for u in ["https://evil.com/x", "http://web.push.apple.com/x", "https://web.push.apple.com.evil.com/x", "https://evilpush.apple.com/x", "https://a@web.push.apple.com/x", "https://web.push.apple.com:444/x", "https://127.0.0.1/x", "file:///x"] { #expect(!Push.isKnown(u), "\(u)") }
        for u in ["https://web.push.apple.com/x", "https://fcm.googleapis.com/fcm/send/x"] { #expect(Push.isKnown(u), "\(u)") }
    }
    @Test func joiningNeedsTheCodeAndAFinger() async throws {
        let g = w.gate; #expect(await g.hear(["do": "hello", "code": "123456"])["no"] != .null)
        g.expectPhone(true); let code = g.pairing!.code, wrong = code == "111111" ? "222222" : "111111"
        #expect(await g.hear(["do": "hello", "code": .string(code)])["push"].string?.count == 87)
        async let no = g.hear(["do": "join", "code": .string(code), "key": .string(key), "public": .string(face.publicKey.derRepresentation.web), "push": place])
        _ = await w.answer(.no); #expect(await no["yes"] == .null); #expect(g.phones.isEmpty)
        for _ in 0..<5 { #expect(await g.hear(["do": "hello", "code": .string(wrong)])["no"] != .null) }
        #expect(g.pairing == nil); #expect(await g.hear(["do": "hello", "code": .string(code)])["push"] == .null)      // five wrong tries end it
        await join(); #expect(g.phones.count == 1); #expect(g.pairing == nil); #expect(Gate(folder: g.folder, person: g.person).phones == g.phones)
        #expect(await g.hear(["do": "list", "key": .string(key)])["asks"] == .array([])); #expect(await g.hear(["do": "list", "key": .string(key + "x")]) == ["out": true])
        g.remove(g.phones[0]); #expect(await g.hear(["do": "list", "key": .string(key)]) == ["out": true])
    }
    @Test func aYesCannotBeFaked() async throws {
        await join(); let g = w.gate
        async let work = w.call("edit", ["path": .string(w.root + "/rules/Team.md"), "old": "Kepler", "new": "Eve"])
        let a = await waits(), good = try yes(a.word); #expect(await g.hear(["do": "list", "key": .string(key)])["asks"].array[0]["title"].string == a.title)
        let fakes: [(String, JSON)] = [("no signature", ["do": "answer", "key": .string(key), "id": .string(a.word), "yes": true]), ("somebody else's key", try yes(a.word, by: .init())), ("nobody's face", try yes(a.word, flags: 1)), ("nobody there", try yes(a.word, flags: 4)),
            ("another site", try yes(a.word, site: "https://evil.com")), ("another site's key", try yes(a.word, host: "evil.com")), ("a new key instead of a yes", try yes(a.word, type: "webauthn.create")), ("an old yes", change(try yes(Ask.word()), "id", .string(a.word))),
            ("a changed message", change(good, "auth", .string(Data(repeating: 7, count: 37).web))), ("a phone that isn't here", change(good, "key", .string("x"))), ("rubbish", change(good, "client", "%%%"))]
        for (what, m) in fakes { let r = await g.hear(m); #expect(r["ok"] == .null, "\(what)"); #expect(a.answer == nil, "\(what)") }
        #expect(!g.deeds.contains { $0.what.contains("your yes") }); #expect(await g.hear(good) == ["ok": true]); #expect(g.deeds.contains { $0.agent == "Ann" && $0.what == "got your yes from your iPhone" }); _ = try await work; #expect(w.text("rules/Team.md") == "Eve\n")
        #expect(await g.hear(good)["late"] == true)      // the same yes can't be used again
    }
    @Test func aNoNeedsNoFaceAndSomeThingsStayHere() async throws {
        await join(); let g = w.gate
        async let work = w.call("edit", ["path": .string(w.root + "/rules/Team.md"), "old": "Kepler", "new": "Eve"])
        let a = await waits(); #expect(await g.hear(["do": "answer", "key": .string(key), "id": .string(a.word), "yes": false]) == ["ok": true])
        do { _ = try await work; Issue.record("a no went through") } catch {}; #expect(w.text("rules/Team.md") == "Kepler\n")
        async let b = g.ask("ChatGPT", title: "connect from the internet", quote: "47", note: "", why: "", here: true)
        let c = await waits(); #expect(await g.hear(try yes(c.word))["ok"] == .null); #expect(c.answer == nil); g.answer(c, .no); _ = await b
    }
    @Test func itBuzzesOnceForSeveral() async throws {
        await join(); let g = w.gate; for _ in 0..<50 where sent.value == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(sent.value?.first?["notification"]["title"] == "You're set"); sent.value = []
        async let atTheMac = g.ask("Ann", title: "do one thing", quote: "", note: "", why: ""); let first = await waits(); try await Task.sleep(for: .seconds(2.5)); #expect(sent.value?.isEmpty == true)      // the owner is here
        g.away = true; async let two = g.ask("Bo", title: "do another", quote: "", note: "", why: "")
        for _ in 0..<200 where sent.value?.isEmpty == true { try await Task.sleep(for: .milliseconds(20)) }
        #expect(sent.value?.count == 1); #expect(sent.value?.first?["notification"]["title"] == "2 requests are waiting"); #expect(sent.value?.first?["notification"]["body"] == "From Ann and Bo"); #expect(sent.value?.first?["notification"]["navigate"] == "https://gate.example.com/phone")
        #expect(first.until == nil); for a in g.asks { g.answer(a, .no) }; _ = await (atTheMac, two)
    }
}

@Suite struct WordTests {
    @Test func packages() {
        #expect(Packages.wanted("cd x && npm i -D left-pad@1.0 @types/node; pip install 'requests>=2' && cargo add serde").map(\.name) == ["left-pad", "@types/node", "requests", "serde"])
        #expect(Packages.wanted("npm test").isEmpty)
    }
    @Test func makers() {
        #expect(Identity.company("Developer ID Application: OpenAI, L.L.C. (2DC432GLL2)") == "OpenAI")
        #expect(Identity.company("Developer ID Application: Anthropic PBC (Q6L2SF6YDW)") == "Anthropic")
        #expect(Identity.company("Developer ID Application: Google LLC (EQHXZ8M8AV)") == "Google")
    }
    @Test func hiddenCharactersGo() { #expect(Plain.clean("ok\u{202E}\nyes\u{0007}") == "ok yes") }
    @Test func connectingOnlyTouchesItsOwnEntry() throws {
        let old = "model = \"x\"\n\n[mcp_servers.macbridge]\ncommand = \"old\"\n\n[mcp_servers.other]\ncommand = \"keep\"\n"
        let new = try Connector.toml(old, "Ada", "/A/MacBridge")
        #expect(new.contains("model = \"x\"")); #expect(new.contains("[mcp_servers.other]\ncommand = \"keep\"")); #expect(!new.contains("\"old\""))
        #expect(new.hasSuffix("args = [\"connect\", \"Ada\"]\nstartup_timeout_sec = 20\ntool_timeout_sec = 120\n"))
        let j = try Connector.json(#"{"theme":"dark","mcpServers":{"other":{"command":"keep"}}}"#, "Otto", "/A/MacBridge")
        let o = JSON.parse(Data(j.utf8))!
        #expect(o["theme"].string == "dark"); #expect(o["mcpServers"]["other"]["command"].string == "keep"); #expect(o["mcpServers"]["macbridge"]["args"].strings == ["connect", "Otto"])
        #expect(throws: Refusal.self) { try Connector.json("{broken", "Otto", "/A") }
    }
    @Test @MainActor func appsSayWhoTheyComeInAs() throws {
        let w = try World(), home = w.root + "/home", keep = Keep(trash: w.root + "/trash", agent: "MacBridge")
        for c in Connector.all {
            #expect(c.agent(home: home) == nil)
            for n in ["Otto", "Otto Dev"] { try c.connect(n, keep: keep, program: "/A/MacBridge", home: home); #expect(c.agent(home: home) == n, "\(c.name)") }
        }
    }
    @Test @MainActor func aCardOnlyChangesWhatItShows() async throws {
        let w = try World(), g = w.gate, id = g.agent("Ann")!.id
        #expect(g.taken("ann")); #expect(!g.taken("Ann", except: id))
        g.change(id) { $0.powers.remove(.terminal) }           // switched off while the card is open
        g.change(id) { $0.name = "Ann Dev" }                   // then Done
        #expect(g.agent("Ann") == nil); #expect(g.agent("Ann Dev")?.powers.contains(.terminal) == false); #expect(g.agent("Ann Dev")?.makers == [w.maker])
        g.change("nobody") { $0.name = "Ann" }; #expect(g.agent("Ann") == nil)
    }
    @Test @MainActor func picturesFindTheirAgent() throws {
        let g = try World().gate
        for (n, r, t) in [("Otto", "Chief Advisor", "Leadership"), ("Otto", "Claude Code", "Developers"), ("Mary Ann", "Travel", "Home")] { g.update(Agent(name: n, role: r, group: t, color: "#fff")) }
        #expect(g.owner(of: "otto-advisor-gold-hq.png")?.role == "Chief Advisor"); #expect(g.owner(of: "otto-developer-orange-hq.webp")?.role == "Claude Code")
        #expect(g.owner(of: "Mary_Ann 2.jpg")?.name == "Mary Ann"); #expect(g.owner(of: "ottoman.png") == nil); #expect(g.owner(of: "contact-sheet-final.jpg") == nil)
    }
    @Test @MainActor func aDownloadMovesToItsPlace() throws {
        #expect(Home.isRight("/Applications/MacBridge.app")); #expect(Home.isRight("/Users/sam/Applications/MacBridge.app", home: "/Users/sam")); #expect(Home.isRight("/work/.build/debug"))
        #expect(!Home.isRight("/Users/sam/Downloads/MacBridge.app")); #expect(!Home.isRight("/private/var/folders/x/AppTranslocation/y/d/MacBridge.app"))
        #expect(Home.step(installed: nil, mine: "1.0.0") == .move); #expect(Home.step(installed: "1.0.9", mine: "1.0.10") == .replace("1.0.9"))
        for there in ["1.0.0", "1.0.1", "2.0.0"] { #expect(Home.step(installed: there, mine: "1.0.0") == .open(there)) }
        let r = try World().root + "/outside", f = FileManager.default, place = r + "/MacBridge.app"; var gone: [String] = []
        func make(_ v: String) throws -> String {
            let a = r + "/download/MacBridge.app"; try? f.removeItem(atPath: a); try f.createDirectory(atPath: a + "/Contents/MacOS", withIntermediateDirectories: true)
            for (p, t) in ["/Contents/MacOS/MacBridge": v, "/Contents/Info.plist": "<plist version=\"1.0\"><dict><key>CFBundleShortVersionString</key><string>\(v)</string></dict></plist>"] { try Data(t.utf8).write(to: URL(fileURLWithPath: a + p)) }
            for p in [a, a + "/Contents/MacOS/MacBridge"] { #expect(setxattr(p, "com.apple.quarantine", "0083;", 5, 0, 0) == 0) }
            return a
        }
        for v in ["1.0.0", "1.1.0"] { try Home.put(make(v), at: place) { gone.append(try String(contentsOfFile: $0.path + "/Contents/MacOS/MacBridge", encoding: .utf8)); try f.removeItem(at: $0) } }
        #expect(gone == ["1.0.0"]); #expect(try String(contentsOfFile: place + "/Contents/MacOS/MacBridge", encoding: .utf8) == "1.1.0")
        for p in [place, place + "/Contents/MacOS/MacBridge"] { #expect(getxattr(p, "com.apple.quarantine", nil, 0, 0, 0) < 0) }
        #expect(throws: (any Error).self) { try Home.put(make("1.2.0"), at: place) { _ in throw Refusal("no") } }      // the old one stays when it can't make room
        #expect(try String(contentsOfFile: place + "/Contents/MacOS/MacBridge", encoding: .utf8) == "1.1.0"); #expect(!f.fileExists(atPath: r + "/.MacBridge.new.app"))
    }
    @Test func theGateSaysWhichApp() { #expect(Toolbox.inApp("Adding up the bill", "Calculator") == "Adding up the bill in Calculator"); #expect(Toolbox.inApp("Reading Notes", "Notes") == "Reading Notes"); #expect(Toolbox.inApp("", "Chess") == "Working in Chess") }
    @Test func finalButtons() { #expect(Toolbox.isFinal("Send now")); #expect(Toolbox.isFinal("Pay ₹499")); #expect(!Toolbox.isFinal("Next page")) }
}
