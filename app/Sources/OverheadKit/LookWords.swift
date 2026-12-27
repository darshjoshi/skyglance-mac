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
        return kept.count >= 3 ? kept : description
    }

    public static func route(_ route: RouteInfo?) -> String? {
        guard let route, let from = route.origin.flatMap(name), let to = route.destination.flatMap(name) else {
            return nil
        }
        return "\(from) to \(to)"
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
