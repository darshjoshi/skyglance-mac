import Foundation

/// The words that tell someone where to look.
///
/// A bearing in degrees means nothing to a person at a window. "Southeast, three
/// and a half fists up" does: a fist held at arm's length covers about ten degrees.
public enum LookWords {
    private static let words = ["north", "northeast", "east", "southeast",
                                "south", "southwest", "west", "northwest"]

    /// "southeast" for 135. Eight points: finer than that is more than anyone can face.
    public static func compass(_ bearingDegrees: Double) -> String {
        let turned = bearingDegrees.truncatingRemainder(dividingBy: 360)
        let positive = turned < 0 ? turned + 360 : turned
        return words[Int((positive / 45).rounded()) % 8]
    }

    /// "Look southeast, 35° up".
    public static func headline(bearingDegrees: Double, elevationDegrees: Double) -> String {
        "Look \(compass(bearingDegrees)), \(Int(elevationDegrees.rounded()))° up"
    }

    /// "Southeast, 35° up", for a row in a list.
    public static func place(bearingDegrees: Double, elevationDegrees: Double) -> String {
        let word = compass(bearingDegrees)
        return word.prefix(1).uppercased() + word.dropFirst()
            + ", \(Int(elevationDegrees.rounded()))° up"
    }

    /// "Three and a half fists up", or nil where fists stop helping: too near the
    /// horizon to count one, or so high that you are simply looking up.
    public static func fists(elevationDegrees: Double) -> String? {
        let names = ["One fist", "One and a half fists", "Two fists", "Two and a half fists",
                     "Three fists", "Three and a half fists", "Four fists"]
        let halves = Int((elevationDegrees / 5).rounded())
        guard halves >= 2, halves - 2 < names.count else { return nil }
        return names[halves - 2] + " up"
    }

    /// "Dubai to New York", when both ends of the route are known by a name a person would use.
    /// An aircraft type, short enough to head a line.
    ///
    /// The registers write "AIRBUS HELICOPTERS EC-135/635" and "BOMBARDIER BD-100
    /// Challenger 350": the maker shouted, then the model. The maker's words are
    /// dropped, however many there are, and the model is left as it was written.
    /// A name that is one word, or that would shrink to almost nothing, is kept whole.
    public static func typeName(_ description: String) -> String {
        let words = description.split(separator: " ")
        // A maker's word is capital letters and nothing else. "737" and "A-320neo" are not.
        let makers = words.prefix { word in
            word.count > 1 && word.allSatisfy { $0.isLetter && $0.isUppercase || $0 == "-" || $0 == "." }
                && word.contains { $0.isLetter }
        }.count
        let kept = words.dropFirst(max(0, min(makers, words.count - 1))).joined(separator: " ")
        return withoutVariantList(kept.count >= 3 ? kept : description)
    }

    /// "PA-28-201T/235/236" lists every variant a type code covers, which nobody
    /// says. The list goes, and so does the variant it began with: "PA-28".
    static func withoutVariantList(_ name: String) -> String {
        guard let slash = name.firstIndex(of: "/") else { return name }
        let first = name[..<slash]
        let parts = first.split(separator: "-")
        if parts.count >= 3 { return parts.prefix(2).joined(separator: "-") }
        return first.count >= 3 ? String(first) : name
    }

    /// A name for a type code, for the feeds that send the code alone: "A21N" is
    /// what a controller types, not what anyone calls the aircraft. Only the
    /// types met most often; anything else keeps its code.
    public static func typeName(code: String) -> String? {
        commonTypes[code.uppercased()]
    }

    static let commonTypes: [String: String] = [
        "A19N": "A319neo", "A20N": "A320neo", "A21N": "A321neo", "A318": "A318", "A319": "A319",
        "A320": "A320", "A321": "A321", "A332": "A330-200", "A333": "A330-300", "A338": "A330-800",
        "A339": "A330-900", "A342": "A340-200", "A343": "A340-300", "A345": "A340-500", "A346": "A340-600",
        "A359": "A350-900", "A35K": "A350-1000", "A388": "A380", "BCS1": "A220-100", "BCS3": "A220-300",
        "B37M": "737 MAX 7", "B38M": "737 MAX 8", "B39M": "737 MAX 9", "B3XM": "737 MAX 10",
        "B712": "717", "B732": "737-200", "B733": "737-300", "B734": "737-400", "B735": "737-500",
        "B736": "737-600", "B737": "737-700", "B738": "737-800", "B739": "737-900",
        "B744": "747-400", "B748": "747-8", "B752": "757-200", "B753": "757-300",
        "B762": "767-200", "B763": "767-300", "B764": "767-400",
        "B772": "777-200", "B77L": "777-200LR", "B773": "777-300", "B77W": "777-300ER",
        "B788": "787-8 Dreamliner", "B789": "787-9 Dreamliner", "B78X": "787-10 Dreamliner",
        "E135": "ERJ-135", "E145": "ERJ-145", "E170": "E170", "E75L": "E175", "E75S": "E175",
        "E190": "E190", "E195": "E195", "E290": "E190-E2", "E295": "E195-E2",
        "CRJ2": "CRJ-200", "CRJ7": "CRJ-700", "CRJ9": "CRJ-900", "CRJX": "CRJ-1000",
        "AT43": "ATR 42", "AT45": "ATR 42", "AT46": "ATR 42", "AT72": "ATR 72", "AT75": "ATR 72",
        "AT76": "ATR 72", "DH8A": "Dash 8-100", "DH8B": "Dash 8-200", "DH8C": "Dash 8-300",
        "DH8D": "Dash 8-400", "MD11": "MD-11", "A306": "A300-600", "A30B": "A300", "A310": "A310",
        "C172": "Cessna 172", "C182": "Cessna 182", "C208": "Cessna Caravan", "P28A": "Piper Cherokee",
        "P28B": "Piper Cherokee", "P28R": "Piper Arrow", "P28T": "Piper Turbo Arrow", "PA32": "Piper Cherokee Six",
        "P32R": "Piper Saratoga", "PA24": "Piper Comanche", "PA46": "Piper Malibu", "PA38": "Piper Tomahawk",
        "PA18": "Piper Super Cub", "PA34": "Piper Seneca", "PA44": "Piper Seminole",
        "SR20": "Cirrus SR20", "SR22": "Cirrus SR22", "PC12": "Pilatus PC-12", "PC24": "Pilatus PC-24",
        "BE20": "King Air 200", "B350": "King Air 350", "C25A": "Citation CJ2", "C25B": "Citation CJ3",
        "C25C": "Citation CJ4", "C56X": "Citation Excel", "C68A": "Citation Latitude",
        "C700": "Citation Longitude", "C750": "Citation X", "E55P": "Phenom 300", "E50P": "Phenom 100",
        "CL30": "Challenger 300", "CL35": "Challenger 350", "CL60": "Challenger 600",
        "GLEX": "Global Express", "GL5T": "Global 5000", "GL7T": "Global 7500",
        "GLF4": "Gulfstream IV", "GLF5": "Gulfstream V", "GLF6": "Gulfstream G650",
        "F2TH": "Falcon 2000", "F900": "Falcon 900", "FA7X": "Falcon 7X", "FA8X": "Falcon 8X",
        "LJ35": "Learjet 35", "LJ45": "Learjet 45", "LJ60": "Learjet 60", "LJ75": "Learjet 75",
        "A400": "A400M Atlas", "C130": "C-130 Hercules", "C30J": "C-130J Hercules", "C17": "C-17 Globemaster",
        "K35R": "KC-135 Stratotanker", "A124": "An-124", "IL76": "Il-76", "B52": "B-52",
        "EC35": "EC135", "EC45": "EC145", "EC30": "EC130", "AS50": "AS350", "AS65": "Dauphin",
        "A139": "AW139", "A169": "AW169", "A109": "AW109", "B06": "Bell 206", "B407": "Bell 407",
        "B429": "Bell 429", "R22": "Robinson R22", "R44": "Robinson R44", "R66": "Robinson R66",
        "S76": "Sikorsky S-76", "S92": "Sikorsky S-92", "H60": "Black Hawk", "H47": "Chinook",
    ]

    public static func route(_ route: RouteInfo?) -> String? {
        guard let route, let from = route.origin.flatMap(name), let to = route.destination.flatMap(name) else {
            return nil
        }
        guard from == to else { return "\(from) to \(to)" }
        // "New York to New York" says nothing. Two fields in one city are told
        // apart by their own names; one field twice is a flight that comes back.
        if let a = route.origin?.name, let b = route.destination?.name, a != b { return "\(a) to \(b)" }
        return "Round trip from \(from)"
    }

    private static func name(_ airport: AirportRef) -> String? {
        airport.municipality ?? airport.name ?? airport.iata ?? airport.icao
    }

    /// What the sky is like, in a sentence.
    public static func conditions(_ c: SkyConditions) -> String {
        let seeing: String
        if !c.isDaylight { seeing = c.cloudCoverPercent > 80 ? "Dark and overcast." : "Dark. Look for the lights." }
        else if c.cloudCoverPercent > 80 { seeing = "Overcast." }
        else if c.cloudCoverPercent > 40 { seeing = "Broken cloud." }
        else { seeing = "Clear enough to see." }
        let visibility = Distance.formatWhole(kilometres: c.visibilityMetres / 1000)
        return "\(seeing) \(c.cloudCoverPercent)% cloud, \(visibility) visibility."
    }
}
