import Foundation
import ImageIO
import PDFKit

public enum Content: Sendable { case text(String), image(Data, String) }

/// The file tools. Every path has been through `Places` before anything here opens it, and only opens as it was checked:
/// if a folder on the way was swapped for a link in between, macOS refuses.
enum Files {
    /// Which version of a file this is. Any change to it gives another one.
    struct Version: Equatable, Sendable { var node: UInt64, size: Int64, written: Int64, changed: Int64 }
    static func version(_ path: String) -> Version? {
        var s = stat(); guard lstat(path, &s) == 0 else { return nil }
        return Version(node: s.st_ino, size: s.st_size, written: s.st_mtimespec.whole, changed: s.st_ctimespec.whole)
    }
    static func isThere(_ path: String) -> Bool { var s = stat(); return lstat(path, &s) == 0 }
    /// Some apps replace the narrow space before AM or PM when copying a screenshot name.
    /// Only try that one space in the same folder. Never follow a link or guess between files.
    static func capture(_ path: String) throws -> String {
        guard !isThere(path), errno == ENOENT,
              let time = path.firstMatch(of: /[0-9]{1,2}[.:][0-9]{2}[.:][0-9]{2}([ \u{a0}\u{202f}])(?:AM|PM)\.(?:png|jpe?g|heic|tiff?|mov|mp4)$/.ignoresCase()) else { return path }
        var found: String?
        for space in [" ", "\u{a0}", "\u{202f}"] where space != time.1 {
            let other = path.replacingCharacters(in: time.1.startIndex..<time.1.endIndex, with: space)
            var s = stat()
            if lstat(other, &s) != 0, errno == ENOENT { continue }
            guard found == nil, s.st_mode & S_IFMT == S_IFREG, s.st_nlink == 1 else {
                throw Refusal("Use the exact file name from the folder. The time in its name has a special space.")
            }
            found = other
        }
        return found ?? path
    }
    static func isFolder(_ path: String) -> Bool { var s = stat(); return stat(path, &s) == 0 && s.st_mode & S_IFMT == S_IFDIR }
    /// What's in a folder, without the hidden things.
    static func names(_ folder: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasPrefix(".") } }

    private static func why(_ path: String) -> Refusal {
        Refusal(errno == ENOENT || errno == ENOTDIR ? "There's nothing at \(path)." : errno == ELOOP ? "That folder moved in the meantime. Try again." : "Couldn't open \((path as NSString).lastPathComponent): \(String(cString: strerror(errno))).")
    }
    /// The bytes of an ordinary file.
    static func contents(_ path: String, most: Int = 50_000_000) throws -> Data {
        let f = open(path, O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK); guard f >= 0 else { throw why(path) }; defer { close(f) }
        var s = stat(); fstat(f, &s)
        guard s.st_mode & S_IFMT == S_IFREG else { throw Refusal("That isn't an ordinary file.") }      // something else could wait forever
        guard s.st_size < most else { throw Refusal("That file is too big to read at once. Use run with sed or head.") }
        var d = Data(count: Int(s.st_size)), at = 0
        d.withUnsafeMutableBytes { b in while at < b.count { let n = Darwin.read(f, b.baseAddress! + at, b.count - at); if n > 0 { at += n } else if n == 0 || errno != EINTR { break } } }
        return at < d.count ? d.prefix(at) : d
    }

    static func read(_ path: String, from: Int, lines: Int, places: Places? = nil) throws -> Content {
        if isFolder(path) {
            let approved = places?.read(path) != .free
            let names = try FileManager.default.contentsOfDirectory(atPath: path).filter { name in
                guard let places else { return true }
                switch places.read(places.full(path + "/" + name)) {
                case .never: return false
                case .ask: return approved
                case .free: return true
                }
            }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            return .text(names.isEmpty ? "(empty folder)" : names.prefix(500).map { isFolder(path + "/" + $0) ? $0 + "/" : $0 }.joined(separator: "\n") + (names.count > 500 ? "\n… and \(names.count - 500) more" : ""))
        }
        let kind = (path as NSString).pathExtension.lowercased(), isPicture = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "bmp"].contains(kind); var d = try contents(path, most: isPicture || kind == "pdf" ? 1 << 31 : 50_000_000)
        if isPicture { return try picture(d) }
        if kind == "pdf" { d = Data((PDFDocument(data: d)?.string ?? "").utf8) }
        else if kind == "xlsx" { d = Data(try Workbook.table(d).utf8) }
        else if d.prefix(8000).contains(0) { throw Refusal("That isn't a text file (\(d.count) bytes).") }
        // Only the part that's asked for becomes text. The rest is just counted.
        let first = max(from, 1) - 1, last = first.addingReportingOverflow(max(lines, 1)); var all = 1, a = first == 0 ? 0 : d.count, b = d.count
        let end = last.overflow ? Int.max : last.partialValue
        d.withUnsafeBytes { p in
            var i = 0; while i < p.count, let e = memchr(p.baseAddress! + i, 10, p.count - i) { i = p.baseAddress!.distance(to: UnsafeRawPointer(e)) + 1; if all == first { a = i }; if all == end { b = i - 1 }; all += 1 }
        }
        let start = min(first, all), part = a < b ? d[a..<b] : Data(), long = part.count > 100_000; var cut = part.prefix(100_000)
        // Back up only when the first omitted byte continues a letter. Never remove from an empty slice.
        if long { while !cut.isEmpty, part[cut.endIndex] & 0xC0 == 0x80 { cut.removeLast() } }
        return .text(String(decoding: cut, as: UTF8.self) + (long ? "\n… cut. Read fewer lines." : "") + (min(end, all) < all ? "\n… lines \(start + 1) to \(end) of \(all)" : ""))
    }

    /// Pictures are made smaller, so an agent can look at them without filling its memory.
    private static func picture(_ d: Data) throws -> Content {
        let how: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1500], out = NSMutableData()
        guard let s = CGImageSourceCreateWithData(d as CFData, nil), let i = CGImageSourceCreateThumbnailAtIndex(s, 0, how as CFDictionary), let to = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { throw Refusal("That picture can't be opened.") }
        CGImageDestinationAddImage(to, i, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(to) else { throw Refusal("That picture can't be opened.") }
        return .image(out as Data, "image/jpeg")
    }

    // MARK: Changing

    /// Writes a new version beside the old file. `swap` then puts it in place, so the file is never half written and its permissions stay.
    static func draft(_ text: Data, for path: String) throws -> String {
        try Keep.makeFolder(for: path); var s = stat()
        let folder = (path as NSString).deletingLastPathComponent, temp = folder + "/.\(UUID().uuidString).tmp", mode = lstat(path, &s) == 0 ? s.st_mode & 0o7777 : 0o644
        let f = open(temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW_ANY | O_CLOEXEC, 0o600); guard f >= 0 else { throw why(folder) }
        defer { close(f) }
        guard Connect.write(text, to: f), fchmod(f, mode) == 0 else { let e = why(folder); unlink(temp); throw e }
        return temp
    }
    static func swap(_ temp: String, _ path: String) throws { if renameatx_np(AT_FDCWD, temp, AT_FDCWD, path, UInt32(RENAME_NOFOLLOW_ANY)) != 0 { throw why(path) } }
    /// Moves a file or folder. Never replaces anything, and never goes through a link.
    static func move(_ from: String, _ to: String) throws {
        if renameatx_np(AT_FDCWD, from, AT_FDCWD, to, UInt32(RENAME_NOFOLLOW_ANY | (Places.fold(from) == Places.fold(to) ? 0 : RENAME_EXCL))) == 0 { return }      // only the capitals may change in place
        guard errno == EXDEV || errno == ENOTSUP else { throw errno == EEXIST ? Refusal("There's already something at \(to).") : why(from) }
        try FileManager.default.moveItem(atPath: from, toPath: to)      // to another disk
    }
    /// Every place where one text has another, changed to a third. Down to the byte: "é" typed in two ways is two things.
    /// Pieces are only ever added onto a whole: macOS 26 itself crashes when something is added onto a piece.
    static func replace(_ old: Data, _ find: Data, _ new: Data) -> (text: Data, times: Int) {
        var out = Data(), from = old.startIndex, n = 0
        while let r = old.range(of: find, in: from..<old.endIndex) { out += old[from..<r.lowerBound]; out += new; from = r.upperBound; n += 1 }
        out += old[from...]; return (out, n)
    }

    // MARK: Lists of small notes, one JSON a line

    static func append(_ j: JSON, to file: String) {
        let f = open(file, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600); guard f >= 0 else { return }; defer { close(f) }
        _ = Connect.write(j.line + [10], to: f)
    }
    static func lines(_ file: String) -> [JSON] { (FileManager.default.contents(atPath: file) ?? Data()).split(separator: 10).compactMap(JSON.parse) }

    // MARK: Telling what changes

    private static func diff(_ was: [ArraySlice<UInt8>], _ now: [ArraySlice<UInt8>]) -> (gone: [Bool], new: [Bool]) {
        // What's the same at both ends needs no looking at. When most of it is different, it's simply all of it.
        var a = 0, z = 0; while a < was.count, a < now.count, was[a] == now[a] { a += 1 }
        while z < was.count - a, z < now.count - a, was[was.count - 1 - z] == now[now.count - 1 - z] { z += 1 }
        var gone = [Bool](repeating: false, count: was.count), new = [Bool](repeating: false, count: now.count); let x = was[a..<(was.count - z)], y = now[a..<(now.count - z)]
        if x.count * y.count > 25_000_000 { x.indices.forEach { gone[$0] = true }; y.indices.forEach { new[$0] = true }; return (gone, new) }
        for c in Array(y).difference(from: Array(x)) { switch c { case .remove(let i, _, _): gone[a + i] = true; case .insert(let i, _, _): new[a + i] = true } }
        return (gone, new)
    }
    private static func cut(_ s: String) -> [ArraySlice<UInt8>] { Array(s.utf8).split(separator: 10, omittingEmptySubsequences: false) }

    /// Every line that goes and every line that comes, in order.
    static func change(_ old: String?, _ new: String) -> String {
        let was = old.map(cut) ?? [], now = cut(new), d = diff(was, now); var out: [String] = [], i = 0, j = 0
        while i < was.count || j < now.count {
            if i < was.count, d.gone[i] { out.append("- " + String(decoding: was[i], as: UTF8.self)); i += 1 } else if j < now.count, d.new[j] { out.append("+ " + String(decoding: now[j], as: UTF8.self)); j += 1 } else { i += 1; j += 1 }
        }
        return out.joined(separator: "\n")
    }
    /// The first line that's new, and a plain count: `"Ada reports to Juno."`, `One new line in Team.md`.
    static func difference(_ old: String?, _ new: String, name: String) -> (quote: String, note: String) {
        func lines(_ s: String) -> [ArraySlice<UInt8>] { cut(s).compactMap { l in let blank: (UInt8) -> Bool = { $0 == 32 || $0 == 9 || $0 == 13 }; let t = l.drop(while: blank), e = t.lastIndex { !blank($0) }; return e.map { t[...$0] } } }
        let now = lines(new), said = { (l: ArraySlice<UInt8>?) in l.map { String(decoding: $0, as: UTF8.self) } }
        guard let old else { return (said(now.first) ?? "", "A new file, \(name)") }
        let was = lines(old), d = diff(was, now), added = zip(now, d.new).filter(\.1).map(\.0), gone = zip(was, d.gone).filter(\.1).map(\.0)
        func count(_ n: Int, _ word: String) -> String { n == 1 ? "One \(word) line" : "\(n) \(word) lines" }
        let note = switch (added.count, gone.count) {
        case (0, 0): "Only spacing changes in \(name)"
        case (_, 0): "\(count(added.count, "new")) in \(name)"
        case (0, _): "\(count(gone.count, "removed")) in \(name)"
        default: "\(count(added.count, "new")) in \(name), \(gone.count) removed"
        }
        return (said(added.first ?? gone.first) ?? "", note)
    }
    /// "48 files, 96 MB", for the owner to judge a delete. It stops counting at 50,000, so a huge folder can't hold things up.
    static func weigh(_ paths: [String]) -> String {
        var n = 0, bytes: Int64 = 0; func add(_ v: Version) -> Bool { n += 1; bytes += v.size; return n <= 50_000 }
        for p in paths { if isFolder(p), !isLink(p) { walk(p, into: { _ in true }) { _, folder, v in folder || add(v) } } else if let v = version(p) { _ = add(v) } }
        return n > 50_000 ? "more than 50,000 files" : "\(n) \(n == 1 ? "file" : "files"), \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
    }

    // MARK: Going through folders

    static func isLink(_ path: String) -> Bool { var s = stat(); return lstat(path, &s) == 0 && s.st_mode & S_IFMT == S_IFLNK }
    /// Everything under a folder. macOS hands over whole folders at a time, so it's quick. `into`: look inside this one? `each` stops it all with false.
    static func walk(_ root: String, into: (String) -> Bool, _ each: (_ rel: String, _ folder: Bool, Version) -> Bool) {
        var todo = [""], want = attrlist(); let size = 1 << 18, room = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16); defer { room.deallocate() }
        want.bitmapcount = u_short(ATTR_BIT_MAP_COUNT); want.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME | ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME | ATTR_CMN_CHGTIME | ATTR_CMN_FILEID); want.fileattr = attrgroup_t(ATTR_FILE_DATALENGTH)
        while let rel = todo.popLast() {
            let f = open(rel.isEmpty ? root : root + "/" + rel, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY); guard f >= 0 else { continue }; defer { close(f) }
            while case let n = getattrlistbulk(f, &want, room, size, 0), n > 0 {
                var one = room
                for _ in 0..<n {
                    var p = one + 4; one += Int(one.loadUnaligned(as: UInt32.self))
                    func next<T>(_ t: T.Type) -> T { defer { p += MemoryLayout<T>.size }; return p.loadUnaligned(as: t) }
                    let has = next(attribute_set_t.self), at = p, ref = next(attrreference_t.self), kind = next(UInt32.self), written = next(timespec.self), changed = next(timespec.self), node = next(UInt64.self)
                    let name = String(decoding: UnsafeRawBufferPointer(start: at + Int(ref.attr_dataoffset), count: max(0, Int(ref.attr_length) - 1)), as: UTF8.self), path = rel.isEmpty ? name : rel + "/" + name, folder = kind == VDIR.rawValue
                    guard folder || kind == VREG.rawValue || kind == VLNK.rawValue else { continue }
                    guard each(path, folder, Version(node: node, size: has.fileattr & attrgroup_t(ATTR_FILE_DATALENGTH) != 0 ? next(Int64.self) : 0, written: written.whole, changed: changed.whole)) else { return }
                    if folder, into(path) { todo.append(path) }
                }
            }
        }
    }
    /// Files by name, or by a text in them, with the line. Only looks where `p` allows it, on all of the Mac's cores.
    static func search(_ root: String, name: String?, text: String?, _ p: Places, seconds: Double = 30) -> [String] {
        let end = Date.now.addingTimeInterval(seconds), skip: Set = ["node_modules", ".git", "target", ".build", "DerivedData"], like = "*\(name ?? "")*"; var found: [String] = []
        walk(root, into: { !skip.contains(($0 as NSString).lastPathComponent) && p.read(root + "/" + $0) == .free }) { rel, folder, v in
            let last = rel.split(separator: "/").last.map(String.init) ?? rel
            if text == nil ? !(folder && skip.contains(last)) : !folder && v.size < 50_000_000,
               name?.isEmpty != false || fnmatch(like, last, FNM_CASEFOLD) == 0, p.read(root + "/" + rel) == .free,
               !p.hasExclusions || p.read(p.full(root + "/" + rel)) == .free { found.append(root + "/" + rel) }
            return end > .now
        }
        guard let text else { return found.sorted() }
        let files = found, want = Array(text.utf8), out = Box<[String]>(); out.value = []; let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: (files.count + 63) / 64) { block in
            var mine: [String] = []
            for f in files[(block * 64)..<min(files.count, block * 64 + 64)] where end > .now && p.read(f) == .free {
                guard let d = try? contents(f) else { continue }
                d.withUnsafeBytes { b in
                    guard let base = b.baseAddress, memmem(base, b.count, want, want.count) != nil, memchr(base, 0, min(b.count, 32_768)) == nil else { return }
                    var at = 0, line = 1, hits = 0, counted = 0
                    while hits < 5, at < b.count, let e = memmem(base + at, b.count - at, want, want.count) {
                        let i = base.distance(to: UnsafeRawPointer(e)); while counted < i { if b[counted] == 10 { line += 1 }; counted += 1 }
                        var a = i, z = i; while a > 0, b[a - 1] != 10 { a -= 1 }; while z < b.count, b[z] != 10 { z += 1 }
                        mine.append("\(f):\(line):" + String(decoding: b[a..<z], as: UTF8.self)); hits += 1; at = z + 1
                    }
                }
            }
            if !mine.isEmpty { lock.withLock { out.value? += mine } }
        }
        return (out.value ?? []).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
    /// Deletes for good. It's taken out of the way in one step first, so nothing that's swapped in meanwhile goes along.
    static func erase(_ path: String, by store: String) throws {
        let gone = store + "/\(UUID().uuidString).done"; try Keep.makeFolder(for: gone)
        if renameatx_np(AT_FDCWD, path, AT_FDCWD, gone, UInt32(RENAME_NOFOLLOW_ANY)) == 0 { try FileManager.default.removeItem(atPath: gone) } else { guard errno == EXDEV else { throw why(path) }; try FileManager.default.removeItem(atPath: path) }
    }
}
