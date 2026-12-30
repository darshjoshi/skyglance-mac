import Foundation

/// The little the widget and the Control Center control need to know about the
/// sky, written by the app after each poll and only read by everything else.
///
/// The app is the one process that talks to the flight feeds. A widget that
/// fetched for itself would spend the same per-address allowance a second time,
/// on a schedule nobody controls, so it gets a file instead of a network client.
public struct SharedSnapshot: Codable, Equatable, Sendable {
    public struct Best: Codable, Equatable, Sendable {
        public var label: String
        public var typeCode: String?
        public var typeName: String?
        /// Sixteen-point compass direction to look in, such as "WSW".
        public var lookDirection: String
        public var elevationDegrees: Double
        /// The bearing itself, for wording a direction in full. Absent from a
        /// snapshot written by an older build.
        public var bearingDegrees: Double?
        /// Why it cannot be seen right now, when nothing better is visible.
        public var obstruction: String?

        public init(label: String, typeCode: String?, typeName: String?, lookDirection: String,
                    elevationDegrees: Double, bearingDegrees: Double? = nil, obstruction: String?) {
            self.label = label; self.typeCode = typeCode; self.typeName = typeName
            self.lookDirection = lookDirection; self.elevationDegrees = elevationDegrees
            self.bearingDegrees = bearingDegrees
            self.obstruction = obstruction
        }

        public init(_ best: BestInView) {
            let s = best.sighting
            self.init(label: s.label, typeCode: s.typeCode, typeName: s.description,
                      lookDirection: s.lookDirection, elevationDegrees: s.elevationDegrees,
                      bearingDegrees: s.bearingDegrees, obstruction: best.obstruction)
        }
    }

    /// When the positions behind this were captured, not when the file was written.
    public var capturedAt: Date
    public var aircraftInRange: Int
    public var best: Best?

    public init(capturedAt: Date, aircraftInRange: Int, best: Best?) {
        self.capturedAt = capturedAt; self.aircraftInRange = aircraftInRange; self.best = best
    }

    /// "Look west" has to be true when it is read. Aircraft cross the sky in a
    /// minute or two, so a snapshot older than this says nothing about now.
    public static let lifetime: TimeInterval = 180

    public func isCurrent(at now: Date = Date()) -> Bool {
        now.timeIntervalSince(capturedAt) < Self.lifetime
    }

    /// Whether a reader would show something different. The capture time alone
    /// changes on every poll, and reloading a widget for that would be waste.
    public func showsTheSame(as other: SharedSnapshot?) -> Bool {
        guard let other else { return false }
        return aircraftInRange == other.aircraftInRange && best == other.best
    }

    // MARK: - Where it lives

    static let fileName = "sky-snapshot.json"

    /// The App Group shared by the app and its extensions, or nil in a build that
    /// has none. The identifier carries the signing team as its prefix, which is
    /// what lets macOS grant it without a provisioning profile, so a build signed
    /// by nobody in particular has no group and its widget stays on the placeholder.
    public static func groupIdentifier(from info: [String: Any]? = Bundle.main.infoDictionary) -> String? {
        guard let id = info?["SkyGlanceAppGroup"] as? String,
              !id.isEmpty, !id.hasPrefix("."), !id.contains("$(") else { return nil }
        return id
    }

    public static func sharedFolder() -> URL? {
        guard let id = groupIdentifier() else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)
    }

    public func write(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        // Atomic, so a widget reading at the same moment sees the old file or the
        // new one and never half of either.
        try encoder.encode(self).write(to: folder.appendingPathComponent(Self.fileName), options: .atomic)
    }

    /// Nil when there is no file, or one that cannot be read. Both mean the same
    /// thing to a widget: the app has nothing to say yet.
    public static func read(from folder: URL) -> SharedSnapshot? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(fileName)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SharedSnapshot.self, from: data)
    }
}
