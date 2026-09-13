import Foundation
import SQLite3

public struct IngredientRow: Equatable {
    public let id: Int
    public let parentID: Int
    public let maxCount: Int
    public let dlcType: Int
    public init(id: Int, parentID: Int, maxCount: Int, dlcType: Int) {
        self.id = id
        self.parentID = parentID
        self.maxCount = maxCount
        self.dlcType = dlcType
    }
}

/// A craftable material (ItemType 6: fish parts, DREDGE research parts / bones / eyes …).
/// `id` is `Items.TID` — the value the save's `InventoryItemSlot.itemID` uses for these
/// (their `ItemDataID` is -1). `dlcType` gates injection by installed DLC.
public struct CraftMaterialRow: Equatable {
    public let id: Int
    public let dlcType: Int
    public init(id: Int, dlcType: Int) {
        self.id = id
        self.dlcType = dlcType
    }
}

/// A name-resolved item for lookup / search. `id` is the value the save uses
/// (`Items.TID` for materials whose `ItemDataID` is -1, else `ItemDataID`).
public struct ItemMatch: Equatable, Identifiable {
    public let id: Int
    public let name: String
    public init(id: Int, name: String) {
        self.id = id
        self.name = name
    }
}

public enum ReferenceDBError: Error, Equatable {
    case cannotOpen(code: Int32)
    case missingBundleResource
}

/// SQLite wants this sentinel for text binds that it should copy.
private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: (@convention(c) (UnsafeMutableRawPointer?) -> Void).self)

// SAFETY: @unchecked Sendable is sound here because:
//   1. The SQLite handle is opened SQLITE_OPEN_READONLY — no writes are possible.
//   2. Apple's system SQLite defaults to serialized threading mode (SQLITE_THREADSAFE=1),
//      so concurrent calls from multiple threads are internally serialised.
//   3. The only mutable state (stmt) is allocated, stepped, and finalised within
//      each method call — it is never stored on self, so there is no shared mutable state.
public final class ReferenceDB: @unchecked Sendable {
    private let db: OpaquePointer
    private let hasItemLookup: Bool
    private let hasTranslations: Bool

    private static func tableOrViewExists(_ db: OpaquePointer, name: String) -> Bool {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT 1 FROM sqlite_master WHERE (type='table' OR type='view') AND name = ? LIMIT 1;", -1, &stmt, nil) == SQLITE_OK else {
            return false
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, name, -1, SQLITE_TRANSIENT)
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    /// Opens the database read-only (`SQLITE_OPEN_READONLY`); throws if the file
    /// is missing or cannot be opened.
    public init(url: URL) throws {
        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY, nil)
        guard rc == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw ReferenceDBError.cannotOpen(code: rc)
        }
        self.db = handle
        self.hasItemLookup = Self.tableOrViewExists(handle, name: "ItemLookup")
        self.hasTranslations = Self.tableOrViewExists(handle, name: "Translations")
    }

    /// Opens the `reference.sqlite` shipped as a `Bundle.module` resource.
    public static func bundled() throws -> ReferenceDB {
        guard let url = Bundle.module.url(forResource: "reference", withExtension: "sqlite") else {
            throw ReferenceDBError.missingBundleResource
        }
        return try ReferenceDB(url: url)
    }

    deinit { sqlite3_close(db) }

    /// `SELECT MaxCount FROM Items WHERE ItemDataID = ?` — nil if no such item.
    public func maxCount(itemDataID: Int) -> Int? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT MaxCount FROM Items WHERE ItemDataID = ?;", -1, &stmt, nil) == SQLITE_OK else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, Int64(itemDataID))
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    /// `SELECT I.TID, T.TID, T.MaxCount, T.DLCType FROM Ingredients I
    ///  JOIN Items T ON I.TID = T.ItemDataID` — parentID is the matched Items.TID.
    public func allIngredients() -> [IngredientRow] {
        var rows: [IngredientRow] = []
        var stmt: OpaquePointer?
        let sql = "SELECT I.TID, T.TID, T.MaxCount, T.DLCType FROM Ingredients I JOIN Items T ON I.TID = T.ItemDataID;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return rows }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            rows.append(IngredientRow(
                id: Int(sqlite3_column_int64(stmt, 0)),
                parentID: Int(sqlite3_column_int64(stmt, 1)),
                maxCount: Int(sqlite3_column_int64(stmt, 2)),
                dlcType: Int(sqlite3_column_int64(stmt, 3))
            ))
        }
        return rows
    }

    /// Look up an ingredient row by its ID (`ItemDataID`).
    public func ingredient(for id: Int) -> IngredientRow? {
        var stmt: OpaquePointer?
        let sql = "SELECT I.TID, T.TID, T.MaxCount, T.DLCType FROM Ingredients I JOIN Items T ON I.TID = T.ItemDataID WHERE I.TID = ? LIMIT 1;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, Int64(id))
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return IngredientRow(
            id: Int(sqlite3_column_int64(stmt, 0)),
            parentID: Int(sqlite3_column_int64(stmt, 1)),
            maxCount: Int(sqlite3_column_int64(stmt, 2)),
            dlcType: Int(sqlite3_column_int64(stmt, 3))
        )
    }

    /// Canonical tier target count for an ingredient (`6666`, `666`, `66`), or default `999`.
    public func tierTarget(forIngredientID id: Int) -> Int {
        if let max = maxCount(itemDataID: id) {
            let target = SaveDocument.tierTarget(forMaxCount: max)
            if target > 0 { return target }
        }
        return 999
    }

    /// `SELECT TID, DLCType FROM Items WHERE ItemType = 6` — the craft materials
    /// (fish parts, DREDGE research parts / bones). Unlike raw aberration fish these
    /// are NOT perishable, so they are safe to inject and stock.
    public func craftMaterials() -> [CraftMaterialRow] {
        var rows: [CraftMaterialRow] = []
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT TID, DLCType FROM Items WHERE ItemType = 6;", -1, &stmt, nil) == SQLITE_OK else {
            return rows
        }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            rows.append(CraftMaterialRow(
                id: Int(sqlite3_column_int64(stmt, 0)),
                dlcType: Int(sqlite3_column_int64(stmt, 1))
            ))
        }
        return rows
    }

    /// Map a locale identifier or language code to a database column (`en`, `ko`, `zh_hans`, `zh_hant`).
    public static func activeLocaleColumn(for localeID: String? = nil) -> String {
        let code = localeID ?? Locale.preferredLanguages.first ?? Locale.current.identifier
        let lower = code.lowercased()
        if lower.starts(with: "ko") {
            return "ko"
        } else if lower.contains("hant") || lower.contains("tw") || lower.contains("hk") || lower.contains("mo") {
            return "zh_hant"
        } else if lower.contains("hans") || lower.contains("cn") || lower.contains("sg") {
            return "zh_hans"
        } else {
            return "en"
        }
    }

    /// Turn an `ItemTextID` localisation key into something readable
    /// (`Dredge_ResearchPart_Name` -> `Dredge ResearchPart`, `MemoryOfYoshie_Name` -> `Memory of Yoshie`).
    public static func prettify(_ textID: String) -> String {
        var s = textID
        for suffix in ["_Name", "_name", "_NAME", "_desc", "_Desc", "_DESC"] where s.hasSuffix(suffix) {
            s = String(s.dropLast(suffix.count))
        }
        for prefix in ["Item_JDLC_", "Item_"] where s.hasPrefix(prefix) && s.count > prefix.count {
            s = String(s.dropFirst(prefix.count))
        }
        s = s.replacingOccurrences(of: "_", with: " ")
        if s == "MemoryOfYoshie" { return "Memory of Yoshie" }
        if s == "BlueDivineFruit" { return "Blue Divine Fruit" }
        if s == "MunaBomb" { return "Muna Bomb" }
        return s
    }

    /// Readable name for a save item id (matches on `TID` or `ItemDataID`), or nil.
    /// Honors the passed locale, falling back to app locale, English, and prettified text key.
    public func itemName(id: Int, locale: String? = nil) -> String? {
        if hasItemLookup && hasTranslations {
            let locCol = Self.activeLocaleColumn(for: locale)
            // 1. Direct TID lookup on ItemLookup
            let sql1 = """
            SELECT COALESCE(NULLIF(T.\(locCol), ''), NULLIF(T.en, '')), L.ItemTextID
            FROM ItemLookup L
            LEFT JOIN Translations T ON L.ItemTextID = T.TextID
            WHERE L.TID = ?
            LIMIT 1;
            """
            var stmt1: OpaquePointer?
            if sqlite3_prepare_v2(db, sql1, -1, &stmt1, nil) == SQLITE_OK {
                defer { sqlite3_finalize(stmt1) }
                sqlite3_bind_int64(stmt1, 1, Int64(id))
                if sqlite3_step(stmt1) == SQLITE_ROW {
                    if let c = sqlite3_column_text(stmt1, 0) {
                        let str = String(cString: c)
                        if !str.isEmpty { return str }
                    }
                    if let raw = sqlite3_column_text(stmt1, 1) {
                        return Self.prettify(String(cString: raw))
                    }
                }
            }

            // 2. Fallback to ItemDataID on Items
            let sql2 = """
            SELECT COALESCE(NULLIF(T.\(locCol), ''), NULLIF(T.en, '')), I.ItemTextID
            FROM Items I
            LEFT JOIN Translations T ON I.ItemTextID = T.TextID
            WHERE I.ItemDataID = ?
            LIMIT 1;
            """
            var stmt2: OpaquePointer?
            if sqlite3_prepare_v2(db, sql2, -1, &stmt2, nil) == SQLITE_OK {
                defer { sqlite3_finalize(stmt2) }
                sqlite3_bind_int64(stmt2, 1, Int64(id))
                if sqlite3_step(stmt2) == SQLITE_ROW {
                    if let c = sqlite3_column_text(stmt2, 0) {
                        let str = String(cString: c)
                        if !str.isEmpty { return str }
                    }
                    if let raw = sqlite3_column_text(stmt2, 1) {
                        return Self.prettify(String(cString: raw))
                    }
                }
            }
            return nil
        }

        // Backward compatibility fallback for minimal / legacy test schemas
        var stmt: OpaquePointer?
        let legacySql = """
        SELECT ItemTextID FROM Items
        WHERE TID = ? OR ItemDataID = ?
        ORDER BY (CASE WHEN TID = ? THEN 0 ELSE 1 END)
        LIMIT 1;
        """
        guard sqlite3_prepare_v2(db, legacySql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, Int64(id))
        sqlite3_bind_int64(stmt, 2, Int64(id))
        sqlite3_bind_int64(stmt, 3, Int64(id))
        guard sqlite3_step(stmt) == SQLITE_ROW, let c = sqlite3_column_text(stmt, 0) else { return nil }
        return Self.prettify(String(cString: c))
    }

    /// Search items by name (matching localized strings across all languages, developer text key, or ID).
    /// Returns the save-side id (`TID`) + a readable name, shortest matches first.
    public func searchItems(_ query: String, limit: Int = 60, locale: String? = nil) -> [ItemMatch] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }

        if hasItemLookup && hasTranslations {
            var out: [ItemMatch] = []
            var seenIDs = Set<Int>()
            let locCol = Self.activeLocaleColumn(for: locale)

            let sql = """
            SELECT L.TID,
                   COALESCE(NULLIF(T.\(locCol), ''), NULLIF(T.en, ''), L.ItemTextID),
                   L.ItemTextID
            FROM ItemLookup L
            LEFT JOIN Translations T ON L.ItemTextID = T.TextID
            WHERE L.ItemTextID LIKE ?
               OR T.en LIKE ?
               OR T.ko LIKE ?
               OR T.zh_hans LIKE ?
               OR T.zh_hant LIKE ?
               OR CAST(L.TID AS TEXT) LIKE ?
            ORDER BY
                (CASE WHEN CAST(L.TID AS TEXT) = ? THEN 0
                      WHEN T.\(locCol) LIKE ? THEN 1
                      WHEN T.en LIKE ? THEN 2
                      ELSE 3 END),
                length(COALESCE(NULLIF(T.\(locCol), ''), NULLIF(T.en, ''), L.ItemTextID)),
                L.TID
            LIMIT ?;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return out }
            defer { sqlite3_finalize(stmt) }
            let pattern = "%\(q)%"
            sqlite3_bind_text(stmt, 1, pattern, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 2, pattern, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 3, pattern, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 4, pattern, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 5, pattern, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 6, pattern, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 7, q, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 8, pattern, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 9, pattern, -1, SQLITE_TRANSIENT)
            sqlite3_bind_int(stmt, 10, Int32(limit))

            while sqlite3_step(stmt) == SQLITE_ROW {
                let tid = Int(sqlite3_column_int64(stmt, 0))
                guard !seenIDs.contains(tid) else { continue }
                seenIDs.insert(tid)
                let name: String
                if let c = sqlite3_column_text(stmt, 1) {
                    let s = String(cString: c)
                    if !s.isEmpty {
                        if let raw = sqlite3_column_text(stmt, 2), s == String(cString: raw) {
                            name = Self.prettify(s)
                        } else {
                            name = s
                        }
                    } else {
                        name = "#\(tid)"
                    }
                } else {
                    name = "#\(tid)"
                }
                out.append(ItemMatch(id: tid, name: name))
            }
            return out
        }

        // Backward compatibility fallback for minimal / legacy test schemas
        var out: [ItemMatch] = []
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT TID, ItemTextID FROM Items WHERE ItemTextID LIKE ? ORDER BY length(ItemTextID), ItemTextID LIMIT ?;", -1, &stmt, nil) == SQLITE_OK else { return out }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, "%\(q)%", -1, SQLITE_TRANSIENT)
        sqlite3_bind_int(stmt, 2, Int32(limit))
        while sqlite3_step(stmt) == SQLITE_ROW {
            let tid = Int(sqlite3_column_int64(stmt, 0))
            let name = sqlite3_column_text(stmt, 1).map { Self.prettify(String(cString: $0)) } ?? "#\(tid)"
            out.append(ItemMatch(id: tid, name: name))
        }
        return out
    }

    /// Search ingredients by name (matching localized strings across all languages, developer text key, or ID).
    /// Returns the ingredient id (`ItemDataID`) + a readable name, shortest matches first.
    public func searchIngredients(_ query: String, limit: Int = 60, locale: String? = nil) -> [ItemMatch] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }

        if hasItemLookup && hasTranslations {
            var out: [ItemMatch] = []
            var seenIDs = Set<Int>()
            let locCol = Self.activeLocaleColumn(for: locale)

            let sql = """
            SELECT I.TID,
                   COALESCE(NULLIF(T.\(locCol), ''), NULLIF(T.en, ''), Items.ItemTextID),
                   Items.ItemTextID
            FROM Ingredients I
            JOIN Items ON I.TID = Items.ItemDataID
            LEFT JOIN Translations T ON Items.ItemTextID = T.TextID
            WHERE Items.ItemTextID LIKE ?
               OR T.en LIKE ?
               OR T.ko LIKE ?
               OR T.zh_hans LIKE ?
               OR T.zh_hant LIKE ?
               OR CAST(I.TID AS TEXT) LIKE ?
            ORDER BY
                (CASE WHEN CAST(I.TID AS TEXT) = ? THEN 0
                      WHEN T.\(locCol) LIKE ? THEN 1
                      ELSE 2 END),
                length(COALESCE(NULLIF(T.\(locCol), ''), NULLIF(T.en, ''), Items.ItemTextID)),
                I.TID
            LIMIT ?;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return out }
            defer { sqlite3_finalize(stmt) }
            let pattern = "%\(q)%"
            sqlite3_bind_text(stmt, 1, pattern, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 2, pattern, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 3, pattern, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 4, pattern, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 5, pattern, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 6, pattern, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 7, q, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 8, pattern, -1, SQLITE_TRANSIENT)
            sqlite3_bind_int(stmt, 9, Int32(limit))

            while sqlite3_step(stmt) == SQLITE_ROW {
                let tid = Int(sqlite3_column_int64(stmt, 0))
                guard !seenIDs.contains(tid) else { continue }
                seenIDs.insert(tid)
                let name: String
                if let c = sqlite3_column_text(stmt, 1) {
                    let s = String(cString: c)
                    if !s.isEmpty {
                        if let raw = sqlite3_column_text(stmt, 2), s == String(cString: raw) {
                            name = Self.prettify(s)
                        } else {
                            name = s
                        }
                    } else {
                        name = "#\(tid)"
                    }
                } else {
                    name = "#\(tid)"
                }
                out.append(ItemMatch(id: tid, name: name))
            }
            return out
        }

        // Backward compatibility fallback for minimal / legacy test schemas
        var out: [ItemMatch] = []
        var stmt: OpaquePointer?
        let legacySql = """
        SELECT I.TID, Items.ItemTextID
        FROM Ingredients I
        JOIN Items ON I.TID = Items.ItemDataID
        WHERE Items.ItemTextID LIKE ?
        LIMIT ?;
        """
        guard sqlite3_prepare_v2(db, legacySql, -1, &stmt, nil) == SQLITE_OK else { return out }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, "%\(q)%", -1, SQLITE_TRANSIENT)
        sqlite3_bind_int(stmt, 2, Int32(limit))
        while sqlite3_step(stmt) == SQLITE_ROW {
            let tid = Int(sqlite3_column_int64(stmt, 0))
            let name = sqlite3_column_text(stmt, 1).map { Self.prettify(String(cString: $0)) } ?? "#\(tid)"
            out.append(ItemMatch(id: tid, name: name))
        }
        return out
    }
}
