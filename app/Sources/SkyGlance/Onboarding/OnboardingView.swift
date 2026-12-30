import MapKit
import OverheadKit
import PointCloud
import SwiftUI

/// First run: five screens over one cloud of points, which travels from an
/// airliner to the globe, to the town around the spot, to the dome of its sky,
/// to a Mac, and lands as the skyline the app will show from then on.
///
/// Every screen does real work. The spot is saved when it is chosen, so the
/// screens after it count real aircraft; nothing here is a canned example.
/// Where the first-run window opens. Settings sends it to one screen to change
/// the spot or the view; then that screen is the whole visit.
@MainActor
final class OnboardingRoute: ObservableObject {
    @Published private(set) var start: OnboardingView.Step = .welcome
    @Published private(set) var isEditing = false
    /// Changes with every opening, so the screens start afresh.
    @Published private(set) var visit = 0

    func open(at step: OnboardingView.Step, editing: Bool) {
        start = step
        isEditing = editing
        visit += 1
    }
}

struct OnboardingView: View {
    @ObservedObject var model: SkyModel
    /// Only the screen it opened on, with Cancel in place of Back.
    var isEditing = false
    var onDone: () -> Void

    static let size = CGSize(width: 920, height: 660)
    /// The part of the window the cloud is drawn in.
    static let stage = CGSize(width: 920, height: 470)
    private static let points = 9_000

    enum Step: Int { case welcome, place, view, alerts, finish }

    @State private var step: Step
    @StateObject private var locator = OneShotLocation()

    // Step 1: where.
    @State private var text = ""
    @State private var spot: Coordinate?
    @State private var spotName: String?
    @State private var isSearching = false
    @State private var notFound = false
    @State private var coverage: SkyModel.Coverage?
    @State private var lookup: Task<Void, Never>?
    @State private var town: CloudShape?
    @State private var castIndex = OnboardingView.heldCast ?? 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var acceptedSilence = false
    @StateObject private var suggestions = PlaceSuggestions()
    /// The text a picked suggestion put in the field, which is not to be searched for again.
    @State private var pickedText: String?

    // Step 2: which way.
    @State private var facing = 120.0
    @State private var width = 360.0
    /// The map of the view step drawn out to the whole distance that is watched.
    /// `--onboarding-range` opens it that way, for a picture.
    @State private var showsRange = CommandLine.arguments.contains("--onboarding-range")

    // Step 3 and 4.
    @State private var wantsNotifications = false
    @State private var opensAtLogin = true

    /// The welcome shown again on a Mac that is already set up. Walking through
    /// it, or closing it partway, leaves the saved spot and settings as they were;
    /// only something changed on a screen is saved.
    @State private var isReplay = false

    init(model: SkyModel, startAt: Step = .welcome, isEditing: Bool = false, onDone: @escaping () -> Void) {
        self.model = model
        self.isEditing = isEditing
        self.onDone = onDone
        _step = State(initialValue: startAt)
    }

    /// `--onboarding-text "London"` types into the place field, to try a search.
    private static var textToTry: String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--onboarding-text"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    private static let ink = Color(hex: 0xF3F6FD)
    private static let mute = Color(hex: 0xB4C0DA)
    private static let night = Color(hex: 0x070D1F)

    private static let planeShape = CloudShapes.airliner(count: points)
    /// What the welcome turns through: every aircraft the app has a model for, then
    /// the mark. The mark is flat, so it is held face on.
    private static let cast: [(shape: CloudShape, name: String?, label: String, spins: Bool)] = {
        func own(_ m: FleetModel) -> (shape: CloudShape, name: String?, label: String, spins: Bool) {
            (Hangar.shape(m, count: points), m.displayName, "\(m.displayName), drawn in points of light", true)
        }
        func kind(_ shape: CloudShape, _ name: String) -> (shape: CloudShape, name: String?, label: String, spins: Bool) {
            (shape, name, "\(name), drawn in points of light", true)
        }
        // The ones everybody knows are spread through the turn, with the everyday
        // types between them, so it never shows three airliners in a row.
        return [
            own(.narrowBody), own(.jumbo), kind(CloudShapes.helicopter(count: points), "Helicopter"),
            own(.concorde), own(.superJumbo), own(.warbird), own(.hercules),
            kind(CloudShapes.businessJet(count: points), "Business jet"), own(.blackbird), own(.dc3),
            own(.chinook), own(.wideBody), own(.spirit),
            kind(CloudShapes.lightPlane(count: points), "Cessna 172"), own(.constellation), own(.mriya),
            own(.regionalJet), own(.fighter), own(.turboprop), own(.trijet), own(.b757), own(.heavyLifter),
            own(.osprey), own(.stratofortress), own(.wideBodyQuad), own(.eJet), own(.twinPiston),
            kind(CloudShapes.lightPlane(count: points, lowWing: true), "Piper Cherokee"),
            (CloudShapes.logo(count: points), nil, "The SkyGlance mark: two eyes looking up at a plane", false),
        ]
    }()
    /// Seconds each one is shown, the travel to it included.
    private static let castTurn = 4.0
    /// `--onboarding-cast 5` holds the welcome on one of them, for a picture.
    private static let heldCast: Int? = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--onboarding-cast"), i + 1 < args.count,
              let n = Int(args[i + 1]), cast.indices.contains(n) else { return nil }
        return n
    }()
    private static let globeShape = CloudShapes.globe(count: points)
    private static let domeShape = CloudShapes.dome(count: points)
    private static let macShape = CloudShapes.mac(count: points)
    private static let landShape = CloudShapes.horizon(count: points, halfWidth: 2.6)

    private var layout: SkyLayout {
        SkyLayout(size: Self.stage, profile: profile, pad: 36, top: 70, domeShift: 0)
    }

    private var profile: ViewingProfile {
        width >= 360 ? .allSky : ViewingProfile(bearingCenter: facing, bearingHalfWidth: width / 2)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(stops: [.init(color: Color(hex: 0x050A1A), location: 0),
                                   .init(color: Color(hex: 0x0C1736), location: 0.34),
                                   .init(color: Color(hex: 0x1A2550), location: 0.55),
                                   .init(color: Self.night, location: 0.82)],
                           startPoint: .top, endPoint: .bottom)

            PointCloudView(shape: shape, colours: SkyTheme.night.cloudColours,
                           spin: spin, tilt: tilt, travelTime: 2.2, pointSize: 2)
                .frame(width: Self.stage.width, height: Self.stage.height)
                .offset(y: stageLift)
                .accessibilityLabel(stageLabel)
                .overlay(alignment: .topTrailing) {
                    // Which aircraft this is: the people this is for will want to know.
                    if step == .welcome, let name = Self.cast[castIndex].name {
                        Text(name)
                            .font(SkyFont.text(13, weight: .medium))
                            .foregroundStyle(Self.mute)
                            .padding(.trailing, 44).padding(.top, 58)
                            .accessibilityHidden(true)
                    }
                }
                // Only while the welcome is the page shown, and not for someone who
                // has asked the Mac for less motion: they keep the airliner.
                .task(id: step) {
                    guard step == .welcome, Self.heldCast == nil, !reduceMotion else { return }
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(Self.castTurn))
                        guard !Task.isCancelled else { return }
                        castIndex = (castIndex + 1) % Self.cast.count
                    }
                }

            overlay
                .frame(width: Self.stage.width, height: Self.stage.height)
                .offset(y: stageLift)

            // The cloud fades into the page the words sit on.
            LinearGradient(stops: [.init(color: Self.night.opacity(0), location: 0),
                                   .init(color: Self.night.opacity(0.6), location: 0.26),
                                   .init(color: Self.night, location: 0.72)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 264)
                .offset(y: 396)
                .allowsHitTesting(false)

            words
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .foregroundStyle(Self.ink)
        .font(SkyFont.text(15))
        .environment(\.colorScheme, .dark)
        .onChange(of: text) { _, typed in
            if typed == pickedText { return }
            pickedText = nil
            suggestions.look(for: typed)
            search()
        }
        // Closed partway by its red button: the saved spot is in use again.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if (note.object as? NSWindow)?.identifier?.rawValue.hasPrefix(SkyGlanceApp.onboardingWindowID) == true {
                model.releaseWelcomeHold()
            }
        }
        .onAppear {
            if let asked = Self.textToTry {
                text = asked
            } else if isEditing, let known = model.observer, text.isEmpty {
                // Changing the spot from Settings starts from the one that is saved.
                text = LocationInput.format(known)
            }
            // A replay starts as a first run does, with an empty field and the
            // location button, so the whole of it can be tried. The saved spot
            // stays as it is until a new one is chosen.
            isReplay = (model.isConfigured || model.isHeldForWelcome) && !isEditing
            let saved = model.viewingProfile
            if saved.bearingHalfWidth < 180 {
                facing = saved.bearingCenter
                width = saved.bearingHalfWidth * 2
            }
            // A first run offers it switched on. A replay shows what is set.
            opensAtLogin = isReplay ? model.launchesAtLogin : true
            #if DEBUG
            // Test switch: SKYGLANCE_TEST_FINISH_AFTER=<seconds> keeps the saved spot and
            // presses the last button by itself, for trying what follows the welcome.
            if let wait = ProcessInfo.processInfo.environment["SKYGLANCE_TEST_FINISH_AFTER"].flatMap(Double.init) {
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                    model.releaseWelcomeHold()
                    onDone()
                }
            }
            #endif
        }
    }

    // MARK: - The cloud

    private var shape: CloudShape {
        switch step {
        case .welcome: return Self.cast[castIndex].shape
        case .place: return town ?? Self.globeShape
        case .view: return Self.domeShape
        case .alerts: return Self.macShape
        case .finish: return SkySceneView.skyline(of: model.surroundings, in: layout) ?? Self.landShape
        }
    }

    private var spin: Double {
        switch step {
        case .welcome: return Self.cast[castIndex].spins ? 0.3 : 0
        case .place: return town == nil ? 0.16 : 0.07
        case .view, .alerts, .finish: return 0
        }
    }

    private var tilt: Double {
        switch step {
        case .welcome: return Self.cast[castIndex].spins ? 0.3 : 0
        case .place: return town == nil ? 0.25 : 0.62
        case .view: return SkyLayout.domePitch
        case .alerts, .finish: return 0
        }
    }

    /// The skyline stands higher than the other shapes, clear of the words.
    private var stageLift: CGFloat { step == .finish ? -52 : 0 }

    private var stageLabel: String {
        switch step {
        case .welcome: return Self.cast[castIndex].label
        case .place: return town == nil ? "The globe, drawn in points of light" : "The buildings around your spot, as points of light"
        case .view: return "The sky above your spot, drawn as a dome"
        case .alerts: return "A Mac with a card dropping from its menu bar"
        case .finish: return "The skyline from your spot, with planes above it"
        }
    }

    // MARK: - What is drawn over the cloud

    @ViewBuilder private var overlay: some View {
        switch step {
        case .view:
            // On a real map of the spot once there is one; the dome before that.
            if let spot = model.observer {
                FacingMap(spot: spot, facing: $facing, width: $width,
                          range: model.searchRadiusKm * 1000, showsRange: $showsRange,
                          planes: model.planesInRange.map {
                              ($0.sighting.bearingDegrees, $0.sighting.groundDistanceKm * 1000,
                               $0.sighting.trackDegrees, $0.sighting.isRotorcraft)
                          })
                    .frame(width: Self.stage.width, height: 440)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else {
                arcPicker
            }
        case .alerts: sampleCard
        case .finish: planesOverSkyline
        default: EmptyView()
        }
    }

    /// The dome with the part of the sky the user can see lit along its rim, and a
    /// light to drag round it.
    private var arcPicker: some View {
        let layout = self.layout
        let half = min(180, width / 2)
        let handle = layout.domePoint(bearing: facing, elevation: 0, radius: 1.0)
        return ZStack {
            ForEach([("N", 0.0), ("E", 90.0), ("S", 180.0), ("W", 270.0)], id: \.0) { name, bearing in
                Text(name).font(SkyFont.text(15, weight: .semibold))
                    .position(layout.domePoint(bearing: bearing, elevation: 0, radius: 1.13))
            }
            Path { path in
                var first = true
                for step in stride(from: -half, through: half, by: 2) {
                    let p = layout.domePoint(bearing: facing + step, elevation: 0)
                    if first { path.move(to: p) } else { path.addLine(to: p) }
                    first = false
                }
            }
            .stroke(SkyTheme.amber, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            // The aircraft there now: bright if they are inside the arc.
            ForEach(model.planesInRange) { plane in
                let s = plane.sighting
                PlaneGlyph(isRotorcraft: s.isRotorcraft)
                    .fill(.white)
                    .frame(width: 14, height: 14)
                    .rotationEffect(.degrees(s.trackDegrees ?? 0))
                    .opacity(Self.sees(s.bearingDegrees, facing: facing, half: half) ? 1 : 0.3)
                    .position(layout.domePoint(bearing: s.bearingDegrees, elevation: s.elevationDegrees))
            }
            Circle().fill(SkyTheme.amber.opacity(0.25)).frame(width: 34, height: 34).position(handle)
            Circle().fill(SkyTheme.amber).overlay(Circle().stroke(Self.night, lineWidth: 2))
                .frame(width: 18, height: 18).position(handle)
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
            facing = Self.bearing(nearest: drag.location, in: layout)
            if width >= 360 { width = 140 }
        })
        .accessibilityElement()
        .accessibilityLabel("The direction you look")
        .accessibilityValue(viewWords)
        .accessibilityAdjustableAction { direction in
            facing = (facing + (direction == .increment ? 10 : 350)).truncatingRemainder(dividingBy: 360)
            if width >= 360 { width = 140 }
        }
    }

    /// The compass bearing whose place on the dome's rim is nearest a point.
    static func bearing(nearest point: CGPoint, in layout: SkyLayout) -> Double {
        var best = 0.0, least = CGFloat.infinity
        for bearing in stride(from: 0.0, to: 360.0, by: 1) {
            let p = layout.domePoint(bearing: bearing, elevation: 0)
            let d = (p.x - point.x) * (p.x - point.x) + (p.y - point.y) * (p.y - point.y)
            if d < least { least = d; best = bearing }
        }
        return best
    }

    static func sees(_ bearing: Double, facing: Double, half: Double) -> Bool {
        guard half < 180 else { return true }
        let off = abs((bearing - facing + 540).truncatingRemainder(dividingBy: 360) - 180)
        return off <= half
    }

    /// What a card looks like, over the Mac the cloud has drawn. An example, and
    /// labelled as one: the real card shows whatever is really overhead.
    private var sampleCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Spacer()
                HStack(spacing: 5) {
                    PlaneGlyph().fill(Color(hex: 0x0F1E33)).frame(width: 11, height: 11).rotationEffect(.degrees(60))
                    Text("SE 35°")
                }
                .padding(.horizontal, 7).padding(.vertical, 1)
                .background(SkyTheme.amber, in: RoundedRectangle(cornerRadius: 5))
                .foregroundStyle(Color(hex: 0x0F1E33))
                Text("9:40 PM")
            }
            .font(SkyFont.text(12, weight: .medium))
            .frame(width: 452, height: 22)
            .padding(.leading, 234).padding(.top, 44)

            if model.popupsEnabled {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Example").font(SkyFont.text(11, weight: .semibold)).foregroundStyle(Self.mute)
                    Text("Look southeast, 35° up").font(SkyFont.headline(26))
                    Text("A380, Dubai to New York. Three and a half fists above the skyline.")
                        .font(SkyFont.text(13)).foregroundStyle(Self.mute)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .frame(width: 292, alignment: .leading)
                .background(Color(hex: 0x101B3A), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.16), lineWidth: 1))
                .shadow(color: .black.opacity(0.4), radius: 14, y: 8)
                .padding(.leading, 396).padding(.top, 12)
                .transition(.opacity.combined(with: .offset(y: -12)))
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.easeOut(duration: 0.4), value: model.popupsEnabled)
        .accessibilityHidden(true)
    }

    private var planesOverSkyline: some View {
        let layout = self.layout
        let bestID = model.bestObserved?.id
        return ZStack {
            ForEach(model.planesInRange) { plane in
                let s = plane.sighting
                // Only the ones that can be picked out: a busy sky drawn whole is a swarm.
                let prominent = plane.id == bestID || (plane.isVisible && s.isLargeEnoughToSee)
                if prominent, let point = layout.point(for: s, mode: .horizon) {
                    PlaneMark(name: s.label, heading: layout.heading(of: s, mode: .horizon),
                              size: prominent ? s.markSize : 13, isSelected: plane.id == bestID,
                              showsName: false, isDim: !prominent, isRotorcraft: s.isRotorcraft)
                        .position(point)
                }
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: - The words

    @ViewBuilder private var words: some View {
        switch step {
        case .welcome: welcome
        case .place: place
        case .view: view
        case .alerts: alerts
        case .finish: finish
        }
    }

    private var welcome: some View {
        ZStack(alignment: .topLeading) {
            Wordmark(height: 24)
                .padding(.leading, 44).padding(.top, 46)
            Text("Look up.")
                .font(SkyFont.headline(104))
                .padding(.leading, 44).padding(.top, 396)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .bottom) {
                Text("SkyGlance tells you which plane that is, where it’s going, and exactly where in the sky to find it.")
                    .font(SkyFont.text(17)).lineSpacing(4)
                    .frame(width: 500, alignment: .leading)
                Spacer()
                Button("Set up my sky") { go(.place) }
                    .buttonStyle(OnboardingButton(isPrimary: true))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 44)
            .frame(width: Self.size.width, height: Self.size.height - 34, alignment: .bottom)
        }
    }

    private var place: some View {
        let wrongSign = spot.flatMap { LocationInput.likelyIntended($0) }
        let silent = coverage == .silent && !acceptedSilence
        return page(
            title: wrongSign != nil ? "Is a minus sign missing?"
                : silent ? "No planes can be heard here"
                : locationDenied ? "Type the place instead"
                : "Where do you watch from?",
            body: wrongSign != nil
                ? "That spot is far from where this Mac’s clock says you are. Places west of Greenwich need a minus sign before the second number."
                : silent
                ? "Nothing is being picked up within \(Distance.formatWhole(kilometres: model.searchRadiusKm)) of there right now. Usually that means no volunteer’s receiver covers it, and your sky would look empty even with planes in it."
                : locationDenied
                ? "macOS is keeping your location from SkyGlance, which is fine. A town, an address or coordinates all work."
                : "Your exact spot stays on this Mac. Only a position rounded to about 1 km goes out, to ask what’s flying there. A place name is looked up with Apple Maps.",
            stepLabel: isEditing ? "" : "Step 1 of 4",
            right: {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Place or coordinates").font(SkyFont.text(13, weight: .semibold))
                        Spacer()
                        // Always within reach. With a place in the field the big button
                        // below gives way to the result, and this takes its place.
                        if spot != nil || isSearching || showsSuggestions {
                            Button("Use my location") { text = ""; locate() }
                                .buttonStyle(.plain).underline()
                                .font(SkyFont.text(13, weight: .semibold))
                                .foregroundStyle(SkyTheme.amber)
                        }
                    }
                    TextField("Weehawken, New Jersey", text: $text)
                        .textFieldStyle(.plain)
                        .font(SkyFont.text(15))
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.42), lineWidth: 1))
                        .padding(.top, 6)
                        .onSubmit {
                            if canContinue { choosePlace() }
                            else if pickedText == nil, let first = suggestions.found.first { pick(first) }
                        }
                        // Offered above the field, where there is room, as they are typed for.
                        .overlay(alignment: .top) {
                            if showsSuggestions {
                                suggestionList
                                    .fixedSize(horizontal: false, vertical: true)
                                    // No height of its own, and its content hung from the
                                    // bottom of that: the list grows upward from the field.
                                    .frame(height: 0, alignment: .bottom)
                                    .offset(y: -34)
                            }
                        }
                    if spot == nil, !isSearching, !showsSuggestions {
                        Button { locate() } label: {
                            Text(locator.state == .asking ? "Finding you…" : "Use my location")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(OnboardingButton(isPrimary: true, fill: SkyTheme.amber))
                        .disabled(locator.state == .asking)
                        .padding(.top, 10)
                    }
                    if wrongSign == nil { placeStatus.padding(.top, 12) }
                }
            },
            back: wrongSign != nil ? ("Keep it", { keepAsTyped() })
                : silent ? ("Use it anyway", { acceptedSilence = true; choosePlace() })
                : isEditing ? ("Cancel", { onDone() }) : ("Back", { go(.welcome) }),
            next: wrongSign.map { fixed in ("Use \(LocationInput.format(fixed))", { text = LocationInput.format(fixed) }) }
                ?? (silent ? ("Choose another place", { text = "" })
                    : keepsSavedSpot ? ("Keep my saved spot", { model.releaseWelcomeHold(); go(.view) })
                    : ("This is my spot", { choosePlace() })),
            nextEnabled: wrongSign != nil || silent || canContinue || keepsSavedSpot)
    }

    /// A list is up: names are being typed and none has been picked yet.
    private var showsSuggestions: Bool { !suggestions.found.isEmpty && pickedText == nil }

    private var suggestionList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(suggestions.found.enumerated()), id: \.offset) { index, suggestion in
                Button { pick(suggestion) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(suggestion.title).font(SkyFont.text(14, weight: .semibold)).lineLimit(1)
                        if !suggestion.subtitle.isEmpty {
                            Text(suggestion.subtitle).font(SkyFont.text(12)).foregroundStyle(Self.mute).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(alignment: .top) { if index > 0 { Color.white.opacity(0.12).frame(height: 1) } }
            }
        }
        .frame(width: 330)
        .background(Color(hex: 0x101B3A), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.3), lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 12, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggestions from Apple Maps")
    }

    /// The place picked from the list, exactly that one and not the first match
    /// for its name.
    private func pick(_ suggestion: MKLocalSearchCompletion) {
        lookup?.cancel()
        pickedText = suggestion.title
        text = suggestion.title
        suggestions.clear()
        spot = nil; spotName = nil; coverage = nil; town = nil
        notFound = false; acceptedSilence = false
        isSearching = true
        lookup = Task {
            let item = try? await MKLocalSearch(request: MKLocalSearch.Request(completion: suggestion)).start().mapItems.first
            guard !Task.isCancelled else { return }
            isSearching = false
            guard let item else { notFound = true; return }
            let place = item.location.coordinate
            found(Coordinate(latitude: place.latitude, longitude: place.longitude), name: Self.name(of: item))
        }
    }

    private var locationDenied: Bool {
        if case .failed = locator.state { return true }
        return false
    }

    private var canContinue: Bool { spot != nil && !isSearching }

    /// In a replay, with nothing typed and nothing found: the way on without
    /// choosing a place again.
    private var keepsSavedSpot: Bool {
        isReplay && spot == nil && !isSearching
            && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && locator.state != .asking
    }

    @ViewBuilder private var placeStatus: some View {
        if isSearching {
            Text("Looking for it…").foregroundStyle(Self.mute)
        } else if spot == nil, showsSuggestions {
            Text("Pick your place from the list, or keep typing.").foregroundStyle(Self.mute)
        } else if notFound {
            Text("Nothing by that name was found. Try a nearby town, or coordinates like 40.77, -74.02.")
                .foregroundStyle(Self.mute).fixedSize(horizontal: false, vertical: true)
        } else if case .failed(let why) = locator.state, spot == nil {
            VStack(alignment: .leading, spacing: 4) {
                Text(why).foregroundStyle(Self.mute).fixedSize(horizontal: false, vertical: true)
                Button("Open Location Settings") { OneShotLocation.openLocationSettings() }
                    .buttonStyle(.plain).underline().font(SkyFont.text(15, weight: .semibold))
            }
        } else if spot != nil {
            VStack(alignment: .leading, spacing: 3) {
                if let spotName {
                    Text(spotName).font(SkyFont.text(15, weight: .semibold)).lineLimit(2)
                }
                switch coverage {
                case .live(let count):
                    Text("\(count) \(count == 1 ? "plane is" : "planes are") flying near here now.")
                        .font(SkyFont.text(15, weight: .semibold))
                case .silent:
                    Text("Nothing is being heard from here right now.").foregroundStyle(Self.mute)
                case .unreachable:
                    Text("The flight feeds could not be reached just now. That says nothing about this spot.")
                        .foregroundStyle(Self.mute).fixedSize(horizontal: false, vertical: true)
                case nil:
                    Text("Checking what is flying there…").foregroundStyle(Self.mute)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var view: some View {
        page(title: "Which way do you look?",
             body: model.observer == nil
                 ? "Drag the light to match your window, balcony or garden. SkyGlance only points at planes you can really see."
                 : "Drag on the map toward what you see from your window, balcony or garden. How far sets the circle that is watched: widen it somewhere remote.",
             stepLabel: isEditing ? "" : "Step 2 of 4",
             right: {
                 VStack(alignment: .leading, spacing: 8) {
                     Text(viewWords).font(SkyFont.text(15, weight: .semibold))
                     VStack(alignment: .leading, spacing: 2) {
                         HStack {
                             Text("How wide").font(SkyFont.text(13, weight: .semibold))
                             Spacer()
                             Button("All around") { width = 360 }
                                 .buttonStyle(.plain).underline()
                                 .font(SkyFont.text(13, weight: .semibold))
                                 .foregroundStyle(SkyTheme.amber)
                                 .accessibilityLabel("I can see all around")
                         }
                         Slider(value: $width, in: 40...360, step: 10)
                             .tint(SkyTheme.amber)
                             .accessibilityLabel("How wide your view is")
                             .accessibilityValue(width >= 360 ? "All around" : "\(Int(width)) degrees")
                     }
                     VStack(alignment: .leading, spacing: 2) {
                         HStack {
                             Text("How far").font(SkyFont.text(13, weight: .semibold))
                             Spacer()
                             Text(Distance.formatWhole(kilometres: model.searchRadiusKm))
                                 .font(SkyFont.text(13, weight: .semibold))
                         }
                         // One stop for each distance on offer. Somewhere remote wants it wide.
                         Slider(value: Binding(
                                    get: { Double(SkyModel.searchRadii.firstIndex(of: model.searchRadius)
                                                  ?? SkyModel.searchRadii.firstIndex(of: SkyModel.usualSearchRadius) ?? 0) },
                                    set: { index in
                                        model.searchRadius = SkyModel.searchRadii[min(SkyModel.searchRadii.count - 1, max(0, Int(index.rounded())))]
                                        showsRange = true
                                    }),
                                in: 0...Double(SkyModel.searchRadii.count - 1), step: 1)
                             .tint(SkyTheme.amber)
                             .accessibilityLabel("How far out to look for planes")
                             .accessibilityValue(Distance.formatWhole(kilometres: model.searchRadiusKm))
                     }
                 }
             },
             back: isEditing ? ("Cancel", { onDone() }) : ("Back", { go(.place) }),
             next: ("That’s my view", {
                 model.viewingProfile = profile
                 if isEditing { onDone() } else { go(.alerts) }
             }))
    }

    private var viewWords: String {
        let planes = model.planesInRange
        let half = min(180, width / 2)
        let seen = planes.filter { Self.sees($0.sighting.bearingDegrees, facing: facing, half: half) }.count
        let name = width >= 360 ? "All around" : LookWords.compass(facing).capitalizedFirst
        guard !planes.isEmpty else { return "\(name). No planes nearby right now." }
        return "\(name): \(seen) of \(planes.count) \(planes.count == 1 ? "plane" : "planes") in view"
    }

    private var alerts: some View {
        page(title: "Want a tap on the shoulder?",
             body: "When something worth seeing is overhead, a card drops from the menu bar for a few seconds. Never when cloud is in the way.",
             stepLabel: "Step 3 of 4",
             right: {
                 VStack(spacing: 0) {
                     line("Show a card", isOn: Binding(get: { model.popupsEnabled }, set: { model.popupsEnabled = $0 }))
                     line("Every plane, not just the best",
                          isOn: Binding(get: { model.frequentPopups }, set: { model.frequentPopups = $0 }))
                     line("Send a notification too", isOn: Binding(get: { wantsNotifications }, set: { on in
                         wantsNotifications = on
                         // macOS asks once. Turning this on is the moment to ask.
                         if on { model.turnOnNotifications() }
                     }))
                     if wantsNotifications, model.notificationsAllowed == false {
                         Text("Notifications are off for SkyGlance in System Settings.")
                             .font(SkyFont.text(13)).foregroundStyle(Self.mute)
                             .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                     }
                 }
             },
             back: ("Back", { go(.view) }),
             next: ("Continue", { go(.finish) }))
    }

    private var finish: some View {
        let best = model.bestObserved
        let words = model.headlineWords(for: best)
        return page(title: best == nil ? "Your sky is set up." : words.head + ".",
                    body: best == nil
                        ? words.sub + " SkyGlance will tell you when something worth seeing comes over."
                        : words.sub + ".",
                    stepLabel: "Step 4 of 4",
                    right: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("SkyGlance lives in your menu bar. Click it whenever you hear something.")
                                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                            line("Open at login", isOn: $opensAtLogin, ruled: false)
                        }
                    },
                    back: ("Back", { go(.alerts) }),
                    next: ("Open SkyGlance", { finishUp() }))
            .onAppear { if let best { model.select(best.id) } }
    }

    // MARK: - Layout shared by the four steps

    private func page<Right: View>(title: String, body: String, stepLabel: String,
                                   @ViewBuilder right: () -> Right,
                                   back: (String, () -> Void), next: (String, () -> Void),
                                   nextEnabled: Bool = true) -> some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(SkyFont.headline(42)).lineSpacing(-4)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(body).foregroundStyle(Self.mute).lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 450, alignment: .leading)
            .padding(.leading, 44).padding(.top, 440)

            right()
                .frame(width: 330, alignment: .leading)
                .padding(.leading, Self.size.width - 44 - 330).padding(.top, 444)

            HStack {
                Text(stepLabel).font(SkyFont.text(13)).foregroundStyle(Self.mute)
                Spacer()
                Button(back.0, action: back.1).buttonStyle(OnboardingButton(isPrimary: false))
                Button(next.0, action: next.1).buttonStyle(OnboardingButton(isPrimary: true))
                    .disabled(!nextEnabled)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 44)
            .frame(width: Self.size.width, height: Self.size.height - 26, alignment: .bottom)
        }
    }

    private func line(_ title: String, isOn: Binding<Bool>, ruled: Bool = true) -> some View {
        Toggle(isOn: isOn) {
            Text(title).font(SkyFont.text(15, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .tint(Color(hex: 0x1B6FC2))
        .frame(height: 42)
        .overlay(alignment: .bottom) { if ruled { Color.white.opacity(0.16).frame(height: 1) } }
    }

    // MARK: - Doing things

    private func go(_ next: Step) {
        withAnimation(.easeInOut(duration: 0.35)) { step = next }
    }

    private func locate() {
        locator.request { found in
            if let found { text = LocationInput.format(found) }
        }
    }

    /// Works out where the typed text is. Coordinates are read as they stand; a
    /// name is looked up with Apple's maps, after a pause so that every letter
    /// typed is not a request.
    private func search() {
        lookup?.cancel()
        spot = nil
        spotName = nil
        coverage = nil
        town = nil
        notFound = false
        acceptedSilence = false
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if case .success(let coordinate) = LocationInput.parse(typed) {
            isSearching = false
            found(coordinate, name: nil)
            return
        }
        guard typed.count > 2 else {
            isSearching = false
            return
        }
        isSearching = true
        lookup = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            // With places to pick from, the choice is theirs. Taking the first
            // match for a few typed letters put "Empire State" in another country.
            guard suggestions.found.isEmpty else {
                isSearching = false
                return
            }
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = typed
            request.resultTypes = .address
            let item = try? await MKLocalSearch(request: request).start().mapItems.first
            guard !Task.isCancelled else { return }
            isSearching = false
            guard let item else {
                notFound = true
                return
            }
            let place = item.location.coordinate
            found(Coordinate(latitude: place.latitude, longitude: place.longitude), name: Self.name(of: item))
        }
    }

    /// What a search found, with its town and country, so that a wrong match
    /// (maps will find something for almost any text) is plain to see.
    static func name(of item: MKMapItem) -> String? {
        let town = item.addressRepresentations?.cityWithContext
        guard let name = item.name, !name.isEmpty else { return town }
        guard let town, !town.isEmpty, !town.localizedCaseInsensitiveContains(name) else { return town ?? name }
        return "\(name), \(town)"
    }

    private func found(_ coordinate: Coordinate, name: String?) {
        spot = coordinate
        spotName = name
        lookup = Task {
            // A coordinate being typed is valid several times on the way to the one meant.
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            async let heard = model.coverage(at: coordinate)
            async let buildings = model.buildings(near: coordinate)
            let (verdict, around) = await (heard, buildings)
            guard !Task.isCancelled else { return }
            coverage = verdict
            if let around, around.buildingCount >= 20 {
                town = CloudShapes.town(count: Self.points, scattered: around.points, radius: 1.25)
            }
        }
    }

    /// The far side of the world really was meant.
    private func keepAsTyped() {
        choosePlace()
    }

    /// Saves the spot. From here on the app is polling it, so the next screens
    /// show its real sky.
    private func choosePlace() {
        guard let spot else { return }
        model.observer = spot
        model.spotName = spotName
        if isEditing { onDone() } else { go(.view) }
    }

    private func finishUp() {
        if opensAtLogin != model.launchesAtLogin { model.toggleLaunchAtLogin() }
        onDone()
    }
}

/// The two buttons of onboarding: white for the way forward, outlined for the rest.
struct OnboardingButton: ButtonStyle {
    let isPrimary: Bool
    var fill: Color = .white
    var height: CGFloat = 44
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(SkyFont.text(15, weight: isPrimary ? .semibold : .medium))
            .foregroundStyle(isPrimary ? Color(hex: 0x0F1E33) : Color(hex: 0xF3F6FD))
            .padding(.horizontal, height < 40 ? 14 : 20)
            .frame(height: height)
            .background(isPrimary ? (isEnabled ? fill : Color(hex: 0x8E9BB8)) : Color.white.opacity(0.07),
                        in: RoundedRectangle(cornerRadius: height < 40 ? 9 : 10))
            .overlay {
                if !isPrimary {
                    RoundedRectangle(cornerRadius: height < 40 ? 9 : 10).stroke(.white.opacity(0.42), lineWidth: 1)
                }
            }
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Rectangle())
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
