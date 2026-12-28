import OverheadKit
import SwiftUI

/// The panel under the menu bar item: the same sky as the window, at a glance.
struct SkyPanelView: View {
    @ObservedObject var model: SkyModel
    @Environment(\.openWindow) private var openWindow
    @State private var showingSources = false
    /// The skyline from the spot, or the map around it. Kept between openings.
    @AppStorage("panelShowsMap") private var showsMap = false

    static let width: CGFloat = 380

    private var theme: SkyTheme { model.conditions?.isDaylight == false ? .night : .day }

    var body: some View {
        let theme = self.theme
        Group {
            if let observer = model.observer {
                configured(observer, theme)
            } else {
                needsSetup(theme)
            }
        }
        .frame(width: Self.width)
        .background(theme.ground)
        .foregroundStyle(theme.ink)
        .font(SkyFont.body)
        .environment(\.colorScheme, theme.time == .day ? .light : .dark)
        .sheet(isPresented: $showingSources) { DataSourcesSheet(isPresented: $showingSources) }
        // Looked at again each time the panel opens, so the line goes away as
        // soon as the switch in System Settings is turned on.
        .onAppear { model.refreshNotificationPermission() }
    }

    /// "Not set up yet" and "quiet sky" are opposite situations, and only one of
    /// them is the user's to fix, so they must never look alike.
    private func needsSetup(_ theme: SkyTheme) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Where are you?").font(SkyFont.headline(34))
            Text("SkyGlance can't tell you what is overhead until it knows your spot.")
                .foregroundStyle(theme.mute)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                Button("Set your spot") { openWindow(id: SkyGlanceApp.onboardingWindowID) }
                    .buttonStyle(SkyButtonStyle(theme: theme))
                Button("Quit SkyGlance") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.plain).foregroundStyle(theme.mute)
            }
            .padding(.top, 6)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func configured(_ observer: Coordinate, _ theme: SkyTheme) -> some View {
        let planes = model.planesInRange
        let subject = model.bestObserved
        let words = model.headlineWords(for: subject)
        return VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                SkySceneView(mode: showsMap ? .map : .horizon, theme: theme, planes: planes, selectedID: subject?.id,
                             profile: model.viewingProfile, observer: observer,
                             surroundings: model.surroundings,
                             size: SkySceneView.panelSize, compact: true,
                             onPick: { open($0) })
                    // A picture that is minutes old is shown faint, so it is not mistaken for now.
                    .opacity(model.isStale || model.error != nil ? 0.5 : 1)
                if showsMap {
                    // The map has place names all over it; the headline needs a shade to sit on.
                    LinearGradient(colors: [Color(hex: 0x070D1F).opacity(0.92), Color(hex: 0x070D1F).opacity(0.7), .clear],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 150).allowsHitTesting(false)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(words.head).font(SkyFont.headline(34)).lineLimit(2).minimumScaleFactor(0.7)
                    Text(words.sub).font(SkyFont.text(14, weight: .medium)).lineLimit(2)
                }
                .foregroundStyle(.white)
                .shadow(color: Color(hex: 0x070D1F).opacity(0.45), radius: 7, y: 1)
                .frame(width: 340, alignment: .leading)
                .padding(.leading, 20).padding(.top, 18)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            }
            .frame(width: Self.width, height: SkySceneView.panelSize.height)

            if showsMap { theme.rule.frame(height: 1) } else { compassRow(theme) }
            // Its own line, clear of the sky: over the picture it sat on the low
            // aircraft, which are the ones a skyline hides.
            HStack {
                Text("\(planes.count) in range").font(SkyFont.text(12, weight: .semibold)).foregroundStyle(theme.mute)
                Spacer()
                viewSwitch
            }
            .padding(.leading, 20).padding(.trailing, 12).padding(.top, 8)
            list(subject, Self.ranked(planes.filter { $0.id != subject?.id }), theme)
            footer(theme)
        }
    }

    /// Skyline or map, as in the window.
    private var viewSwitch: some View {
        let theme = self.theme
        return HStack(spacing: 2) {
            ForEach([false, true], id: \.self) { map in
                Button { showsMap = map } label: {
                    Text(map ? "Map" : "Skyline")
                        .font(SkyFont.text(12, weight: .semibold))
                        .foregroundStyle(showsMap == map ? theme.buttonText : theme.ink)
                        .padding(.horizontal, 11)
                        .frame(height: 24)
                        .background(showsMap == map ? theme.button : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(showsMap == map ? .isSelected : [])
            }
        }
        .padding(3)
        .background(theme.rule, in: RoundedRectangle(cornerRadius: 9))
    }

    /// The order of the list: what you could pick out by eye first, then what is
    /// in your view, and the nearest first within each.
    static func ranked(_ planes: [Observed]) -> [Observed] {
        func rank(_ p: Observed) -> Int {
            p.isVisible && p.sighting.isLargeEnoughToSee ? 0 : (p.isVisible ? 1 : 2)
        }
        return planes.sorted {
            let a = rank($0), b = rank($1)
            return a != b ? a < b : $0.sighting.slantRangeKm < $1.sighting.slantRangeKm
        }
    }

    /// Choosing an aircraft in the panel opens the window on it, where there is
    /// room for its route, its photo and the rest.
    private func open(_ id: String?) {
        if let id { model.select(id) }
        AgentDelegate.showWindow?()
    }

    private func compassRow(_ theme: SkyTheme) -> some View {
        let layout = SkySceneView.layout(size: SkySceneView.panelSize, profile: model.viewingProfile, compact: true)
        // Every second point when the view takes in the whole sky, or the words collide.
        let step = layout.arc.span > 200 ? 90.0 : 45.0
        return ZStack {
            ForEach(Array(stride(from: 0.0, to: 360.0, by: step)), id: \.self) { bearing in
                if let x = layout.horizonX(bearing: bearing), x > 30, x < Self.width - 30 {
                    let word = LookWords.compass(bearing)
                    Text(word.prefix(1).uppercased() + word.dropFirst())
                        .font(SkyFont.text(12, weight: .semibold))
                        .foregroundStyle(theme.mute)
                        .fixedSize()
                        .position(x: x, y: 13)
                }
            }
        }
        .frame(width: Self.width, height: 26)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func list(_ subject: Observed?, _ others: [Observed], _ theme: SkyTheme) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if others.isEmpty, model.bestObserved == nil {
                if let intended = model.likelyIntendedObserver {
                    message("Your spot may be wrong",
                            "It is on the other side of the world from your Mac's time zone. "
                            + "The longitude may be missing its minus sign.", theme)
                    Button("Use \(LocationInput.format(intended))") { model.observer = intended }
                        .buttonStyle(SkyButtonStyle(theme: theme))
                        .padding(.leading, 8).padding(.top, 10)
                } else if model.error != nil {
                    message("The position feeds are not answering",
                            "SkyGlance keeps trying. Anything shown above has moved since.", theme)
                    Button("Try now") { model.refreshNow() }
                        .buttonStyle(SkyButtonStyle(theme: theme))
                        .padding(.leading, 8).padding(.top, 10)
                } else {
                    message("Coming your way",
                            "You will get a card when a plane is high and close enough to pick out.", theme)
                }
            } else {
                // The one the headline is about leads, marked as it is in the sky.
                if let subject { row(subject, theme, isBest: true) }
                if !others.isEmpty {
                    Text(subject == nil ? "Nearest first" : "Also up there, nearest first")
                        .font(SkyFont.text(11, weight: .semibold))
                        .foregroundStyle(theme.mute)
                        .padding(.leading, 8).padding(.top, 8).padding(.bottom, 2)
                }
                ForEach(others.prefix(subject == nil ? 5 : 4)) { row($0, theme, isBest: false) }
            }
        }
        .padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One aircraft: what it is, how far, and where to look. One that is too far
    /// to pick out is fainter, so the eye lands on the ones that are not.
    private func row(_ plane: Observed, _ theme: SkyTheme, isBest: Bool) -> some View {
        let s = plane.sighting
        let worthALook = isBest || (plane.isVisible && s.isLargeEnoughToSee)
        return Button { open(plane.id) } label: {
            HStack(spacing: 12) {
                PlaneGlyph(isRotorcraft: s.isRotorcraft).fill(isBest ? SkyTheme.amber : theme.ink)
                    .frame(width: 22, height: 22)
                    .rotationEffect(.degrees(s.trackDegrees ?? 0))
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.shortName).font(SkyFont.text(14, weight: isBest ? .semibold : .medium)).lineLimit(1)
                    Text(Distance.format(kilometres: s.slantRangeKm) + " away"
                         + (worthALook ? "" : (plane.isVisible ? ", too far to pick out" : "")))
                        .font(SkyFont.text(11)).foregroundStyle(theme.mute).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(plane.isVisible
                     ? LookWords.place(bearingDegrees: s.bearingDegrees, elevationDegrees: s.elevationDegrees)
                     : "Behind you")
                    .foregroundStyle(theme.mute).lineLimit(1)
            }
            .opacity(worthALook ? 1 : 0.6)
            .padding(.horizontal, 8)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func message(_ title: String, _ body: String, _ theme: SkyTheme) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(SkyFont.text(15, weight: .semibold))
            Text(body).foregroundStyle(theme.mute).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 8).padding(.top, 8)
    }

    private func footer(_ theme: SkyTheme) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 2) {
                Text(model.conditions.map(LookWords.conditions) ?? "Checking the weather…")
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 6)
                Button("Open window") { open(nil) }
                    .buttonStyle(.plain)
                    .font(SkyFont.text(12, weight: .semibold))
                    .foregroundStyle(theme.ink)
                    .padding(.horizontal, 8).frame(height: 30)
                Menu {
                    SkySettingsMenu(model: model, showingSources: $showingSources)
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(theme.ink)
                        .frame(width: 30, height: 30)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Settings")
            }
            if let reason = model.controls.reason {
                HStack(spacing: 6) {
                    Text(reason).foregroundStyle(SkyTheme.amber)
                    if model.controls.alertsPaused {
                        Button { model.setAlertsPaused(false) } label: {
                            Text("Resume").underline().frame(height: 24).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            // A switched-off permission is silent otherwise: alerts would be
            // counted as sent that macOS never showed.
            if model.notificationsAllowed == false {
                Button { model.turnOnNotifications() } label: {
                    Text(model.notificationsNeverAsked
                         ? "Notifications are off. Turn them on"
                         : "Notifications are off. Open System Settings")
                        .underline()
                        .foregroundStyle(.orange)
                        .frame(height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            HStack(alignment: .bottom, spacing: 10) {
                Text("Positions from \(model.sources.isEmpty ? "adsb.fi and adsb.lol" : model.sources.joined(separator: " and "))"
                     + (model.surroundings == nil ? "" : ". Skyline © OpenStreetMap contributors, Overture Maps Foundation"))
                    .font(SkyFont.text(11))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Wordmark(height: 11, ink: theme.ink, pupil: theme.ground)
            }
        }
        .font(SkyFont.caption)
        .foregroundStyle(theme.mute)
        .padding(.leading, 20).padding(.trailing, 10).padding(.top, 8).padding(.bottom, 10)
        .overlay(alignment: .top) { theme.rule.frame(height: 1) }
    }
}

/// The filled button from the design: dark on a light theme, light on a dark one.
struct SkyButtonStyle: ButtonStyle {
    let theme: SkyTheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(SkyFont.text(14, weight: .semibold))
            .foregroundStyle(theme.buttonText)
            .padding(.horizontal, 16)
            .frame(height: 36)
            .background(theme.button.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 9))
    }
}
