import Foundation
import Security

/// Works out which app is really calling. There is no key to copy or steal: macOS checks the maker's signature
/// on the running program, the same way it does before it opens an app.
enum Identity {
    /// The app behind a connection: the first program up the family tree that isn't MacBridge itself or part of macOS.
    static func maker(of socket: Int32) -> Maker? {
        var token = audit_token_t(), size = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(socket, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0 else { return nil }
        let data = withUnsafeBytes(of: token) { Data($0) }
        var code = guest([kSecGuestAttributeAudit: data as CFData]), pid = pid_t(token.val.5)
        let me = myself
        for _ in 0..<12 {
            guard let c = code, let info = read(c) else { return nil }
            if !info.apple, info.path != me { return info.maker }
            guard let up = parent(pid), up > 1 else { return info.apple ? Maker(name: "Apple", app: (info.path as NSString).lastPathComponent, mark: "apple:" + info.path, signed: true) : info.maker }
            pid = up; code = guest([kSecGuestAttributePid: pid as CFNumber])
        }
        return nil
    }

    private static let myself: String = {
        var c: SecCode?; SecCodeCopySelf([], &c)
        return c.flatMap(read)?.path ?? CommandLine.arguments[0]
    }()
    private static func guest(_ a: [CFString: CFTypeRef]) -> SecCode? {
        var c: SecCode?
        return SecCodeCopyGuestWithAttributes(nil, a as CFDictionary, [], &c) == errSecSuccess ? c : nil
    }
    private static func parent(_ pid: pid_t) -> pid_t? {
        var i = proc_bsdinfo()
        let n = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &i, n) == n ? pid_t(i.pbi_ppid) : nil
    }

    private static func read(_ code: SecCode) -> (apple: Bool, path: String, maker: Maker)? {
        var still: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &still) == errSecSuccess, let still else { return nil }
        var raw: CFDictionary?
        SecCodeCopySigningInformation(still, SecCSFlags(rawValue: kSecCSSigningInformation), &raw)
        let info = raw as? [String: Any] ?? [:]
        var url: CFURL?; SecCodeCopyPath(still, [], &url)
        let path = (info[kSecCodeInfoMainExecutable as String] as? URL)?.path ?? (url as URL?)?.path ?? "unknown"
        var apple: SecRequirement?; SecRequirementCreateWithString("anchor apple" as CFString, [], &apple)
        let valid = SecCodeCheckValidity(code, [], nil) == errSecSuccess
        if valid, SecCodeCheckValidity(code, [], apple) == errSecSuccess { return (true, path, Maker(name: "Apple", app: "", mark: "", signed: true)) }
        let app = appName(path)
        if valid, let team = info[kSecCodeInfoTeamIdentifier as String] as? String {
            // A team id only counts when Apple's own certificate stands behind it.
            var real: SecRequirement?; SecRequirementCreateWithString("anchor apple generic" as CFString, [], &real)
            if SecCodeCheckValidity(code, [], real) == errSecSuccess {
                let certs = info[kSecCodeInfoCertificates as String] as? [SecCertificate] ?? []
                let owner = certs.first.flatMap { SecCertificateCopySubjectSummary($0) as String? } ?? team
                return (false, path, Maker(name: company(owner), app: app, mark: team, signed: true))
            }
        }
        let print = (info[kSecCodeInfoUnique as String] as? Data)?.map { String(format: "%02x", $0) }.joined() ?? "none"
        return (false, path, Maker(name: "unknown", app: app, mark: "file:\(path):\(print)", signed: false))
    }

    /// "Developer ID Application: OpenAI, L.L.C. (2DC432GLL2)" becomes "OpenAI".
    static func company(_ certificate: String) -> String {
        var s = certificate.components(separatedBy: ": ").last ?? certificate
        s = s.replacingOccurrences(of: #"\s*\([A-Z0-9]{10}\)$"#, with: "", options: .regularExpression)
        return s.replacingOccurrences(of: #",?\s*(L\.?L\.?C\.?|Inc\.?|PBC|Ltd\.?|Limited|GmbH|OpCo)(?=\W|$).*$"#, with: "", options: .regularExpression)
    }
    /// The app's name as people know it: the outermost .app folder, or the program's own name.
    private static func appName(_ path: String) -> String {
        let parts = path.split(separator: "/")
        return parts.first { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) } ?? parts.last.map(String.init) ?? path
    }
}
