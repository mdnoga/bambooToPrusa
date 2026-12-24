import Foundation

/// A small, fast XML tokenizer. Models can hold millions of triangles, which makes
/// Foundation's XMLParser too slow. DOCTYPE is refused, so there are no custom entities.
public enum XMLScanner {
    public struct Tag {
        let base: UnsafePointer<UInt8>
        let nameRange: Range<Int>
        let attrRange: Range<Int>

        public var name: String { XMLScanner.string(base, nameRange) }

        public func isNamed(_ s: StaticString) -> Bool {
            nameRange.count == s.utf8CodeUnitCount && memcmp(base + nameRange.lowerBound, s.utf8Start, nameRange.count) == 0
        }

        private func range(_ key: StaticString) -> Range<Int>? {
            var i = attrRange.lowerBound
            let end = attrRange.upperBound
            while i < end {
                while i < end, base[i] <= 32 { i += 1 }
                let k = i
                while i < end, base[i] != 61, base[i] > 32 { i += 1 }
                let kEnd = i
                while i < end, base[i] != 34, base[i] != 39 { i += 1 }
                guard i < end else { return nil }
                let quote = base[i]
                i += 1
                let v = i
                while i < end, base[i] != quote { i += 1 }
                guard i < end else { return nil }
                if kEnd - k == key.utf8CodeUnitCount, memcmp(base + k, key.utf8Start, kEnd - k) == 0 { return v..<i }
                i += 1
            }
            return nil
        }

        public func attr(_ key: StaticString) -> String? { range(key).map { XMLScanner.decode(XMLScanner.string(base, $0)) } }

        public func double(_ key: StaticString) -> Double? {
            guard let r = range(key), !r.isEmpty else { return nil }
            let v = strtod(UnsafeRawPointer(base + r.lowerBound).assumingMemoryBound(to: CChar.self), nil)
            return v.isFinite ? v : nil
        }

        public func int(_ key: StaticString) -> Int? {
            guard let r = range(key), !r.isEmpty else { return nil }
            return Int(XMLScanner.string(base, r))
        }
    }

    public static func scan(_ data: Data, start: (Tag) throws -> Void, end: (String) throws -> Void = { _ in },
                            text: ((String) throws -> Void)? = nil) throws {
        let bad = BridgeError("The model file contains damaged data.")
        // A trailing zero keeps strtod inside the buffer.
        var copy = [UInt8](data)
        let n = copy.count
        copy.append(0)
        try copy.withUnsafeBufferPointer { buf in
            let p = buf.baseAddress!
            var i = 0
            while i < n {
                if p[i] != 60 {
                    let from = i
                    while i < n, p[i] != 60 { i += 1 }
                    if let text { try text(decode(string(p, from..<i))) }
                    continue
                }
                func has(_ s: StaticString) -> Bool { i + s.utf8CodeUnitCount <= n && memcmp(p + i, s.utf8Start, s.utf8CodeUnitCount) == 0 }
                func skip(past s: StaticString) throws {
                    while i < n, !has(s) { i += 1 }
                    guard i < n else { throw bad }
                    i += s.utf8CodeUnitCount
                }
                if has("<!--") { try skip(past: "-->"); continue }
                if has("<?") { try skip(past: "?>"); continue }
                if has("<![CDATA[") {
                    let from = i + 9
                    try skip(past: "]]>")
                    if let text { try text(string(p, from..<(i - 3))) }
                    continue
                }
                if has("<!") { throw BridgeError("The model file contains unsupported XML, so it was not opened.") }
                let closing = i + 1 < n && p[i + 1] == 47
                i += closing ? 2 : 1
                let nameStart = i
                while i < n, p[i] > 32, p[i] != 62, p[i] != 47 { i += 1 }
                let nameEnd = i
                var quote: UInt8 = 0
                while i < n {
                    if quote != 0 { if p[i] == quote { quote = 0 } }
                    else if p[i] == 34 || p[i] == 39 { quote = p[i] }
                    else if p[i] == 62 { break }
                    i += 1
                }
                guard i < n, nameEnd > nameStart else { throw bad }
                if closing {
                    try end(string(p, nameStart..<nameEnd))
                } else {
                    let selfClosing = p[i - 1] == 47
                    try start(Tag(base: p, nameRange: nameStart..<nameEnd, attrRange: nameEnd..<max(nameEnd, selfClosing ? i - 1 : i)))
                    if selfClosing { try end(string(p, nameStart..<nameEnd)) }
                }
                i += 1
            }
        }
    }

    static func string(_ p: UnsafePointer<UInt8>, _ r: Range<Int>) -> String {
        String(decoding: UnsafeBufferPointer(start: p + r.lowerBound, count: r.count), as: UTF8.self)
    }

    static func decode(_ s: String) -> String {
        guard s.utf8.contains(38) else { return s }
        var out = "", rest = Substring(s)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            rest = rest[amp...]
            guard let semi = rest.firstIndex(of: ";") else { break }
            let name = rest[rest.index(after: amp)..<semi]
            switch name {
            case "lt": out += "<"
            case "gt": out += ">"
            case "amp": out += "&"
            case "quot": out += "\""
            case "apos": out += "'"
            default:
                let code = name.hasPrefix("#x") ? UInt32(name.dropFirst(2), radix: 16) : name.hasPrefix("#") ? UInt32(name.dropFirst()) : nil
                if let code, let u = Unicode.Scalar(code) { out.unicodeScalars.append(u) } else { out += rest[...semi] }
            }
            rest = rest[rest.index(after: semi)...]
        }
        return out + rest
    }

    static func escape(_ s: String) -> String {
        var out = ""
        for c in s.unicodeScalars {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "\n", "\r", "\t": out += " "
            default: if c.value >= 32 { out.unicodeScalars.append(c) }
            }
        }
        return out
    }
}
