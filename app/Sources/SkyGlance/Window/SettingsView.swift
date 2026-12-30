import OverheadKit
import PointCloud
import SwiftUI

/// Every setting on one page, under a strip of the spot's own skyline.
///
/// The spot and the view are changed on the screens that first set them, so
/// there is one place to learn each of them and not two.
struct SettingsView: View {
    @ObservedObject var model: SkyModel
    var change: (OnboardingView.Step) -> Void

    @State private var showingSources = false
    private let theme = SkyTheme.day

    static let width: CGFloat = 620
    private static let strip = CGSize(width: 620, height: 116)
    private static let land = CloudShapes.horizon(count: 3_000, halfWidth: 3.4)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            VStack(alignment: .leading, spacing: 0) {
                row("Your spot", model.spotWords) {
                    Button("Change…") { change(.place) }.buttonStyle(SettingsButton())
                }
                row("What you can see", model.viewingProfile.words) {
                    Button("Change…") { change(.view) }.buttonStyle(SettingsButton())
                }
                row("Show a card when one is worth looking up for",
                    "Never when cloud is in the way") {
                    toggle("Show cards", Binding(get: { model.popupsEnabled }, set: { model.popupsEnabled = $0 }))
                }
                row("Show cards more often", nil) {
                    toggle("Show cards more often",
                           Binding(get: { model.frequentPopups }, set: { model.frequentPopups = $0 }))
                        .disabled(!model.popupsEnabled)
                }
                row("Pause alerts", model.controls.pausedByFocus ? "Your Focus is pausing them now" : nil) {
                    toggle("Pause alerts",
                           Binding(get: { model.controls.alertsPaused }, set: { model.setAlertsPaused($0) }))
                }
                row("Notifications when you are away from the Mac", notificationWords) {
                    if model.notificationsAllowed != true {
                        Button(model.notificationsNeverAsked ? "Turn on" : "Open Settings") {
                            model.turnOnNotifications()
                        }
                        .buttonStyle(SettingsButton())
                    }
                }
                row("Keep a logbook", "Stored only on this Mac") {
                    toggle("Keep a logbook", Binding(get: { model.keepsLogbook }, set: { model.keepsLogbook = $0 }))
                }
                row("Open at login", nil) {
                    toggle("Open at login",
                           Binding(get: { model.launchesAtLogin }, set: { _ in model.toggleLaunchAtLogin() }))
                }
                row("How high up you are", "Sets which buildings stand in your skyline") {
                    Picker("How high up you are", selection: Binding(get: { model.eyeHeight ?? 0 },
                                                                     set: { model.eyeHeight = $0 > 0 ? $0 : nil })) {
                        Text("Work it out").tag(0.0)
                        Text("Ground floor").tag(2.0)
                        Text("A few floors up").tag(12.0)
                        Text("A high floor").tag(35.0)
                        Text("Above the rooftops").tag(90.0)
                    }
                    .pickerStyle(.menu).labelsHidden().fixedSize()
                }
                row("How far to look", "Wider for a remote spot, where planes pass far off") {
                    Picker("How far to look", selection: Binding(get: { model.searchRadius },
                                                                 set: { model.searchRadius = $0 })) {
                        ForEach(SkyModel.searchRadii, id: \.self) { radius in
                            Text(Distance.formatWhole(kilometres: Double(radius) * 1.852)
                                 + (radius == SkyModel.usualSearchRadius ? " (usual)" : "")).tag(radius)
                        }
                    }
                    .pickerStyle(.menu).labelsHidden().fixedSize()
                }
                row("Distances", nil) {
                    Picker("Distances", selection: Binding(get: { model.distanceUnit },
                                                           set: { model.distanceUnit = $0 })) {
                        Text("Kilometres").tag(DistanceUnit.kilometres)
                        Text("Miles").tag(DistanceUnit.miles)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Map data © OpenStreetMap contributors, Overture Maps Foundation. Positions from adsb.fi and adsb.lol. Aircraft details from adsbdb and hexdb. Photos from planespotters.net. Weather from Open-Meteo.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Data sources and licences") { showingSources = true }
                        .buttonStyle(.plain).underline()
                        .frame(height: 24).contentShape(Rectangle())
                }
                .font(SkyFont.text(12))
                .foregroundStyle(theme.mute)
                .padding(.top, 18)
            }
            .padding(.horizontal, 40)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .frame(width: Self.width)
        .background(theme.ground)
        .foregroundStyle(theme.ink)
        .font(SkyFont.text(15))
        .environment(\.colorScheme, .light)
        .sheet(isPresented: $showingSources) { DataSourcesSheet(isPresented: $showingSources) }
        .onAppear { model.refreshNotificationPermission() }
    }

    private var header: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(hex: 0x1B5796), Color(hex: 0x3277B5)], startPoint: .top, endPoint: .bottom)
            PointCloudView(shape: skyline, colours: SkyTheme.dayLand, tilt: 0, travelTime: 1.2, pointSize: 2)
                .accessibilityHidden(true)
            Text("Settings")
                .font(SkyFont.headline(36))
                .foregroundStyle(.white)
                .padding(.leading, 40).padding(.top, 44)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(width: Self.strip.width, height: Self.strip.height)
        .clipped()
    }

    private var skyline: CloudShape {
        let layout = SkyLayout(size: Self.strip, profile: model.viewingProfile, pad: 18, top: 40, domeShift: 0)
        return SkySceneView.skyline(of: model.surroundings, in: layout) ?? Self.land
    }

    private var notificationWords: String {
        switch model.notificationsAllowed {
        case true?: return "On. A card is shown instead while you are at the Mac"
        case false?: return model.notificationsNeverAsked ? "Not asked for yet" : "Off in System Settings"
        case nil: return "Checking…"
        }
    }

    private func row<Control: View>(_ title: String, _ detail: String?,
                                    @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(SkyFont.text(15, weight: .semibold))
                if let detail {
                    Text(detail).font(SkyFont.text(13)).foregroundStyle(theme.mute)
                }
            }
            Spacer(minLength: 0)
            control()
        }
        .frame(minHeight: 54)
        .overlay(alignment: .bottom) { theme.rule.frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    private func toggle(_ name: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(name, isOn: isOn)
            .toggleStyle(.switch).labelsHidden()
            .tint(Color(hex: 0x1B6FC2))
    }
}

struct SettingsButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(SkyFont.text(14, weight: .medium))
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(.white, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(hex: 0x8FA1B1), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
    }
}

extension ViewingProfile {
    /// "All around", or "Northeast round to south".
    var words: String {
        guard bearingHalfWidth < 180 else { return "All around" }
        let from = LookWords.compass(bearingCenter - bearingHalfWidth)
        let to = LookWords.compass(bearingCenter + bearingHalfWidth)
        return from.prefix(1).uppercased() + from.dropFirst() + " round to " + to
    }
}

extension SkyModel {
    /// The spot as the user knows it: the name they found it by, or failing that
    /// its coordinates, rounded as they are when sent out.
    var spotWords: String {
        guard let observer else { return "Not set" }
        if let spotName, !spotName.isEmpty { return spotName }
        return String(format: "%.2f, %.2f", observer.latitude, observer.longitude)
    }
}
