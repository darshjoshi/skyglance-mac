import Foundation

// ── Wire format ───────────────────────────────────────────────────────────────
// adsb.lol and adsb.fi both emit readsb/tar1090 JSON, so one decoder covers
// them. Your own receiver emits the same shape.

/// `alt_baro` is a number in flight and the string "ground" on the ground.
/// Decoding it as Double fails on the ground — the classic ADS-B parsing bug.
public enum BarometricAltitude: Decodable, Sendable {
    case feet(Double)
    case onGround

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Double.self) {
            self = .feet(value)
        } else if let text = try? container.decode(String.self), text == "ground" {
            self = .onGround
        } else {
            self = .onGround
        }
    }

    public var feet: Double? { if case .feet(let f) = self { return f }; return nil }
    public var isOnGround: Bool { if case .onGround = self { return true }; return false }
}

public struct Aircraft: Decodable, Sendable {
    public let hex: String
    public let flight: String?
    public let registration: String?
    public let typeCode: String?
    public let description: String?
    public let operatorName: String?
    public private(set) var latitude: Double?
    public private(set) var longitude: Double?
    public let barometricAltitude: BarometricAltitude?
    public let groundSpeedKnots: Double?
    public let trackDegrees: Double?
    public let verticalRateFeetPerMinute: Double?
    public let squawk: String?
    public let emergency: String?
    public let secondsSincePosition: Double?
    public let dbFlags: Int?
    /// ADS-B emitter category: A1 light, A2 small, A3 large, A4 high-vortex large,
    /// A5 heavy, A6 high performance, A7 rotorcraft. Far more reliable for
    /// classifying an aircraft than pattern-matching type codes.
    public let category: String?

    enum CodingKeys: String, CodingKey {
        case hex, flight, latitude = "lat", longitude = "lon"
        case registration = "r", typeCode = "t", description = "desc", operatorName = "ownOp"
        case barometricAltitude = "alt_baro", groundSpeedKnots = "gs", trackDegrees = "track"
        case verticalRateFeetPerMinute = "baro_rate", squawk, emergency
        case secondsSincePosition = "seen_pos", dbFlags, category
    }

    public var callsign: String? {
        // Callsigns are space-padded to 8 characters on the wire.
        let trimmed = flight?.trimmingCharacters(in: .whitespaces)
        return (trimmed?.isEmpty == false) ? trimmed : nil
    }

    public var coordinate: Coordinate? {
        guard let latitude, let longitude else { return nil }
        return Coordinate(latitude: latitude, longitude: longitude)
    }

    /// Where this aircraft should be after `seconds` of holding its course. Half a minute
    /// is well inside `trustedPredictionWindow`: the measured error at 30 s is 0.11 km.
    func advanced(by seconds: TimeInterval) -> Aircraft {
        guard let latitude, let longitude, let speed = groundSpeedKnots,
              let track = trackDegrees, !isOnGround else { return self }
        let km = speed * Geometry.knotsToKmPerSecond * seconds
        let heading = Geometry.radians(track)
        var moved = self
        moved.latitude = latitude + km * cos(heading) / Geometry.kmPerDegreeLatitude
        moved.longitude = longitude + km * sin(heading)
            / (Geometry.kmPerDegreeLatitude * max(0.01, cos(Geometry.radians(latitude))))
        return moved
    }

    public var altitudeFeet: Double? {
        guard let barometricAltitude else { return nil }
        return barometricAltitude.isOnGround ? 0 : barometricAltitude.feet
    }

    public var isOnGround: Bool { barometricAltitude?.isOnGround ?? false }
    public var isMilitary: Bool { (dbFlags ?? 0) & 1 == 1 }
    public var hasEmergency: Bool {
        guard let emergency, emergency != "none" else { return ["7500", "7600", "7700"].contains(squawk ?? "") }
        return true
    }
}

struct FeedResponse: Decodable {
    let ac: [Aircraft]?
    let aircraft: [Aircraft]?
    var all: [Aircraft] { ac ?? aircraft ?? [] }
}

// ── Sources ───────────────────────────────────────────────────────────────────

public struct FeedSource: Sendable {
    public let name: String
    public let minimumInterval: TimeInterval
    let makeURL: @Sendable (Coordinate, Int) -> URL?

    // Each of these coarsens the coordinate before it goes on the wire. The
    // rounding lives here, at the last moment before the request is built, so
    // there is no path that reaches a feed with the user's exact position.
    //
    // airplanes.live was a third source until it began requiring a paid key and
    // answering 403 to everyone else. Don't re-add it without their agreement.
    static let adsbLol = FeedSource(name: "adsb.lol", minimumInterval: 1.0) { c, r in
        let q = c.coarsenedForQuery
        return URL(string: "https://api.adsb.lol/v2/point/\(q.latitude)/\(q.longitude)/\(r)")
    }
    // Its limit is one a second, and two sent exactly a second apart can arrive closer
    // together than that.
    static let adsbFi = FeedSource(name: "adsb.fi", minimumInterval: 1.5) { c, r in
        let q = c.coarsenedForQuery
        return URL(string: "https://opendata.adsb.fi/api/v3/lat/\(q.latitude)/lon/\(q.longitude)/dist/\(r)")
    }
    public static let all: [FeedSource] = [adsbLol, adsbFi]
}

public struct SourceHealth: Sendable {
    public var successes = 0
    public var failures = 0
    public var consecutiveFailures = 0
    public var openUntil: Date = .distantPast
    public var lastLatency: TimeInterval?
    public var lastError: String?
}

public struct Snapshot: Sendable {
    public let sightings: [Sighting]
    public let capturedAt: Date
    public let contributingSources: [String]
    public let isDegraded: Bool
    public let isStale: Bool
    public let error: String?
}

// ── Client ────────────────────────────────────────────────────────────────────

public actor FeedClient {
    /// adsb.lol's last answer while standing in for adsb.fi.
    private struct Standby {
        let place: String
        let aircraft: [Aircraft]
        let askedAt: Date
        /// How long that answer can be carried forward along each aircraft's track.
        static let lifetime: TimeInterval = 30
    }

    private let session: URLSession
    private let userAgent: String
    private let now: @Sendable () -> Date
    private var health: [String: SourceHealth] = [:]
    private var nextSlot: [String: Date] = [:]
    private var allowance = Allowance()
    private var standby: Standby?
    /// The last good answer for each place. Keyed, because a failure while asking about
    /// one location must never be papered over with another location's sky.
    private var lastGood: [String: Snapshot] = [:]

    private let failuresBeforeOpen = 3
    private let breakerCooldown: TimeInterval = 30
    private let maxQueueWait: TimeInterval = 4
    private let maximumStaleness: TimeInterval = 5 * 60
    private let placesRemembered = 4
    /// Both feeds agreeing that nothing is there is worth re-checking only occasionally.
    private let emptySkyRecheck: TimeInterval = 5 * 60

    public init(userAgent: String = "SkyGlance/0.1 (+https://github.com/darshjoshi/skyglance-mac)") {
        self.init(userAgent: userAgent, configuration: .ephemeral, now: { Date() })
    }

    /// Lets the tests answer requests themselves and move the clock.
    init(userAgent: String, configuration: URLSessionConfiguration,
         now: @escaping @Sendable () -> Date) {
        configuration.timeoutIntervalForRequest = 6
        configuration.waitsForConnectivity = false
        self.session = URLSession(configuration: configuration.allowingTestOutage())
        self.userAgent = userAgent
        self.now = now
        for source in FeedSource.all { health[source.name] = SourceHealth() }
    }

    public func healthReport() -> [String: SourceHealth] { health }

    /// Everything airborne around `observer`.
    ///
    /// Asked once, on someone's behalf, both feeds are queried in parallel and merged.
    /// `background` is for a loop that nobody is waiting on. It runs on adsb.fi alone,
    /// because adsb.lol's daily allowance is far too small to poll, and turns to adsb.lol
    /// only when adsb.fi fails or hears nothing.
    public func snapshot(around observer: Coordinate, radiusNauticalMiles radius: Int = 60,
                         background: Bool = false,
                         heightCorrectionFeet: Double = 0) async -> Snapshot {
        let query = observer.coarsenedForQuery
        let place = "\(query.latitude),\(query.longitude),\(radius)"
        var results: [(String, [Aircraft])]
        var standbyRanOut = false

        if background {
            let primary = await fetch(.adsbFi, observer, radius)
            results = primary.map { [$0] } ?? []
            if primary?.1.isEmpty ?? true {
                await refreshStandby(place, observer, radius, primaryAnswered: primary != nil)
                if let standby, standby.place == place {
                    let age = now().timeIntervalSince(standby.askedAt)
                    if age <= Standby.lifetime {
                        results.append((FeedSource.adsbLol.name,
                                        standby.aircraft.map { $0.advanced(by: age) }))
                    } else {
                        // adsb.lol does see traffic here, so an empty adsb.fi is a gap in
                        // its receivers and not an empty sky.
                        standbyRanOut = !standby.aircraft.isEmpty && age < maximumStaleness
                    }
                }
            }
        } else {
            async let lol = fetch(.adsbLol, observer, radius)
            async let fi = fetch(.adsbFi, observer, radius)
            results = [await lol, await fi].compactMap { $0 }
        }

        let captured = now()
        guard !results.isEmpty, !standbyRanOut else {
            if let old = lastGood[place],
               captured.timeIntervalSince(old.capturedAt) < maximumStaleness {
                return Snapshot(sightings: old.sightings, capturedAt: old.capturedAt,
                                contributingSources: old.contributingSources,
                                isDegraded: true, isStale: true, error: nil)
            }
            return Snapshot(sightings: [], capturedAt: captured, contributingSources: [],
                            isDegraded: true, isStale: false, error: "all sources unavailable")
        }

        // Union by ICAO hex; the freshest position wins.
        var best: [String: (Aircraft, Set<String>)] = [:]
        for (name, aircraft) in results {
            for a in aircraft {
                guard a.coordinate != nil else { continue }
                if let entry = best[a.hex] {
                    let existing = entry.0
                    var names = entry.1
                    names.insert(name)
                    let incumbentAge = existing.secondsSincePosition ?? .greatestFiniteMagnitude
                    let challengerAge = a.secondsSincePosition ?? .greatestFiniteMagnitude
                    best[a.hex] = (challengerAge < incumbentAge ? a : existing, names)
                } else {
                    best[a.hex] = (a, [name])
                }
            }
        }

        let sightings = best.values.compactMap { aircraft, names -> Sighting? in
            guard !aircraft.isOnGround else { return nil }
            return Sighting(aircraft: aircraft, observer: observer, sources: names.sorted(),
                            heightCorrectionFeet: heightCorrectionFeet)
        }

        let names = results.map(\.0).sorted()
        let snapshot = Snapshot(sightings: sightings, capturedAt: captured,
                                contributingSources: names,
                                isDegraded: background ? !names.contains(FeedSource.adsbFi.name)
                                                       : names.count < 2,
                                isStale: false, error: nil)
        remember(snapshot, at: place)
        return snapshot
    }

    private func remember(_ snapshot: Snapshot, at place: String) {
        lastGood[place] = snapshot
        if lastGood.count > placesRemembered,
           let oldest = lastGood.min(by: { $0.value.capturedAt < $1.value.capturedAt }) {
            lastGood[oldest.key] = nil
        }
    }

    private func refreshStandby(_ place: String, _ observer: Coordinate, _ radius: Int,
                                primaryAnswered: Bool) async {
        if let standby, standby.place == place {
            var spacing = allowance.standbySpacing(at: now())
            if primaryAnswered, standby.aircraft.isEmpty { spacing = max(spacing, emptySkyRecheck) }
            guard now().timeIntervalSince(standby.askedAt) >= spacing else { return }
        }
        let askedAt = now()
        if let (_, aircraft) = await fetch(.adsbLol, observer, radius) {
            standby = Standby(place: place, aircraft: aircraft, askedAt: askedAt)
        }
    }

    private func fetch(_ source: FeedSource, _ observer: Coordinate,
                       _ radius: Int) async -> (String, [Aircraft])? {
        let asked = now()
        guard asked >= health[source.name, default: SourceHealth()].openUntil else { return nil }
        let isMetered = source.name == FeedSource.adsbLol.name
        if isMetered, allowance.isBlocked(at: asked) { return nil }

        // Rate limits are per-source and global. Reserve the next slot and wait
        // for it rather than skipping, or a second viewport gets starved.
        let slot = max(nextSlot[source.name] ?? asked, asked)
        let wait = slot.timeIntervalSince(asked)
        guard wait <= maxQueueWait else { return nil }
        nextSlot[source.name] = slot.addingTimeInterval(source.minimumInterval)
        if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }

        guard !Task.isCancelled, let url = source.makeURL(observer, radius) else { return nil }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        let started = now()
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw FeedError.badStatus(-1) }
            if isMetered {
                allowance.observe(status: http.statusCode,
                                  header: { http.value(forHTTPHeaderField: $0) }, now: now())
            }
            guard http.statusCode == 200 else { throw FeedError.badStatus(http.statusCode) }
            // Under burst these services can return an HTML error page with a 200,
            // so a decode failure here is a normal, expected outcome.
            let decoded = try JSONDecoder().decode(FeedResponse.self, from: data)
            // `health` is read again here, not carried across the await: another request
            // to the same source may have finished in the meantime.
            health[source.name, default: SourceHealth()].succeeded(
                after: now().timeIntervalSince(started))
            return (source.name, decoded.all)
        } catch {
            // Changing location cancels the poll in flight, which says nothing about the feed.
            if Task.isCancelled { return nil }
            health[source.name, default: SourceHealth()].failed(
                error, after: now().timeIntervalSince(started))
            // A 429 is the feed asking for room, and `allowance` already gives it that.
            if case FeedError.badStatus(429) = error, isMetered { return nil }
            health[source.name]?.consecutiveFailures += 1
            if (health[source.name]?.consecutiveFailures ?? 0) >= failuresBeforeOpen {
                health[source.name]?.openUntil = now().addingTimeInterval(breakerCooldown)
            }
            return nil
        }
    }
}

private extension SourceHealth {
    mutating func succeeded(after latency: TimeInterval) {
        successes += 1
        consecutiveFailures = 0
        lastLatency = latency
        lastError = nil
    }

    mutating func failed(_ error: Error, after latency: TimeInterval) {
        failures += 1
        lastLatency = latency
        lastError = error.localizedDescription
    }
}

enum FeedError: LocalizedError {
    case badStatus(Int)
    var errorDescription: String? {
        switch self { case .badStatus(let code): return "HTTP \(code)" }
    }
}
