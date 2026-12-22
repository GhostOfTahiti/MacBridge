import Foundation
import ImageIO
import PDFKit

public enum Content: Sendable { case text(String), image(Data, String) }

/// The file tools. Every path has been through `Places` before anything here opens it.
enum Files {
    static func modified(_ path: String) -> Double? {
        var s = stat(); guard stat(path, &s) == 0 else { return nil }
        return Double(s.st_mtimespec.tv_sec) + Double(s.st_mtimespec.tv_nsec) / 1e9
    }
    static func isFolder(_ path: String) -> Bool { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: path, isDirectory: &d) && d.boolValue }

    static func read(_ path: String, from: Int, lines: Int) throws -> Content {
        if isFolder(path) {
            let names = try FileManager.default.contentsOfDirectory(atPath: path).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            let list = names.prefix(500).map { isFolder(path + "/" + $0) ? $0 + "/" : $0 }
            return .text(list.isEmpty ? "(empty folder)" : list.joined(separator: "\n") + (names.count > 500 ? "\n… and \(names.count - 500) more" : ""))
        }
        guard let size = try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int else { throw Refusal("There's nothing at \(path).") }
        let kind = (path as NSString).pathExtension.lowercased()
        if ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "bmp"].contains(kind) { return try picture(path) }
        var text: String
        if kind == "pdf" { text = PDFDocument(url: URL(fileURLWithPath: path))?.string ?? "" } else {
            guard size < 50_000_000, let d = FileManager.default.contents(atPath: path) else { throw Refusal("That file is too big to read at once. Use run with sed or head.") }
            guard !d.prefix(8000).contains(0) else { throw Refusal("That isn't a text file (\(size) bytes).") }
            text = String(decoding: d, as: UTF8.self)
        }
        let all = text.split(separator: "\n", omittingEmptySubsequences: false)
        let start = min(max(from, 1) - 1, all.count), end = min(start + max(lines, 1), all.count)
        text = all[start..<end].joined(separator: "\n")
        if text.count > 100_000 { text = String(text.prefix(100_000)) + "\n… cut. Read fewer lines." }
        return .text(text + (end < all.count ? "\n… lines \(start + 1) to \(end) of \(all.count)" : ""))
    }

    /// Pictures are made smaller, so an agent can look at them without filling its memory.
    static func picture(_ path: String) throws -> Content {
        guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let i = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1500] as CFDictionary),
              let d = encode(i) else { throw Refusal("That picture can't be opened.") }
        return .image(d, "image/jpeg")
    }
    public static func encode(_ i: CGImage) -> Data? {
        let d = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(d, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(to, i, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        return CGImageDestinationFinalize(to) ? d as Data : nil
    }

    /// Writes a new version beside the old file. `swap` then puts it in place, so the file is never half written and its permissions stay.
    static func draft(_ text: String, for path: String, places: Places) throws -> String {
        try Keep.makeFolder(for: path)
        let folder = (path as NSString).deletingLastPathComponent
        guard places.full(folder) == folder else { throw Refusal("That folder moved while I was writing. Try again.") }
        let temp = folder + "/.\(UUID().uuidString).tmp"
        let mode = (try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions]) ?? 0o644
        guard FileManager.default.createFile(atPath: temp, contents: Data(text.utf8), attributes: [.posixPermissions: mode]) else { throw Refusal("Couldn't write in that folder.") }
        return temp
    }
    static func swap(_ temp: String, _ path: String) throws {
        if rename(temp, path) != 0 { throw Refusal("Couldn't replace the file: \(String(cString: strerror(errno))).") }
    }

    /// Every line that goes and every line that comes, in order.
    static func change(_ old: String?, _ new: String) -> String {
        let was = old.map { $0.components(separatedBy: "\n") } ?? [], now = new.components(separatedBy: "\n"), d = now.difference(from: was)
        var gone = Set<Int>(), added = Set<Int>(), out: [String] = [], i = 0, j = 0
        for c in d { switch c { case .remove(let at, _, _): gone.insert(at); case .insert(let at, _, _): added.insert(at) } }
        while i < was.count || j < now.count {
            if i < was.count, gone.contains(i) { out.append("- " + was[i]); i += 1 } else if j < now.count, added.contains(j) { out.append("+ " + now[j]); j += 1 } else { i += 1; j += 1 }
        }
        return out.joined(separator: "\n")
    }

    /// "48 files, 96 MB", for the owner to judge a delete. It stops counting at 50,000, so a huge folder can't hold things up.
    static func weigh(_ paths: [String]) -> String {
        var n = 0, bytes: Int64 = 0
        for p in paths {
            var s = stat(); guard lstat(p, &s) == 0 else { continue }
            if s.st_mode & S_IFMT == S_IFDIR, let e = FileManager.default.enumerator(atPath: p) {
                for case _ as String in e { if n >= 50_000 { return "more than 50,000 files" }; if let t = e.fileAttributes?[.type] as? FileAttributeType, t != .typeDirectory { n += 1; bytes += (e.fileAttributes?[.size] as? Int64) ?? 0 } }
            } else { n += 1; bytes += s.st_size }
        }
        return "\(n) \(n == 1 ? "file" : "files"), \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
    }

    /// The first line that's new, and a plain count: `"Ada reports to Juno."`, `One new line in Team.md`.
    static func difference(_ old: String?, _ new: String, name: String) -> (quote: String, note: String) {
        func lines(_ s: String) -> [String] { s.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        guard let old else { return (lines(new).first ?? "", "A new file, \(name)") }
        let d = lines(new).difference(from: lines(old))
        let added = d.insertions.compactMap { if case .insert(_, let e, _) = $0 { e } else { nil } }
        let gone = d.removals.compactMap { if case .remove(_, let e, _) = $0 { e } else { nil } }
        func count(_ n: Int, _ word: String) -> String { n == 1 ? "One \(word) line" : "\(n) \(word) lines" }
        let note = switch (added.count, gone.count) {
        case (0, 0): "Only spacing changes in \(name)"
        case (_, 0): "\(count(added.count, "new")) in \(name)"
        case (0, _): "\(count(gone.count, "removed")) in \(name)"
        default: "\(count(added.count, "new")) in \(name), \(gone.count) removed"
        }
        return (added.first ?? gone.first ?? "", note)
    }
}
