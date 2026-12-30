import MapKit
import OverheadKit
import SwiftUI

/// The map view: Apple's map, flat and muted, with the buildings around the spot
/// as points of light and the aircraft over it.
///
/// This is MapKit's own view and not SwiftUI's `Map`, for two reasons. The
/// building points are several thousand dots that have to stay on their
/// buildings while the map is dragged, which is an overlay renderer's job. And
/// SwiftUI's map sometimes showed aircraft over no map at all on the first visit
/// to a place.
struct SkyMapView: NSViewRepresentable {
    let planes: [Observed]
    let selectedID: String?
    let profile: ViewingProfile
    let observer: Coordinate
    let surroundings: Surroundings?
    var onPick: (String) -> Void

    /// How much ground the map shows top to bottom when it opens: far enough to
    /// take in the aircraft worth looking for, near enough to see the streets.
    static let openingSpanMetres = 15_000.0

    func makeCoordinator() -> SkyMapController { SkyMapController() }

    func makeNSView(context: Context) -> MKMapView {
        let map = MKMapView()
        let style = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        style.pointOfInterestFilter = .excludingAll
        style.showsTraffic = false
        map.preferredConfiguration = style
        // Always the dark map, by day as well: the headline over it is white, and
        // the aircraft are what should catch the eye, not the roads.
        map.appearance = NSAppearance(named: .darkAqua)
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        map.showsCompass = false
        map.showsZoomControls = false
        map.delegate = context.coordinator
        map.register(PlaneMarkView.self, forAnnotationViewWithReuseIdentifier: PlaneMarkView.reuse)
        map.register(SpotMarkView.self, forAnnotationViewWithReuseIdentifier: SpotMarkView.reuse)
        map.setAccessibilityLabel("Map of the area around your spot, with planes over it")
        return map
    }

    func updateNSView(_ map: MKMapView, context: Context) {
        let controller = context.coordinator
        controller.onPick = onPick
        controller.show(observer: observer, on: map)
        controller.show(profile: profile, around: observer, on: map)
        controller.show(surroundings: surroundings, on: map)
        controller.show(planes: planes, selectedID: selectedID, on: map)
    }
}

/// Keeps what is on the map in step with the model, changing only what changed.
@MainActor final class SkyMapController: NSObject, MKMapViewDelegate {
    var onPick: (String) -> Void = { _ in }

    private var observer: Coordinate?
    private var spot: SpotAnnotation?
    private var wedge: MKPolygon?
    private var wedgeProfile: ViewingProfile?
    private var buildings: BuildingPoints?
    private var marks: [String: PlaneAnnotation] = [:]
    private var shownSelection: String?

    func show(observer: Coordinate, on map: MKMapView) {
        guard observer != self.observer else { return }
        self.observer = observer
        let centre = CLLocationCoordinate2D(latitude: observer.latitude, longitude: observer.longitude)
        // The view is wider than it is tall, so the width follows from the height.
        let aspect = map.bounds.height > 0 ? Double(map.bounds.width / map.bounds.height) : 2.5
        map.setRegion(MKCoordinateRegion(center: centre,
                                         latitudinalMeters: SkyMapView.openingSpanMetres,
                                         longitudinalMeters: SkyMapView.openingSpanMetres * aspect),
                      animated: false)
        if let spot { map.removeAnnotation(spot) }
        let placed = SpotAnnotation(coordinate: centre)
        map.addAnnotation(placed)
        spot = placed
        wedgeProfile = nil
    }

    /// The part of the ground under the visible sky: a wedge 30 km long.
    func show(profile: ViewingProfile, around observer: Coordinate, on map: MKMapView) {
        guard profile != wedgeProfile else { return }
        wedgeProfile = profile
        if let wedge { map.removeOverlay(wedge) }
        wedge = nil
        guard profile.bearingHalfWidth < 180 else { return }
        let half = profile.bearingHalfWidth
        let steps = max(2, Int(half / 5))
        var corners = [CLLocationCoordinate2D(latitude: observer.latitude, longitude: observer.longitude)]
        for i in 0...steps * 2 {
            let radians = (profile.bearingCenter - half + Double(i) * half / Double(steps)) * .pi / 180
            let km = 30.0
            corners.append(CLLocationCoordinate2D(
                latitude: observer.latitude + km * cos(radians) / 111.2,
                longitude: observer.longitude
                    + km * sin(radians) / (111.2 * max(0.05, cos(observer.latitude * .pi / 180)))))
        }
        let made = MKPolygon(coordinates: corners, count: corners.count)
        map.addOverlay(made, level: .aboveRoads)
        wedge = made
    }

    func show(surroundings: Surroundings?, on map: MKMapView) {
        guard surroundings != buildings?.surroundings else { return }
        if let buildings { map.removeOverlay(buildings) }
        buildings = nil
        guard let surroundings, !surroundings.points.isEmpty else { return }
        let made = BuildingPoints(surroundings)
        map.addOverlay(made, level: .aboveLabels)
        buildings = made
    }

    func show(planes: [Observed], selectedID: String?, on map: MKMapView) {
        var gone = marks
        for plane in planes {
            let s = plane.sighting
            let look = PlaneAnnotation.Look(
                name: s.label, spoken: s.spokenPlace, heading: s.trackDegrees ?? 0,
                size: s.markSize * 0.8, isSelected: plane.id == selectedID,
                isProminent: plane.id == selectedID || (plane.isVisible && s.isLargeEnoughToSee),
                isRotorcraft: s.isRotorcraft)
            let place = CLLocationCoordinate2D(latitude: s.coordinate.latitude, longitude: s.coordinate.longitude)
            if let mark = marks[plane.id] {
                gone[plane.id] = nil
                if mark.coordinate.latitude != place.latitude || mark.coordinate.longitude != place.longitude {
                    // Setting it inside an animation glides the mark there.
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 1
                        mark.coordinate = place
                    }
                }
                if mark.look != look {
                    mark.look = look
                    (map.view(for: mark) as? PlaneMarkView)?.show(look)
                }
            } else {
                let mark = PlaneAnnotation(id: plane.id, coordinate: place, look: look)
                marks[plane.id] = mark
                map.addAnnotation(mark)
            }
        }
        for (id, mark) in gone {
            map.removeAnnotation(mark)
            marks[id] = nil
        }
        // A plane picked on the dome can be far outside the opening view of the
        // map. Once per pick, widen the map to hold it and the spot together.
        // Not before the map has a size: a map that has just been made has none,
        // and fitting anything into it then is lost at its first layout.
        if selectedID != shownSelection, map.bounds.width > 1, map.window != nil {
            shownSelection = selectedID
            if let id = selectedID, let mark = marks[id], let spot,
               !map.visibleMapRect.contains(MKMapPoint(mark.coordinate)) {
                // With room round both: the headline and the buttons lie over the
                // map's top, and a mark on the very edge is half a mark.
                let a = MKMapPoint(spot.coordinate), b = MKMapPoint(mark.coordinate)
                let both = MKMapRect(x: min(a.x, b.x), y: min(a.y, b.y),
                                     width: max(abs(a.x - b.x), 1), height: max(abs(a.y - b.y), 1))
                map.setVisibleMapRect(both, edgePadding: NSEdgeInsets(top: 110, left: 110, bottom: 70, right: 110),
                                      animated: true)
            }
        }
    }

    // MARK: - MKMapViewDelegate

    func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
        if let points = overlay as? BuildingPoints { return BuildingPointsRenderer(points) }
        if let polygon = overlay as? MKPolygon {
            let renderer = MKPolygonRenderer(polygon: polygon)
            renderer.fillColor = NSColor(SkyTheme.amber).withAlphaComponent(0.14)
            renderer.strokeColor = NSColor(SkyTheme.amber).withAlphaComponent(0.5)
            renderer.lineWidth = 1
            return renderer
        }
        return MKOverlayRenderer(overlay: overlay)
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        if let mark = annotation as? PlaneAnnotation {
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: PlaneMarkView.reuse, for: mark)
            (view as? PlaneMarkView)?.show(mark.look)
            return view
        }
        if annotation is SpotAnnotation {
            return mapView.dequeueReusableAnnotationView(withIdentifier: SpotMarkView.reuse, for: annotation)
        }
        return nil
    }

    func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
        // Selection is only how a click arrives. The model decides what is chosen,
        // and letting go here means the same aircraft can be clicked again.
        guard let annotation = view.annotation else { return }
        mapView.deselectAnnotation(annotation, animated: false)
        if let mark = annotation as? PlaneAnnotation { onPick(mark.id) }
    }
}

// MARK: - Aircraft and the spot

final class PlaneAnnotation: NSObject, MKAnnotation {
    struct Look: Equatable {
        var name: String
        var spoken: String
        var heading: Double
        var size: CGFloat
        var isSelected: Bool
        var isProminent: Bool
        var isRotorcraft: Bool
    }

    let id: String
    /// MapKit watches this, and moves the mark when it changes.
    @objc dynamic var coordinate: CLLocationCoordinate2D
    var look: Look

    init(id: String, coordinate: CLLocationCoordinate2D, look: Look) {
        self.id = id
        self.coordinate = coordinate
        self.look = look
    }
}

final class SpotAnnotation: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    init(coordinate: CLLocationCoordinate2D) { self.coordinate = coordinate }
}

/// A SwiftUI drawing inside an annotation that lets clicks through to the
/// annotation itself, which is what MapKit listens to.
private final class MarkHost<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class PlaneMarkView: MKAnnotationView {
    static let reuse = "plane"
    private static let side: CGFloat = 48
    private var host: MarkHost<PlaneMark>?

    func show(_ look: PlaneAnnotation.Look) {
        let mark = PlaneMark(name: look.name, heading: look.heading,
                             size: look.isProminent ? look.size : 12,
                             isSelected: look.isSelected, showsName: false, isDim: !look.isProminent,
                             isRotorcraft: look.isRotorcraft)
        if let host {
            host.rootView = mark
        } else {
            frame = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
            let made = MarkHost(rootView: mark)
            made.frame = bounds
            addSubview(made)
            host = made
            canShowCallout = false
        }
        // The best one is never under another, nor a near one under a far one.
        zPriority = look.isSelected ? .max : (look.isProminent ? .defaultSelected : .defaultUnselected)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(look.spoken)
    }
}

final class SpotMarkView: MKAnnotationView {
    static let reuse = "spot"

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 20, height: 20)
        let ring = MarkHost(rootView: Circle().stroke(SkyTheme.amber, lineWidth: 2.5).frame(width: 16, height: 16))
        ring.frame = bounds
        addSubview(ring)
        canShowCallout = false
        isEnabled = false
        zPriority = .min
        setAccessibilityElement(true)
        setAccessibilityLabel("Your spot")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }
}

// MARK: - Building points

/// The buildings around the spot, as points for the map to draw.
final class BuildingPoints: NSObject, MKOverlay {
    struct Dot {
        let place: MKMapPoint
        /// 0 for a low building, 1 for a tower.
        let tall: Double
        /// 1 near the spot, falling to nothing at the edge of what was fetched, so
        /// the points thin out into the map and do not stop at a ring.
        let strength: Double
    }

    let surroundings: Surroundings
    let coordinate: CLLocationCoordinate2D
    let boundingMapRect: MKMapRect
    let dots: [Dot]

    init(_ surroundings: Surroundings) {
        self.surroundings = surroundings
        coordinate = CLLocationCoordinate2D(latitude: surroundings.latitude, longitude: surroundings.longitude)
        let centre = MKMapPoint(coordinate)
        let perMetre = MKMapPointsPerMeterAtLatitude(surroundings.latitude)
        let points = surroundings.points
        var dots = [Dot]()
        dots.reserveCapacity(points.count / 3)
        var reach = 1.0
        for i in stride(from: 0, to: points.count - 2, by: 3) {
            reach = max(reach, Double(points[i] * points[i] + points[i + 1] * points[i + 1]).squareRoot())
        }
        for i in stride(from: 0, to: points.count - 2, by: 3) {
            let east = Double(points[i]), north = Double(points[i + 1])
            let out = (east * east + north * north).squareRoot() / reach
            // The map's y grows southwards.
            dots.append(Dot(place: MKMapPoint(x: centre.x + east * perMetre, y: centre.y - north * perMetre),
                            tall: min(1, Double(points[i + 2]) / 120),
                            strength: min(1, max(0, (1 - out) / 0.45))))
        }
        self.dots = dots
        let half = (reach + 50) * perMetre
        boundingMapRect = MKMapRect(x: centre.x - half, y: centre.y - half, width: half * 2, height: half * 2)
    }
}

final class BuildingPointsRenderer: MKOverlayRenderer {
    private let dots: [BuildingPoints.Dot]

    init(_ points: BuildingPoints) {
        dots = points.dots
        super.init(overlay: points)
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        // The same size on screen at every zoom: points of light, not footprints.
        let radius = 1.3 / zoomScale
        let reach = mapRect.insetBy(dx: -radius * 2, dy: -radius * 2)
        for dot in dots where reach.contains(dot.place) {
            let at = point(for: dot.place), t = dot.tall
            // Cool blue for low roofs, warming to the amber of lit towers.
            context.setFillColor(red: 0.62 + 0.38 * t, green: 0.74 + 0.06 * t, blue: 0.95 - 0.55 * t,
                                 alpha: (0.5 + 0.5 * t) * dot.strength)
            context.fillEllipse(in: CGRect(x: at.x - radius, y: at.y - radius, width: radius * 2, height: radius * 2))
        }
    }
}
