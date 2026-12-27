import Foundation

public extension Sighting {
    /// How large it looks, in milliradians: wingspan over distance. The full moon is about 9.
    ///
    /// The feeds carry no dimensions, so the span is typical for the ADS-B size class.
    /// That is close enough to rank by: an airliner at 10 km and a Cessna at 3 km look
    /// about the same size.
    var apparentSize: Double { typicalSpanMetres / max(0.05, slantRangeKm) }

    private var typicalSpanMetres: Double {
        switch category {
        case "A1": return 11        // light: C172, PA-28
        case "A2": return 20        // small: business jets, turboprops
        case "A3", "A4": return 36  // 737, A320, 757
        case "A5": return 62        // 777, A350, 747
        case "A6", "A7": return 13  // fighters, helicopters
        default: return 20
        }
    }

    /// Will pass steeply overhead inside the window a straight-line prediction can be trusted for.
    var isComingOver: Bool {
        guard !isOverhead, let approach = closestApproach else { return false }
        return approach.isApproaching
            && approach.secondsAway <= trustedPredictionWindow
            && approach.elevationDegrees >= 40
    }

    var isRareType: Bool { rareTypeCodes.contains(typeCode?.uppercased() ?? "") }

    /// Big enough and high enough to pick out by eye, whatever the weather is doing.
    ///
    /// Not a question of elevation alone. Most of what is worth seeing near a city is low:
    /// over a minute at Heathrow, none of 75 airborne aircraft was above 60°, while airliners
    /// passed 2.5 km away.
    var isLargeEnoughToSee: Bool {
        guard elevationDegrees >= BestInView.lowestElevation else { return false }
        if isOverhead { return true }
        let smallest = isRareType || isMilitary
            ? BestInView.smallestSizeIfNotable : BestInView.smallestSize
        return apparentSize >= smallest
    }
}

public extension SkyConditions {
    /// What hides an aircraft from someone on the ground, or nil if nothing does.
    func obstruction(of s: Sighting) -> String? {
        if let reason = obstruction(altitudeFeet: s.heightFeet, policy: AlertPolicy()) {
            return reason
        }
        // Many weather models stop counting at 10 km, so a reading near that means "at
        // least", not "haze begins here".
        let visibilityKm = visibilityMetres / 1000
        return visibilityKm < 9.5 && s.slantRangeKm > visibilityKm ? "too hazy to see" : nil
    }
}

/// The one aircraft most worth looking at, from everything inside the viewing arc.
public struct BestInView: Sendable {
    public let sighting: Sighting
    /// Why it can't be seen right now. Set only when nothing better is visible.
    public let obstruction: String?

    /// Below this, houses and trees are in the way.
    static let lowestElevation = 1.0
    /// About a third of the moon's width: an airliner at 12 km, a light aircraft at under 4.
    static let smallestSize = 3.0
    /// You would reach for binoculars for these.
    static let smallestSizeIfNotable = 1.5
    /// How much better a challenger must be. Two aircraft of similar appeal would
    /// otherwise trade places on every poll.
    private static let margin = 1.25

    public static func pick(from visible: [Sighting], conditions: SkyConditions?,
                            keeping current: String? = nil,
                            isNewType: (Sighting) -> Bool = { _ in false }) -> BestInView? {
        let ranked = visible.filter(isCandidate).map { s in
            (sighting: s, obstruction: conditions?.obstruction(of: s),
             appeal: appeal(of: s, isNewType: isNewType(s)))
        }
        let clear = ranked.filter { $0.obstruction == nil }
        let pool = clear.isEmpty ? ranked : clear
        guard let best = pool.max(by: { $0.appeal < $1.appeal }) else { return nil }
        if let incumbent = pool.first(where: { $0.sighting.id == current }),
           incumbent.appeal * margin >= best.appeal {
            return BestInView(sighting: incumbent.sighting, obstruction: incumbent.obstruction)
        }
        return BestInView(sighting: best.sighting, obstruction: best.obstruction)
    }

    private static func isCandidate(_ s: Sighting) -> Bool {
        guard s.elevationDegrees >= lowestElevation else { return false }
        return s.isLargeEnoughToSee || s.isComingOver || (s.hasEmergency && s.isPlausiblyVisible)
    }

    private static func appeal(of s: Sighting, isNewType: Bool) -> Double {
        // Past this size it fills the view either way, and a helicopter over the roof should
        // not hide a 747 a kilometre behind it.
        var appeal = min(s.apparentSize, 40)
        // Technically above the horizon, but easily lost behind it.
        if s.elevationDegrees < 3 { appeal /= 2 }
        if s.isOverhead || s.isComingOver { appeal += 4 }
        if isNewType { appeal += 6 }
        if s.isMilitary { appeal += 8 }
        if s.isRareType { appeal += 12 }
        if s.hasEmergency { appeal += 100 }
        return appeal
    }
}
