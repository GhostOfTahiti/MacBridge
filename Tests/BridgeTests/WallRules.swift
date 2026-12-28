import Foundation
import Testing
@testable import Bridge

/// The same question to the kernel and to MacBridge: may this be read, may this be written? Asked about thousands of paths, of a program that really stands behind the wall.
@Suite(.timeLimit(.minutes(3))) struct WallRules {
    /// macOS's own answer. The function is there in every macOS, but Apple doesn't document it, so only the tests lean on it.
    /// Its last value is one of a changing number, and on Apple's chips those come after eight others.
    private typealias Check = @convention(c) (pid_t, UnsafePointer<CChar>?, Int32, Int, Int, Int, Int, Int, UnsafePointer<CChar>) -> Int32
    private static let found: Check? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "sandbox_check").map { unsafeBitCast($0, to: Check.self) }
    private static func shut(_ id: pid_t, _ what: String, _ kind: Int32, _ which: String) -> Bool { found!(id, what, kind | 0x4000_0000, 0, 0, 0, 0, 0, which) != 0 }      // the extra bit: don't write it in the log

    @Test func whatAsksIsShutInsideTheWall() async throws {
        let w = try await World(), f = FileManager.default; try #require(Self.found != nil); var s = await w.gate.settings; s.own = [w.root + "/work/Bridge"]
        // Somebody whose real .ssh is somewhere else, with a link to it.
        try f.createDirectory(atPath: w.root + "/work/App/dots", withIntermediateDirectories: true); try f.removeItem(atPath: w.root + "/home/.ssh"); try f.createSymbolicLink(atPath: w.root + "/home/.ssh", withDestinationPath: w.root + "/work/App/dots")
        let folders = ["work/App", "work/App/Sources", "work/App/dots", "work/App/Reserved", "work/App/Hidden", "work/Bridge", "work/Other", "work", "rules", "rules/deep", "secret", "outside", "trash", "support", "support/History", "home", "home/Desktop", "home/Library", "home/Library/Mail", "home/Library/Caches", "home/Library/Caches/x", "home/.aws", "home/.config/gh", "home/.config/other", "home/.docker"]
        for d in folders { try f.createDirectory(atPath: w.root + "/" + d, withIntermediateDirectories: true) }
        s.assignments = [.init(path: w.project + "/Reserved", agent: UUID(), mode: .write),
                         .init(path: w.project + "/Hidden", agent: UUID(), mode: .private)]
        s.rememberFolders()
        let set = s
        let names = ["a.txt", ".env", ".ENV", "Key.PEM", "id_rsa", "ID_RSA", "x.p12", "X.P12", "my.Keychain-DB", "server-PRIVATE.pem", "public.pem", ".env.example", "env", "id_rsa.pub", ".netrc", ".zsh_history", "gate.json", "config", "keychain.pass"]
        for d in folders { for n in names { f.createFile(atPath: w.root + "/\(d)/\(n)", contents: Data("x".utf8)) } }
        for developer in [false, true] {
            let p = Places(set, agent: "Ann", home: w.root + "/home", support: w.root + "/support", developer: developer), project = w.root + "/work/App", job = Job(id: "w", agent: "Ann")
            try job.start(["/usr/bin/sandbox-exec", "-p", Wall.profile(p, writable: [project], internet: false), "/bin/zsh", "-f", "-c", "echo ready; read x < /dev/null; while true; do sleep 1; done"], folder: "/", env: ["PATH": "/bin"], seconds: 100) {}
            await until { job.output.contains("ready") }; defer { job.stop("done") }
            func may(_ what: String, _ path: String) -> Bool { !Self.shut(job.group, what, 1, path) }
            #expect(may("file-read-data", "/usr/bin/true")); #expect(!may("file-write-data", "/usr/bin/true"))        // the question itself works
            var wrong: [String] = [], asked = 0
            for d in folders { for n in names + ["new.txt", ""] {
                let path = w.root + "/" + d + (n.isEmpty ? "" : "/" + n), full = p.full(path), read = p.read(full), write = p.write(full); asked += 2
                if read != .free, may("file-read-data", full) { wrong.append("can read \(d)/\(n), which is \(read)") }
                if write != .free || !Places.inside(full, project), !n.isEmpty && may("file-write-data", full) || may("file-write-unlink", full) { wrong.append("can write \(d)/\(n), which is \(write)") }
                // And the wall isn't tighter than it has to be: ordinary work inside the project just goes on.
                if write == .free, read == .free, n == "a.txt", Places.inside(full, project), !may("file-read-data", full) || !may("file-write-data", full) { wrong.append("can't work on \(d)/\(n)") }
            } }
            for m in ["com.apple.SecurityServer", "com.apple.pasteboard.1", "com.apple.windowserver.active", "com.apple.coreservices.appleevents"] where !Self.shut(job.group, "mach-lookup", 2, m) { wrong.append("can reach \(m)") }
            // For Tests/proofs.py, which reasons about every path there can be.
            if !developer, let to = ProcessInfo.processInfo.environment["MACBRIDGE_WALL"] {
                func all(_ x: [String]) -> JSON { .array(x.map { .string($0) }) }
                let guarded = p.guarded.map(\.path) + p.readOnly, profile = Wall.profile(p, writable: [project], internet: false)
                try JSON.object(["profile": .string(profile), "names": all(Places.secretNames), "ends": all(Places.secretEnds), "temp": .string(p.full(NSTemporaryDirectory())), "library": .string(p.home + "/Library"),
                    "open": all(Places.openLibrary), "writable": all([project]), "guarded": all(guarded), "trash": .string(p.trash), "support": .string(p.support), "closed": all(p.closed + p.hidden), "secret": all(p.secretFolders)]).line.write(to: URL(fileURLWithPath: to))
            }
            #expect(wrong.isEmpty, "\(wrong.count) of \(asked): \(wrong.prefix(8).joined(separator: "; "))")
        }
    }
    /// The two spellings of the rule about key files, one for macOS and one for MacBridge, never disagree.
    @Test func bothRulesAboutKeyFilesAreOne() async throws {
        let rule = try Regex(Places.secretPattern)
        try await forAll(20_000) { d, _ in
            let n = (0..<(1 + d.upTo(4))).map { _ in d.of(Places.secretNames + Places.secretEnds + ["private", ".pem", "a", ".", "-", "PRIVATE", "Env", " "]) }.joined(), name = d.chance(2) ? n : String(n.map { d.chance(2) ? Character($0.uppercased()) : $0 })
            let wall = "/w/\(name)".contains(rule), here = Places.isSecretName(name.lowercased()); return wall == here ? nil : "\(name): the wall says \(wall), MacBridge \(here)"
        }
    }
}
