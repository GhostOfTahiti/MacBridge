import Foundation

/// AI apps remember where MacBridge lives, so it has to stay in one place. macOS even runs a fresh download from a
/// hidden folder that is gone after a restart.
public enum Home {
    public static let place = "/Applications/MacBridge.app"
    public static func isRight(_ app: String, home: String = NSHomeDirectory()) -> Bool {
        !app.hasSuffix(".app") || ["/Applications/", home + "/Applications/"].contains { app.hasPrefix($0) }
    }
    /// An app agents may open. The real place counts, so Safari's own folder is allowed and a link out of these folders is not.
    public static func trustedApp(_ path: String, home: String = NSHomeDirectory()) -> Bool { trustedApp(path, home: home, seen: []) }
    private static func trustedApp(_ path: String, home: String, seen: Set<String>) -> Bool {
        let std = URL(fileURLWithPath: path).standardizedFileURL.path
        guard seen.count < 8, !seen.contains(std) else { return false }
        if let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: std) {
            return trustedApp(dest.hasPrefix("/") ? dest : (std as NSString).deletingLastPathComponent + "/" + dest, home: home, seen: seen.union([std]))
        }
        let real = URL(fileURLWithPath: std).resolvingSymlinksInPath().standardizedFileURL.path
        return ["/Applications", "/System/Applications", home + "/Applications", "/System/Library/CoreServices", "/System/Cryptexes/App/System/Applications", "/System/Volumes/Preboot/Cryptexes/App/System/Applications"].contains { real.hasPrefix($0 + "/") }
    }
    public static func version(_ app: String) -> String? { (NSDictionary(contentsOfFile: app + "/Contents/Info.plist"))?["CFBundleShortVersionString"] as? String }     // read fresh every time

    /// What to do with a copy that was opened from somewhere else. The same or a newer version is never replaced.
    public enum Step: Equatable { case move, replace(String), open(String) }
    public static func step(installed: String?, mine: String) -> Step {
        guard let installed else { return .move }
        return installed.compare(mine, options: .numeric) == .orderedAscending ? .replace(installed) : .open(installed)
    }

    /// Copies the app next to its place first and swaps it in at the end, so a copy that fails leaves the old one working.
    /// The owner already allowed this download, so the copy doesn't carry the mark that makes macOS ask again.
    public static func put(_ app: String, at place: String = place, old: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws {
        let f = FileManager.default, new = (place as NSString).deletingLastPathComponent + "/.MacBridge.new.app"
        if f.fileExists(atPath: new) { try f.removeItem(atPath: new) }
        do {
            try f.copyItem(atPath: app, toPath: new)
            for p in [new] + (f.enumerator(atPath: new)?.compactMap { ($0 as? String).map { new + "/" + $0 } } ?? []) { removexattr(p, "com.apple.quarantine", XATTR_NOFOLLOW) }
            if f.fileExists(atPath: place) { try old(URL(fileURLWithPath: place)) }
            try f.moveItem(atPath: new, toPath: place)
        } catch { try? f.removeItem(atPath: new); throw error }
    }
}
