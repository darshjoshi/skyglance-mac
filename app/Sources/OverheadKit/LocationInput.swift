import Foundation

/// Parsing for the one thing every user has to type. Lives here rather than in a
/// view because two screens now take it — first-run setup and settings — and
/// because "did the user type a valid place" is worth testing without a UI.
public enum LocationInput {

    public enum Problem: Equatable, Error {
        case empty
        case notTwoNumbers
        case latitudeOutOfRange
        case longitudeOutOfRange

        public var message: String {
            switch self {
            case .empty:
                return "Enter a latitude and longitude."
            case .notTwoNumbers:
                return "Expected two numbers separated by a comma, like 51.4700, -0.4543"
            case .latitudeOutOfRange:
                return "Latitude must be between -90 and 90."
            case .longitudeOutOfRange:
                return "Longitude must be between -180 and 180."
            }
        }
    }

    /// Accepts "51.47, -0.4543" and the shapes people actually paste: extra
    /// whitespace, a space instead of a comma, and the degree signs and compass
    /// letters that come with a copy out of Apple Maps or Wikipedia.
    public static func parse(_ text: String) -> Result<Coordinate, Problem> {
        let cleaned = text
            .replacingOccurrences(of: "°", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return .failure(.empty) }

        let parts = cleaned
            .split(whereSeparator: { $0 == "," || $0.isWhitespace })
            .map(String.init)
        // "74.03° W" has become two parts by now, so put the letter back on its number.
        let numbers = parts.reduce(into: [String]()) { joined, part in
            if part.count == 1, "NSEWnsew".contains(part), !joined.isEmpty {
                joined[joined.count - 1] += part
            } else {
                joined.append(part)
            }
        }
        guard numbers.count == 2,
              let latitude = degrees(numbers[0], positive: "N", negative: "S"),
              let longitude = degrees(numbers[1], positive: "E", negative: "W") else {
            return .failure(.notTwoNumbers)
        }
        guard abs(latitude) <= 90 else { return .failure(Problem.latitudeOutOfRange) }
        guard abs(longitude) <= 180 else { return .failure(Problem.longitudeOutOfRange) }
        return .success(Coordinate(latitude: latitude, longitude: longitude))
    }

    /// "74.03W" is -74.03. A letter and a minus sign together contradict each other,
    /// so that is refused rather than guessed at.
    private static func degrees(_ text: String, positive: Character,
                                negative: Character) -> Double? {
        guard let last = text.uppercased().last, last == positive || last == negative else {
            return Double(text)
        }
        guard let value = Double(text.dropLast()), value.sign == .plus else { return nil }
        return last == negative ? -value : value
    }

    /// The same place with the longitude's sign flipped, when that is probably what
    /// was meant: the Mac's clock is nowhere near the longitude given, and is close
    /// to its mirror image. New York typed without its minus sign is a valley in
    /// Kyrgyzstan with no receivers, which looks exactly like an empty sky.
    ///
    /// Time zones follow borders rather than meridians, so both limits are loose.
    /// Near Greenwich the two readings are too close to tell apart, and this says
    /// nothing.
    public static func likelyIntended(_ c: Coordinate,
                                      in zone: TimeZone = .current,
                                      at date: Date = Date()) -> Coordinate? {
        let standardOffset = Double(zone.secondsFromGMT(for: date))
            - zone.daylightSavingTimeOffset(for: date)
        let expected = standardOffset / 240  // the Earth turns one degree in 240 s
        func distance(_ longitude: Double) -> Double {
            abs((longitude - expected).remainder(dividingBy: 360))
        }
        guard distance(c.longitude) > 60, distance(-c.longitude) < 40 else { return nil }
        return Coordinate(latitude: c.latitude, longitude: -c.longitude)
    }

    /// How a coordinate is shown back to the user, and what goes in the field
    /// when settings opens on an existing location.
    public static func format(_ c: Coordinate) -> String {
        String(format: "%.5f, %.5f", c.latitude, c.longitude)
    }

    /// Placeholder text. Heathrow: busy, public, and obviously not the user's house.
    public static let example = "51.47000, -0.45430"
}
