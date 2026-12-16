import CloudKit
import Foundation
import SQLite3

/// How this Mac's copy of the store has been syncing with iCloud, read from what Core Data keeps about it in the store
/// itself: its sync events, what is still to upload, and for each card the record iCloud last had, which names the
/// device that saved it (`modifiedByDevice`). Read-only, on a connection of its own; for `cue_sync_status`, and the
/// question that once took an evening of decoding records by hand (2026-11-24, which phone had stopped uploading).
nonisolated struct SyncInspector {
    private let database: SQLiteReader
    private let storeURL: URL
    /// The Word entity's number in the store's tables.
    private let wordEntity: Int64

    init?(storeURL: URL) {
        guard let database = SQLiteReader(url: storeURL) else { return nil }
        self.database = database
        self.storeURL = storeURL
        wordEntity = database.rows("SELECT Z_ENT FROM Z_PRIMARYKEY WHERE Z_NAME = 'Word'").first?["Z_ENT"] as? Int64 ?? 3
    }

    struct Event: Encodable, Sendable {
        var type: String
        var succeeded: Bool
        var started: String?
        var ended: String?
        var error: String?
    }

    struct Summary: Encodable, Sendable {
        var lastSetup: String?
        var lastImport: String?
        var lastExport: String?
        var lastFailure: Event?
        var changesToUpload: Int
    }

    struct Card: Encodable, Sendable {
        var word: String
        var added: String?
        /// What happened last to it here: added or changed on this Mac, arrived from iCloud, or deleted.
        var lastChangeHere: String?
        var lastChangeHereAt: String?
        /// The device that last saved it to iCloud, and when, as iCloud's record of it says.
        var lastSavedBy: String?
        var lastSavedToIcloud: String?
    }

    struct Zone: Encodable, Sendable {
        var lastFetched: String?
        var needsImport: Bool
        var needsRecovery: Bool
    }

    struct Report: Encodable, Sendable {
        var icloudAccount = ""
        var thisMac = ""
        var summary: Summary
        var zone: Zone?
        var events: [Event]
        var failuresPastWeek: Int
        var recentChanges: [Card]
        var newestCards: [Card]
        var devicesSeen: [Device]
        var note: String
    }

    struct Device: Encodable, Sendable {
        var device: String
        var lastSavedToIcloud: String
    }

    func summary() -> Summary {
        let last = { (type: Int) -> String? in
            database.rows("SELECT MAX(ZENDEDAT) AS at FROM ANSCKEVENT WHERE ZCLOUDKITEVENTTYPE = ? AND ZSUCCEEDED = 1",
                          [Int64(type)]).first.flatMap { Self.date($0["at"]) }.map(ConnectorTime.stamp)
        }
        let failure = database.rows("SELECT * FROM ANSCKEVENT WHERE ZSUCCEEDED = 0 AND ZENDEDAT IS NOT NULL "
                                    + "ORDER BY ZSTARTEDAT DESC LIMIT 1").first.map(Self.event)
        return Summary(lastSetup: last(0), lastImport: last(1), lastExport: last(2), lastFailure: failure,
                       changesToUpload: Self.int(database.rows(
                        "SELECT COUNT(*) AS n FROM ANSCKRECORDMETADATA WHERE ZNEEDSUPLOAD = 1 OR ZNEEDSCLOUDDELETE = 1"
                       ).first?["n"]))
    }

    func report(recent: Int) -> Report {
        let events = database.rows("SELECT * FROM ANSCKEVENT ORDER BY ZSTARTEDAT DESC LIMIT 25").map(Self.event)
        let weekAgo = Date.now.addingTimeInterval(-7 * 86_400).timeIntervalSinceReferenceDate
        let failures = Self.int(database.rows("SELECT COUNT(*) AS n FROM ANSCKEVENT WHERE ZSUCCEEDED = 0 "
                                              + "AND ZENDEDAT IS NOT NULL AND ZSTARTEDAT > ?", [weekAgo]).first?["n"])
        let zone = database.rows("SELECT * FROM ANSCKRECORDZONEMETADATA WHERE ZCKRECORDZONENAME = "
                                 + "'com.apple.coredata.cloudkit.zone' LIMIT 1").first.map { row in
            Zone(lastFetched: Self.date(row["ZLASTFETCHDATE"]).map(ConnectorTime.stamp),
                 needsImport: Self.int(row["ZNEEDSIMPORT"]) != 0,
                 needsRecovery: Self.int(row["ZNEEDSRECOVERYFROMIDENTITYLOSS"]) != 0
                    || Self.int(row["ZNEEDSRECOVERYFROMUSERPURGE"]) != 0
                    || Self.int(row["ZNEEDSRECOVERYFROMZONEDELETE"]) != 0)
        }

        // The cards changed here most lately, newest first, from the store's history: by the app, or by an import.
        let changes = database.rows("""
            SELECT c.ZENTITYPK AS pk, c.ZCHANGETYPE AS kind, t.ZTIMESTAMP AS at, COALESCE(s.ZNAME, t.ZAUTHOR) AS author
            FROM ACHANGE c JOIN ATRANSACTION t ON c.ZTRANSACTIONID = t.Z_PK
            LEFT JOIN ATRANSACTIONSTRING s ON s.Z_PK = t.ZAUTHORTS
            WHERE c.ZENTITY = ? ORDER BY t.ZTIMESTAMP DESC LIMIT 3000
            """, [wordEntity])
        var seen = Set<Int64>()
        var recentChanges: [Card] = []
        for change in changes {
            guard let pk = change["pk"] as? Int64, seen.insert(pk).inserted else { continue }
            let author = change["author"] as? String ?? ""
            let what = Self.int(change["kind"]) == 2 ? "deleted"
                : author.contains("import") ? "arrived from iCloud" : Self.int(change["kind"]) == 0 ? "added here"
                : "changed here"
            var card = self.card(pk: pk) ?? Card(word: "(deleted card)")
            card.lastChangeHere = what
            card.lastChangeHereAt = Self.date(change["at"]).map(ConnectorTime.stamp)
            recentChanges.append(card)
            if recentChanges.count >= recent { break }
        }
        let newest = database.rows("SELECT Z_PK FROM ZWORD ORDER BY ZCREATEDAT DESC LIMIT ?", [Int64(recent)])
            .compactMap { ($0["Z_PK"] as? Int64).flatMap { card(pk: $0) } }

        var devices: [String: String] = [:]
        for card in recentChanges + newest {
            guard let device = card.lastSavedBy, let at = card.lastSavedToIcloud else { continue }
            if (devices[device] ?? "") < at { devices[device] = at }
        }
        return Report(summary: summary(), zone: zone, events: events, failuresPastWeek: failures,
                      recentChanges: recentChanges, newestCards: newest,
                      devicesSeen: devices.map { Device(device: $0.key, lastSavedToIcloud: $0.value) }
                        .sorted { $0.lastSavedToIcloud > $1.lastSavedToIcloud },
                      note: "Events and changes are this Mac's. last_saved_by is the device whose save iCloud holds "
                        + "for the card; devices_seen is the latest of those among the cards listed. A device that "
                        + "has stopped uploading shows no recent saves.")
    }

    /// A card as the store has it, and who last saved it to iCloud.
    private func card(pk: Int64) -> Card? {
        guard let row = database.rows("SELECT ZTEXT, ZCREATEDAT FROM ZWORD WHERE Z_PK = ?", [pk]).first else {
            return nil
        }
        var card = Card(word: row["ZTEXT"] as? String ?? "?", added: Self.date(row["ZCREATEDAT"]).map(ConnectorTime.stamp))
        if let record = record(pk: pk) {
            card.lastSavedBy = Self.device(of: record)
            card.lastSavedToIcloud = record.modificationDate.map(ConnectorTime.stamp)
        }
        return card
    }

    /// The record iCloud last had for the card, as Core Data keeps it: inline, or in a file of the store's own, LZFSE
    /// compressed ("bvx2"), archived with NSKeyedArchiver.
    private func record(pk: Int64) -> CKRecord? {
        guard let row = database.rows("""
            SELECT a.ZBINARYDATA AS inline, a.ZEXTERNALBINARYDATA AS external FROM ANSCKRECORDMETADATA m
            JOIN ANSCKRECORDMETADATAENCODEDRECORDASSET a ON a.Z_PK = m.ZENCODEDRECORDASSET
            WHERE m.ZENTITYID = ? AND m.ZENTITYPK = ? LIMIT 1
            """, [wordEntity, pk]).first else { return nil }
        var data = row["inline"] as? Data
        if data == nil, let external = row["external"] as? Data, let marker = external.first {
            // 2: the name of a file beside the store; 1: the bytes right here.
            if marker == 2, let name = String(data: external.dropFirst().prefix(36), encoding: .ascii) {
                let store = storeURL.deletingPathExtension().lastPathComponent
                let file = storeURL.deletingLastPathComponent()
                    .appending(path: ".\(store)_SUPPORT/_EXTERNAL_DATA/\(name)")
                data = try? Data(contentsOf: file)
            } else if marker == 1 {
                data = Data(external.dropFirst())
            }
        }
        guard var archived = data else { return nil }
        if archived.starts(with: Data("bvx".utf8)),
           let plain = try? (archived as NSData).decompressed(using: .lzfse) as Data {
            archived = plain
        }
        guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: archived) else { return nil }
        unarchiver.requiresSecureCoding = false
        defer { unarchiver.finishDecoding() }
        return unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? CKRecord
    }

    /// The name of the device that saved the record: CloudKit keeps it, though not as public API.
    private static func device(of record: CKRecord) -> String? {
        let selector = NSSelectorFromString("modifiedByDevice")
        guard record.responds(to: selector) else { return nil }
        return record.perform(selector)?.takeUnretainedValue() as? String
    }

    private static func event(_ row: [String: Any]) -> Event {
        let type = switch int(row["ZCLOUDKITEVENTTYPE"]) {
        case 0: "setup"
        case 1: "import"
        case 2: "export"
        default: "other"
        }
        let error = (row["ZERRORDOMAIN"] as? String).map { "\($0) \(int(row["ZERRORCODE"]))" }
        return Event(type: type, succeeded: int(row["ZSUCCEEDED"]) != 0,
                     started: date(row["ZSTARTEDAT"]).map(ConnectorTime.stamp),
                     ended: date(row["ZENDEDAT"]).map(ConnectorTime.stamp),
                     error: int(row["ZSUCCEEDED"]) != 0 ? nil : error ?? (row["ZENDEDAT"] == nil ? "still running" : nil))
    }

    /// Core Data keeps dates as seconds since 2001.
    private static func date(_ value: Any?) -> Date? {
        switch value {
        case let seconds as Double: Date(timeIntervalSinceReferenceDate: seconds)
        case let seconds as Int64: Date(timeIntervalSinceReferenceDate: Double(seconds))
        default: nil
        }
    }

    private static func int(_ value: Any?) -> Int {
        switch value {
        case let number as Int64: Int(number)
        case let number as Double: Int(number)
        default: 0
        }
    }
}

/// A read-only SQLite connection of its own to the app's store, beside Core Data's: SQLite lets readers read a
/// database in WAL mode while it is written.
nonisolated final class SQLiteReader: @unchecked Sendable {
    private var database: OpaquePointer?

    init?(url: URL) {
        guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(database)
            return nil
        }
        sqlite3_busy_timeout(database, 2_000)
    }

    deinit {
        sqlite3_close(database)
    }

    /// The rows a query gives, each column by name: Int64, Double, String, Data, or absent for NULL. Nothing on error.
    func rows(_ sql: String, _ values: [Any] = []) -> [[String: Any]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        for (index, value) in values.enumerated() {
            let position = Int32(index + 1)
            switch value {
            case let number as Int64: sqlite3_bind_int64(statement, position, number)
            case let number as Int: sqlite3_bind_int64(statement, position, Int64(number))
            case let number as Double: sqlite3_bind_double(statement, position, number)
            case let text as String:
                sqlite3_bind_text(statement, position, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            default: sqlite3_bind_null(statement, position)
            }
        }
        var rows: [[String: Any]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            var row: [String: Any] = [:]
            for column in 0..<sqlite3_column_count(statement) {
                let name = String(cString: sqlite3_column_name(statement, column))
                switch sqlite3_column_type(statement, column) {
                case SQLITE_INTEGER: row[name] = sqlite3_column_int64(statement, column)
                case SQLITE_FLOAT: row[name] = sqlite3_column_double(statement, column)
                case SQLITE_TEXT: row[name] = String(cString: sqlite3_column_text(statement, column))
                case SQLITE_BLOB:
                    let count = Int(sqlite3_column_bytes(statement, column))
                    if let bytes = sqlite3_column_blob(statement, column), count > 0 {
                        row[name] = Data(bytes: bytes, count: count)
                    } else {
                        row[name] = Data()
                    }
                default: break
                }
            }
            rows.append(row)
        }
        return rows
    }
}
