import Foundation
import SQLite3

/// One continuous appearance of an aircraft where you could have seen it.
public struct LoggedPass: Identifiable, Sendable, Equatable {
    public let id: Int64
    public let hex: String
    public let registration: String?
    public let typeCode: String?
    public let typeName: String?
    public let callsign: String?
    public let startedAt: Date
    public let endedAt: Date
    public let closestKm: Double
    public let altitudeFeet: Double
    public let elevationDegrees: Double
    public let bearingDegrees: Double
    public let isMilitary: Bool
    public let isFirstOfType: Bool
    public let isFirstOfAircraft: Bool

    public var label: String { registration ?? callsign ?? hex.uppercased() }
}

/// A type on the life list.
public struct LoggedType: Identifiable, Sendable, Equatable {
    public let typeCode: String
    public let typeName: String?
    public let firstSeen: Date
    public let lastSeen: Date
    public let aircraft: Int
    public let passes: Int
    public var id: String { typeCode }
}

public struct LogbookTotals: Sendable, Equatable {
    public var passes = 0, aircraft = 0, types = 0
    public var since: Date?
    public init() {}
}

public struct LogbookError: Error, CustomStringConvertible {
    public let description: String
}

/// What has passed where you could see it, kept only on this Mac.
///
/// Records what was in view, not what was in range: the caller passes only aircraft inside
/// the viewing arc, close enough to pick out, in daylight and not behind cloud. No
/// coordinates are stored, so the file does not say where you live.
///
/// Not thread-safe. The app uses it from the main actor.
public final class Logbook {
    private var db: OpaquePointer?

    private struct OpenPass {
        /// Nil until it has been seen twice; one stray position is not a sighting.
        var row: Int64?
        var closest: Sighting
        var startedAt: Date
        var lastSeen: Date
        var isFirstOfType = false
    }
    private var open: [String: OpenPass] = [:]
    private var knownTypes: Set<String> = []
    private var beganAt: Date?

    /// Out of view for this long ends a pass.
    static let gapBeforeClosing: TimeInterval = 60
    /// Back within this long continues the last one: a helicopter circling at the edge of
    /// view, or the app being restarted, is not a new visit.
    static let returnWindow: TimeInterval = 30 * 60

    /// - Parameter url: where to keep it, or nil for one that lasts as long as the object.
    public init(url: URL?) throws {
        if let url {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
        }
        guard sqlite3_open(url?.path ?? ":memory:", &db) == SQLITE_OK else {
            let error = lastError
            sqlite3_close(db)
            db = nil
            throw error
        }
        sqlite3_busy_timeout(db, 1000)
        try run("""
            CREATE TABLE IF NOT EXISTS passes (
                id            INTEGER PRIMARY KEY AUTOINCREMENT,
                hex           TEXT NOT NULL,
                registration  TEXT,
                type_code     TEXT,
                type_name     TEXT,
                callsign      TEXT,
                started_at    REAL NOT NULL,
                ended_at      REAL NOT NULL,
                closest_km    REAL NOT NULL,
                altitude_ft   REAL NOT NULL,
                elevation_deg REAL NOT NULL,
                bearing_deg   REAL NOT NULL,
                is_military   INTEGER NOT NULL
            )
            """)
        try run("CREATE INDEX IF NOT EXISTS passes_hex ON passes(hex)")
        try run("CREATE INDEX IF NOT EXISTS passes_type ON passes(type_code)")
        knownTypes = Set(try query("SELECT DISTINCT type_code FROM passes WHERE type_code IS NOT NULL") {
            $0.text(0) ?? ""
        })
        beganAt = try totals().since
    }

    deinit { sqlite3_close(db) }

    // MARK: - Recording

    /// Takes one poll's worth of aircraft in view. Returns true if the logbook changed.
    @discardableResult
    public func record(_ inView: [Sighting], at now: Date = Date()) throws -> Bool {
        var changed = try closePasses(unseenSince: now.addingTimeInterval(-Self.gapBeforeClosing))
        for s in inView {
            guard var pass = open[s.id] else {
                open[s.id] = OpenPass(closest: s, startedAt: now, lastSeen: now)
                continue
            }
            if s.slantRangeKm < pass.closest.slantRangeKm { pass.closest = s }
            pass.lastSeen = now
            if pass.row == nil {
                try start(&pass)
                changed = true
            }
            open[s.id] = pass
        }
        return changed
    }

    /// Ends every pass in progress, for when the app quits or the location changes.
    public func closeAll() throws {
        try closePasses(unseenSince: .distantFuture)
    }

    @discardableResult
    private func closePasses(unseenSince cutoff: Date) throws -> Bool {
        var changed = false
        for (hex, pass) in open where pass.lastSeen < cutoff {
            if pass.row != nil {
                try save(pass)
                changed = true
            }
            open[hex] = nil
        }
        return changed
    }

    private func start(_ pass: inout OpenPass) throws {
        let s = pass.closest
        let recent = try query("""
            SELECT id, started_at, closest_km FROM passes
            WHERE hex = ? AND ended_at >= ? ORDER BY id DESC LIMIT 1
            """, [s.id, pass.startedAt.addingTimeInterval(-Self.returnWindow).timeIntervalSince1970]) {
            (id: $0.integer(0), closest: $0.real(2))
        }.first
        if let recent {
            pass.row = recent.id
            try save(pass)
            return
        }

        let type = s.typeCode?.uppercased()
        try run("""
            INSERT INTO passes (hex, registration, type_code, type_name, callsign, started_at,
                                ended_at, closest_km, altitude_ft, elevation_deg, bearing_deg,
                                is_military)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [s.id, s.registration, type, s.description, s.callsign,
                  pass.startedAt.timeIntervalSince1970, pass.lastSeen.timeIntervalSince1970,
                  s.slantRangeKm, s.altitudeFeet, s.elevationDegrees, s.bearingDegrees,
                  s.isMilitary ? 1 : 0])
        pass.row = sqlite3_last_insert_rowid(db)
        beganAt = beganAt ?? pass.startedAt
        if let type { pass.isFirstOfType = knownTypes.insert(type).inserted }
    }

    /// Extends the row, and moves its closest point only if this one was closer. A resumed
    /// pass may have had its best moment before the gap.
    private func save(_ pass: OpenPass) throws {
        guard let row = pass.row else { return }
        let s = pass.closest
        try run("UPDATE passes SET ended_at = ?, callsign = COALESCE(callsign, ?) WHERE id = ?",
                [pass.lastSeen.timeIntervalSince1970, s.callsign, row])
        try run("""
            UPDATE passes SET closest_km = ?, altitude_ft = ?, elevation_deg = ?, bearing_deg = ?
            WHERE id = ? AND closest_km > ?
            """, [s.slantRangeKm, s.altitudeFeet, s.elevationDegrees, s.bearingDegrees,
                  row, s.slantRangeKm])
    }

    public func removeAll() throws {
        try run("DELETE FROM passes")
        open.removeAll()
        knownTypes.removeAll()
        beganAt = nil
    }

    // MARK: - What is new

    /// In the first hours every type is new, and saying so of each one says nothing.
    public func isEstablished(at now: Date = Date()) -> Bool {
        if knownTypes.count >= 20 { return true }
        guard let beganAt else { return false }
        return now.timeIntervalSince(beganAt) >= 7 * 86400
    }

    /// Whether this type had never been logged before the pass now in progress.
    public func isNewType(_ s: Sighting) -> Bool {
        guard let type = s.typeCode?.uppercased() else { return false }
        return !knownTypes.contains(type) || open[s.id]?.isFirstOfType == true
    }

    // MARK: - Reading

    public func totals() throws -> LogbookTotals {
        try query("""
            SELECT COUNT(*), COUNT(DISTINCT hex), COUNT(DISTINCT type_code), MIN(started_at)
            FROM passes
            """) {
            var totals = LogbookTotals()
            totals.passes = Int($0.integer(0))
            totals.aircraft = Int($0.integer(1))
            totals.types = Int($0.integer(2))
            totals.since = $0.isNull(3) ? nil : $0.date(3)
            return totals
        }.first ?? LogbookTotals()
    }

    /// Newest first. `matching` looks in the registration, type, callsign and hex.
    public func passes(matching text: String = "", limit: Int = 500) throws -> [LoggedPass] {
        let (filter, values) = Self.filter(text, ["registration", "type_code", "type_name",
                                                  "callsign", "hex"])
        return try query("""
            SELECT id, hex, registration, type_code, type_name, callsign, started_at, ended_at,
                   closest_km, altitude_ft, elevation_deg, bearing_deg, is_military,
                   type_code IS NOT NULL
                       AND id = (SELECT MIN(id) FROM passes t WHERE t.type_code = p.type_code),
                   id = (SELECT MIN(id) FROM passes a WHERE a.hex = p.hex)
            FROM passes p \(filter) ORDER BY started_at DESC, id DESC LIMIT ?
            """, values + [Int64(limit)], Self.pass)
    }

    public func passes(ofAircraft hex: String) throws -> (count: Int, first: Date?) {
        try query("SELECT COUNT(*), MIN(started_at) FROM passes WHERE hex = ?", [hex]) {
            (count: Int($0.integer(0)), first: $0.isNull(1) ? nil : $0.date(1))
        }.first ?? (0, nil)
    }

    public func types(matching text: String = "") throws -> [LoggedType] {
        let (filter, values) = Self.filter(text, ["type_code", "type_name"])
        return try query("""
            SELECT type_code, MAX(type_name), MIN(started_at), MAX(ended_at),
                   COUNT(DISTINCT hex), COUNT(*)
            FROM passes \(filter.isEmpty ? "WHERE" : filter + " AND") type_code IS NOT NULL
            GROUP BY type_code ORDER BY MIN(started_at) DESC, type_code
            """, values) {
            LoggedType(typeCode: $0.text(0) ?? "", typeName: $0.text(1),
                       firstSeen: $0.date(2), lastSeen: $0.date(3),
                       aircraft: Int($0.integer(4)), passes: Int($0.integer(5)))
        }
    }

    /// Every pass, oldest first, for a spreadsheet or another logging tool.
    public func csv() throws -> String {
        let dates = ISO8601DateFormatter()
        var lines = ["first_in_view,last_in_view,registration,type,type_name,callsign,icao_hex,"
                     + "closest_km,altitude_ft,elevation_deg,bearing_deg,military,"
                     + "first_of_type,first_of_aircraft"]
        for p in try passes(limit: Int(Int32.max)).reversed() {
            let fields: [String] = [
                dates.string(from: p.startedAt), dates.string(from: p.endedAt),
                p.registration ?? "", p.typeCode ?? "", p.typeName ?? "", p.callsign ?? "",
                p.hex, Self.decimal(p.closestKm, places: 2), Self.decimal(p.altitudeFeet, places: 0),
                Self.decimal(p.elevationDegrees, places: 0), Self.decimal(p.bearingDegrees, places: 0),
                p.isMilitary ? "yes" : "no", p.isFirstOfType ? "yes" : "no",
                p.isFirstOfAircraft ? "yes" : "no",
            ]
            lines.append(fields.map(Self.csvField).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    private static func decimal(_ value: Double, places: Int) -> String {
        String(format: "%.\(places)f", value)
    }

    /// Names and callsigns are broadcast by the aircraft, so anyone with a transmitter
    /// chooses them. A leading `=` would run as a formula when a spreadsheet opens the file.
    static func csvField(_ value: String) -> String {
        var field = value
        if let first = field.first, "=+-@\t\r".contains(first) { field = "'" + field }
        guard field.contains(where: { ",\"\r\n".contains($0) }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func filter(_ text: String, _ columns: [String]) -> (String, [Any?]) {
        let wanted = text.trimmingCharacters(in: .whitespaces)
        guard !wanted.isEmpty else { return ("", []) }
        // instr rather than LIKE, so a typed % or _ means itself.
        let tests = columns.map { "instr(upper(COALESCE(\($0), '')), ?) > 0" }
        return ("WHERE (" + tests.joined(separator: " OR ") + ")",
                columns.map { _ in wanted.uppercased() })
    }

    private static func pass(_ row: Row) -> LoggedPass {
        LoggedPass(id: row.integer(0), hex: row.text(1) ?? "", registration: row.text(2),
                   typeCode: row.text(3), typeName: row.text(4), callsign: row.text(5),
                   startedAt: row.date(6), endedAt: row.date(7), closestKm: row.real(8),
                   altitudeFeet: row.real(9), elevationDegrees: row.real(10),
                   bearingDegrees: row.real(11), isMilitary: row.integer(12) == 1,
                   isFirstOfType: row.integer(13) == 1, isFirstOfAircraft: row.integer(14) == 1)
    }

    // MARK: - SQLite

    private struct Row {
        let statement: OpaquePointer?
        func isNull(_ i: Int32) -> Bool { sqlite3_column_type(statement, i) == SQLITE_NULL }
        func integer(_ i: Int32) -> Int64 { sqlite3_column_int64(statement, i) }
        func real(_ i: Int32) -> Double { sqlite3_column_double(statement, i) }
        func date(_ i: Int32) -> Date { Date(timeIntervalSince1970: real(i)) }
        func text(_ i: Int32) -> String? { sqlite3_column_text(statement, i).map { String(cString: $0) } }
    }

    private var lastError: LogbookError {
        LogbookError(description: db.map { String(cString: sqlite3_errmsg($0)) } ?? "could not open")
    }

    private func run(_ sql: String, _ values: [Any?] = []) throws {
        _ = try query(sql, values) { _ in }
    }

    private func query<T>(_ sql: String, _ values: [Any?] = [],
                          _ read: (Row) -> T) throws -> [T] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw lastError }
        defer { sqlite3_finalize(statement) }
        for (i, value) in values.enumerated() {
            let index = Int32(i + 1)
            switch value {
            case let v as String:
                // SQLITE_TRANSIENT, a C macro Swift cannot import: SQLite takes its own copy.
                sqlite3_bind_text(statement, index, v, -1,
                                  unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case let v as Double: sqlite3_bind_double(statement, index, v)
            case let v as Int64: sqlite3_bind_int64(statement, index, v)
            case let v as Int: sqlite3_bind_int64(statement, index, Int64(v))
            default: sqlite3_bind_null(statement, index)
            }
        }
        var results: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: results.append(read(Row(statement: statement)))
            case SQLITE_DONE: return results
            default: throw lastError
            }
        }
    }
}
