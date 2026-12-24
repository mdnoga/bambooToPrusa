import Foundation
import zlib

/// Minimal in-memory ZIP reader (stored + deflate, ZIP64 aware). Nothing is written to disk.
public final class ZipReader {
    struct Entry { let method: Int, packed: Int, size: Int, crc: UInt32, offset: Int }
    private let bytes: [UInt8]
    private var entries: [String: Entry] = [:]
    private var budget: Int
    public private(set) var names: [String] = []

    public init(data: Data, maxUnpacked: Int = 4 << 30) throws {
        bytes = [UInt8](data)
        budget = maxUnpacked
        let bad = BridgeError("The downloaded file isn't a valid 3MF. MakerWorld may have returned an error or sign-in page instead.")
        guard bytes.count >= 22, bytes[0] == 0x50, bytes[1] == 0x4B else { throw bad }
        // End of central directory: search back through the possible comment.
        var end = bytes.count - 22
        let floor = max(0, end - 65_535)
        while end >= floor, u32(end) != 0x0605_4b50 { end -= 1 }
        guard end >= floor else { throw bad }
        var count = u16(end + 10), pos = u32(end + 16)
        if count == 0xFFFF || pos == 0xFFFF_FFFF, end >= 20, u32(end - 20) == 0x0706_4b50 {
            let z = u64(end - 12)
            guard z >= 0, z <= bytes.count - 56, u32(z) == 0x0606_4b50 else { throw bad }
            count = u64(z + 32); pos = u64(z + 48)
        }
        guard count >= 0, count <= 100_000 else { throw bad }
        for _ in 0..<count {
            guard pos >= 0, pos <= bytes.count - 46, u32(pos) == 0x0201_4b50 else { throw bad }
            let nameLen = u16(pos + 28), extraLen = u16(pos + 30), commentLen = u16(pos + 32)
            guard pos + 46 + nameLen + extraLen + commentLen <= bytes.count else { throw bad }
            let name = String(decoding: bytes[(pos + 46)..<(pos + 46 + nameLen)], as: UTF8.self)
            var packed = u32(pos + 20), size = u32(pos + 24), offset = u32(pos + 42)
            var x = pos + 46 + nameLen
            let xEnd = x + extraLen
            while x + 4 <= xEnd {
                let id = u16(x), len = u16(x + 2)
                guard x + 4 + len <= xEnd else { break }
                if id == 1 {
                    var p = x + 4
                    func next() -> Int? { guard p + 8 <= x + 4 + len else { return nil }; defer { p += 8 }; return u64(p) }
                    if size == 0xFFFF_FFFF { size = next() ?? size }
                    if packed == 0xFFFF_FFFF { packed = next() ?? packed }
                    if offset == 0xFFFF_FFFF { offset = next() ?? offset }
                }
                x += 4 + len
            }
            let key = Self.normalize(name)
            if entries[key] == nil { names.append(key) }
            entries[key] = Entry(method: u16(pos + 10), packed: packed, size: size, crc: UInt32(u32(pos + 16)), offset: offset)
            pos = xEnd + commentLen
        }
    }

    static func normalize(_ name: String) -> String {
        let n = name.replacingOccurrences(of: "\\", with: "/")
        return n.hasPrefix("/") ? String(n.dropFirst()) : n
    }

    public func read(_ name: String) throws -> Data? {
        guard let e = entries[Self.normalize(name)] else { return nil }
        let bad = BridgeError("The downloaded file is damaged (\(name)). Try again.")
        guard e.offset >= 0, e.offset <= bytes.count - 30, u32(e.offset) == 0x0403_4b50 else { throw bad }
        let start = e.offset + 30 + u16(e.offset + 26) + u16(e.offset + 28)
        guard e.packed >= 0, e.size >= 0, start <= bytes.count, e.packed <= bytes.count - start else { throw bad }
        guard e.size <= budget else { throw BridgeError("This model unpacks to an unreasonable size, so it was not opened.") }
        budget -= e.size
        if e.size == 0 { return Data() }
        var out = Data(count: e.size)
        let ok: Bool = out.withUnsafeMutableBytes { dst in
            bytes.withUnsafeBufferPointer { src in
                if e.method == 0 {
                    guard e.packed == e.size else { return false }
                    dst.baseAddress!.copyMemory(from: src.baseAddress! + start, byteCount: e.size)
                    return true
                }
                guard e.method == 8, e.size <= Int(UInt32.max), e.packed <= Int(UInt32.max) else { return false }
                var s = z_stream()
                guard inflateInit2_(&s, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return false }
                defer { inflateEnd(&s) }
                s.next_in = UnsafeMutablePointer(mutating: src.baseAddress! + start)
                s.avail_in = UInt32(e.packed)
                s.next_out = dst.bindMemory(to: UInt8.self).baseAddress!
                s.avail_out = UInt32(e.size)
                return inflate(&s, Z_FINISH) == Z_STREAM_END && s.avail_out == 0
            }
        }
        guard ok, crcOf(out) == e.crc else { throw bad }
        return out
    }

    private func u16(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
    private func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
    private func u64(_ i: Int) -> Int { Int(truncatingIfNeeded: UInt64(u32(i)) | UInt64(u32(i + 4)) << 32) }
}

func crcOf(_ data: Data) -> UInt32 {
    data.withUnsafeBytes { p in
        UInt32(crc32_z(0, p.bindMemory(to: UInt8.self).baseAddress, p.count))
    }
}

public final class ZipWriter {
    private var out = Data(), directory = Data(), count = 0
    public init() {}

    public func add(name: String, data: Data) throws {
        guard data.count < Int(UInt32.max), out.count < Int(UInt32.max) else { throw BridgeError("This model is too large to convert.") }
        var s = z_stream()
        guard deflateInit2_(&s, 5, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw BridgeError("Could not compress the converted file.")
        }
        defer { deflateEnd(&s) }
        var packed = Data(count: Int(deflateBound(&s, UInt(data.count))) + 16)
        let room = packed.count
        let status: Int32 = packed.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                s.next_in = UnsafeMutablePointer(mutating: src.bindMemory(to: UInt8.self).baseAddress)
                s.avail_in = UInt32(data.count)
                s.next_out = dst.bindMemory(to: UInt8.self).baseAddress
                s.avail_out = UInt32(room)
                return deflate(&s, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END else { throw BridgeError("Could not compress the converted file.") }
        packed.count = Int(s.total_out)
        let nameBytes = Data(name.utf8), offset = out.count
        var common = Data()
        common.le16(20); common.le16(0x0800); common.le16(8); common.le16(0); common.le16(0x21)
        common.le32(Int(crcOf(data))); common.le32(packed.count); common.le32(data.count)
        common.le16(nameBytes.count); common.le16(0)
        out.le32(0x0403_4b50); out.append(common); out.append(nameBytes); out.append(packed)
        directory.le32(0x0201_4b50); directory.le16(20); directory.append(common)
        directory.le16(0); directory.le16(0); directory.le16(0); directory.le32(0); directory.le32(offset)
        directory.append(nameBytes)
        count += 1
    }

    public func finish() -> Data {
        var result = out
        result.append(directory)
        result.le32(0x0605_4b50); result.le16(0); result.le16(0); result.le16(count); result.le16(count)
        result.le32(directory.count); result.le32(out.count); result.le16(0)
        return result
    }
}

private extension Data {
    mutating func le16(_ v: Int) { append(UInt8(v & 255)); append(UInt8(v >> 8 & 255)) }
    mutating func le32(_ v: Int) { le16(v & 0xFFFF); le16(v >> 16 & 0xFFFF) }
}
