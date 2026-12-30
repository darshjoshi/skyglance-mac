import Compression
import Foundation

/// Just enough gzip to open what the building tiles are packed in.
enum Gzip {
    static func isGzip(_ data: Data) -> Bool {
        data.count > 18 && data[data.startIndex] == 0x1f && data[data.startIndex + 1] == 0x8b
    }

    /// The contents of a gzip file, or nil if it is not one or is damaged.
    static func inflate(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count > 18, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[2] == 8 else { return nil }
        let flags = bytes[3]
        var start = 10
        if flags & 0x04 != 0 {                       // extra field
            guard start + 2 <= bytes.count else { return nil }
            start += 2 + Int(bytes[start]) + Int(bytes[start + 1]) << 8
        }
        for bit in [UInt8(0x08), 0x10] where flags & bit != 0 {   // name, then comment
            while start < bytes.count, bytes[start] != 0 { start += 1 }
            start += 1
        }
        if flags & 0x02 != 0 { start += 2 }          // header checksum
        let end = bytes.count - 8
        guard start < end else { return nil }
        // The last four bytes are the size of what comes out, which saves guessing.
        let size = Int(bytes[end + 4]) | Int(bytes[end + 5]) << 8
            | Int(bytes[end + 6]) << 16 | Int(bytes[end + 7]) << 24
        guard size > 0, size < 256 << 20 else { return nil }
        var output = [UInt8](repeating: 0, count: size)
        let written = bytes[start..<end].withUnsafeBufferPointer { source in
            compression_decode_buffer(&output, size, source.baseAddress!, source.count, nil, COMPRESSION_ZLIB)
        }
        return written == size ? Data(output) : nil
    }
}

/// Reads the variable-length numbers that both the tile index and the tiles use.
struct ByteReader {
    let bytes: [UInt8]
    var position = 0

    init(_ data: Data) { bytes = [UInt8](data) }
    init(_ bytes: ArraySlice<UInt8>) { self.bytes = Array(bytes) }

    var isAtEnd: Bool { position >= bytes.count }

    mutating func varint() -> UInt64? {
        var value: UInt64 = 0, shift: UInt64 = 0
        while position < bytes.count, shift < 64 {
            let byte = bytes[position]
            position += 1
            value |= UInt64(byte & 0x7f) << shift
            if byte < 0x80 { return value }
            shift += 7
        }
        return nil
    }

    mutating func take(_ count: Int) -> ArraySlice<UInt8>? {
        guard count >= 0, position + count <= bytes.count else { return nil }
        defer { position += count }
        return bytes[position..<position + count]
    }
}
