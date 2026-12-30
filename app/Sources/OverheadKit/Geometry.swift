import Foundation

public struct Coordinate: Codable, Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// The coordinate as it is allowed to leave this machine, rounded to ~1.1 km.
    ///
    /// Every feed query carries a 60 nm (111 km) radius, so shifting the centre
    /// by under a kilometre changes which aircraft come back by well below 1%.
    /// Full precision, polled every three seconds, would instead hand each
    /// volunteer-run feed operator a rooftop-accurate record of where this Mac
    /// is and when it is awake — for no gain in what the user sees.
    ///
    /// Only the *query centre* is coarsened. Bearing and elevation are computed
    /// locally in `Sighting(aircraft:observer:)` from the true coordinate, so
    /// the dome stays exact.
    public var coarsenedForQuery: Coordinate {
        Coordinate(latitude: (latitude * 100).rounded() / 100,
                   longitude: (longitude * 100).rounded() / 100)
    }
}

public enum Geometry {
    static let earthRadiusKm = 6371.0
    static let feetToKm = 0.0003048
    static let knotsToKmPerSecond = 0.000514444
    static let kmPerDegreeLatitude = 111.195

    @inlinable static func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }
    @inlinable static func degrees(_ radians: Double) -> Double { radians * 180 / .pi }

    public static func distanceKm(_ a: Coordinate, _ b: Coordinate) -> Double {
        let dLat = radians(b.latitude - a.latitude)
        let dLon = radians(b.longitude - a.longitude)
        let h = pow(sin(dLat / 2), 2)
            + cos(radians(a.latitude)) * cos(radians(b.latitude)) * pow(sin(dLon / 2), 2)
        return 2 * earthRadiusKm * asin(min(1, sqrt(h)))
    }

    /// Compass bearing from `a` to `b`, 0 = north, 90 = east.
    public static func bearingDegrees(from a: Coordinate, to b: Coordinate) -> Double {
        let dLon = radians(b.longitude - a.longitude)
        let y = sin(dLon) * cos(radians(b.latitude))
        let x = cos(radians(a.latitude)) * sin(radians(b.latitude))
            - sin(radians(a.latitude)) * cos(radians(b.latitude)) * cos(dLon)
        return (degrees(atan2(y, x)) + 360).truncatingRemainder(dividingBy: 360)
    }

    static let compassPoints = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE",
                                "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]

    public static func compassPoint(_ bearing: Double) -> String {
        compassPoints[Int((bearing / 22.5).rounded()) % 16]
    }
}

/// Where an aircraft will be at its closest approach, assuming it holds its
/// current heading. Only trustworthy for about 60 seconds — see OVER-MY-HOUSE.md.
public struct ClosestApproach: Sendable {
    public let secondsAway: Double
    public let groundDistanceKm: Double
    /// Above the observer.
    public let altitudeFeet: Double
    public let elevationDegrees: Double
    public let bearingDegrees: Double
    public var isApproaching: Bool { secondsAway > 0 }
}

public struct Sighting: Identifiable, Sendable {
    public let id: String            // ICAO 24-bit hex — the only stable identity
    public let callsign: String?
    public let registration: String?
    public let typeCode: String?
    public let description: String?
    public let coordinate: Coordinate
    /// 0 when the aircraft reports no altitude; `altitudeIsKnown` tells the two apart.
    public let altitudeFeet: Double
    public let altitudeIsKnown: Bool
    /// Above the observer, which is what decides how high in the sky it looks and how low it
    /// feels. `altitudeFeet` is measured from sea level at standard pressure: over Madrid,
    /// 2,000 ft up, an aircraft on short final reports an altitude below the runway's.
    public let heightFeet: Double
    public let groundSpeedKnots: Double?
    public let trackDegrees: Double?

    public let groundDistanceKm: Double
    public let slantRangeKm: Double
    public let elevationDegrees: Double
    public let bearingDegrees: Double
    public let closestApproach: ClosestApproach?
    public let sources: [String]
    public let category: String?
    public let isMilitary: Bool
    public let hasEmergency: Bool

    /// ADS-B emitter category A3/A4/A5 — airliner-sized or bigger.
    public var isLarge: Bool { ["A3", "A4", "A5"].contains(category ?? "") }
    /// By the feed's category, or by type where the aircraft sends no category:
    /// a Bell 407 without one was drawn as an airliner.
    public var isRotorcraft: Bool {
        category == "A7" || typeCode.map { Self.rotorcraftTypes.contains($0.uppercased()) } ?? false
    }
    /// The broad shape of the aircraft, for drawing it. Never said in words.
    public enum Build: Sendable { case airliner, businessJet, highWingPlane, lowWingPlane, rotorcraft }

    /// By type where the type is known, then by the weight class it sends: the
    /// lightest class is almost all single-engined pistons, and the commonest of
    /// those by far is the high-wing Cessna 172.
    public var build: Build {
        if isRotorcraft { return .rotorcraft }
        if let code = typeCode?.uppercased() {
            if Self.businessJetTypes.contains(code) { return .businessJet }
            if Self.lowWingTypes.contains(code) { return .lowWingPlane }
            if Self.highWingTypes.contains(code) { return .highWingPlane }
        }
        return category == "A1" ? .highWingPlane : .airliner
    }
    /// Which model in the fleet this aircraft is, where its type has one of its own:
    /// a 747 is drawn with its hump, not as an airliner in general. The names are
    /// `FleetModel`'s in the PointCloud library, which this library does not import.
    public var airframe: String? {
        guard let code = typeCode?.uppercased() else { return nil }
        return Self.airframes.first { $0.value.contains(code) }?.key
    }
    static let airframes: [String: Set<String>] = [
        "narrowBody": ["A19N", "A20N", "A21N", "A318", "A319", "A320", "A321", "B37M", "B38M", "B39M", "B3XM",
                       "B732", "B733", "B734", "B735", "B736", "B737", "B738", "B739", "BCS1", "BCS3"],
        "b757": ["B752", "B753"],
        "eJet": ["E170", "E175", "E190", "E195", "E290", "E295", "E75L", "E75S"],
        "wideBody": ["A306", "A30B", "A310", "A332", "A333", "A338", "A339", "A359", "A35K", "B762", "B763",
                     "B764", "B772", "B773", "B778", "B779", "B77L", "B77W", "B788", "B789", "B78X"],
        "wideBodyQuad": ["A342", "A343", "A345", "A346", "B703", "B720", "DC86", "DC87", "E3CF", "E3TF", "IL96", "K35R"],
        "jumbo": ["B741", "B742", "B743", "B744", "B748", "B74R", "B74S", "BLCF"],
        "superJumbo": ["A388"],
        "trijet": ["DC10", "L101", "MD11"],
        "regionalJet": ["B712", "CRJ1", "CRJ2", "CRJ7", "CRJ9", "CRJX", "DC93", "DC95", "E135", "E145", "E45X",
                        "F100", "F70", "MD81", "MD82", "MD83", "MD87", "MD88", "MD90"],
        "turboprop": ["AT43", "AT45", "AT46", "AT72", "AT73", "AT75", "AT76", "DH8A", "DH8B", "DH8C", "DH8D"],
        "heavyLifter": ["A124", "C17", "C5M", "IL76"],
        "hercules": ["C130", "C30J"],
        "mriya": ["A225"],
        "stratofortress": ["B52"],
        "concorde": ["CONC"],
        "blackbird": ["SR71"],
        "spirit": ["B2"],
        "fighter": ["EUFI", "F15", "F16", "F18", "F18H", "F18S", "F22", "F35", "M2KC", "RFAL"],
        "warbird": ["HURI", "P51", "SPIT"],
        "dc3": ["C47", "DC3"],
        "constellation": ["CONI"],
        "twinPiston": ["BE55", "BE58", "BE76", "C310", "C340", "C414", "C421", "DA42", "PA30", "PA31", "PA34", "PA44"],
        "chinook": ["H47"],
        "osprey": ["V22"],
    ]
    static let businessJetTypes: Set<String> = [
        "BE40", "C25A", "C25B", "C25C", "C25M", "C500", "C501", "C510", "C525", "C550", "C560", "C56X",
        "C650", "C680", "C68A", "C700", "C750", "CL30", "CL35", "CL60", "E35L", "E50P", "E545", "E550",
        "E55P", "EA50", "F2TH", "F900", "FA10", "FA20", "FA50", "FA6X", "FA7X", "FA8X", "G150", "G280",
        "GA5C", "GA6C", "GA7C", "GA8C", "GALX", "GL5T", "GL7T", "GLEX", "GLF2", "GLF3", "GLF4", "GLF5",
        "GLF6", "H25A", "H25B", "H25C", "HA4T", "HDJT", "LJ31", "LJ35", "LJ40", "LJ45", "LJ55", "LJ60",
        "LJ75", "PC24", "PRM1", "SF50",
    ]
    /// Wing on top: the Cessna singles, the Super Cub, the Caravan.
    static let highWingTypes: Set<String> = [
        "C150", "C152", "C162", "C170", "C172", "C177", "C180", "C182", "C185", "C206", "C207", "C208",
        "C210", "PA18", "T206", "T207", "T210",
    ]
    /// Wing underneath: the Piper Cherokee family, Beech Bonanzas, Mooneys,
    /// Cirrus, Diamond, Van's, Grumman, Robin, Socata and the Pilatus PC-12.
    static let lowWingTypes: Set<String> = [
        "AA5", "BE33", "BE35", "BE36", "DA20", "DA40", "DR40", "M20P", "M20T", "P28A", "P28B", "P28R",
        "P28T", "P32R", "PA24", "PA32", "PA34", "PA38", "PA44", "PA46", "PC12", "RV7", "RV8", "RV10", "S22T", "SR20",
        "SR22", "TB20", "TBM7", "TBM8", "TBM9",
    ]
    static let rotorcraftTypes: Set<String> = [
        "A109", "A119", "A139", "A169", "A189", "AS32", "AS3B", "AS50", "AS55", "AS65",
        "B06", "B06T", "B105", "B212", "B222", "B230", "B407", "B412", "B427", "B429", "B430", "B47G",
        "B505", "BK17", "EC20", "EC25", "EC30", "EC35", "EC45", "EC55", "EC75", "EN28", "EN48",
        "G2CA", "H47", "H500", "H53", "H60", "H64", "MD52", "MD60", "R22", "R44", "R66",
        "S61", "S70", "S76", "S92", "UH1", "UH1Y", "V22",
    ]

    /// What to write beside it. An address that starts with "~" is made up by the
    /// feed for an aircraft that sends none of its own, so it is not a name.
    public var label: String {
        callsign ?? registration ?? (id.hasPrefix("~") ? typeCode ?? "No ID" : id.uppercased())
    }
    public var lookDirection: String { Geometry.compassPoint(bearingDegrees) }
    /// Steep enough that you'd have to properly crane your neck.
    public var isOverhead: Bool { elevationDegrees >= 60 }
    /// An airliner stops being resolvable to the naked eye past roughly this range.
    public var isPlausiblyVisible: Bool { slantRangeKm <= 50 }
}

extension Sighting {
    /// Which way its outline points in a view that looks out at the horizon, in
    /// degrees clockwise from up the screen: level, nose to the right or to the left,
    /// whichever way it is crossing the sky from where you stand.
    ///
    /// It used to turn with the compass track, so one flying toward you pointed
    /// down the screen and looked as if it were diving at the rooftops. Seen from
    /// the side an aircraft is level whichever way it is going.
    public var horizonHeadingDegrees: Double? {
        guard let trackDegrees else { return nil }
        return sin((trackDegrees - bearingDegrees) * .pi / 180) >= 0 ? 90 : 270
    }
}

extension Sighting {
    /// - Parameter heightCorrectionFeet: added to a reported altitude to give the height above
    ///   the observer. See `SkyConditions.heightCorrectionFeet`.
    public init?(aircraft a: Aircraft, observer: Coordinate, sources: [String],
                 heightCorrectionFeet: Double = 0) {
        guard let coordinate = a.coordinate else { return nil }
        // alt_baro can read slightly negative near sea level in low pressure,
        // which would otherwise yield a negative elevation angle.
        let altitudeFeet = max(0, a.altitudeFeet ?? 0)
        let groundKm = Geometry.distanceKm(observer, coordinate)
        let heightFeet = a.altitudeFeet.map { max(0, $0 + heightCorrectionFeet) } ?? 0
        let altitudeKm = heightFeet * Geometry.feetToKm

        self.id = a.hex
        self.callsign = a.callsign
        self.registration = a.registration
        self.typeCode = a.typeCode
        self.description = a.description
        self.coordinate = coordinate
        self.altitudeFeet = altitudeFeet
        self.altitudeIsKnown = a.altitudeFeet != nil
        self.heightFeet = heightFeet
        self.groundSpeedKnots = a.groundSpeedKnots
        self.trackDegrees = a.trackDegrees
        self.groundDistanceKm = groundKm
        self.slantRangeKm = (groundKm * groundKm + altitudeKm * altitudeKm).squareRoot()
        self.elevationDegrees = groundKm == 0 ? 90 : Geometry.degrees(atan2(altitudeKm, groundKm))
        self.bearingDegrees = Geometry.bearingDegrees(from: observer, to: coordinate)
        self.sources = sources
        self.category = a.category
        self.isMilitary = a.isMilitary
        self.hasEmergency = a.hasEmergency
        self.closestApproach = Sighting.closestApproach(
            observer: observer, coordinate: coordinate, altitudeFeet: heightFeet,
            groundSpeedKnots: a.groundSpeedKnots, trackDegrees: a.trackDegrees,
            verticalRateFeetPerMinute: a.verticalRateFeetPerMinute)
    }

    /// Minimise |p + v·t| in a local flat frame. Good to well under a percent inside ~100 km.
    static func closestApproach(observer: Coordinate, coordinate: Coordinate,
                                altitudeFeet: Double, groundSpeedKnots: Double?,
                                trackDegrees: Double?,
                                verticalRateFeetPerMinute: Double?) -> ClosestApproach? {
        guard let speed = groundSpeedKnots, let track = trackDegrees, speed > 0 else { return nil }

        let east = (coordinate.longitude - observer.longitude)
            * Geometry.kmPerDegreeLatitude * cos(Geometry.radians(observer.latitude))
        let north = (coordinate.latitude - observer.latitude) * Geometry.kmPerDegreeLatitude

        let vEast = speed * Geometry.knotsToKmPerSecond * sin(Geometry.radians(track))
        let vNorth = speed * Geometry.knotsToKmPerSecond * cos(Geometry.radians(track))
        let speedSquared = vEast * vEast + vNorth * vNorth
        guard speedSquared > 0 else { return nil }

        let t = -(east * vEast + north * vNorth) / speedSquared
        let closestEast = east + vEast * t
        let closestNorth = north + vNorth * t
        let ground = (closestEast * closestEast + closestNorth * closestNorth).squareRoot()
        let altitude = max(0, altitudeFeet + ((verticalRateFeetPerMinute ?? 0) / 60) * t)

        return ClosestApproach(
            secondsAway: t,
            groundDistanceKm: ground,
            altitudeFeet: altitude,
            elevationDegrees: ground == 0 ? 90
                : Geometry.degrees(atan2(altitude * Geometry.feetToKm, ground)),
            bearingDegrees: (Geometry.degrees(atan2(closestEast, closestNorth)) + 360)
                .truncatingRemainder(dividingBy: 360))
    }
}
