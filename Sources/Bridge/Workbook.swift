import Foundation
import zlib

enum Workbook {
    private static let invalid = Refusal("That workbook is damaged, too large, or uses a format I can't read.")

    static func table(_ data: Data) throws -> String {
        let parts = try unpack(data)
        let reader = Reader()
        try reader.read(parts["xl/workbook.xml"], root: "workbook")
        try reader.read(parts["xl/_rels/workbook.xml.rels"], root: "Relationships")
        if let strings = parts["xl/sharedStrings.xml"] { try reader.read(strings, root: "sst") }
        guard !reader.sheets.isEmpty else { throw invalid }
        var seen = Set<String>()
        for (name, id) in reader.sheets {
            guard let path = reader.paths[id], seen.insert(path).inserted else { throw invalid }
            try reader.append("Sheet: \(name.debugDescription)\n")
            try reader.read(parts[path], root: "worksheet")
        }
        return String(reader.output.dropLast())
    }

    // Classic, single-disk ZIP only. Names are dictionary keys, never filesystem paths.
    private static func unpack(_ data: Data) throws -> [String: Data] {
        guard (22...16_000_000).contains(data.count) else { throw invalid }
        let bytes = [UInt8](data), end = bytes.count - 22
        func word(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
        func long(_ i: Int) -> Int { word(i) | word(i + 2) << 16 }
        let count = word(end + 10)
        var p = long(end + 16), total = 0, parts = [String: Data](), names = Set<String>()
        guard long(end) == 0x06054b50, long(end + 4) == 0, word(end + 8) == count,
              count <= 512, p + long(end + 12) == end, word(end + 20) == 0 else { throw invalid }
        let directory = p
        for _ in 0..<count {
            guard p + 46 <= end, long(p) == 0x02014b50 else { throw invalid }
            let flags = word(p + 8), method = word(p + 10), crc = long(p + 16)
            let packed = long(p + 20), size = long(p + 24), n = word(p + 28), local = long(p + 42)
            let start = p + 46
            p = start + n + word(p + 30) + word(p + 32)
            total += size
            guard p <= end, n <= 512, total <= 32_000_000, word(start - 12) == 0,
                  flags & ~0x80e == 0, method == 0 || method == 8,
                  local + 30 <= directory, long(local) == 0x04034b50, word(local + 6) == flags,
                  word(local + 8) == method, word(local + 26) == n else { throw invalid }
            if flags & 8 == 0 {
                guard long(local + 14) == crc, long(local + 18) == packed, long(local + 22) == size else { throw invalid }
            }
            let body = local + 30 + n + word(local + 28)
            guard body + packed <= directory, bytes[start..<start+n].elementsEqual(bytes[local+30..<local+30+n]),
                  let name = String(bytes: bytes[start..<start+n], encoding: .utf8), names.insert(name).inserted,
                  !name.hasPrefix("/"), !name.contains(".."), !name.contains("\\") else { throw invalid }
            guard ["xl/workbook.xml", "xl/_rels/workbook.xml.rels", "xl/sharedStrings.xml"].contains(name)
                    || name.hasPrefix("xl/worksheets/") && name.hasSuffix(".xml") else { continue }
            guard size > 0, size <= 8_000_000 else { throw invalid }
            var xml = Data(count: size + 1)
            try bytes.withUnsafeBufferPointer { source in
                try xml.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
                    let input = source.baseAddress! + body, output = buffer.bindMemory(to: UInt8.self).baseAddress!
                    if method == 0 {
                        guard packed == size else { throw invalid }
                        output.update(from: input, count: size)
                    } else {
                        var stream = z_stream()
                        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw invalid }
                        defer { inflateEnd(&stream) }
                        stream.next_in = UnsafeMutablePointer(mutating: input)
                        stream.avail_in = UInt32(packed)
                        stream.next_out = output
                        stream.avail_out = UInt32(size + 1)
                        guard inflate(&stream, Z_FINISH) == Z_STREAM_END, stream.avail_in == 0, stream.total_out == size else { throw invalid }
                    }
                    guard crc32(0, output, UInt32(size)) == crc else { throw invalid }
                }
            }
            xml.removeLast()
            parts[name] = xml
        }
        guard p == end else { throw invalid }
        return parts
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var sheets = [(String, String)](), paths = [String: String](), strings = [String]()
        var output = ""
        private var path = "", root = "", value = "", address = "", type = ""
        private var formula = false, failed = false, sawRoot = false, sawData = false
        private var rows = 0, cells = 0, depth = 0, row = 0, column = 0

        func append(_ text: String) throws {
            guard output.utf8.count + text.utf8.count <= 4_000_000 else { throw invalid }
            output += text
        }

        func read(_ data: Data?, root: String) throws {
            // Reject DTDs before parsing, including attempts to switch encodings.
            guard let data, !data.contains(0), String(data: data, encoding: .utf8) != nil,
                  data.range(of: Data("<!".utf8)) == nil else { throw invalid }
            let bytes = data.dropFirst(data.starts(with: [0xef, 0xbb, 0xbf]) ? 3 : 0)
            if bytes.starts(with: "<?xml".utf8) {
                guard let end = bytes.prefix(256).firstIndex(of: 62) else { throw invalid }
                let declaration = String(decoding: bytes[..<end], as: UTF8.self).lowercased()
                guard !declaration.contains("encoding") ||
                      declaration.contains(/encoding\s*=\s*("utf-8"|'utf-8')/) else { throw invalid }
            }
            let parser = XMLParser(data: data)
            parser.delegate = self
            parser.shouldResolveExternalEntities = false
            parser.externalEntityResolvingPolicy = .never
            self.root = root
            sawRoot = false
            sawData = false
            row = 0
            guard parser.parse(), parser.parserError == nil, !failed, sawRoot, path.isEmpty,
                  root != "worksheet" || sawData else { throw invalid }
        }

        func parser(_ parser: XMLParser, didStartElement tag: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
            depth += 1
            guard depth <= 64, tag.utf8.count <= 256, depth > 1 || tag == root else { return stop(parser) }
            sawRoot = true
            path += "/" + tag
            switch path {
            case "/workbook/sheets/sheet":
                guard sheets.count < 128, let name = a["name"], let id = a["r:id"] else { return stop(parser) }
                sheets.append((name, id))
            case "/Relationships/Relationship":
                guard let id = a["Id"], let target = a["Target"], a["TargetMode"] ?? "Internal" == "Internal",
                      paths[id] == nil else { return stop(parser) }
                if a["Type"]?.hasSuffix("/worksheet") == true {
                    let part = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
                    guard part.hasPrefix("xl/worksheets/"), part.hasSuffix(".xml") else { return stop(parser) }
                    paths[id] = part
                }
            case "/sst/si":
                guard strings.count < 100_000 else { return stop(parser) }
                value = ""
            case "/worksheet/sheetData":
                guard !sawData else { return stop(parser) }
                sawData = true
            case "/worksheet/sheetData/row":
                rows += 1
                guard rows <= 50_000, let number = Int(a["r"] ?? ""), number > row, number <= 1_048_576 else { return stop(parser) }
                row = number
                column = 0
            case "/worksheet/sheetData/row/c":
                cells += 1
                address = a["r"] ?? ""
                let letters = address.utf8.prefix { (65...90).contains($0) }
                guard cells <= 150_000, (1...3).contains(letters.count), address.dropFirst(letters.count) == String(row) else { return stop(parser) }
                let index = letters.reduce(0) { $0 * 26 + Int($1) - 64 }
                guard index > column, index <= 16384 else { return stop(parser) }
                column = index
                type = a["t"] ?? "n"
                value = ""
                formula = false
            case "/worksheet/sheetData/row/c/f": formula = true
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters text: String) {
            switch path {
            case "/sst/si/t", "/sst/si/r/t", "/worksheet/sheetData/row/c/v",
                 "/worksheet/sheetData/row/c/is/t", "/worksheet/sheetData/row/c/is/r/t":
                value += text
                if value.utf8.count > 131_072 { stop(parser) }
            default: break
            }
        }

        func parser(_ parser: XMLParser, didEndElement tag: String, namespaceURI: String?, qualifiedName: String?) {
            guard !failed else { return }
            do {
                switch path {
                case "/sst/si": strings.append(value)
                case "/worksheet/sheetData/row/c": try cell()
                case "/worksheet/sheetData/row": if output.last == "\t" { output.removeLast(); try append("\n") }
                default: break
                }
            } catch { return stop(parser) }
            path.removeLast(tag.count + 1)
            depth -= 1
        }

        private func cell() throws {
            if value.isEmpty {
                if formula { try append("\(address)=[formula, no cached value]\t") }
                return
            }
            switch type {
            case "s":
                guard let i = Int(value), strings.indices.contains(i) else { throw invalid }
                value = strings[i]
            case "b":
                guard value == "0" || value == "1" else { throw invalid }
                value = value == "1" ? "TRUE" : "FALSE"
            case "n": guard Double(value)?.isFinite == true else { throw invalid }
            case "inlineStr", "str", "d", "e": break
            default: throw invalid
            }
            try append("\(address)=\(formula ? "[cached] " : "")\(value.debugDescription)\t")
        }

        private func stop(_ parser: XMLParser) {
            failed = true
            parser.abortParsing()
        }
    }
}
