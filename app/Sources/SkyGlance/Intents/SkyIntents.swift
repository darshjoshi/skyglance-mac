import AppIntents
import OverheadKit
import WidgetKit

/// What SkyGlance offers to Shortcuts, Spotlight and Siri.
///
/// These answer from the same small files the widget reads, so they say what
/// the app last saw and never ask a flight feed for themselves.

struct WhatsOverheadIntent: AppIntent {
    static let title: LocalizedStringResource = "What's Overhead"
    static let description = IntentDescription(
        "Says which aircraft is most worth looking up for right now, and where to look.")

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        // Running this starts SkyGlance if it was not running, and its first
        // positions take a few seconds to arrive.
        var summary = "SkyGlance has no fresh positions right now."
        for _ in 0..<10 {
            if let folder = SharedSnapshot.appFolder(), let snapshot = SharedSnapshot.read(from: folder),
               snapshot.isCurrent() {
                summary = snapshot.spokenSummary()
                break
            }
            try await Task.sleep(for: .seconds(1))
        }
        return .result(value: summary, dialog: IntentDialog(stringLiteral: summary))
    }
}

struct PauseSkyAlertsIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause or Resume Sky Alerts"
    static let description = IntentDescription(
        "Stops SkyGlance's cards and notifications, or lets them through again. The sky is still watched and the logbook still kept.")

    @Parameter(title: "Pause alerts", default: true)
    var pause: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Pause sky alerts: \(\.$pause)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try SkyIntentStore.update { $0.alertsPaused = pause }
        return .result(dialog: pause ? "Sky alerts are paused." : "Sky alerts are on.")
    }
}

struct OpenSkyWindowIntent: AppIntent {
    static let title: LocalizedStringResource = "Open SkyGlance"
    static let description = IntentDescription("Opens the SkyGlance window on your sky.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AgentDelegate.showWindow?()
        return .result()
    }
}

/// Lets a Focus quiet SkyGlance: add it under Focus Filters in System Settings.
struct SkyFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Sky Alerts"
    static let description = IntentDescription("Choose whether SkyGlance may alert you during this Focus.")

    /// On is how SkyGlance behaves with no Focus at all, which is what the system
    /// goes back to when the Focus ends.
    @Parameter(title: "Alerts", default: true)
    var alerts: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "Sky Alerts", subtitle: alerts ? "On" : "Paused")
    }

    func perform() async throws -> some IntentResult {
        try SkyIntentStore.update { $0.pausedByFocus = !alerts }
        return .result()
    }
}

struct SkyShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: WhatsOverheadIntent(),
                    phrases: ["What's overhead in \(.applicationName)",
                              "What's flying over me in \(.applicationName)"],
                    shortTitle: "What's Overhead", systemImageName: "airplane")
        AppShortcut(intent: PauseSkyAlertsIntent(),
                    phrases: ["Pause \(.applicationName) alerts"],
                    shortTitle: "Pause Sky Alerts", systemImageName: "bell.slash")
        AppShortcut(intent: OpenSkyWindowIntent(),
                    phrases: ["Open \(.applicationName)"],
                    shortTitle: "Open SkyGlance", systemImageName: "macwindow")
    }
}

enum SkyIntentStore {
    struct NoFolder: Error, CustomLocalizedStringResourceConvertible {
        var localizedStringResource: LocalizedStringResource { "SkyGlance could not save that." }
    }

    /// Changes the switches and tells the Control Center control to redraw.
    static func update(_ change: (inout SkyControls) -> Void) throws {
        guard let folder = SharedSnapshot.appFolder() else { throw NoFolder() }
        try SkyControls.update(in: folder, change)
        ControlCenter.shared.reloadAllControls()
    }
}
