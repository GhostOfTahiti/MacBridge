import Foundation
import Testing
import zlib
@testable import Bridge

struct WorkbookTests {
    private let rows = """
    <row r="1"><c r="A1" t="s"><v>0</v></c><c r="C1" t="inlineStr"><is><t>Cash &amp; credit</t></is></c></row>
    <row r="9"><c r="AA9"><f>1+2</f><v>42</v></c><c r="AB9"><f>1/0</f></c><c r="AC9" t="b"><v>0</v></c></row>
    """

    @Test func readsStoredAndCompressedSheets() throws {
        for compressed in [false, true] {
            let result = try Workbook.table(book(rows, prefix: #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#, compressed: compressed))
            #expect(result == """
            Sheet: "Budget"
            A1="Total"\tC1="Cash & credit"
            AA9=[cached] "42"\tAB9=[formula, no cached value]\tAC9="FALSE"
            """)
        }
    }

    @Test func onlyTheRequestedRowsAreReadAndTheBookIsNeverReplaced() async throws {
        let w = try await World(), path = w.project + "/Test.XLSX", file = URL(fileURLWithPath: path)
        let original = book(rows, compressed: true)
        try original.write(to: file)
        let line = try await w.call("read", ["paths": [.string(path)], "from": 3, "lines": 1])
        #expect(line.contains("AA9=[cached]") && !line.contains("Total"))
        await #expect(throws: Refusal.self) { try await w.call("write", ["path": .string(path), "text": "replacement"]) }
        await #expect(throws: Refusal.self) { try await w.call("edit", ["path": .string(path), "old": "Total", "new": "Subtotal"]) }
        #expect(try Data(contentsOf: file) == original)
    }

    @Test func rejectsBadParts() {
        let valid = book(rows)
        var corrupt = valid
        corrupt[50] ^= 1
        var mismatch = valid
        mismatch[22] ^= 1
        for bad in [Data(), Data(valid.dropLast()), corrupt, mismatch, book("<row>"),
                    book(rows, prefix: #"<?xml version="1.0" encoding="UTF-7"?>"#),
                    book(#"<row r="1"><c r="A1" t="s"><v>5</v></c></row>"#),
                    book(#"<row r="1"><c r="XFE1"/></row>"#),
                    book(rows, target: "https://example.invalid/a.xml"),
                    book(rows, prefix: #"<!DOCTYPE worksheet [<!ENTITY x SYSTEM "file:///never">]>"#)] {
            #expect(throws: Refusal.self) { try Workbook.table(bad) }
        }
    }

    @Test func rejectsExcessiveExpansionAndDepth() {
        for bad in [Data(count: 16_000_001), book(String(repeating: " ", count: 8_000_001), compressed: true),
                    book(String(repeating: "<a>", count: 70) + String(repeating: "</a>", count: 70)),
                    book((1...50_001).map { "<row r=\"\($0)\"/>" }.joined())] {
            #expect(throws: Refusal.self) { try Workbook.table(bad) }
        }
    }

    // Build the ZIP entirely in memory so every malformed XML case has a valid checksum.
    private func book(_ rows: String, target: String = "/xl/worksheets/sheet2.xml", prefix: String = "", compressed: Bool = false) -> Data {
        let files = [
            ("xl/workbook.xml", #"<workbook xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Budget" r:id="rId3"/></sheets></workbook>"#),
            ("xl/_rels/workbook.xml.rels", #"<Relationships><Relationship Id="rId3" Target="\#(target)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet"/></Relationships>"#),
            ("xl/sharedStrings.xml", "<sst><si><r><t>To</t></r><r><t>tal</t></r></si></sst>"),
            ("xl/worksheets/sheet2.xml", prefix + "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>\(rows)</sheetData></worksheet>")
        ]
        func word(_ n: Int) -> Data { withUnsafeBytes(of: UInt16(n).littleEndian) { Data($0) } }
        func long(_ n: Int) -> Data { withUnsafeBytes(of: UInt32(n).littleEndian) { Data($0) } }
        var zip = Data(), directory = Data()
        for (name, xml) in files {
            let source = Array(xml.utf8), filename = Data(name.utf8)
            var body = Data(source)
            if compressed {
                var size = compressBound(UInt(source.count))
                var buffer = [UInt8](repeating: 0, count: Int(size))
                let status = compress(&buffer, &size, source, UInt(source.count))
                #expect(status == Z_OK)
                body = Data(buffer[2..<Int(size)-4]) // Strip zlib wrapper for raw DEFLATE.
            }
            var header = word(20) + word(0) + word(compressed ? 8 : 0) + long(0)
            header += long(Int(crc32(0, source, UInt32(source.count)))) + long(body.count) + long(source.count)
            header += word(filename.count) + word(0)
            directory += long(0x02014b50) + word(20) + header + Data(count: 10) + long(zip.count) + filename
            zip += long(0x04034b50) + header + filename + body
        }
        var end = long(0x06054b50) + long(0) + word(files.count) + word(files.count)
        end += long(directory.count) + long(zip.count) + word(0)
        return zip + directory + end
    }
}
