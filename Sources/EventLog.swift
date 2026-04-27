import SQLite3
import Foundation

private let SQLTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class EventLog {
    private var db: OpaquePointer?

    enum EventType: String {
        case sessionStarted    = "session_started"
        case sessionEnded      = "session_ended"
        case manualActivate    = "manual_activate"
        case manualDeactivate  = "manual_deactivate"
        case pinAttemptFailed  = "pin_failed"
    }

    struct Event {
        let id: Int64
        let type: EventType
        let processName: String?
        let displayName: String?
        let timestamp: String
    }

    init() {
        let path = Self.dbPath()
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        guard sqlite3_open(path, &db) == SQLITE_OK else { return }
        sqlite3_exec(db, """
            CREATE TABLE IF NOT EXISTS events (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                event_type TEXT NOT NULL,
                process_name TEXT,
                display_name TEXT,
                timestamp DATETIME DEFAULT CURRENT_TIMESTAMP
            );
            """, nil, nil, nil)
    }

    deinit { sqlite3_close(db) }

    func log(event: EventType, processName: String? = nil, displayName: String? = nil) {
        var stmt: OpaquePointer?
        let sql = "INSERT INTO events (event_type, process_name, display_name) VALUES (?, ?, ?)"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, event.rawValue, -1, SQLTransient)
        if let pn = processName { sqlite3_bind_text(stmt, 2, pn, -1, SQLTransient) }
        if let dn = displayName { sqlite3_bind_text(stmt, 3, dn, -1, SQLTransient) }
        sqlite3_step(stmt)
    }

    func recentEvents(limit: Int = 100) -> [Event] {
        var stmt: OpaquePointer?
        let sql = "SELECT id, event_type, process_name, display_name, timestamp FROM events ORDER BY id DESC LIMIT \(limit)"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }

        var events: [Event] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = sqlite3_column_int64(stmt, 0)
            let rawType = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? "session_started"
                let type = EventType(rawValue: rawType) ?? .sessionStarted
            let pn = sqlite3_column_text(stmt, 2).map { String(cString: $0) }
            let dn = sqlite3_column_text(stmt, 3).map { String(cString: $0) }
            let ts = sqlite3_column_text(stmt, 4).map { String(cString: $0) } ?? ""
            events.append(Event(id: id, type: type, processName: pn, displayName: dn, timestamp: ts))
        }
        return events
    }

    private static func dbPath() -> String {
        let appSupport = NSSearchPathForDirectoriesInDomains(.applicationSupportDirectory, .userDomainMask, true).first!
        return (appSupport as NSString).appendingPathComponent("ScreenGuardian/events.db")
    }
}
