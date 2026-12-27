import OverheadKit
import SwiftUI

/// The panel under the menu bar item: the same sky as the window, at a glance.
struct SkyPanelView: View {
    @ObservedObject var model: SkyModel
    @Environment(\.openWindow) private var openWindow
    @State private var showingSources = false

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
                SkySceneView(mode: .horizon, theme: theme, planes: planes, selectedID: subject?.id,
                             profile: model.viewingProfile, observer: observer,
                             surroundings: model.surroundings,
                             size: SkySceneView.panelSize, compact: true,
                             onPick: { open($0) })
                    // A picture that is minutes old is shown faint, so it is not mistaken for now.
                    .opacity(model.isStale || model.error != nil ? 0.5 : 1)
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

            compassRow(theme)
            list(planes.filter { $0.id != subject?.id }, theme)
            footer(theme)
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
    private func list(_ others: [Observed], _ theme: SkyTheme) -> some View {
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
                ForEach(others.prefix(5)) { plane in
                    let s = plane.sighting
                    Button { open(plane.id) } label: {
                        HStack(spacing: 12) {
                            PlaneGlyph(isRotorcraft: s.isRotorcraft).fill(theme.ink).frame(width: 22, height: 22)
                                .rotationEffect(.degrees(s.trackDegrees ?? 0))
                            Text(s.shortName).font(SkyFont.text(14, weight: .medium)).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(plane.isVisible
                                 ? LookWords.place(bearingDegrees: s.bearingDegrees,
                                                   elevationDegrees: s.elevationDegrees)
                                 : "Behind you")
                                .foregroundStyle(theme.mute).lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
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
            Text("Positions from \(model.sources.isEmpty ? "adsb.fi and adsb.lol" : model.sources.joined(separator: " and "))"
                 + (model.surroundings == nil ? "" : ". Skyline © OpenStreetMap contributors, Overture Maps Foundation"))
                .font(SkyFont.text(11))
                .fixedSize(horizontal: false, vertical: true)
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
