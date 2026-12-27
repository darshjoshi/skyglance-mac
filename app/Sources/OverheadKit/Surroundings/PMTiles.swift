import Foundation

/// One line of a PMTiles index: where a tile, or a further page of the index, is.
struct PMTilesEntry: Equatable {
    let tileID: UInt64
    /// How many tiles in a row share this data. Zero means the entry points at
    /// another page of the index instead of at a tile.
    let runLength: UInt64
    let length: UInt64
    let offset: UInt64
}

/// The fixed first 127 bytes of a PMTiles file, version 3.
struct PMTilesHeader: Equatable {
    let rootOffset, rootLength, leafOffset, dataOffset: UInt64
    let maxZoom: Int

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 127, Array(bytes[0..<7]) == Array("PMTiles".utf8), bytes[7] == 3 else { return nil }
        func number(_ at: Int) -> UInt64 {
            (0..<8).reduce(UInt64(0)) { $0 | UInt64(bytes[at + $1]) << UInt64(8 * $1) }
        }
        rootOffset = number(8); rootLength = number(16)
        leafOffset = number(40); dataOffset = number(56)
        // 2 is gzip, for the index and for the tiles. Nothing else is published this way.
        guard bytes[97] == 2, bytes[98] == 2 else { return nil }
        maxZoom = Int(bytes[101])
    }
}

/// PMTiles is one big file of map tiles with an index at the front, made to be
/// read a few byte ranges at a time over plain HTTP. This is the reading half.
/// https://github.com/protomaps/PMTiles/blob/main/spec/v3/spec.md
enum PMTiles {
    /// A tile's number along the Hilbert curve the file is ordered by.
    static func tileID(z: Int, x: Int, y: Int) -> UInt64 {
        var before: UInt64 = 0
        for level in 0..<z { before += UInt64(1) << UInt64(2 * level) }
        let n = 1 << z
        var x = x, y = y, d: UInt64 = 0, s = n / 2
        while s > 0 {
            let rx = x & s > 0 ? 1 : 0, ry = y & s > 0 ? 1 : 0
            d += UInt64(s) * UInt64(s) * UInt64((3 * rx) ^ ry)
            if ry == 0 {
                if rx == 1 { x = n - 1 - x; y = n - 1 - y }
                swap(&x, &y)
            }
            s /= 2
        }
        return before + d
    }

    /// A page of the index, already unpacked from gzip.
    static func directory(_ data: Data) -> [PMTilesEntry]? {
        var reader = ByteReader(data)
        guard let count = reader.varint().map(Int.init), count < 1 << 22 else { return nil }
        var ids = [UInt64](), runs = [UInt64](), lengths = [UInt64](), offsets = [UInt64]()
        var last: UInt64 = 0
        for _ in 0..<count { guard let v = reader.varint() else { return nil }; last += v; ids.append(last) }
        for _ in 0..<count { guard let v = reader.varint() else { return nil }; runs.append(v) }
        for _ in 0..<count { guard let v = reader.varint() else { return nil }; lengths.append(v) }
        for i in 0..<count {
            guard let v = reader.varint() else { return nil }
            // Zero means "straight after the one before", which is the usual case.
            offsets.append(v == 0 && i > 0 ? offsets[i - 1] + lengths[i - 1] : v &- 1)
        }
        return (0..<count).map { PMTilesEntry(tileID: ids[$0], runLength: runs[$0], length: lengths[$0], offset: offsets[$0]) }
    }

    /// The entry that covers a tile, if the page has one.
    static func find(_ tileID: UInt64, in entries: [PMTilesEntry]) -> PMTilesEntry? {
        var low = 0, high = entries.count - 1
        while low <= high {
            let middle = (low + high) / 2
            if entries[middle].tileID < tileID { low = middle + 1 }
            else if entries[middle].tileID > tileID { high = middle - 1 }
            else { return entries[middle] }
        }
        guard high >= 0 else { return nil }
        let entry = entries[high]
        return entry.runLength == 0 || tileID - entry.tileID < entry.runLength ? entry : nil
    }
}

/// Reads tiles out of one PMTiles file on a web server, a byte range at a time.
actor PMTilesReader {
    enum Failure: Error { case notPMTiles, badIndex, http(Int) }

    private let url: URL
    private let session: URLSession
    private var header: PMTilesHeader?
    private var root: [PMTilesEntry]?
    private var leaves: [UInt64: [PMTilesEntry]] = [:]

    init(url: URL, session: URLSession) {
        self.url = url
        self.session = session
    }

    private func range(_ offset: UInt64, _ length: UInt64) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("bytes=\(offset)-\(offset + length - 1)", forHTTPHeaderField: "Range")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 206 || status == 200 else { throw Failure.http(status) }
        return data
    }

    private func page(_ offset: UInt64, _ length: UInt64) async throws -> [PMTilesEntry] {
        guard let raw = Gzip.inflate(try await range(offset, length)),
              let entries = PMTiles.directory(raw) else { throw Failure.badIndex }
        return entries
    }

    /// The packed bytes of one tile, or nil where the file has nothing there.
    func tile(z: Int, x: Int, y: Int) async throws -> Data? {
        if header == nil {
            guard let parsed = PMTilesHeader(try await range(0, 127)) else { throw Failure.notPMTiles }
            header = parsed
            root = try await page(parsed.rootOffset, parsed.rootLength)
        }
        guard let header, var entries = root else { throw Failure.notPMTiles }
        let id = PMTiles.tileID(z: z, x: x, y: y)
        // The index is at most a few pages deep.
        for _ in 0..<4 {
            guard let entry = PMTiles.find(id, in: entries) else { return nil }
            if entry.runLength > 0 { return try await range(header.dataOffset + entry.offset, entry.length) }
            if let known = leaves[entry.offset] {
                entries = known
            } else {
                entries = try await page(header.leafOffset + entry.offset, entry.length)
                leaves[entry.offset] = entries
            }
        }
        throw Failure.badIndex
    }
}
