import Foundation

/// A building as one map tile describes it.
struct TileBuilding: Equatable {
    /// The outer edge of its footprint, in the tile's own units.
    let outline: [SIMD2<Double>]
    let height: Double?
    let floors: Double?
}

/// Reads buildings out of a Mapbox Vector Tile, the format the tiles are in.
/// Only what is needed: one layer, footprints, and two numbers per building.
/// https://github.com/mapbox/vector-tile-spec/tree/master/2.1
enum VectorTile {
    private enum Value { case number(Double), other }

    /// - Returns: the buildings and the tile's extent, the size of its square in its own units.
    static func buildings(in data: Data, layer wanted: String = "building") -> (buildings: [TileBuilding], extent: Double) {
        var tile = ByteReader(data)
        while let (field, payload) = next(&tile) {
            guard field == 3, case .bytes(let layer) = payload else { continue }
            if let found = read(layer: layer, wanted: wanted) { return found }
        }
        return ([], 4096)
    }

    private enum Payload { case number(UInt64), bytes(ArraySlice<UInt8>) }

    /// The next field of a protocol buffer message: its number and what it holds.
    private static func next(_ reader: inout ByteReader) -> (Int, Payload)? {
        guard !reader.isAtEnd, let key = reader.varint() else { return nil }
        let field = Int(key >> 3)
        switch key & 7 {
        case 0: return reader.varint().map { (field, .number($0)) }
        case 1: return reader.take(8).map { (field, .bytes($0)) }
        case 2:
            guard let length = reader.varint(), let bytes = reader.take(Int(length)) else { return nil }
            return (field, .bytes(bytes))
        case 5: return reader.take(4).map { (field, .bytes($0)) }
        default: return nil
        }
    }

    private static func read(layer: ArraySlice<UInt8>, wanted: String) -> (buildings: [TileBuilding], extent: Double)? {
        var reader = ByteReader(layer)
        var name = "", keys = [String](), values = [Value](), features = [ArraySlice<UInt8>](), extent = 4096.0
        while let (field, payload) = next(&reader) {
            switch (field, payload) {
            case (1, .bytes(let b)): name = String(decoding: b, as: UTF8.self)
            case (2, .bytes(let b)): features.append(b)
            case (3, .bytes(let b)): keys.append(String(decoding: b, as: UTF8.self))
            case (4, .bytes(let b)): values.append(value(b))
            case (5, .number(let n)): extent = Double(n)
            default: break
            }
            // Layers come one after another, and the name is the first field of each,
            // so a layer that is not wanted is dropped before its features are read.
            if field == 1, name != wanted { return nil }
        }
        guard name == wanted else { return nil }
        let heightKey = keys.firstIndex(of: "height"), floorsKey = keys.firstIndex(of: "num_floors")
        var buildings = [TileBuilding]()
        buildings.reserveCapacity(features.count)
        for feature in features {
            var reader = ByteReader(feature)
            var tags = [UInt64](), geometry = [UInt64](), type: UInt64 = 0
            while let (field, payload) = next(&reader) {
                switch (field, payload) {
                case (2, .bytes(let b)): tags = packed(b)
                case (3, .number(let n)): type = n
                case (4, .bytes(let b)): geometry = packed(b)
                default: break
                }
            }
            guard type == 3, let outline = outerRing(geometry), outline.count >= 3 else { continue }
            var height: Double?, floors: Double?
            var i = 0
            while i + 1 < tags.count {
                let key = Int(tags[i]), index = Int(tags[i + 1])
                if index < values.count, case .number(let n) = values[index] {
                    if key == heightKey { height = n } else if key == floorsKey { floors = n }
                }
                i += 2
            }
            buildings.append(TileBuilding(outline: outline, height: height, floors: floors))
        }
        return (buildings, extent)
    }

    private static func packed(_ bytes: ArraySlice<UInt8>) -> [UInt64] {
        var reader = ByteReader(bytes), result = [UInt64]()
        while let v = reader.varint() { result.append(v) }
        return result
    }

    private static func value(_ bytes: ArraySlice<UInt8>) -> Value {
        var reader = ByteReader(bytes)
        guard let (field, payload) = next(&reader) else { return .other }
        switch (field, payload) {
        case (2, .bytes(let b)) where b.count == 4:
            return .number(Double(Float(bitPattern: b.reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) })))
        case (3, .bytes(let b)) where b.count == 8:
            return .number(Double(bitPattern: b.reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }))
        case (4, .number(let n)), (5, .number(let n)): return .number(Double(n))
        case (6, .number(let n)): return .number(Double(Int64(bitPattern: (n >> 1) ^ (0 &- (n & 1)))))
        default: return .other
        }
    }

    /// The first ring of a polygon's drawing commands, which is its outer edge.
    private static func outerRing(_ commands: [UInt64]) -> [SIMD2<Double>]? {
        var ring = [SIMD2<Double>](), x = 0.0, y = 0.0, i = 0
        func delta(_ v: UInt64) -> Double { Double(Int64(bitPattern: (v >> 1) ^ (0 &- (v & 1)))) }
        while i < commands.count {
            let command = commands[i] & 7, count = Int(commands[i] >> 3)
            i += 1
            switch command {
            case 1, 2:
                // A second "move to" starts the next ring: a hole, or another part.
                if command == 1, !ring.isEmpty { return ring }
                guard i + 2 * count <= commands.count else { return nil }
                for _ in 0..<count {
                    x += delta(commands[i]); y += delta(commands[i + 1]); i += 2
                    ring.append(SIMD2(x, y))
                }
            case 7: return ring
            default: return nil
            }
        }
        return ring
    }
}
