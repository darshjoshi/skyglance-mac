import MapKit
import OverheadKit
import PointCloud
import SwiftUI

/// The three ways the window shows the sky.
enum SkyMode: String, CaseIterable, Identifiable {
    case horizon, dome, map
    var id: String { rawValue }

    var title: String {
        switch self {
        case .horizon: return "Horizon"
        case .dome: return "Dome"
        case .map: return "Map"
        }
    }

    /// One line under the sky saying how to read it. The horizon labels itself.
    var caption: String? {
        switch self {
        case .horizon: return nil
        case .dome: return "The dome is the whole sky above your spot. Faint planes are too far to pick out, or outside the part you can see."
        case .map: return "Your spot is the amber ring. Planes point the way they are flying."
        }
    }

    var spoken: String {
        switch self {
        case .horizon: return "The horizon from your spot, with planes where you would see them"
        case .dome: return "The sky above your spot, drawn as a dome"
        case .map: return "Map of the area around your spot, with planes above it"
        }
    }
}

/// Where things go in the sky part of the window. Kept apart from the view so the
/// labels under the sky can use the same sums as the aircraft in it.
struct SkyLayout {
    let size: CGSize
    let profile: ViewingProfile

    /// Room left at the sides of the horizon view, and above its highest aircraft.
    var pad: CGFloat = 60
    var top: CGFloat = 110
    /// The dome sits right of centre so the headline has the left to itself.
    var domeShift: CGFloat = 110
    static let domePitch = 0.5

    /// The compass bearing at the left edge of the horizon view, and how many
    /// degrees the view spans. A spot that sees the whole sky gets all 360.
    var arc: (start: Double, span: Double) {
        let half = min(180, max(10, profile.bearingHalfWidth))
        return (profile.bearingCenter - half, half * 2)
    }

    /// Across the horizon view for a bearing, or nil if it is outside the view.
    func horizonX(bearing: Double) -> CGFloat? {
        var offset = (bearing - arc.start).truncatingRemainder(dividingBy: 360)
        if offset < 0 { offset += 360 }
        guard offset <= arc.span else { return nil }
        return pad + CGFloat(offset / arc.span) * (size.width - 2 * pad)
    }

    /// Where the sky meets the land in the horizon view: just above the line of
    /// points along the bottom, so an aircraft on the horizon is not lost in it.
    var ground: CGFloat { size.height - 26 }

    /// Height in the horizon view. The first degrees get the most room, because
    /// that is where most aircraft are.
    func horizonY(elevation: Double) -> CGFloat {
        let lift = pow(max(0, elevation) / 60, 0.8)
        return max(40, ground - CGFloat(lift) * (ground - top))
    }

    /// The bearing under a place across the horizon view; the opposite of `horizonX`.
    /// The room at the sides carries the view on a little past its arc.
    func horizonBearing(x: CGFloat) -> Double {
        arc.start + Double((x - pad) / (size.width - 2 * pad)) * arc.span
    }

    /// How tall the land stands at evenly spaced places across the horizon view,
    /// in the point cloud's units above the bottom edge. Buildings are drawn to
    /// the same scale as the aircraft above them.
    func skylineHeights(of surroundings: Surroundings, columns: Int = 420) -> [Float] {
        let unitsPerPoint = -2 * CloudShapes.floor / Float(size.height)
        let step = arc.span * Double(size.width / (size.width - 2 * pad)) / Double(columns)
        return (0..<columns).map { column in
            let bearing = horizonBearing(x: (CGFloat(column) + 0.5) / CGFloat(columns) * size.width)
            // The tallest thing anywhere in the column, so a thin tower is not stepped over.
            var highest = 0.0
            var offset = -step / 2
            while offset <= step / 2 {
                highest = max(highest, surroundings.skylineElevation(bearingDegrees: bearing + offset))
                offset += Surroundings.skylineStep
            }
            return Float(size.height - horizonY(elevation: highest)) * unitsPerPoint
        }
    }

    func domePoint(bearing: Double, elevation: Double, radius: Float = 1) -> CGPoint {
        let p = CloudCamera.project(
            CloudCamera.domePoint(bearingDegrees: bearing, elevationDegrees: elevation, radius: radius),
            yaw: 0, pitch: Float(Self.domePitch), aspect: Float(size.width / size.height))
        return CGPoint(x: CGFloat(p.x + 1) / 2 * size.width + domeShift,
                       y: CGFloat(1 - p.y) / 2 * size.height)
    }

    func point(for s: Sighting, mode: SkyMode) -> CGPoint? {
        switch mode {
        case .horizon:
            guard let x = horizonX(bearing: s.bearingDegrees) else { return nil }
            return CGPoint(x: x, y: horizonY(elevation: s.elevationDegrees))
        case .dome:
            return domePoint(bearing: s.bearingDegrees, elevation: s.elevationDegrees)
        case .map:
            return nil
        }
    }

    /// Which way the outline points on screen, in degrees clockwise from up.
    func heading(of s: Sighting, mode: SkyMode) -> Double {
        guard let track = s.trackDegrees else { return 0 }
        switch mode {
        case .map:
            return track
        case .dome:
            // Seen from the south looking north, so north is up the screen.
            return track
        case .horizon:
            // Facing the aircraft: across the view is left or right, and away
            // from you is up. Flying straight away barely moves it, so that part counts less.
            let relative = (track - s.bearingDegrees) * .pi / 180
            return atan2(sin(relative), 0.4 * cos(relative)) * 180 / .pi
        }
    }
}

struct SkySceneView: View {
    let mode: SkyMode
    let theme: SkyTheme
    let planes: [Observed]
    let selectedID: String?
    let profile: ViewingProfile
    let observer: Coordinate
    /// The buildings around the spot, once they are known. Without them the
    /// horizon is a plain made-up land line.
    var surroundings: Surroundings?
    /// The window's sky, or the smaller one in the menu bar panel.
    var size = SkySceneView.windowSize
    /// The panel's version: smaller aircraft, and a name only on the chosen one.
    var compact = false
    var onPick: (String) -> Void

    static let windowSize = CGSize(width: 1180, height: 470)
    static let panelSize = CGSize(width: 380, height: 296)
    private static let points = 9_000
    private static let horizonShape = CloudShapes.horizon(count: points)
    private static let domeShape = CloudShapes.dome(count: points)
    private static let starShape = CloudShapes.stars(count: points)

    private var layout: SkyLayout { Self.layout(size: size, profile: profile, compact: compact) }

    static func layout(size: CGSize, profile: ViewingProfile, compact: Bool) -> SkyLayout {
        compact ? SkyLayout(size: size, profile: profile, pad: 34, top: 96, domeShift: 0)
                : SkyLayout(size: size, profile: profile)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            theme.skyGradient
            // The dome and the map are looked down on, so the sky behind them
            // deepens to let the points stand out.
            LinearGradient(colors: theme.time == .day
                           ? [Color(hex: 0x0E3A6B), Color(hex: 0x1D5C98), Color(hex: 0x3B7FB8)]
                           : [Color(hex: 0x070D1F), Color(hex: 0x0F1A3A), Color(hex: 0x18244C)],
                           startPoint: .top, endPoint: .bottom)
                .opacity(mode == .horizon ? 0 : 1)

            PointCloudView(shape: shape,
                           // By day the land is a blue silhouette against the pale foot of
                           // the sky. White points there are lost, and so are the aircraft.
                           colours: mode == .horizon && theme.time == .day ? SkyTheme.dayLand : theme.cloudColours,
                           tilt: mode == .dome ? SkyLayout.domePitch : 0,
                           travelTime: 1.7, pointSize: 2)
                .offset(x: mode == .dome ? layout.domeShift : 0)
                .opacity(mode == .map ? 0 : 1)
                .accessibilityHidden(true)

            if mode == .map {
                SkyMapView(theme: theme, planes: planes, selectedID: selectedID,
                           profile: profile, observer: observer, onPick: onPick)
                    .transition(.opacity)
            } else {
                if mode == .dome { compass }
                if mode == .horizon { pointer }
                marks
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .animation(.easeInOut(duration: 1.4), value: mode)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(mode.spoken)
    }

    private var shape: CloudShape {
        switch mode {
        case .horizon: return Self.skyline(of: surroundings, in: layout) ?? Self.horizonShape
        case .dome: return Self.domeShape
        case .map: return Self.starShape
        }
    }

    // MARK: - The real skyline

    private static var skylines: [String: CloudShape] = [:]

    /// The roofline around the spot as a line of points, each stretch of it under
    /// the part of the sky it hides: an aircraft drawn just above a tower here is
    /// just above that tower from the window. Nil where there is nothing to draw.
    static func skyline(of surroundings: Surroundings?, in layout: SkyLayout) -> CloudShape? {
        guard let surroundings, surroundings.hasSkyline else { return nil }
        let key = "\(surroundings.latitude),\(surroundings.longitude),\(surroundings.release),"
            + "\(surroundings.skyline.count),\(surroundings.skyline.reduce(0, +)),"
            + "\(layout.size),\(layout.pad),\(layout.top),\(layout.arc)"
        if let made = skylines[key] { return made }
        let shape = CloudShapes.skyline(count: points, heights: layout.skylineHeights(of: surroundings),
                                        halfWidth: Float(layout.size.width / layout.size.height) * -CloudShapes.floor)
        if skylines.count > 12 { skylines.removeAll() }
        skylines[key] = shape
        return shape
    }

    /// One aircraft, with where and how it is drawn.
    private struct Placed: Identifiable {
        let plane: Observed
        let point: CGPoint
        let size: CGFloat
        /// Close and large enough to pick out by eye, or the one being read about.
        let prominent: Bool
        var showsName = false
        /// Above the outline instead of below, when below would run off the bottom.
        var nameAbove = false
        var id: String { plane.id }
    }

    /// Where every aircraft goes, and which of them get a name.
    ///
    /// Near a big airport there can be sixty in range. The ones you could pick
    /// out are drawn at their size; the rest are small and faint, so the sky
    /// still reads as busy without hiding the few worth looking at.
    private var placed: [Placed] {
        let layout = self.layout
        let scale: CGFloat = compact ? 0.62 : (mode == .dome ? 0.8 : 1)
        var result: [Placed] = planes.compactMap { plane in
            let s = plane.sighting
            guard let point = layout.point(for: s, mode: mode) else { return nil }
            let prominent = plane.id == selectedID || (plane.isVisible && s.isLargeEnoughToSee)
            return Placed(plane: plane, point: point,
                          size: prominent ? s.markSize * scale : (compact ? 9 : 12), prominent: prominent)
        }
        // Names go to the chosen aircraft first, then the largest, and only where
        // one fits without covering another or running off the bottom.
        var taken: [CGRect] = []
        let order = result.indices.filter { result[$0].prominent }.sorted { a, b in
            let aChosen = result[a].id == selectedID, bChosen = result[b].id == selectedID
            if aChosen != bChosen { return aChosen }
            return result[a].size > result[b].size
        }
        for i in order.prefix(compact ? 1 : 9) {
            let p = result[i]
            let chosen = p.id == selectedID
            let width = CGFloat(p.plane.sighting.label.count) * 8 + 18
            let rect = CGRect(x: p.point.x - width / 2, y: p.point.y + p.size / 2 + 1, width: width, height: 22)
            if chosen {
                result[i].nameAbove = rect.maxY > size.height - 4
            } else {
                guard !compact, rect.maxY < size.height - 6,
                      !taken.contains(where: { $0.intersects(rect.insetBy(dx: -5, dy: -3)) }) else { continue }
            }
            taken.append(rect)
            result[i].showsName = true
        }
        return result
    }

    private var marks: some View {
        let layout = self.layout
        return ForEach(placed) { p in
            let s = p.plane.sighting
            Button { onPick(p.id) } label: {
                PlaneMark(name: s.label, heading: layout.heading(of: s, mode: mode), size: p.size,
                          isSelected: p.id == selectedID, showsName: p.showsName,
                          isDim: !p.prominent, nameAbove: p.nameAbove)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(s.spokenPlace)
            .position(p.point)
            .zIndex(p.id == selectedID ? 2 : (p.prominent ? 1 : 0))
            .animation(.easeInOut(duration: 1), value: p.point)
        }
    }

    /// A dashed line from the selected aircraft down to the horizon, with how high
    /// to look in fists. It turns a dot in a picture into somewhere to point.
    @ViewBuilder private var pointer: some View {
        if let s = planes.first(where: { $0.id == selectedID })?.sighting,
           let point = layout.point(for: s, mode: .horizon) {
            let top = point.y + s.markSize * (compact ? 0.31 : 0.5) + 26
            let bottom = size.height - 4
            if bottom - top > 12 {
                Path { path in
                    path.move(to: CGPoint(x: point.x, y: top))
                    path.addLine(to: CGPoint(x: point.x, y: bottom))
                }
                .stroke(SkyTheme.amber, style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                if !compact, let fists = LookWords.fists(elevationDegrees: s.elevationDegrees) {
                    Text(fists)
                        .font(SkyFont.text(13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(SkyTheme.chip, in: RoundedRectangle(cornerRadius: 6))
                        .fixedSize()
                        .position(x: point.x < size.width - 200 ? point.x + 86 : point.x - 86,
                                  y: min(top + 16, size.height - 30))
                }
            }
        }
    }

    private var compass: some View {
        ForEach([("N", 0.0), ("E", 90.0), ("S", 180.0), ("W", 270.0)], id: \.0) { name, bearing in
            Text(name)
                .font(SkyFont.text(14, weight: .semibold))
                .foregroundStyle(.white)
                .position(layout.domePoint(bearing: bearing, elevation: 0, radius: 1.13))
        }
        .accessibilityHidden(true)
    }
}

/// The map view: Apple's map, flat and muted, with the aircraft over it.
///
/// Building points drawn over the map arrive with the building data. Until then
/// this is the plain map, which is also what a spot with no building data gets.
struct SkyMapView: View {
    let theme: SkyTheme
    let planes: [Observed]
    let selectedID: String?
    let profile: ViewingProfile
    let observer: Coordinate
    var onPick: (String) -> Void

    private var centre: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: observer.latitude, longitude: observer.longitude)
    }

    var body: some View {
        Map(initialPosition: .region(MKCoordinateRegion(center: centre, latitudinalMeters: 120_000,
                                                        longitudinalMeters: 120_000))) {
            if profile.bearingHalfWidth < 180 {
                MapPolygon(coordinates: wedge)
                    .foregroundStyle(SkyTheme.amber.opacity(0.14))
                    .stroke(SkyTheme.amber.opacity(0.5), lineWidth: 1)
            }
            Annotation("Your spot", coordinate: centre, anchor: .center) {
                Circle().stroke(SkyTheme.amber, lineWidth: 2.5).frame(width: 16, height: 16)
            }
            .annotationTitles(.hidden)
            ForEach(planes) { plane in
                let s = plane.sighting
                Annotation(s.label, coordinate: CLLocationCoordinate2D(latitude: s.coordinate.latitude,
                                                                       longitude: s.coordinate.longitude),
                           anchor: .center) {
                    let prominent = plane.id == selectedID || (plane.isVisible && s.isLargeEnoughToSee)
                    Button { onPick(plane.id) } label: {
                        PlaneMark(name: s.label, heading: s.trackDegrees ?? 0,
                                  size: prominent ? s.markSize * 0.8 : 12,
                                  isSelected: plane.id == selectedID, showsName: false, isDim: !prominent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(s.spokenPlace)
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        // Always the dark map, by day as well: the headline over it is white, and
        // the aircraft are what should catch the eye, not the roads.
        .environment(\.colorScheme, .dark)
    }

    /// The part of the ground under the visible sky: a wedge 30 km long.
    private var wedge: [CLLocationCoordinate2D] {
        let half = profile.bearingHalfWidth
        let steps = max(2, Int(half / 5))
        let rim = (0...steps * 2).map { i -> CLLocationCoordinate2D in
            let bearing = profile.bearingCenter - half + Double(i) * half / Double(steps)
            let radians = bearing * .pi / 180, km = 30.0
            let latitude = observer.latitude + km * cos(radians) / 111.2
            let longitude = observer.longitude
                + km * sin(radians) / (111.2 * max(0.05, cos(observer.latitude * .pi / 180)))
            return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
        return [centre] + rim
    }
}
