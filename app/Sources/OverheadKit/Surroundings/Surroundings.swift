import Foundation

/// A building near the observer, in metres east and north of them.
public struct NearbyBuilding: Sendable, Equatable {
    public let outline: [SIMD2<Double>]
    public let height: Double
    /// False when the height is a guess from the number of floors, or from nothing.
    public let heightIsKnown: Bool

    public var centre: SIMD2<Double> {
        outline.reduce(SIMD2(0, 0), +) / Double(max(1, outline.count))
    }

    /// Footprint in square metres.
    public var area: Double {
        var twice = 0.0
        for i in outline.indices {
            let a = outline[i], b = outline[(i + 1) % outline.count]
            twice += a.x * b.y - b.x * a.y
        }
        return abs(twice) / 2
    }
}

/// What stands around a spot, boiled down to the two things the app draws: the
/// line where buildings meet the sky, and a scatter of points over the map.
///
/// Small enough to keep on disk for good. Buildings do not move.
public struct Surroundings: Codable, Sendable, Equatable {
    /// The centre the data was fetched for, rounded. Not the user's exact position.
    public let latitude: Double
    public let longitude: Double
    /// The data release it came from.
    public let release: String
    /// How high the buildings reach, in degrees above level, for each
    /// `skylineStep` of bearing from north round to north again.
    public let skyline: [Float]
    /// Points on buildings: metres east, metres north, metres up, repeated.
    public let points: [Float]
    public let buildingCount: Int
    /// The share of buildings whose height was recorded, not guessed. Under about
    /// a third, the skyline is more guess than fact.
    public let knownHeightShare: Double

    public static let skylineStep = 0.25
    /// How far out buildings are fetched, and so how far the skyline looks.
    public static let reachMetres = 3_000.0
    /// Buildings nearer than this are left out of the skyline: the one the
    /// observer is in, and the block around it. Whether those hide any sky turns
    /// on which floor the observer is on and which way the window faces, and a
    /// wrong guess would wall off sky they can see. The skyline is the far one.
    static let nearestMetres = 150.0
    /// The skyline never claims more of the sky than this, in degrees. Whoever
    /// set up a spot chose it because they can see sky from it.
    static let highestSkyline = 18.0
    /// Below this the skyline is drawn as it stands.
    static let easedFrom = 10.0

    /// Holds a tall building under `highestSkyline` without cutting it off there.
    /// A hard limit drew every tower in a city to one flat height, which read as
    /// a wall. Eased, a taller tower still stands taller, by less and less.
    static func eased(_ degrees: Double) -> Double {
        guard degrees > easedFrom else { return degrees }
        let room = highestSkyline - easedFrom
        return easedFrom + room * (1 - exp(-(degrees - easedFrom) / 12))
    }
    /// How high up the observer probably is, when they have not said: level with
    /// the taller roofs of their own neighbourhood, and never lower than a fourth
    /// floor. Someone who set a spot up to watch aircraft can see over next door.
    /// Too high a guess only draws the skyline a little low; too low a guess
    /// draws a wall where they have open sky.
    static func likelyEyeHeight(among buildings: [NearbyBuilding], around observer: SIMD2<Double>) -> Double {
        let near = buildings.compactMap { building -> Double? in
            let centre = building.centre - observer
            return centre.x * centre.x + centre.y * centre.y <= 400 * 400 ? building.height : nil
        }.sorted()
        guard !near.isEmpty else { return 12 }
        return max(12, near[min(near.count - 1, near.count * 9 / 10)])
    }

    /// A storey, when only the number of floors is known.
    static let storeyMetres = 3.2
    /// A building nobody has measured: two storeys.
    static let unknownHeightMetres = 6.5

    /// How high the buildings reach at a bearing, in degrees. Never below zero.
    public func skylineElevation(bearingDegrees: Double) -> Double {
        guard !skyline.isEmpty else { return 0 }
        var turned = bearingDegrees.truncatingRemainder(dividingBy: 360)
        if turned < 0 { turned += 360 }
        return Double(max(0, skyline[Int(turned / Self.skylineStep) % skyline.count]))
    }

    /// Whether the skyline is worth drawing in place of a plain horizon.
    public var hasSkyline: Bool {
        buildingCount >= 20 && skyline.contains { $0 > 0.3 }
    }
}

extension Surroundings {
    /// Boils buildings down.
    ///
    /// - Parameters:
    ///   - eyeHeight: how far above the ground the observer's eyes are. Someone on
    ///     the tenth floor sees over what blocks the view from the street.
    ///     Nil takes a guess from the buildings around them; see `likelyEyeHeight`.
    ///   - pointCount: how many points to scatter over the buildings for the map.
    ///   - observerOffset: where the observer really is, in metres east and north
    ///     of the rounded centre. The skyline is what they see, so it is worked
    ///     out from there; that sum is done on this Mac and sent nowhere.
    public init(buildings: [NearbyBuilding], latitude: Double, longitude: Double, release: String,
                observerOffset: SIMD2<Double> = SIMD2(0, 0),
                eyeHeight: Double? = nil, pointCount: Int = 6_000, seed: UInt64 = 7) {
        let eyeHeight = eyeHeight ?? Self.likelyEyeHeight(among: buildings, around: observerOffset)
        self.latitude = latitude
        self.longitude = longitude
        self.release = release
        buildingCount = buildings.count
        knownHeightShare = buildings.isEmpty ? 0
            : Double(buildings.filter(\.heightIsKnown).count) / Double(buildings.count)

        // The skyline: each building raises the stretch of bearings it spans.
        let steps = Int(360 / Self.skylineStep)
        var line = [Float](repeating: 0, count: steps)
        for building in buildings {
            let centre = building.centre - observerOffset
            let distance = (centre.x * centre.x + centre.y * centre.y).squareRoot()
            // One standing right on top of the observer is the one they are in.
            guard distance > Self.nearestMetres, distance <= Self.reachMetres,
                  building.height > eyeHeight else { continue }
            let elevation = Float(Self.eased(atan2(building.height - eyeHeight, distance) * 180 / .pi))
            var bearing = atan2(centre.x, centre.y) * 180 / .pi
            if bearing < 0 { bearing += 360 }
            let halfWidth = max(Self.skylineStep / 2, building.area.squareRoot() / distance * 90 / .pi)
            let first = Int(((bearing - halfWidth) / Self.skylineStep).rounded(.down))
            let last = Int(((bearing + halfWidth) / Self.skylineStep).rounded(.up))
            for step in first...max(first, last) {
                let i = ((step % steps) + steps) % steps
                line[i] = max(line[i], elevation)
            }
        }
        skyline = line

        // The points: more on big and tall buildings, placed along their edges,
        // some at the roof line and the rest down the walls.
        var generator = SplitMix(seed: seed)
        let weights = buildings.map { b -> Double in
            let area = b.area
            return area > 40 ? area.squareRoot() * pow(max(b.height, 3) / 10, 1.25) : 0
        }
        let total = weights.reduce(0, +)
        var scattered = [Float]()
        if total > 0 {
            scattered.reserveCapacity(pointCount * 3)
            var running = [Double]()
            running.reserveCapacity(weights.count)
            var sum = 0.0
            for w in weights { sum += w; running.append(sum) }
            for _ in 0..<pointCount {
                let target = generator.next() * total
                var low = 0, high = running.count - 1
                while low < high {
                    let middle = (low + high) / 2
                    if running[middle] < target { low = middle + 1 } else { high = middle }
                }
                let b = buildings[low]
                let edge = Int(generator.next() * Double(b.outline.count)) % b.outline.count
                let from = b.outline[edge], to = b.outline[(edge + 1) % b.outline.count]
                let p = from + (to - from) * generator.next()
                let up = generator.next() < 0.3 ? b.height : b.height * pow(generator.next(), 0.8)
                scattered += [Float(p.x), Float(p.y), Float(up)]
            }
        }
        points = scattered
    }
}

/// The same numbers every time, so the same buildings always give the same points.
struct SplitMix {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    /// From 0 up to, not including, 1.
    mutating func next() -> Double {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z = z ^ (z >> 31)
        return Double(z >> 11) / Double(UInt64(1) << 53)
    }
}

/// Fetches the buildings around a spot from Overture Maps' public tiles, once,
/// and keeps the result.
///
/// The tiles are a quarter of a million kilobytes each and there are a dozen or
/// so around any spot, so this is not something to do on every launch. Overture
/// keeps only its two newest releases online, so the newest is looked up each
/// time instead of being written down here.
public actor SurroundingsClient {
    public enum Failure: Error { case noRelease, nothingFetched }

    static let host = "https://overturemaps-extras-us-west-2.s3.us-west-2.amazonaws.com"
    static let zoom = 14
    private let session: URLSession
    private let folder: URL?
    private var memory: [String: Surroundings] = [:]

    /// - Parameter folder: where results are kept between launches. Nil keeps nothing.
    public init(folder: URL?) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: configuration.allowingTestOutage())
        self.folder = folder
    }

    /// The centre a spot's data is fetched for and filed under: the spot rounded
    /// to about a kilometre. Tiles are asked for by this, never by the exact position.
    public static func centre(for c: Coordinate) -> Coordinate {
        Coordinate(latitude: (c.latitude * 100).rounded() / 100, longitude: (c.longitude * 100).rounded() / 100)
    }

    /// Results are filed by the spot itself, to about ten metres, because the
    /// skyline is the view from exactly there. The file never leaves this Mac.
    /// A height the person set is part of the name too: the skyline from the
    /// street and from the thirtieth floor are different results.
    private static func key(_ c: Coordinate, eyeHeight: Double? = nil) -> String {
        String(format: "%.4f_%.4f", c.latitude, c.longitude) + (eyeHeight.map { "_h\(Int($0.rounded()))" } ?? "") + "_e"
    }

    /// What is on disk or in memory for a spot, without fetching.
    public func cached(near coordinate: Coordinate, eyeHeight: Double? = nil) -> Surroundings? {
        let key = Self.key(coordinate, eyeHeight: eyeHeight)
        if let known = memory[key] { return known }
        guard let folder,
              let data = try? Data(contentsOf: folder.appendingPathComponent("surroundings-\(key).json")),
              let saved = try? JSONDecoder().decode(Surroundings.self, from: data) else { return nil }
        memory[key] = saved
        return saved
    }

    /// The surroundings of a spot, from the cache if they are there, else fetched.
    public func surroundings(near coordinate: Coordinate, eyeHeight: Double? = nil) async throws -> Surroundings {
        if let known = cached(near: coordinate, eyeHeight: eyeHeight) { return known }
        let centre = Self.centre(for: coordinate)
        let release = try await newestRelease()
        guard let url = URL(string: "\(Self.host)/tiles/\(release)/buildings.pmtiles") else { throw Failure.noRelease }
        let reader = PMTilesReader(url: url, session: session)
        let tiles = Self.tiles(around: centre, reach: Surroundings.reachMetres + 800)

        var buildings = [NearbyBuilding](), fetched = 0
        try await withThrowingTaskGroup(of: [NearbyBuilding]?.self) { group in
            for tile in tiles {
                group.addTask {
                    guard let packed = try await reader.tile(z: Self.zoom, x: tile.x, y: tile.y) else { return [] }
                    guard let raw = Gzip.isGzip(packed) ? Gzip.inflate(packed) : packed else { return nil }
                    return Self.buildings(inTile: raw, x: tile.x, y: tile.y, around: centre)
                }
            }
            for try await result in group {
                guard let result else { continue }
                fetched += 1
                buildings += result
            }
        }
        guard fetched > 0 else { throw Failure.nothingFetched }

        let offset = SIMD2((coordinate.longitude - centre.longitude) * 111_200 * cos(centre.latitude * .pi / 180),
                           (coordinate.latitude - centre.latitude) * 111_200)
        let result = Surroundings(buildings: buildings, latitude: centre.latitude, longitude: centre.longitude,
                                  release: release, observerOffset: offset, eyeHeight: eyeHeight)
        let key = Self.key(coordinate, eyeHeight: eyeHeight)
        memory[key] = result
        if let folder, let data = try? JSONEncoder().encode(result) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: folder.appendingPathComponent("surroundings-\(key).json"), options: .atomic)
        }
        return result
    }

    /// The newest release Overture has online, such as "2026-12-16.0".
    func newestRelease() async throws -> String {
        guard let url = URL(string: "\(Self.host)/?list-type=2&prefix=tiles/&delimiter=/") else { throw Failure.noRelease }
        let (data, _) = try await session.data(from: url)
        guard let newest = Self.releases(inListing: String(decoding: data, as: UTF8.self)).max() else {
            throw Failure.noRelease
        }
        return newest
    }

    /// Release names out of the storage listing. They are dates, so the largest is the newest.
    static func releases(inListing xml: String) -> [String] {
        xml.components(separatedBy: "<Prefix>tiles/").dropFirst().compactMap { piece in
            guard let end = piece.firstIndex(of: "/") else { return nil }
            let name = String(piece[..<end])
            return name.first?.isNumber == true && name.allSatisfy { $0.isNumber || $0 == "-" || $0 == "." } ? name : nil
        }
    }

    /// The tile a place falls in, as fractions of a tile too.
    static func tilePosition(latitude: Double, longitude: Double, zoom: Int) -> SIMD2<Double> {
        let n = Double(1 << zoom), radians = latitude * .pi / 180
        return SIMD2((longitude + 180) / 360 * n, (1 - asinh(tan(radians)) / .pi) / 2 * n)
    }

    static func tiles(around c: Coordinate, reach: Double) -> [(x: Int, y: Int)] {
        let dLat = reach / 111_200, dLon = dLat / max(0.05, cos(c.latitude * .pi / 180))
        let a = tilePosition(latitude: c.latitude + dLat, longitude: c.longitude - dLon, zoom: zoom)
        let b = tilePosition(latitude: c.latitude - dLat, longitude: c.longitude + dLon, zoom: zoom)
        var result = [(x: Int, y: Int)]()
        for x in Int(a.x)...Int(b.x) { for y in Int(a.y)...Int(b.y) { result.append((x, y)) } }
        return result
    }

    /// The buildings of one unpacked tile, placed in metres around the centre.
    static func buildings(inTile raw: Data, x: Int, y: Int, around c: Coordinate) -> [NearbyBuilding] {
        let (found, extent) = VectorTile.buildings(in: raw)
        let n = Double(1 << zoom)
        let metresPerDegree = 111_200.0, shrink = cos(c.latitude * .pi / 180)
        return found.compactMap { building in
            let outline = building.outline.map { p -> SIMD2<Double> in
                let tx = (Double(x) + p.x / extent) / n, ty = (Double(y) + p.y / extent) / n
                let longitude = tx * 360 - 180
                let latitude = atan(sinh(.pi * (1 - 2 * ty))) * 180 / .pi
                return SIMD2((longitude - c.longitude) * metresPerDegree * shrink,
                             (latitude - c.latitude) * metresPerDegree)
            }
            let known = building.height.map { $0 > 0 } ?? false
            let height = known ? building.height! : (building.floors.map { $0 * Surroundings.storeyMetres }
                                                       ?? Surroundings.unknownHeightMetres)
            let made = NearbyBuilding(outline: outline, height: height, heightIsKnown: known)
            let centre = made.centre
            // The centre is rounded, so the observer can be most of a kilometre from it.
            let reach = Surroundings.reachMetres + 800
            return centre.x * centre.x + centre.y * centre.y <= reach * reach ? made : nil
        }
    }
}
