import Foundation
import ImageIO
import LocalAuthentication
import Security

@main @MainActor struct CheckTouch {
    private enum Probe: Error { case stopped }
    // Keep the flag local so these checks also work without an authentication service.
    private final class Context: LAContext, @unchecked Sendable {
        var stale = false, invalidated = false
        private var locked = false
        override var interactionNotAllowed: Bool {
            get { locked }
            set { if !stale { locked = newValue } }
        }
        override func invalidate() { invalidated = true }
    }

    private static func targets() throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("target")
        let app = root.appendingPathComponent("MacBridge.app"), contents = app.appendingPathComponent("Contents")
        let binary = contents.appendingPathComponent("MacOS/MacBridge"), plist = contents.appendingPathComponent("Info.plist")
        try fm.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(atPath: CommandLine.arguments[0], toPath: binary.path)
        let rights = root.appendingPathComponent("app.entitlements")
        try fm.copyItem(atPath: "Resources/app.entitlements", toPath: rights.path)
        let args = ["card", "sign", root.path, rights.path, app.path]
        let template = try String(contentsOfFile: "Resources/Info.plist", encoding: .utf8)
        func target(_ version: String, replacing field: String = "", with value: String = "") throws {
            var text = template.replacingOccurrences(of: "@VERSION@", with: version)
            if !field.isEmpty { text = text.replacingOccurrences(of: field, with: value) }
            try text.write(to: plist, atomically: true, encoding: .utf8)
        }
        try target("8.4.2")
        let first = try SigningRequest(args)
        precondition(first.reason == "sign MacBridge 8.4.2")
        try target("8.4.3")
        let second = try SigningRequest(args)
        precondition(second != first && second.reason == "sign MacBridge 8.4.3")
        for version in ["", "1.2", "1.2.3\nApprove", "1.2.3.4"] {
            try target(version)
            precondition((try? SigningRequest(args)) == nil)
        }
        try target("8.4.3", replacing: "com.inakhiya.macbridge", with: "com.inakhiya.macbridge.signing")
        precondition((try? SigningRequest(args)) == nil)
        try target("8.4.3", replacing: "CFBundleVersion</key><string>8.4.3", with: "CFBundleVersion</key><string>8.4.4")
        precondition((try? SigningRequest(args)) == nil)
        try target("8.4.3")
        try Data("invalid".utf8).write(to: rights)
        precondition((try? SigningRequest(args)) == nil)
    }

    private static func migration() {
        let original = Data(repeating: 7, count: 48)
        for store in [true, false] {
            for fault in ["none", "first", "mismatch", "second"] {
                var checks = 0, reads = 0
                do {
                    try verifiedMigration(original, storing: store, verify: { bytes in
                        checks += 1
                        precondition(bytes == original && checks == reads + 1)
                        if fault == (checks == 1 ? "first" : "second") { throw Probe.stopped }
                    }, recover: { proposed in
                        precondition(checks == 1 && proposed == (store ? original : nil))
                        reads += 1
                        return fault == "mismatch" ? Data() : original
                    })
                    precondition(fault == "none")
                } catch { precondition(fault != "none") }
                precondition(reads == (fault == "first" ? 0 : 1))
                precondition(checks == (fault == "first" || fault == "mismatch" ? 1 : 2))
            }
        }
    }

    static func main() async throws {
        precondition(CommandLine.arguments.count == 2)
        let app = URL(fileURLWithPath: CommandLine.arguments[1])
        guard let bundle = Bundle(url: app), let info = bundle.infoDictionary,
              bundle.bundleIdentifier == "com.inakhiya.macbridge.signing",
              info["CFBundleName"] as? String == "MacBridge", info["CFBundleDisplayName"] as? String == "MacBridge",
              info["CFBundleIconFile"] as? String == "AppIcon",
              let icon = bundle.url(forResource: "AppIcon", withExtension: "icns"),
              let images = CGImageSourceCreateWithURL(icon as CFURL, nil),
              CGImageSourceCreateImageAtIndex(images, 0, nil) != nil else { fatalError("Missing signing card branding") }
        let version = try String(contentsOfFile: "VERSION", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        precondition(info["CFBundleShortVersionString"] as? String == version)
        let original = try Data(contentsOf: URL(fileURLWithPath: "Resources/AppIcon.icns"))
        let packaged = try Data(contentsOf: icon)
        precondition(packaged == original)
        try targets()
        migration()

        let reasons = [SigningStep.create, .migrate, .finish, .sign].map {
            $0.reason.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        precondition(Set(reasons).count == 4 && reasons.allSatisfy { $0.contains(" ") && !$0.contains("\n") })

        for allowed in [false, true] {
            for fails in [false, true] {
                let context = Context()
                var attempts = 0, operations = 0
                do {
                    try await approved(context, authenticate: {
                        attempts += 1
                        precondition($0 === context && !$0.interactionNotAllowed && operations == 0)
                        return allowed
                    }, perform: {
                        operations += 1
                        precondition(allowed && attempts == 1 && $0 === context && $0.interactionNotAllowed)
                        if fails { throw Probe.stopped }
                    })
                    precondition(allowed && !fails)
                } catch Probe.stopped { precondition(allowed && fails) }
                catch { precondition(!allowed) }
                precondition(context.invalidated && attempts == 1 && operations == (allowed ? 1 : 0))
            }
        }

        let used = Context()
        used.interactionNotAllowed = true
        do {
            try await approved(used, authenticate: { _ in fatalError("Reused an old context") },
                               perform: { _ in fatalError("Accepted an old context") })
            fatalError("Reported success for an old context")
        } catch Stop.failed {}

        for cancel in [false, true] {
            let attempt = Task { @MainActor in
                let context = Context()
                try await approved(context, authenticate: { candidate in
                    precondition(candidate === context)
                    context.stale = !cancel
                    if cancel { withUnsafeCurrentTask { $0?.cancel() } }
                    return true
                }, perform: { _ in fatalError("Accepted a stale or cancelled approval") })
            }
            do { try await attempt.value; fatalError("Reported success after cancellation or invalidation") }
            catch Stop.failed {}
        }

        let existing = Data([1]), proposed = Data([2])
        typealias Reply = (OSStatus, Data?)
        let found: Reply = (errSecSuccess, existing), missing: Reply = (errSecItemNotFound, nil)
        func check(_ value: Data?, _ replies: [Reply], add status: OSStatus? = nil, expect: Data? = nil) {
            var reads = replies[...], added = false, generated = 0
            func proposal() -> Data? { generated += 1; return value }
            let result = try? storedEnvelope(storing: proposal(), read: {
                precondition(!reads.isEmpty)
                return reads.removeFirst()
            }, add: { bytes in
                guard let status, !added, bytes == value, reads.count == replies.count - 1 else {
                    fatalError("Unexpected Keychain write")
                }
                added = true
                return status
            })
            precondition(result == expect && reads.isEmpty && added == (status != nil))
            precondition(generated == (replies[0].0 == errSecItemNotFound ? 1 : 0))
        }
        for value in [nil, proposed] {
            check(value, [found], expect: existing)
            check(value, [(errSecSuccess, nil)])
            check(value, [(errSecAuthFailed, nil)])
            check(value, [(errSecInteractionNotAllowed, nil)])
        }
        check(nil, [missing])
        check(proposed, [missing], add: errSecAuthFailed)
        check(proposed, [missing, found], add: errSecDuplicateItem, expect: existing)
        check(proposed, [missing, missing], add: errSecDuplicateItem)
        check(proposed, [missing, (errSecSuccess, proposed)], add: errSecSuccess, expect: proposed)
        print("Signing approval and stored envelope checks passed.")
    }
}
