import Foundation

/// The few JSON shapes that agents and MacBridge send each other. It reads and writes them itself: Apple's reader tries every type for every value.
public enum JSON: Sendable, Equatable, ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    case null, bool(Bool), number(Double), string(String), array([JSON]), object([String: JSON])

    public init(stringLiteral v: String) { self = .string(v) }
    public init(booleanLiteral v: Bool) { self = .bool(v) }
    public init(integerLiteral v: Int) { self = .number(Double(v)) }
    public init(arrayLiteral v: JSON...) { self = .array(v) }
    public init(dictionaryLiteral v: (String, JSON)...) { self = .object(Dictionary(v) { $1 }) }

    public subscript(key: String) -> JSON { if case .object(let o) = self { o[key] ?? .null } else { .null } }
    public var string: String? { if case .string(let v) = self { v } else { nil } }
    public var bool: Bool? { if case .bool(let v) = self { v } else { nil } }
    public var number: Double? { if case .number(let v) = self { v } else { nil } }
    public var int: Int? { number.flatMap { Int(exactly: $0.rounded()) } }
    public var array: [JSON] { if case .array(let v) = self { v } else { [] } }
    /// A list of strings, or one string on its own.
    public var strings: [String] { if let s = string { [s] } else { array.compactMap(\.string) } }
    /// A zero inside a text ends it early for macOS, so what runs would be shorter than what was read.
    var hasZero: Bool { switch self { case .string(let v): v.utf8.contains(0); case .array(let v): v.contains(where: \.hasZero); case .object(let v): v.values.contains(where: \.hasZero); default: false } }

    // MARK: Reading

    public static func parse(_ data: Data) -> JSON? {
        data.withUnsafeBytes { b in
            guard let p = b.bindMemory(to: UInt8.self).baseAddress else { return nil }
            var r = Reader(p: p, n: b.count); guard let v = r.value(0) else { return nil }
            r.space(); return r.i == r.n ? v : nil
        }
    }
    private struct Reader {
        let p: UnsafePointer<UInt8>, n: Int; var i = 0
        mutating func space() { while i < n, p[i] == 32 || p[i] == 10 || p[i] == 13 || p[i] == 9 { i += 1 } }
        mutating func eat(_ c: Character) -> Bool { space(); guard i < n, p[i] == c.asciiValue else { return false }; i += 1; return true }
        mutating func word(_ w: StaticString, _ v: JSON) -> JSON? { let k = w.utf8CodeUnitCount; guard i + k <= n, memcmp(p + i, w.utf8Start, k) == 0 else { return nil }; i += k; return v }
        mutating func value(_ deep: Int) -> JSON? {
            space(); guard i < n, deep < 500 else { return nil }
            switch p[i] {
            case UInt8(ascii: "\""): return text().map(JSON.string)
            case UInt8(ascii: "{"):
                i += 1; var o: [String: JSON] = [:]; if eat("}") { return .object(o) }
                repeat { space(); guard i < n, p[i] == UInt8(ascii: "\""), let k = text(), eat(":"), let v = value(deep + 1) else { return nil }; o[k] = v } while eat(",")
                return eat("}") ? .object(o) : nil
            case UInt8(ascii: "["):
                i += 1; var a: [JSON] = []; if eat("]") { return .array(a) }
                repeat { guard let v = value(deep + 1) else { return nil }; a.append(v) } while eat(",")
                return eat("]") ? .array(a) : nil
            case UInt8(ascii: "t"): return word("true", .bool(true))
            case UInt8(ascii: "f"): return word("false", .bool(false))
            case UInt8(ascii: "n"): return word("null", .null)
            default: return number()
            }
        }
        mutating func number() -> JSON? {
            let from = i; var small = 0.0
            func digit() -> Bool { i < n && p[i] >= 48 && p[i] <= 57 }
            if p[i] == UInt8(ascii: "-") { i += 1 }
            guard digit() else { return nil }; let first = i
            while digit() { small = small * 10 + Double(p[i] - 48); i += 1 }
            guard p[first] != 48 || i == first + 1 else { return nil }
            let whole = i
            if i < n, p[i] == UInt8(ascii: ".") { i += 1; guard digit() else { return nil }; while digit() { i += 1 } }
            let end = i
            if i < n, p[i] | 32 == UInt8(ascii: "e") { i += 1; if i < n, p[i] == UInt8(ascii: "+") || p[i] == UInt8(ascii: "-") { i += 1 }; guard digit() else { return nil }; while digit() { i += 1 } }
            if i == whole, whole - first < 16 { return .number(first > from ? -small : small) }
            guard let v = Double(String(decoding: UnsafeBufferPointer(start: p + from, count: i - from), as: UTF8.self)), v.isFinite else { return nil }
            return v.isNormal || !(first..<end).contains { p[$0] > 48 } ? .number(v) : nil      // too small to be told from nothing: refused, as Apple does
        }
        mutating func text() -> String? {
            i += 1; let first = i; i = JSON.plain(p, i, n)
            guard i < n, p[i] >= 32 else { return nil }
            if p[i] == UInt8(ascii: "\"") { i += 1; return String(validating: UnsafeBufferPointer(start: p + first, count: i - 1 - first), as: UTF8.self) }
            let out = Bytes(i - first + 256); out.add(p + first, i - first)
            while i < n, p[i] >= 32 {
                let c = p[i]; i += 1
                if c == UInt8(ascii: "\"") { return String(validating: UnsafeBufferPointer(start: out.p, count: out.n), as: UTF8.self) }
                guard c == UInt8(ascii: "\\"), i < n else { return nil }
                let e = p[i]; i += 1
                switch e {
                case UInt8(ascii: "n"): out.add(10)
                case UInt8(ascii: "t"): out.add(9)
                case UInt8(ascii: "r"): out.add(13)
                case UInt8(ascii: "b"): out.add(8)
                case UInt8(ascii: "f"): out.add(12)
                case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): out.add(e)
                case UInt8(ascii: "u"):
                    guard var v = hex() else { return nil }
                    if v >> 10 == 0x36, i + 1 < n, p[i] == UInt8(ascii: "\\"), p[i + 1] == UInt8(ascii: "u") { let back = i; i += 2; if let low = hex(), low >> 10 == 0x37 { v = 0x10000 + (v & 0x3FF) << 10 + low & 0x3FF } else { i = back } }
                    for b in UTF8.encode(Unicode.Scalar(v) ?? "\u{FFFD}")! { out.add(b) }      // half a character stands for nothing
                default: return nil
                }
                let on = i; i = JSON.plain(p, i, n); out.add(p + on, i - on)
            }
            return nil
        }
        mutating func hex() -> UInt32? {
            guard i + 4 <= n else { return nil }; var v: UInt32 = 0
            for _ in 0..<4 { guard let h = Character(Unicode.Scalar(p[i])).hexDigitValue, p[i] < 128 else { return nil }; v = v << 4 | UInt32(h); i += 1 }
            return v
        }
    }
    /// The next place that isn't plain text: a quote, a backslash or a control character. Eight letters at a time: the lowest bit that's set belongs to the first of them.
    @inline(__always) private static func plain(_ p: UnsafePointer<UInt8>, _ from: Int, _ n: Int) -> Int {
        let ones: UInt64 = 0x0101_0101_0101_0101; var i = from
        while i + 8 <= n {
            let v = UnsafeRawPointer(p + i).loadUnaligned(as: UInt64.self).littleEndian, q = v ^ (ones &* 34), b = v ^ (ones &* 92)
            let hit = ((q &- ones) & ~q | (b &- ones) & ~b | (v &- ones &* 32) & ~v) & (ones &* 128)
            if hit != 0 { return i + hit.trailingZeroBitCount / 8 }; i += 8
        }
        while i < n, p[i] != 34, p[i] != 92, p[i] >= 32 { i += 1 }
        return i
    }
    /// Bytes that grow. Adding to an array looks at everything twice.
    private final class Bytes {
        private(set) var p: UnsafeMutablePointer<UInt8>, n = 0; private var room: Int
        init(_ first: Int) { room = first; p = .allocate(capacity: first) }
        deinit { p.deallocate() }
        private func grow(_ k: Int) { room = max(room * 2, n + k); let q = UnsafeMutablePointer<UInt8>.allocate(capacity: room); memcpy(q, p, n); p.deallocate(); p = q }
        @inline(__always) func add(_ b: UInt8) { if n == room { grow(1) }; p[n] = b; n += 1 }
        @inline(__always) func add(_ q: UnsafePointer<UInt8>, _ k: Int) { if n + k > room { grow(k) }; memcpy(p + n, q, k); n += k }
        func add(_ s: StaticString) { add(s.utf8Start, s.utf8CodeUnitCount) }
        func add(_ s: String) { var s = s; s.withUTF8 { b in if let q = b.baseAddress { add(q, b.count) } } }
    }

    // MARK: Writing

    /// On one line, always in the same order.
    public var line: Data { let o = Bytes(256); write(o); return Data(bytes: o.p, count: o.n) }
    private func write(_ o: Bytes) {
        switch self {
        case .null: o.add("null" as StaticString)
        case .bool(let v): o.add(v ? "true" : "false" as StaticString)
        case .number(let v): o.add(Int(exactly: v).map(String.init) ?? (v.isFinite ? "\(v)" : "null"))
        case .string(let v): JSON.write(v, o)
        case .array(let a): var next = false; o.add(91); for v in a { if next { o.add(44) }; next = true; v.write(o) }; o.add(93)
        case .object(let d): var next = false; o.add(123); for (k, v) in d.sorted(by: { $0.key < $1.key }) { if next { o.add(44) }; next = true; JSON.write(k, o); o.add(58); v.write(o) }; o.add(125)
        }
    }
    private static func write(_ s: String, _ o: Bytes) {
        var s = s; o.add(34)
        s.withUTF8 { b in
            guard let p = b.baseAddress else { return }; var i = 0
            while i < b.count {
                let end = plain(p, i, b.count); o.add(p + i, end - i); i = end + 1
                guard end < b.count else { break }; let c = p[end]
                switch c { case 34, 92: o.add(92); o.add(c); case 10: o.add(92); o.add(110); case 9: o.add(92); o.add(116); case 13: o.add(92); o.add(114); default: o.add("\\u00" as StaticString); for h in [c >> 4, c & 15] { o.add(h < 10 ? 48 + h : 87 + h) } }
            }
        }
        o.add(34)
    }
}
