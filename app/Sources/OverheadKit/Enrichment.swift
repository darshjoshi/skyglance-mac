import Foundation

// Ported from the verified Node implementation in server.mjs. Measured against
// 14 live aircraft over a major metropolitan area: route 12/14, aircraft 11/14, photo 12/14 —
// so roughly one in seven has no route and every field must tolerate nil.

public struct AirportRef: Codable, Sendable, Equatable {
    public let icao: String?
    public let iata: String?
    public let name: String?
    public let municipality: String?
    /// Where it is, when the lookup says. Used only to tell a route that cannot
    /// be this aircraft's from one that can.
    public var latitude: Double?
    public var longitude: Double?

    public init(icao: String?, iata: String?, name: String? = nil, municipality: String? = nil,
                latitude: Double? = nil, longitude: Double? = nil) {
        self.icao = icao
        self.iata = iata
        self.name = name
        self.municipality = municipality
        self.latitude = latitude
        self.longitude = longitude
    }

    var coordinate: Coordinate? {
        guard let latitude, let longitude else { return nil }
        return Coordinate(latitude: latitude, longitude: longitude)
    }

    /// "Newark" beats "Newark Liberty International Airport" in a 356pt panel.
    public var shortName: String {
        municipality ?? name ?? iata ?? icao ?? "?"
    }
    public var code: String { iata ?? icao ?? "?" }
}

public struct RouteInfo: Codable, Sendable, Equatable {
    public let airline: String?
    public let origin: AirportRef?
    public let destination: AirportRef?

    public init(airline: String?, origin: AirportRef?, destination: AirportRef?) {
        self.airline = airline
        self.origin = origin
        self.destination = destination
    }

    /// Only meaningful when both ends are known; a half-route reads as broken.
    public var isComplete: Bool { origin != nil && destination != nil }

    /// Whether an aircraft seen near `place` could be flying this route.
    ///
    /// Routes are looked up by callsign, and a callsign is reused: a charter
    /// operator's number that once flew Boston to Provincetown turns up over Los
    /// Angeles. An aircraft on a route is roughly between its two ends, so the
    /// way there and on from here is not much longer than the route itself.
    /// A route whose airports have no known position cannot be judged, and passes.
    public func isPlausible(near place: Coordinate) -> Bool {
        guard let from = origin?.coordinate, let to = destination?.coordinate else { return true }
        let direct = Geometry.distanceKm(from, to)
        let viaHere = Geometry.distanceKm(from, place) + Geometry.distanceKm(place, to)
        return viaHere <= direct * 1.25 + 400
    }

    /// This route if an aircraft near `place` could be flying it; otherwise only
    /// the airline, which the callsign does still tell.
    public func checked(near place: Coordinate?) -> RouteInfo {
        guard let place, !isPlausible(near: place) else { return self }
        return RouteInfo(airline: airline, origin: nil, destination: nil)
    }

    /// How near an airport an aircraft down low must be for it to be that airport's.
    static let airportReachKm = 60.0

    /// Whether the aircraft's own position allows this route.
    ///
    /// Being between the two ends is not enough. Seen live: JBU1272 rolling out at
    /// LaGuardia while the route service still had that flight number as Richmond
    /// to Boston. LaGuardia is on the way, so the route passed and the window said
    /// "Richmond to Boston" about an aircraft on a New York runway. An aircraft
    /// that is on the ground or low and slow is at an airport, and if that airport
    /// is neither end of the route, the route is not its.
    public func isPlausible(for seen: SeenAircraft) -> Bool {
        guard isPlausible(near: seen.coordinate) else { return false }
        guard seen.isAtAnAirport,
              let from = origin?.coordinate, let to = destination?.coordinate else { return true }
        let nearest = min(Geometry.distanceKm(from, seen.coordinate), Geometry.distanceKm(seen.coordinate, to))
        return nearest <= Self.airportReachKm
    }

    public func checked(for seen: SeenAircraft?) -> RouteInfo {
        guard let seen, !isPlausible(for: seen) else { return self }
        return RouteInfo(airline: airline, origin: nil, destination: nil)
    }
}

/// Where an aircraft is and what it is doing, as far as a route can be judged by it.
public struct SeenAircraft: Sendable, Equatable {
    public let coordinate: Coordinate
    /// Nil when the aircraft reports none.
    public let altitudeFeet: Double?
    public let groundSpeedKnots: Double?

    public init(coordinate: Coordinate, altitudeFeet: Double?, groundSpeedKnots: Double?) {
        self.coordinate = coordinate
        self.altitudeFeet = altitudeFeet
        self.groundSpeedKnots = groundSpeedKnots
    }

    /// On the ground, or on the last or first few miles of a flight: under 3,000 ft
    /// and no faster than an approach. Airports high above sea level never count,
    /// which errs toward keeping a route.
    public var isAtAnAirport: Bool {
        guard let altitudeFeet, altitudeFeet < 3000 else { return false }
        return (groundSpeedKnots ?? 0) < 220
    }
}

extension Sighting {
    public var seen: SeenAircraft {
        SeenAircraft(coordinate: coordinate, altitudeFeet: altitudeIsKnown ? altitudeFeet : nil,
                     groundSpeedKnots: groundSpeedKnots)
    }
}

public struct AircraftInfo: Codable, Sendable, Equatable {
    public let registration: String?
    public let type: String?
    public let manufacturer: String?
    public let owner: String?
    public let country: String?

    public init(registration: String?, type: String?, manufacturer: String?,
                owner: String?, country: String?) {
        self.registration = registration
        self.type = type
        self.manufacturer = manufacturer
        self.owner = owner
        self.country = country
    }
}

public struct PhotoInfo: Codable, Sendable, Equatable {
    public let thumbnailURL: String
    public let link: String
    /// Attribution is a condition of use, so the credit travels with the URL.
    public let photographer: String

    public init(thumbnailURL: String, link: String, photographer: String) {
        self.thumbnailURL = thumbnailURL
        self.link = link
        self.photographer = photographer
    }
}

public struct AircraftDetail: Sendable, Equatable {
    public let hex: String
    public var info: AircraftInfo?
    public var route: RouteInfo?
    public var photo: PhotoInfo?

    public init(hex: String, info: AircraftInfo? = nil,
                route: RouteInfo? = nil, photo: PhotoInfo? = nil) {
        self.hex = hex
        self.info = info
        self.route = route
        self.photo = photo
    }

    public var isEmpty: Bool { info == nil && route == nil && photo == nil }
}

// ── Wire formats ──────────────────────────────────────────────────────────────

struct ADSBDBAircraftResponse: Decodable {
    struct Wrapper: Decodable { let aircraft: Aircraft? }
    struct Aircraft: Decodable {
        let type: String?
        let icao_type: String?
        let manufacturer: String?
        let registration: String?
        let registered_owner: String?
        let registered_owner_country_name: String?
    }
    let response: Wrapper
}

struct ADSBDBRouteResponse: Decodable {
    struct Wrapper: Decodable { let flightroute: Route? }
    struct Route: Decodable {
        struct Airline: Decodable { let name: String? }
        struct Airport: Decodable {
            let icao_code: String?
            let iata_code: String?
            let name: String?
            let municipality: String?
            let latitude: Double?
            let longitude: Double?
        }
        let airline: Airline?
        let origin: Airport?
        let destination: Airport?
    }
    let response: Wrapper
}

struct HexDBAircraft: Decodable {
    let registration: String?
    let manufacturer: String?
    let typeName: String?
    let owners: String?

    // hexdb capitalises its keys, and a member literally named `Type` is illegal.
    enum CodingKeys: String, CodingKey {
        case registration = "Registration"
        case manufacturer = "Manufacturer"
        case typeName = "Type"
        case owners = "RegisteredOwners"
    }
}

struct HexDBRoute: Decodable {
    let route: String?
}

struct PlanespottersResponse: Decodable {
    struct Photo: Decodable {
        struct Image: Decodable { let src: String? }
        let thumbnail: Image?
        let thumbnail_large: Image?
        let link: String?
        let photographer: String?
    }
    let photos: [Photo]?
}

// ── Client ────────────────────────────────────────────────────────────────────

/// On-demand only. These are volunteer-run services: enrich when the user
/// selects something or an alert fires, never for a whole list on every poll.
public actor EnrichmentClient {
    private let session: URLSession
    private let userAgent: String

    // Aircraft type and route are effectively immutable, so cache forever.
    private var aircraftCache: [String: AircraftInfo] = [:]
    private var routeCache: [String: RouteInfo] = [:]
    private var photoCache: [String: PhotoInfo] = [:]
    /// When a service last said it does not know something, so that an unknown callsign is
    /// not re-requested on every tap. These expire: databases gain aircraft and photos.
    /// Being unable to ask is never recorded here.
    private var misses: [String: Date] = [:]
    static let missLifetime: TimeInterval = 7 * 86_400

    private let cacheURL: URL?
    private let now: @Sendable () -> Date

    /// Earliest moment the next request may go out, per host.
    ///
    /// These are volunteer-run services with no funding and no SLA, and until
    /// now nothing here throttled at all — the cache was the only brake, and a
    /// cache gives no relief on a first sighting, which is exactly what an alert
    /// selects for. Keyed by host because adsbdb, hexdb and planespotters are
    /// unrelated services that must not queue behind one another.
    ///
    /// Same "reserve the next slot and wait" shape the feed client already uses
    /// per source (`FeedClient.fetch`), including giving up rather than queueing
    /// without bound. Half a second: enough to stop a burst, small enough not to
    /// be felt on the detail card, which is the one enrichment path a human is
    /// actively waiting on.
    private var nextSlot: [String: Date] = [:]
    private let minimumInterval: TimeInterval = 0.5
    private let maximumQueueWait: TimeInterval = 4

    public init(userAgent: String = "SkyGlance/0.1 (+https://github.com/darshjoshi/skyglance-mac)",
                cacheDirectory: URL? = nil) {
        self.init(userAgent: userAgent, cacheDirectory: cacheDirectory,
                  configuration: .ephemeral, now: { Date() })
    }

    /// Lets the tests answer requests themselves and move the clock.
    init(userAgent: String, cacheDirectory: URL?,
         configuration: URLSessionConfiguration, now: @escaping @Sendable () -> Date) {
        configuration.timeoutIntervalForRequest = 6
        configuration.waitsForConnectivity = false
        self.session = URLSession(configuration: configuration.allowingTestOutage())
        self.userAgent = userAgent
        self.now = now

        let directory = cacheDirectory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("SkyGlance", isDirectory: true)
        self.cacheURL = directory?.appendingPathComponent("enrichment.json")
        if let directory {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        // Decoded here rather than via a method call: an actor's init is
        // nonisolated and cannot invoke isolated members.
        if let cacheURL = self.cacheURL,
           let data = try? Data(contentsOf: cacheURL),
           let decoded = try? JSONDecoder().decode(CacheFile.self, from: data) {
            // Older versions stored a null for anything they could not fetch, including
            // during an outage, so those entries are dropped and asked for again.
            aircraftCache = decoded.aircraft.compactMapValues { $0 }
            routeCache = decoded.routes.compactMapValues { $0 }
            photoCache = decoded.photos.compactMapValues { $0 }
            misses = decoded.misses ?? [:]
        }
    }

    // MARK: - Identifier validation

    /// Every identifier below arrives as unvalidated JSON from a third-party
    /// feed and is then interpolated into a request path. Without this check a
    /// callsign of `../../v0/aircraft/x` walks the URL to a different endpoint,
    /// and one containing `?` or `#` rewrites the request — verified, both work.
    /// The scheme and host are fixed, so this is not SSRF to another domain, but
    /// a compromised upstream should not get to choose our paths, and malformed
    /// values should not become permanent keys in the on-disk cache.
    ///
    /// Rejecting is safe: the caller returns nil and the aircraft simply shows
    /// no extra detail, which the detail card already words ("No further
    /// details found").
    static func isWellFormedIdentifier(_ value: String, allowing extra: Set<Character> = []) -> Bool {
        // 16 is generous — the longest real value is an 8-character callsign.
        guard (1...16).contains(value.count) else { return false }
        return value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || extra.contains($0)) }
    }

    // ICAO hex addresses are 6 hex digits. adsb.lol prefixes non-ICAO (TIS-B)
    // targets with `~`, so excluding it would silently drop enrichment for a
    // whole class of aircraft — a failure that would look exactly like a quiet
    // sky, which is the bug this project keeps re-learning.
    static func isValidHex(_ v: String) -> Bool { isWellFormedIdentifier(v, allowing: ["~"]) }
    static func isValidCallsign(_ v: String) -> Bool { isWellFormedIdentifier(v) }
    // Registrations carry hyphens: G-EUPT, VH-OQA.
    static func isValidRegistration(_ v: String) -> Bool { isWellFormedIdentifier(v, allowing: ["-"]) }

    /// URLs supplied by an upstream API, rather than built here, get loaded by
    /// the UI. App Transport Security would already block plaintext http, but a
    /// `file://` or other scheme is not http at all and would slip past it.
    static func isHTTPS(_ value: String) -> Bool {
        URL(string: value)?.scheme?.lowercased() == "https"
    }

    // MARK: - Public

    private static func airport(_ a: ADSBDBRouteResponse.Route.Airport) -> AirportRef {
        AirportRef(icao: a.icao_code, iata: a.iata_code, name: a.name, municipality: a.municipality,
                   latitude: a.latitude, longitude: a.longitude)
    }

    /// `seen` is where the aircraft is. A route it could not be flying from
    /// there is left out.
    public func detail(hex: String, callsign: String?, registration: String?,
                       seen: SeenAircraft? = nil) async -> AircraftDetail {
        let info = await aircraft(hex: hex)
        // adsbdb often knows the registration even when the feed does not.
        let reg = registration ?? info?.registration
        async let routeTask = route(callsign: callsign, seen: seen)
        async let photoTask = photo(registration: reg)
        let detail = AircraftDetail(hex: hex, info: info, route: await routeTask, photo: await photoTask)
        saveCache()
        return detail
    }

    /// Route alone, for wording a notification without paying for a photo.
    public func route(callsign: String?, seen: SeenAircraft? = nil) async -> RouteInfo? {
        await storedRoute(callsign: callsign)?.checked(for: seen)
    }

    private func storedRoute(callsign: String?) async -> RouteInfo? {
        guard let callsign, Self.isValidCallsign(callsign) else { return nil }
        // A route kept from before airports carried a position cannot be checked
        // against where the aircraft is, so it is asked for once more. Only the
        // first lookup service names its airports, and only it gives positions.
        if let cached = routeCache[callsign],
           !(cached.origin?.name != nil && cached.origin?.coordinate == nil) { return cached }
        let missKey = "route:\(callsign)"
        if isKnownMiss(missKey) { return nil }

        let providers: [() async throws -> RouteInfo?] = [
            { [self] in
                let d: ADSBDBRouteResponse = try await get(
                    "https://api.adsbdb.com/v0/callsign/\(callsign)")
                guard let r = d.response.flightroute else { return nil }
                return RouteInfo(
                    airline: r.airline?.name,
                    origin: r.origin.map(Self.airport),
                    destination: r.destination.map(Self.airport))
            },
            { [self] in
                let d: HexDBRoute = try await get("https://hexdb.io/api/v1/route/icao/\(callsign)")
                guard let route = d.route, route.contains("-") else { return nil }
                let parts = route.split(separator: "-")
                guard parts.count == 2 else { return nil }
                return RouteInfo(airline: nil,
                                 origin: AirportRef(icao: String(parts[0]), iata: nil),
                                 destination: AirportRef(icao: String(parts[1]), iata: nil))
            },
        ]
        let result = await firstOf(providers, missKey: missKey)
        if let result { routeCache[callsign] = result }
        return result
    }

    public func aircraft(hex: String) async -> AircraftInfo? {
        guard Self.isValidHex(hex) else { return nil }
        if let cached = aircraftCache[hex] { return cached }
        let missKey = "aircraft:\(hex)"
        if isKnownMiss(missKey) { return nil }
        let providers: [() async throws -> AircraftInfo?] = [
            { [self] in
                let d: ADSBDBAircraftResponse = try await get(
                    "https://api.adsbdb.com/v0/aircraft/\(hex)")
                guard let a = d.response.aircraft else { return nil }
                return AircraftInfo(registration: a.registration, type: a.type,
                                    manufacturer: a.manufacturer, owner: a.registered_owner,
                                    country: a.registered_owner_country_name)
            },
            { [self] in
                let d: HexDBAircraft = try await get("https://hexdb.io/api/v1/aircraft/\(hex)")
                guard let registration = d.registration else { return nil }
                return AircraftInfo(registration: registration, type: d.typeName,
                                    manufacturer: d.manufacturer, owner: d.owners,
                                    country: nil)
            },
        ]
        let result = await firstOf(providers, missKey: missKey)
        if let result { aircraftCache[hex] = result }
        return result
    }

    public func photo(registration: String?) async -> PhotoInfo? {
        guard let registration, Self.isValidRegistration(registration) else { return nil }
        if let cached = photoCache[registration] { return cached }
        let missKey = "photo:\(registration)"
        if isKnownMiss(missKey) { return nil }
        let providers: [() async throws -> PhotoInfo?] = [
            { [self] in
                let d: PlanespottersResponse = try await get(
                    "https://api.planespotters.net/pub/photos/reg/\(registration)")
                guard let p = d.photos?.first,
                      let src = p.thumbnail_large?.src ?? p.thumbnail?.src,
                      let link = p.link,
                      // These two strings are chosen by the upstream API and the
                      // image one is handed straight to AsyncImage. Requiring
                      // https here rather than at the view keeps a hostile or
                      // malformed URL out of the permanent on-disk cache as well
                      // as off the screen.
                      Self.isHTTPS(src), Self.isHTTPS(link) else { return nil }
                return PhotoInfo(thumbnailURL: src, link: link,
                                 photographer: p.photographer ?? "unknown")
            },
        ]
        let result = await firstOf(providers, missKey: missKey)
        if let result { photoCache[registration] = result }
        return result
    }

    // MARK: - Plumbing

    /// Blocks until this host's next slot, or throws if the queue is too deep to
    /// be worth waiting for. Throwing rather than proceeding matters: enrichment
    /// is always optional, so a skipped lookup costs a photo, while an unbounded
    /// queue would hold the actor and delay everything behind it.
    private func awaitSlot(for host: String) async throws {
        let now = Date()
        let slot = max(nextSlot[host] ?? now, now)
        let wait = slot.timeIntervalSince(now)
        guard wait <= maximumQueueWait else { throw EnrichmentError.badStatus(-2) }
        nextSlot[host] = slot.addingTimeInterval(minimumInterval)
        if wait > 0 {
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
    }

    private func get<T: Decodable>(_ urlString: String) async throws -> T {
        guard let url = URL(string: urlString) else { throw EnrichmentError.badURL }
        try await awaitSlot(for: url.host ?? urlString)
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // planespotters rejects generic user agents outright.
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw EnrichmentError.badStatus((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func isKnownMiss(_ key: String) -> Bool {
        guard let since = misses[key] else { return false }
        return now().timeIntervalSince(since) < Self.missLifetime
    }

    /// First provider that yields a value wins.
    ///
    /// Nothing found is remembered only when every provider actually answered. One that
    /// timed out or was rate-limited might have known, so the next lookup asks again.
    private func firstOf<T>(_ providers: [() async throws -> T?], missKey: String) async -> T? {
        var everyoneAnswered = true
        for provider in providers {
            do {
                if let value = try await provider() { return value }
            } catch EnrichmentError.badStatus(404) {
                continue  // how adsbdb and hexdb say "unknown"
            } catch {
                everyoneAnswered = false
            }
        }
        if everyoneAnswered { misses[missKey] = now() }
        return nil
    }

    // MARK: - Persistence

    private struct CacheFile: Codable {
        var aircraft: [String: AircraftInfo?]
        var routes: [String: RouteInfo?]
        var photos: [String: PhotoInfo?]
        /// Absent from files written before misses had dates.
        var misses: [String: Date]?
    }

    private func saveCache() {
        guard let cacheURL else { return }
        let file = CacheFile(aircraft: aircraftCache, routes: routeCache, photos: photoCache,
                             misses: misses)
        guard let data = try? JSONEncoder().encode(file) else { return }
        try? data.write(to: cacheURL, options: .atomic)
    }

    public func cacheCounts() -> (aircraft: Int, routes: Int, photos: Int) {
        (aircraftCache.count, routeCache.count, photoCache.count)
    }
}

enum EnrichmentError: Error {
    case badURL
    case badStatus(Int)
}
