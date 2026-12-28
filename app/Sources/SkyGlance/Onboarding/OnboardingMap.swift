import MapKit
import OverheadKit
import SwiftUI

/// The two eyes looking up at the one plane worth seeing, drawn rather than
/// loaded, so it is sharp at any size and takes the colours of where it sits.
/// The proportions are those of the logo files.
struct BrandMark: View {
    var height: CGFloat = 18
    var eye = Color(hex: 0xF4F7FF)
    var pupil = Color(hex: 0x0A0E24)
    var plane = SkyTheme.amber

    var body: some View {
        Canvas { context, size in
            let scale = size.height / 742.5
            func circle(_ x: Double, _ y: Double, _ r: Double) -> Path {
                Path(ellipseIn: CGRect(x: (x - 17 - r) * scale, y: (y - 166.75 - r) * scale,
                                       width: 2 * r * scale, height: 2 * r * scale))
            }
            context.fill(circle(282, 652, 216), with: .color(eye))
            context.fill(circle(742, 652, 216), with: .color(eye))
            context.fill(circle(337.19, 602.7, 112), with: .color(pupil))
            context.fill(circle(780.31, 588.69, 112), with: .color(pupil))
            context.fill(circle(836, 300, 92), with: .color(plane))
        }
        .frame(width: height * 990 / 742.5, height: height)
        .accessibilityHidden(true)
    }
}

/// The eyes with the name beside them.
struct Wordmark: View {
    var height: CGFloat = 20
    var ink: Color = .white
    var pupil = Color(hex: 0x0A0E24)

    var body: some View {
        HStack(spacing: height * 0.42) {
            BrandMark(height: height, eye: ink, pupil: pupil)
            Text("SkyGlance")
                .font(SkyFont.headline(height * 1.3))
                .foregroundStyle(ink)
        }
        .accessibilityElement()
        .accessibilityLabel("SkyGlance")
    }
}

/// Places Apple Maps offers for what has been typed so far: addresses, buildings
/// and landmarks, to pick from rather than hope the first match is the one meant.
@MainActor
final class PlaceSuggestions: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published private(set) var found: [MKLocalSearchCompletion] = []
    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.resultTypes = [.address, .pointOfInterest]
        completer.delegate = self
    }

    func look(for typed: String) {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        // Coordinates are not a name to complete, and two letters match everything.
        if typed.count < 3 || typed.first.map({ $0.isNumber || $0 == "-" || $0 == "+" }) == true && typed.contains(where: { $0 == "," || $0 == "." }) && !typed.contains(where: \.isLetter) {
            completer.cancel()
            found = []
        } else {
            completer.queryFragment = typed
        }
    }

    func clear() {
        completer.cancel()
        found = []
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let results = Array(completer.results.prefix(5))
        Task { @MainActor in self.found = results }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in self.found = [] }
    }
}

/// A real map of the spot, north up, with the part of the sky that can be seen
/// from it drawn as a wedge. Dragging anywhere turns the wedge that way, so the
/// streets and the river say which way the window faces.
struct FacingMap: View {
    let spot: Coordinate
    @Binding var facing: Double
    @Binding var width: Double

    /// How far the wedge reaches, and how much ground the map shows top to bottom.
    private static let reach = 2_400.0
    private static let shown = 6_400.0

    private var centre: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: spot.latitude, longitude: spot.longitude)
    }

    private func place(bearing: Double, metres: Double) -> CLLocationCoordinate2D {
        let b = bearing * .pi / 180
        let north = metres * cos(b) / 111_320
        let east = metres * sin(b) / (111_320 * max(0.2, cos(spot.latitude * .pi / 180)))
        return CLLocationCoordinate2D(latitude: spot.latitude + north, longitude: spot.longitude + east)
    }

    private var wedge: [CLLocationCoordinate2D] {
        let half = min(180, width / 2)
        var points = half >= 180 ? [] : [centre]
        for step in stride(from: -half, through: half, by: 3) {
            points.append(place(bearing: facing + step, metres: Self.reach))
        }
        return points
    }

    var body: some View {
        GeometryReader { geometry in
            Map(initialPosition: .region(MKCoordinateRegion(center: centre, latitudinalMeters: Self.shown,
                                                            longitudinalMeters: Self.shown)),
                interactionModes: []) {
                MapPolygon(coordinates: wedge)
                    .foregroundStyle(SkyTheme.amber.opacity(0.26))
                    .stroke(SkyTheme.amber, lineWidth: 2.5)
                Annotation("Your spot", coordinate: centre, anchor: .center) {
                    Circle().fill(SkyTheme.amber)
                        .overlay(Circle().stroke(Color(hex: 0x070D1F), lineWidth: 2))
                        .frame(width: 16, height: 16)
                }
                .annotationTitles(.hidden)
                if width < 360 {
                    Annotation("The way you look", coordinate: place(bearing: facing, metres: Self.reach), anchor: .center) {
                        Circle().fill(.white)
                            .overlay(Circle().stroke(SkyTheme.amber, lineWidth: 3))
                            .frame(width: 20, height: 20)
                            .shadow(color: .black.opacity(0.4), radius: 4, y: 1)
                    }
                    .annotationTitles(.hidden)
                }
            }
            .mapStyle(.standard(elevation: .flat, pointsOfInterest: .all, showsTraffic: false))
            // A new spot is a new map: the starting position is only read once.
            .id("\(spot.latitude),\(spot.longitude)")
            .overlay(alignment: .topTrailing) {
                Text("North is up")
                    .font(SkyFont.text(12, weight: .semibold))
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Color(hex: 0x070D1F).opacity(0.7), in: Capsule())
                    .padding(.trailing, 44).padding(.top, 44)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let dx = drag.location.x - geometry.size.width / 2
                let dy = drag.location.y - geometry.size.height / 2
                // Right on the spot there is no direction to read.
                guard hypot(dx, dy) > 14 else { return }
                facing = (atan2(dx, -dy) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
                if width >= 360 { width = 140 }
            })
        }
        .accessibilityElement()
        .accessibilityLabel("The direction you look, on a map of your spot")
        .accessibilityValue(width >= 360 ? "All around" : LookWords.compass(facing))
        .accessibilityAdjustableAction { direction in
            facing = (facing + (direction == .increment ? 10 : 350)).truncatingRemainder(dividingBy: 360)
            if width >= 360 { width = 140 }
        }
    }
}
