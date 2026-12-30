// Threshold tuning tool. Samples a real sky and reports how many aircraft would
// clear the alert bar, so the policy can be set from evidence rather than
// guesswork.
//
//   swift run skyprobe <lat> <lon> [minutes] [facing] [halfWidth]
//   swift run skyprobe surroundings <lat> <lon>
//
// Omit facing and halfWidth to score the whole sky; supply them to model a
// one-sided view, e.g. `skyprobe 51.47 -0.4543 5 90 110` for east ±110°.
import Foundation
import OverheadKit

let args = CommandLine.arguments

// `skyprobe surroundings <lat> <lon>` fetches the buildings around a spot, as the
// app does once for a new spot, and says what it found. Nothing is kept.
if args.count >= 4, args[1] == "surroundings", let lat = Double(args[2]), let lon = Double(args[3]) {
    let started = Date()
    do {
        let found = try await SurroundingsClient(folder: nil)
            .surroundings(near: Coordinate(latitude: lat, longitude: lon))
        let seconds = Date().timeIntervalSince(started)
        print("release \(found.release), centre \(found.latitude), \(found.longitude), "
              + String(format: "%.1f s", seconds))
        print("\(found.buildingCount) buildings within \(Int(Surroundings.reachMetres)) m, "
              + "\(Int(found.knownHeightShare * 100))% with a recorded height, \(found.points.count / 3) points")
        print("skyline worth drawing: \(found.hasSkyline)")
        for bearing in stride(from: 0.0, to: 360.0, by: 30.0) {
            let window = stride(from: bearing - 15, to: bearing + 15, by: Surroundings.skylineStep)
                .map { found.skylineElevation(bearingDegrees: $0) }
            print(String(format: "  %3.0f°  highest %5.2f°  typical %5.2f°", bearing,
                         window.max() ?? 0, window.sorted()[window.count / 2]))
        }
        exit(0)
    } catch {
        print("failed: \(error)")
        exit(1)
    }
}
guard args.count >= 3, let lat = Double(args[1]), let lon = Double(args[2]) else {
    print("usage: skyprobe <lat> <lon> [minutes] [facing] [halfWidth]")
    exit(1)
}
let minutes = args.count >= 4 ? (Double(args[3]) ?? 5) : 5
let observer = Coordinate(latitude: lat, longitude: lon)
let profile: ViewingProfile = {
    guard args.count >= 6, let facing = Double(args[4]),
          let halfWidth = Double(args[5]) else { return .allSky }
    return ViewingProfile(bearingCenter: facing, bearingHalfWidth: halfWidth,
                          minimumElevation: 0)
}()
let scorer = InterestScorer()
let policy = AlertPolicy()

let client = FeedClient()
let weather = WeatherClient()
let conditions = await weather.conditions(at: observer)
if let conditions {
    print("Conditions: \(conditions.summary)")
    print("Ground \(Int(conditions.groundElevationMetres)) m, pressure "
          + "\(conditions.seaLevelPressureHPa.map { "\(Int($0)) hPa" } ?? "unknown"): "
          + "\(Int(conditions.heightCorrectionFeet)) ft added to reported altitudes\n")
}

var qualifying: [String: (Interest, Sighting)] = [:]   // best score seen per aircraft
var seenTotal = Set<String>()
var seenVisible = Set<String>()
var rounds = 0
var best: BestInView?
var bestChanges: [String] = []
var roundsWithBest = 0
let logbook = try Logbook(url: nil)   // in memory: this never touches the app's own
let deadline = Date().addingTimeInterval(minutes * 60)

print("Sampling for \(Int(minutes)) minutes…")
while Date() < deadline {
    rounds += 1
    let snapshot = await client.snapshot(around: observer, radiusNauticalMiles: 40, background: true,
                                         heightCorrectionFeet: conditions?.heightCorrectionFeet ?? 0)
    let visible = snapshot.isStale ? [] : snapshot.sightings.filter(profile.canSee)
    let pick = BestInView.pick(from: visible, conditions: conditions, keeping: best?.sighting.id)
    if let pick {
        roundsWithBest += 1
        if pick.sighting.id != best?.sighting.id {
            let s = pick.sighting
            bestChanges.append(String(
                format: "  %-10@ %-5@ %6.0f ft  %4.1f km  %2.0f° %-3@  %@",
                s.label as NSString, (s.typeCode ?? "?") as NSString, s.altitudeFeet,
                s.slantRangeKm, s.elevationDegrees, s.lookDirection as NSString,
                (pick.obstruction ?? "") as NSString))
        }
    }
    best = pick
    // Unlike the app, logs without weather or daylight: this is for tuning what counts as in view.
    try logbook.record(visible.filter(\.isLargeEnoughToSee))
    for s in snapshot.sightings {
        seenTotal.insert(s.id)
        guard profile.canSee(s) else { continue }
        seenVisible.insert(s.id)
        // The same question the app asks before interrupting anyone.
        guard let interest = scorer.score(s),
              AlertCandidate(sighting: s, interest: interest).reasonToWait == nil else { continue }
        if let existing = qualifying[s.id], existing.0.score >= interest.score { continue }
        qualifying[s.id] = (interest, s)
    }
    try? await Task.sleep(nanoseconds: 5_000_000_000)
}

let clearing = qualifying.filter { $0.value.0.score >= policy.minimumScore }
let hours = minutes / 60
let ratePerHour = Double(clearing.count) / hours
let perWakingDay = ratePerHour * 16

// Popups run a looser policy than notifications, so reporting only the
// notification threshold understates them — and this tool exists precisely to
// set thresholds from evidence. Both are shown so the gap between them is
// visible while tuning.
let popupPolicy = AlertPolicy.popupDefaults
let popupClearing = qualifying.filter { $0.value.0.score >= popupPolicy.minimumScore }
let popupRate = Double(popupClearing.count) / hours

print("""

\(rounds) samples over \(Int(minutes)) min
  distinct aircraft seen        \(seenTotal.count)
  inside the visible arc       \(seenVisible.count)  (\(seenTotal.isEmpty ? 0 : seenVisible.count * 100 / seenTotal.count)% \
of all traffic — the rest is behind you)
  scored at all                 \(qualifying.count)

  notifications — cleared \(Int(policy.minimumScore)):  \(clearing.count)  \
(~\(String(format: "%.1f", ratePerHour))/hour, \(String(format: "%.0f", perWakingDay))/waking day)
     capped at \(policy.maximumPerDay)/day, \(Int(policy.minimumGap / 60))-min gap\
\(policy.requireDaylight ? ", daylight only" : "")
  popups        — cleared \(Int(popupPolicy.minimumScore)):  \(popupClearing.count)  \
(~\(String(format: "%.1f", popupRate))/hour, \(String(format: "%.0f", popupRate * 24))/day)
     capped at \(popupPolicy.maximumPerDay)/day, \(Int(popupPolicy.minimumGap / 60))-min gap\
\(popupPolicy.requireDaylight ? ", daylight only" : ", day and night")
""")

try logbook.closeAll()
let totals = try logbook.totals()
print("""

  something worth looking at in \(roundsWithBest) of \(rounds) samples
  close enough to log (whatever the weather)  \(totals.passes) passes, \(totals.types) types
""")
if !bestChanges.isEmpty {
    print("\nBest in view, in order:\n" + bestChanges.prefix(20).joined(separator: "\n"))
}

if !clearing.isEmpty {
    print("\nWhat would have alerted:")
    for (_, (interest, s)) in clearing.sorted(by: { $0.value.0.score > $1.value.0.score }).prefix(12) {
        print(String(format: "  %5.1f  %-10@ %-5@ %6.0f ft  %4.1f km  %2.0f° %-3@  %@",
                     interest.score, s.label as NSString, (s.typeCode ?? "?") as NSString,
                     s.altitudeFeet, s.slantRangeKm, s.elevationDegrees,
                     s.lookDirection as NSString, interest.reason as NSString))
    }
}

let byCategory = Dictionary(grouping: clearing.values, by: { $0.0.category })
if !byCategory.isEmpty {
    print("\nBy category: " + byCategory
        .map { "\($0.key.rawValue)×\($0.value.count)" }
        .sorted().joined(separator: ", "))
}
