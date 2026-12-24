import Foundation
import Security

/// Newer versions from GitHub, and the ones that were here before. Nothing is swapped in unless it carries the same signature as the MacBridge that's running.
public enum Release {
    static let project = "GhostOfTahiti/MacBridge"
    public struct Found: Sendable, Equatable { public let version: String; let url: URL, print: String }

    /// The newest version on GitHub, when it's newer than this one. It's only asked for when the owner opens Setup.
    public static func newer(than mine: String) async throws -> Found? { try await ask("latest").flatMap { isNewer($0.version, than: mine) ? $0 : nil } }
    private static func ask(_ which: String) async throws -> Found? {
        var r = URLRequest(url: URL(string: "https://api.github.com/repos/\(project)/releases/\(which)")!, timeoutInterval: 10); r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (d, a) = try await URLSession.shared.data(for: r)
        guard (a as? HTTPURLResponse)?.statusCode == 200, let j = JSON.parse(d) else { throw Refusal("GitHub didn't answer.") }
        return found(j)
    }
    /// `MacBridge check 1.0.6`: gets a version the way Update does, into a throwaway folder, and says whether it would be accepted. For trying a release.
    public static func check(_ version: String) async -> String {
        let folder = NSTemporaryDirectory() + "MacBridge-check-\(UUID().uuidString)"; defer { try? FileManager.default.removeItem(atPath: folder) }
        do { guard let f = try await ask("tags/v\(version)") else { return "There's no download for \(version)." }; let app = try await get(f, folder: folder); return "\(version) is fine: \((app as NSString).lastPathComponent)" }
        catch { return "\(version) was turned away: \((error as? Refusal)?.description ?? error.localizedDescription)" }
    }
    static func found(_ j: JSON) -> Found? {
        guard let tag = j["tag_name"].string, let v = tag.wholeMatch(of: /v?(\d+\.\d+\.\d+)/)?.1, let zip = j["assets"].array.first(where: { $0["name"].string == "MacBridge.zip" }),
              let u = zip["browser_download_url"].string.flatMap(URL.init(string:)), u.scheme == "https", u.host() == "github.com", u.path().hasPrefix("/\(project)/releases/download/"), let p = zip["digest"].string, p.hasPrefix("sha256:") else { return nil }
        return Found(version: String(v), url: u, print: p)
    }
    public static func isNewer(_ a: String, than b: String) -> Bool { b.compare(a, options: .numeric) == .orderedAscending }

    /// Downloads a version, checks it, and says where it is.
    public static func get(_ f: Found, folder: String) async throws -> String {
        let (file, a) = try await URLSession.shared.download(from: f.url)
        defer { try? FileManager.default.removeItem(at: file) }
        guard (a as? HTTPURLResponse)?.statusCode == 200, let d = try? Data(contentsOf: file, options: .mappedIfSafe) else { throw Refusal("The download didn't work. Nothing changed.") }
        guard "sha256:" + Proof.print(d) == f.print else { throw Refusal("The download isn't what GitHub says it is, so it was thrown away.") }
        let temp = folder + "/Versions/.new-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: temp, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(atPath: temp) }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); p.arguments = ["-x", "-k", file.path, temp]
        try p.run(); p.waitUntilExit()
        let app = temp + "/MacBridge.app"
        guard p.terminationStatus == 0, isOurs(app), Home.version(app) == f.version else { throw Refusal("That download doesn't carry MacBridge's own signature, so it was thrown away.") }
        return try store(app, folder: folder)
    }

    // MARK: Versions kept on this Mac

    private static func place(_ version: String, _ folder: String) -> String { "\(folder)/Versions/MacBridge \(version).app" }
    /// Keeps a copy of an app for going back, and only the last four. On an Apple disk that takes hardly any space.
    @discardableResult public static func store(_ app: String, folder: String, sparing: String? = nil) throws -> String {
        guard let v = Home.version(app) else { throw Refusal("That isn't MacBridge.") }
        let to = place(v, folder), f = FileManager.default
        if f.fileExists(atPath: to) { try f.removeItem(atPath: to) }
        try Keep.makeFolder(for: to); try f.copyItem(atPath: app, toPath: to)
        for old in versions(folder).dropFirst(4) where old != sparing && old != v { try? f.removeItem(atPath: place(old, folder)) }
        return to
    }
    /// The versions kept here, newest first.
    static func versions(_ folder: String) -> [String] {
        Files.names(folder + "/Versions").compactMap { $0.wholeMatch(of: /MacBridge (\d+\.\d+\.\d+)\.app/).map { String($0.1) } }.sorted { isNewer($0, than: $1) }
    }
    /// The one before this one.
    public static func before(_ mine: String, folder: String) -> String? { versions(folder).first { isNewer(mine, than: $0) } }

    /// Puts another version in Applications. The one that's there is kept first. MacBridge has to be opened again after this.
    public static func swap(to version: String, folder: String, at home: String = Home.place, ours: (String) -> Bool = isOurs) throws {
        let app = place(version, folder)
        guard ours(app), Home.version(app) == version else { throw Refusal("The copy of \(version) can't be trusted any more, so nothing changed.") }
        if let now = Home.version(home), now != version { try store(home, folder: folder, sparing: version) }
        try Home.put(app, at: home) { try FileManager.default.removeItem(at: $0) }
    }

    // MARK: Is it really MacBridge?

    /// True when an app was signed with the same key as the one that's running, and nothing in it was changed since.
    public static func isOurs(_ app: String) -> Bool {
        var me: SecCode?, still: SecStaticCode?, rule: SecRequirement?, code: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &still) == errSecSuccess, let still, SecCodeCopyDesignatedRequirement(still, [], &rule) == errSecSuccess, let rule else { return false }
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: app) as CFURL, [], &code) == errSecSuccess, let code else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode), rule) == errSecSuccess
    }
}
extension Gate {
    /// Versions before 1.1.0 can't use the Mac's own Trash, so they get their old folder back.
    public func readyFor(_ version: String) {
        guard Release.isNewer("1.1.0", than: version), settings.usesMacTrash else { return }
        var s = settings; s.trash = s.oldTrash ?? "~/MacBridge/Trash"; s.made = nil; change(s)
    }
}
