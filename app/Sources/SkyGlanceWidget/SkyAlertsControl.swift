import AppIntents
import OverheadKit
import SwiftUI
import WidgetKit

/// A switch for Control Center and the menu bar: sky alerts on or off.
///
/// It runs in the widget's process, which cannot reach the app, so it flips a
/// flag in the shared folder and the app reads the flag at its next look at
/// the sky, a few seconds later.
struct SkyAlertsControl: ControlWidget {
    static let kind = "SkyAlerts"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind, provider: Provider()) { isOn in
            ControlWidgetToggle("Sky Alerts", isOn: isOn, action: SetSkyAlertsIntent()) { isOn in
                Label(isOn ? "On" : "Paused", systemImage: isOn ? "airplane" : "bell.slash")
            }
            .tint(.orange)
        }
        .displayName("Sky Alerts")
        .description("Pause SkyGlance's cards and notifications, and bring them back.")
    }

    struct Provider: ControlValueProvider {
        var previewValue: Bool { true }

        func currentValue() async throws -> Bool {
            !SkyControls.read(from: SharedSnapshot.sharedFolder()).alertsPaused
        }
    }
}

struct SetSkyAlertsIntent: SetValueIntent {
    static let title: LocalizedStringResource = "Sky Alerts"

    @Parameter(title: "Alerts are on")
    var value: Bool

    func perform() async throws -> some IntentResult {
        if let folder = SharedSnapshot.sharedFolder() {
            try SkyControls.update(in: folder) { $0.alertsPaused = !value }
        }
        return .result()
    }
}

@main
struct SkyGlanceWidgets: WidgetBundle {
    var body: some Widget {
        SkyGlanceWidget()
        SkyAlertsControl()
    }
}
