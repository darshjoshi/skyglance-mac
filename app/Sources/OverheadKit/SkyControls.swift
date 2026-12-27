import Foundation

/// The switches that can be thrown from outside the app: the Control Center
/// control, a shortcut, a Focus filter. Kept in a small file beside the
/// snapshot, because the control runs in the widget's process and has no other
/// way to tell the app anything.
public struct SkyControls: Codable, Equatable, Sendable {
    /// The user asked for quiet: from the panel, the control, or a shortcut.
    public var alertsPaused: Bool
    /// A Focus the user set up to quiet SkyGlance is on. Kept apart from the
    /// user's own switch, so that a Focus ending does not undo a pause they
    /// asked for by hand, or the other way round.
    public var pausedByFocus: Bool

    public init(alertsPaused: Bool = false, pausedByFocus: Bool = false) {
        self.alertsPaused = alertsPaused
        self.pausedByFocus = pausedByFocus
    }

    /// No cards and no notifications while this holds. The sky is still watched
    /// and the logbook still kept.
    public var isQuiet: Bool { alertsPaused || pausedByFocus }

    /// Why it is quiet, in words for the panel; nil when it is not.
    public var reason: String? {
        if alertsPaused { return "Alerts are paused." }
        if pausedByFocus { return "Alerts are paused by your Focus." }
        return nil
    }

    static let fileName = "sky-controls.json"

    /// A missing or unreadable file is the ordinary state: nothing is paused.
    public static func read(from folder: URL?) -> SkyControls {
        guard let folder,
              let data = try? Data(contentsOf: folder.appendingPathComponent(fileName)),
              let controls = try? JSONDecoder().decode(SkyControls.self, from: data) else { return SkyControls() }
        return controls
    }

    public func write(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: folder.appendingPathComponent(Self.fileName), options: .atomic)
    }

    /// Reads, changes and writes back in one step.
    @discardableResult
    public static func update(in folder: URL, _ change: (inout SkyControls) -> Void) throws -> SkyControls {
        var controls = read(from: folder)
        change(&controls)
        try controls.write(to: folder)
        return controls
    }
}

extension SharedSnapshot {
    /// Where the app keeps what it shares: the App Group when the build has one,
    /// so the widget and the control can reach it, and otherwise the app's own
    /// folder, where the app's shortcuts still can.
    public static func appFolder() -> URL? {
        sharedFolder() ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?.appendingPathComponent("SkyGlance")
    }

    /// The sky in a sentence or two, for a shortcut to speak or show.
    public func spokenSummary(at now: Date = Date()) -> String {
        guard isCurrent(at: now) else {
            return "SkyGlance has no fresh positions right now."
        }
        let inRange = aircraftInRange == 1 ? "1 aircraft is in range" : "\(aircraftInRange) aircraft are in range"
        guard let best else {
            return aircraftInRange == 0 ? "No aircraft are in range right now."
                : "Nothing is worth looking up for right now. \(inRange)."
        }
        let name = best.typeName.map(LookWords.typeName)
            ?? best.typeCode.map { LookWords.typeName(code: $0) ?? $0 } ?? best.label
        if let obstruction = best.obstruction {
            return "The closest is \(name), but it is \(obstruction). \(inRange.prefix(1).uppercased() + inRange.dropFirst())."
        }
        let where_ = best.bearingDegrees.map {
            LookWords.headline(bearingDegrees: $0, elevationDegrees: best.elevationDegrees)
        } ?? "Look \(best.lookDirection), \(Int(best.elevationDegrees.rounded()))° up"
        return "\(where_): \(name), \(best.label)."
    }
}
