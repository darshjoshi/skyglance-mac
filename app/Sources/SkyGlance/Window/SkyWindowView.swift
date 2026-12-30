import OverheadKit
import PointCloud
import SwiftUI

/// The main window: the sky from your spot on top, and the facts about one
/// aircraft below it.
struct SkyWindowView: View {
    @ObservedObject var model: SkyModel
    @Environment(\.openWindow) private var openWindow
    @State private var mode: SkyMode
    @State private var showingSources = false

    static let size = CGSize(width: 1180, height: 760)
    private static let titleBar: CGFloat = 32
    private static let modelShape = CloudShapes.airliner(count: 3_200)
    private static let helicopterShape = CloudShapes.helicopter(count: 3_200)
    private static let highWingShape = CloudShapes.lightPlane(count: 3_200)
    private static let lowWingShape = CloudShapes.lightPlane(count: 3_200, lowWing: true)
    private static let businessJetShape = CloudShapes.businessJet(count: 3_200)

    private static func shape(for build: Sighting.Build) -> CloudShape {
        switch build {
        case .rotorcraft: return helicopterShape
        case .highWingPlane: return highWingShape
        case .lowWingPlane: return lowWingShape
        case .businessJet: return businessJetShape
        case .airliner: return modelShape
        }
    }

    init(model: SkyModel, mode: SkyMode = .horizon) {
        self.model = model
        _mode = State(initialValue: mode)
    }

    private var theme: SkyTheme { model.conditions?.isDaylight == false ? .night : .day }

    private var planes: [Observed] { model.planesInRange }
    private var subject: Observed? { model.selected ?? model.bestObserved }

    var body: some View {
        let theme = self.theme
        let subject = self.subject
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                SkySceneView(mode: mode, theme: theme, planes: planes, selectedID: subject?.id,
                             profile: model.viewingProfile,
                             observer: model.observer ?? Coordinate(latitude: 0, longitude: 0),
                             surroundings: model.surroundings,
                             onPick: { model.select($0) })
                // A soft shade behind the headline where the dome or map would run under it.
                // The map has place names all over it, so its shade is deeper and wider.
                EllipticalGradient(stops: [.init(color: Color(hex: 0x070D1F).opacity(mode == .map ? 0.94 : 0.82), location: 0),
                                           .init(color: Color(hex: 0x070D1F).opacity(mode == .map ? 0.8 : 0.3), location: 0.45),
                                           .init(color: .clear, location: mode == .map ? 1 : 0.72)],
                                   center: .topLeading, startRadiusFraction: 0, endRadiusFraction: 1)
                    .frame(width: mode == .map ? 1040 : 640, height: mode == .map ? 360 : 230)
                    .opacity(mode == .horizon ? 0 : 1)
                    .allowsHitTesting(false)
                // Beside the window's three buttons, where a title would be.
                Wordmark(height: 13)
                    .opacity(0.92)
                    .shadow(color: Color(hex: 0x070D1F).opacity(0.45), radius: 4, y: 1)
                    .padding(.leading, 84).padding(.top, 12)
                    .allowsHitTesting(false)
                headline(subject)
                // Said in the view itself: a horizon with nothing on it and no reason
                // given looks like a view that has stopped working.
                if mode == .horizon, let note = model.buildingsNote {
                    Text(note)
                        .font(SkyFont.text(12, weight: .medium))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Color(hex: 0x070D1F).opacity(0.6), in: Capsule())
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.leading, 40).padding(.bottom, 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        .allowsHitTesting(false)
                }
                controls
            }
            .frame(width: SkySceneView.windowSize.width, height: SkySceneView.windowSize.height)

            captionStrip(theme)
            HStack(alignment: .top, spacing: 0) {
                detail(subject, theme).frame(maxWidth: .infinity, alignment: .topLeading)
                others(subject, theme).frame(width: 324)
            }
            .padding(.leading, 20).padding(.trailing, 24).padding(.top, 12)
            .frame(maxHeight: .infinity, alignment: .top)
            footer(theme)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(theme.ground)
        .foregroundStyle(theme.ink)
        .font(SkyFont.body)
        .environment(\.colorScheme, theme.time == .day ? .light : .dark)
        // The window has no title bar of its own, but macOS still keeps room for
        // one above the content. The content is the full height of the design and
        // hangs up into that room, so the sky reaches the top edge of the window.
        .frame(width: Self.size.width, height: Self.size.height - Self.titleBar, alignment: .bottom)
        .sheet(isPresented: $showingSources) { DataSourcesSheet(isPresented: $showingSources) }
        .onAppear {
            NSApp.activate(ignoringOtherApps: true)
            WindowShot.takeIfAsked()
        }
        // Route and photo are looked up for the aircraft the window is about, once
        // each: the answers are kept, so this costs one lookup per aircraft ever shown.
        .task(id: subject?.id) {
            if model.selected == nil, let id = subject?.id { model.select(id) }
        }
        .onChange(of: model.lastUpdate) { WindowShot.pickIfAsked(model) }
    }

    // MARK: - Over the sky

    private func headline(_ subject: Observed?) -> some View {
        let words = model.headlineWords(for: subject)
        return VStack(alignment: .leading, spacing: 8) {
            Text(words.head)
                .font(SkyFont.hero)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            Text(words.sub)
                .font(SkyFont.lead)
                .lineLimit(2)
        }
        .foregroundStyle(.white)
        .shadow(color: Color(hex: 0x070D1F).opacity(0.45), radius: 7, y: 1)
        .frame(width: 520, alignment: .leading)
        .padding(.leading, 40).padding(.top, 52)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var controls: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(SkyMode.allCases) { option in
                    Button { mode = option } label: {
                        Text(option.title)
                            .font(SkyFont.label)
                            .foregroundStyle(mode == option ? Color(hex: 0x0F1E33) : .white)
                            .padding(.horizontal, 16)
                            .frame(height: 28)
                            .background(mode == option ? Color.white : .clear, in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(mode == option ? .isSelected : [])
                }
            }
            .padding(3)
            .background(SkyTheme.chip, in: RoundedRectangle(cornerRadius: 10))

            Menu {
                SkySettingsMenu(model: model, showingSources: $showingSources)
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(SkyTheme.chip, in: RoundedRectangle(cornerRadius: 10))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .accessibilityLabel("Settings")
        }
        .padding(.trailing, 20).padding(.top, 14)
        .frame(maxWidth: .infinity, alignment: .topTrailing)
    }

    // MARK: - Under the sky

    private func captionStrip(_ theme: SkyTheme) -> some View {
        ZStack(alignment: .topLeading) {
            if let caption = mode.caption {
                Text(caption)
                    .font(SkyFont.text(13))
                    .foregroundStyle(theme.mute)
                    .padding(.leading, 40).padding(.top, 7)
            } else {
                let layout = SkyLayout(size: SkySceneView.windowSize, profile: model.viewingProfile)
                ForEach(Array(stride(from: 0.0, to: 360.0, by: 45.0)), id: \.self) { bearing in
                    if let x = layout.horizonX(bearing: bearing),
                       x > 50, x < SkySceneView.windowSize.width - 50 {
                        let word = LookWords.compass(bearing)
                        Text(word.prefix(1).uppercased() + word.dropFirst())
                            .font(SkyFont.text(13, weight: .semibold))
                            .foregroundStyle(theme.mute)
                            .frame(width: 110)
                            .position(x: x, y: 16)
                    }
                }
            }
        }
        .frame(width: Self.size.width, height: 34, alignment: .topLeading)
        .overlay(alignment: .bottom) { theme.rule.frame(height: 1) }
    }

    @ViewBuilder
    private func detail(_ subject: Observed?, _ theme: SkyTheme) -> some View {
        if let subject {
            let s = subject.sighting
            let detail = model.detail?.hex == s.id ? model.detail : nil
            let photo = detail?.photo
            HStack(alignment: .top, spacing: 16) {
                PointCloudView(shape: Hangar.shape(s.airframe, count: 3_200) ?? Self.shape(for: s.build), colours: theme.modelColours,
                               spin: 0.16, tilt: 0.5, pointSize: 1.8)
                    .frame(width: photo == nil ? 236 : 200, height: photo == nil ? 204 : 173)
                    .accessibilityLabel("\(s.shortName), turning slowly")

                VStack(alignment: .leading, spacing: 0) {
                    Text(LookWords.route(detail?.route) ?? s.label)
                        .font(SkyFont.title)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text(note(subject, detail))
                        .foregroundStyle(theme.mute)
                        .lineLimit(1)
                        .padding(.top, 4).padding(.bottom, 14)
                    Grid(alignment: .topLeading, horizontalSpacing: 18, verticalSpacing: 12) {
                        let facts = self.facts(subject, detail)
                        ForEach(0..<2, id: \.self) { row in
                            GridRow {
                                ForEach(0..<3, id: \.self) { column in
                                    let fact = facts[row * 3 + column]
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(fact.name).font(SkyFont.caption).foregroundStyle(theme.mute)
                                        Text(fact.value).font(SkyFont.text(14, weight: .medium)).lineLimit(1)
                                    }
                                    .accessibilityElement(children: .combine)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let photo, let url = URL(string: photo.thumbnailURL) {
                    VStack(alignment: .leading, spacing: 6) {
                        AsyncImage(url: url) { image in
                            image.resizable().aspectRatio(contentMode: .fill)
                        } placeholder: {
                            theme.placeholder
                        }
                        .frame(width: 216, height: 122)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .accessibilityLabel("Photo of \(s.registration ?? s.label)")
                        // The credit is a condition of using the photo, so it is never dropped.
                        Text("Photo © \(photo.photographer), planespotters.net")
                            .font(SkyFont.text(11)).foregroundStyle(theme.mute)
                            // A long name takes a second line; it is not cut short.
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(width: 216)
                    .onTapGesture { if let link = URL(string: photo.link) { NSWorkspace.shared.open(link) } }
                }
            }
        } else if model.domeContents.isEmpty, let intended = model.likelyIntendedObserver {
            // A wrong sign and a quiet sky look the same, and only one is the user's to fix.
            VStack(alignment: .leading, spacing: 6) {
                Text("Your spot may be wrong").font(SkyFont.title)
                Text("It is on the other side of the world from your Mac's time zone. "
                     + "The longitude may be missing its minus sign.")
                    .foregroundStyle(theme.mute)
                Button("Use \(LocationInput.format(intended))") { model.observer = intended }
                    .buttonStyle(SkyButtonStyle(theme: theme))
                    .padding(.top, 8)
            }
            .padding(.leading, 20).padding(.top, 8)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("Coming your way").font(SkyFont.title)
                Text("You will get a card when a plane is high and close enough to pick out from your spot.")
                    .foregroundStyle(theme.mute)
            }
            .padding(.leading, 20).padding(.top, 8)
        }
    }

    private func note(_ subject: Observed, _ detail: AircraftDetail?) -> String {
        let s = subject.sighting
        var parts: [String] = []
        if let who = detail?.route?.airline ?? detail?.info?.owner { parts.append(who) }
        if LookWords.route(detail?.route) != nil { parts.append(s.label) }
        if let note = model.logbookNote(for: s) { parts.append(note) }
        if parts.isEmpty { parts.append(model.isLoadingDetail ? "Looking it up…" : s.shortName) }
        return parts.joined(separator: " · ")
    }

    private func facts(_ subject: Observed, _ detail: AircraftDetail?) -> [(name: String, value: String)] {
        let s = subject.sighting
        let unknown = "Not known"
        let now: String
        if let hidden = model.conditions?.obstruction(of: s) { now = hidden.prefix(1).uppercased() + hidden.dropFirst() }
        else if !subject.isVisible { now = "Behind you" }
        else if !s.isLargeEnoughToSee { now = "Too far to pick out" }
        else if s.isOverhead { now = "Overhead" }
        else if s.isComingOver { now = "Coming over" }
        else { now = "In view" }
        return [
            ("Aircraft", detail?.info?.type ?? s.description ?? s.typeCode ?? unknown),
            ("Registration", s.registration ?? detail?.info?.registration ?? unknown),
            ("Distance", Distance.format(kilometres: s.slantRangeKm)),
            ("Height", s.altitudeIsKnown ? "\((Int(s.altitudeFeet) / 100 * 100).formatted()) ft" : unknown),
            ("Speed", s.groundSpeedKnots.map { "\(Int($0.rounded())) kt" } ?? unknown),
            ("Now", now),
        ]
    }

    private func others(_ subject: Observed?, _ theme: SkyTheme) -> some View {
        let rows = planes.filter { $0.id != subject?.id }.prefix(5)
        return VStack(alignment: .leading, spacing: 0) {
            Text(rows.isEmpty ? "Nothing else in range" : (subject == nil ? "Flying nearby" : "Also in view"))
                .font(SkyFont.text(13, weight: .semibold))
                .foregroundStyle(theme.mute)
                .padding(.leading, 12).padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(rows)) { plane in
                let s = plane.sighting
                Button { model.select(plane.id) } label: {
                    HStack(spacing: 12) {
                        PlaneGlyph(isRotorcraft: s.isRotorcraft).fill(theme.ink).frame(width: 20, height: 20)
                            .rotationEffect(.degrees(s.trackDegrees ?? 0))
                        Text(s.shortName).font(SkyFont.text(14, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(plane.isVisible
                             ? LookWords.place(bearingDegrees: s.bearingDegrees, elevationDegrees: s.elevationDegrees)
                             : "Behind you")
                            .foregroundStyle(theme.mute).lineLimit(1)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func footer(_ theme: SkyTheme) -> some View {
        HStack {
            Text(model.conditions.map(LookWords.conditions) ?? "Checking the weather…")
            Spacer()
            Text(credit)
        }
        .font(SkyFont.caption)
        .foregroundStyle(theme.mute)
        .padding(.horizontal, 40)
        .frame(width: Self.size.width, height: 38)
        .overlay(alignment: .top) { theme.rule.frame(height: 1) }
    }

    /// The feeds ask to be named wherever their data is shown.
    private var credit: String {
        let feeds = model.sources.isEmpty ? "adsb.fi and adsb.lol" : model.sources.joined(separator: " and ")
        // The skyline and the map's points are both drawn from the buildings.
        let buildings = model.surroundings == nil ? ""
            : " Buildings © OpenStreetMap contributors, Overture Maps Foundation."
        return "Positions from \(feeds). Weather from Open-Meteo.\(buildings)"
    }
}

extension SkyModel {
    /// Everything in range, the part of the sky you can see first, highest first.
    var planesInRange: [Observed] {
        domeContents.filter { $0.vanishedAt == nil }.sorted {
            if $0.isVisible != $1.isVisible { return $0.isVisible }
            return $0.sighting.elevationDegrees > $1.sighting.elevationDegrees
        }
    }

    /// The best aircraft in view, as it appears in the sky.
    var bestObserved: Observed? {
        guard let best else { return nil }
        return domeContents.first { $0.id == best.sighting.id && $0.vanishedAt == nil }
    }

    /// The headline and the line under it, for the window and the panel alike.
    func headlineWords(for subject: Observed?) -> (head: String, sub: String) {
        if let error, domeContents.isEmpty {
            // The feed client's own words are for a log, not a headline.
            return ("No live positions", error == "all sources unavailable"
                ? "The position feeds are not answering. SkyGlance keeps trying." : error)
        }
        // Positions kept from before the feeds went quiet. Pointing at one of
        // them would point at where a plane was.
        if isStale {
            let since = lastUpdate.map { " What is drawn is from \($0.formatted(date: .omitted, time: .shortened))." } ?? ""
            return ("No live positions", "The position feeds are not answering. SkyGlance keeps trying." + since)
        }
        guard let subject else {
            let count = totalCount
            let nearby = count == 0 ? "No planes are flying nearby right now."
                : "\(count) \(count == 1 ? "plane is" : "planes are") flying nearby, "
                    + "but none is close enough to pick out yet."
            return ("Nothing in view", nearby)
        }
        let s = subject.sighting
        var sub = s.shortName
        if s.id == detail?.hex, let route = LookWords.route(detail?.route) { sub += ", \(route)" }
        sub += ", \(Distance.format(kilometres: s.slantRangeKm)) away"
        if s.id == best?.sighting.id, let hidden = best?.obstruction {
            return (hidden.prefix(1).uppercased() + hidden.dropFirst(),
                    "Closest look: \(sub), \(LookWords.compass(s.bearingDegrees))")
        }
        // The same reason the facts below give, so the two never disagree.
        if let hidden = conditions?.obstruction(of: s) {
            return (hidden.prefix(1).uppercased() + hidden.dropFirst(),
                    "\(sub), \(LookWords.compass(s.bearingDegrees))")
        }
        if !subject.isVisible {
            return ("Behind you, to the \(LookWords.compass(s.bearingDegrees))", sub)
        }
        // A plane picked on the dome or the map can be far past what an eye can
        // find. "Look east" would send someone to the window for nothing.
        if !s.isLargeEnoughToSee {
            return ("Too far to pick out, to the \(LookWords.compass(s.bearingDegrees))", sub)
        }
        return (LookWords.headline(bearingDegrees: s.bearingDegrees, elevationDegrees: s.elevationDegrees), sub)
    }
}

/// The settings both the window and the panel offer, as the contents of a menu.
struct SkySettingsMenu: View {
    @ObservedObject var model: SkyModel
    @Binding var showingSources: Bool
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Settings…") { openWindow(id: SkyGlanceApp.settingsWindowID) }
        Button("Logbook") { openWindow(id: SkyGlanceApp.logbookWindowID) }
        Button("Check again now") { model.refreshNow() }
        Divider()
        Toggle("Open at login", isOn: Binding(get: { model.launchesAtLogin },
                                              set: { _ in model.toggleLaunchAtLogin() }))
        Toggle("Show a card when a plane is worth a look", isOn: Binding(get: { model.popupsEnabled },
                                                                        set: { model.popupsEnabled = $0 }))
        Toggle("Show cards more often", isOn: Binding(get: { model.frequentPopups },
                                                      set: { model.frequentPopups = $0 }))
            .disabled(!model.popupsEnabled)
        Toggle("Pause alerts", isOn: Binding(get: { model.controls.alertsPaused },
                                             set: { model.setAlertsPaused($0) }))
        Toggle("Keep a logbook", isOn: Binding(get: { model.keepsLogbook }, set: { model.keepsLogbook = $0 }))
        Divider()
        Button("Send a test notification") { model.sendTestNotification() }
        // Real cards are rare by design, so this is the only practical way to see one.
        Button("Show a test card") { model.showTestPopup() }
            .disabled(model.nearest.isEmpty)
        Divider()
        // Height is not offered alongside: aviation uses feet everywhere.
        Picker("Distance", selection: Binding(get: { model.distanceUnit }, set: { model.distanceUnit = $0 })) {
            Text("Kilometres").tag(DistanceUnit.kilometres)
            Text("Miles").tag(DistanceUnit.miles)
        }
        Divider()
        Button("Data sources and licences…") { showingSources = true }
        Divider()
        Button("Quit SkyGlance") { NSApplication.shared.terminate(nil) }
    }
}

extension SkyTheme {
    /// The colours of a point cloud drawn on the ground part of the window, where
    /// by day the background is light and the points have to be dark.
    var modelColours: [Color] {
        time == .day ? [ink, ink, mute, Self.amber] : cloudColours
    }
}

/// `SkyGlance --window-shot <file>` saves a picture of the main window and quits,
/// so the build can be compared with the design without anyone at the keyboard.
///
/// - `--window-mode dome|map` opens on that view.
/// - `--window-pick` chooses the first aircraft in range, as a click would.
/// - `--window-panel` shows the menu bar panel in a window and pictures that instead.
/// - `--at "lat,lon"` looks at somewhere else without saving it.
/// - `--window-wait <seconds>` is how long to let the sky fill in first.
///
/// A run like this keeps no logbook and sends no alerts.
enum WindowShot {
    private static func value(after flag: String) -> String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static var mode: SkyMode { value(after: "--window-mode").flatMap(SkyMode.init(rawValue:)) ?? .horizon }
    private static var panelWindow: NSWindow?
    private static var started = false

    /// Called once the model exists: moves it if asked, and shows the panel if asked.
    @MainActor static func prepare(_ model: SkyModel) {
        guard value(after: "--window-shot") != nil || value(after: "--card-shot") != nil, !started else { return }
        started = true
        if let place = value(after: "--at"), case .success(let coordinate) = LocationInput.parse(place) {
            model.previewOnly(at: coordinate)
        }
        if CommandLine.arguments.contains("--window-panel") {
            let host = NSHostingView(rootView: SkyPanelView(model: model))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "SkyGlance Panel"
            window.contentView = host
            window.isReleasedWhenClosed = false
            window.center()
            window.makeKeyAndOrderFront(nil)
            panelWindow = window
            take(titled: "SkyGlance Panel")
        } else if CommandLine.arguments.contains("--onboarding") {
            take(titled: "Welcome to SkyGlance")
        } else if CommandLine.arguments.contains("--settings") {
            take(titled: "SkyGlance Settings")
        }
    }

    private static var cardShown = false

    /// `--card-shot out.png [--at "lat,lon"] [--card-wait s]` shows the alert card
    /// for the best aircraft there is and takes a picture of it.
    @MainActor static func cardIfAsked(_ model: SkyModel) {
        guard let path = value(after: "--card-shot"), !cardShown, model.previewCard() else { return }
        cardShown = true
        let wait = value(after: "--card-wait").flatMap(Double.init) ?? 7
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            if let number = model.popups.windowNumber {
                let capture = Process()
                capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                capture.arguments = ["-x", "-o", "-l", String(number), path]
                try? capture.run()
                capture.waitUntilExit()
            }
            NSApp.terminate(nil)
        }
    }

    @MainActor static func pickIfAsked(_ model: SkyModel) {
        guard CommandLine.arguments.contains("--window-pick"), model.selected == nil,
              let first = model.planesInRange.first else { return }
        model.select(first.id)
    }

    @MainActor static func takeIfAsked() {
        guard !CommandLine.arguments.contains("--window-panel"),
              !CommandLine.arguments.contains("--onboarding"),
              !CommandLine.arguments.contains("--settings") else { return }
        take(titled: "SkyGlance")
    }

    @MainActor private static func take(titled title: String) {
        guard let path = value(after: "--window-shot") else { return }
        let wait = value(after: "--window-wait").flatMap(Double.init) ?? 12
        // A covered window, or one on another Space, is not drawn: the map loads
        // nothing and the point cloud holds still. So a picture has to be taken of
        // a window that is really on screen, over whatever else is there.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.title == title }) else { return }
            window.collectionBehavior.formUnion([.canJoinAllSpaces, .fullScreenAuxiliary])
            window.level = .floating
            window.orderFrontRegardless()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            if let window = NSApp.windows.first(where: { $0.isVisible && $0.title == title }) {
                if !window.occlusionState.contains(.visible) {
                    FileHandle.standardError.write(Data("window-shot: the window was covered, so this picture may be stale\n".utf8))
                }
                let capture = Process()
                capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                capture.arguments = ["-x", "-o", "-l", String(window.windowNumber), path]
                try? capture.run()
                capture.waitUntilExit()
            }
            NSApp.terminate(nil)
        }
    }
}
