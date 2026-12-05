import Foundation
import SQLite3
import TriCapKit

/// Read-only lookup of local Antigravity and Codex session IDs when AX does not expose a direct URL.
enum SessionIDLookup {
    struct Match: Equatable, Sendable {
        let id: String
        let title: String
    }

    static var defaultAntigravityDB: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".gemini/antigravity/conversation_summaries.db")
    }

    static var defaultCodexIndex: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".codex/session_index.jsonl")
    }

    static var defaultCodexDB: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".codex/state_5.sqlite")
    }

    static func antigravityConversation(
        windowTitle: String?,
        databaseURL: URL = defaultAntigravityDB
    ) async -> Match? {
        guard let title = WindowObjectRules.cleanAntigravityTitle(windowTitle) else { return nil }
        return await Task.detached(priority: .userInitiated) {
            lookupAntigravitySync(windowTitle: title, databaseURL: databaseURL)
        }.value
    }

    static func codexThreadID(
        title: String?,
        workspacePath: String? = nil,
        indexURL: URL = defaultCodexIndex,
        databaseURL: URL = defaultCodexDB
    ) async -> Match? {
        guard let target = WindowObjectRules.label(title) else { return nil }
        return await Task.detached(priority: .userInitiated) {
            lookupCodexSync(title: target, workspacePath: workspacePath, indexURL: indexURL, databaseURL: databaseURL)
        }.value
    }

    // MARK: - Synchronous workers (testable)

    static func lookupAntigravitySync(windowTitle: String?, databaseURL: URL) -> Match? {
        guard let target = WindowObjectRules.cleanAntigravityTitle(windowTitle),
              FileManager.default.isReadableFile(atPath: databaseURL.path) else { return nil }
        var db: OpaquePointer?
        guard sqlite3_open_v2(databaseURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 150)

        let exact = queryRows(
            db: db,
            sql: "SELECT conversation_id, title FROM conversation_summaries WHERE title = ?1 LIMIT 2",
            bindings: [target]
        )
        if let match = uniqueMatch(for: target, in: exact) { return match }
        if exact.count > 1 { return nil }

        guard let prefix = truncatedPrefix(of: target) else { return nil }
        let prefixed = queryRows(
            db: db,
            sql: "SELECT conversation_id, title FROM conversation_summaries WHERE substr(title, 1, ?1) = ?2 LIMIT 2",
            intPrefixLength: prefix.count,
            prefix: prefix
        )
        return uniqueMatch(for: target, in: prefixed)
    }

    static func lookupCodexSync(
        title rawTitle: String?,
        workspacePath: String?,
        indexURL: URL,
        databaseURL: URL
    ) -> Match? {
        guard let target = WindowObjectRules.label(rawTitle) else { return nil }

        if let fromIndex = lookupCodexIndex(title: target, indexURL: indexURL) {
            return fromIndex
        }

        guard FileManager.default.isReadableFile(atPath: databaseURL.path) else { return nil }
        var db: OpaquePointer?
        guard sqlite3_open_v2(databaseURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 150)

        if let cwd = WindowObjectRules.filePath(workspacePath) {
            if let match = queryCodexThreads(db: db, target: target, cwd: cwd) { return match }
        }
        return queryCodexThreads(db: db, target: target, cwd: nil)
    }

    private static func lookupCodexIndex(title target: String, indexURL: URL) -> Match? {
        guard FileManager.default.isReadableFile(atPath: indexURL.path),
              let size = try? indexURL.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= 16_000_000,
              let data = try? Data(contentsOf: indexURL),
              let content = String(data: data, encoding: .utf8) else { return nil }

        struct Entry: Decodable {
            let id: String
            let thread_name: String
        }

        let decoder = JSONDecoder()
        var latestByID: [String: String] = [:]
        for line in content.split(whereSeparator: \.isNewline) where !line.isEmpty {
            guard let entry = try? decoder.decode(Entry.self, from: Data(line.utf8)),
                  let id = WindowObjectRules.label(entry.id, limit: 128),
                  let name = WindowObjectRules.label(entry.thread_name) else { continue }
            latestByID[id] = name
        }
        let candidates = latestByID.map { (id: $0.key, title: $0.value) }
        guard let found = WindowObjectRules.uniqueSessionID(matchingWindowTitle: target, in: candidates) else {
            return nil
        }
        return Match(id: found.id, title: found.title)
    }

    private static func queryCodexThreads(db: OpaquePointer, target: String, cwd: String?) -> Match? {
        let exactSQL = cwd == nil
            ? "SELECT id, title FROM threads WHERE title = ?1 LIMIT 2"
            : "SELECT id, title FROM threads WHERE cwd = ?1 AND title = ?2 LIMIT 2"
        let exactBindings = cwd == nil ? [target] : [cwd!, target]
        let exact = queryRows(db: db, sql: exactSQL, bindings: exactBindings)
        if let match = uniqueMatch(for: target, in: exact) { return match }
        if exact.count > 1 { return nil }

        guard let prefix = truncatedPrefix(of: target) else { return nil }
        let prefixed: [(id: String, title: String)]
        if let cwd {
            prefixed = queryRowsWithCwdPrefix(
                db: db,
                sql: "SELECT id, title FROM threads WHERE cwd = ?1 AND substr(title, 1, ?2) = ?3 LIMIT 2",
                cwd: cwd,
                intPrefixLength: prefix.count,
                prefix: prefix
            )
        } else {
            prefixed = queryRows(
                db: db,
                sql: "SELECT id, title FROM threads WHERE substr(title, 1, ?1) = ?2 LIMIT 2",
                intPrefixLength: prefix.count,
                prefix: prefix
            )
        }
        return uniqueMatch(for: target, in: prefixed)
    }

    private static func truncatedPrefix(of target: String) -> String? {
        let raw: String?
        if target.hasSuffix("...") {
            raw = WindowObjectRules.label(String(target.dropLast(3)))
        } else if target.hasSuffix("…") {
            raw = WindowObjectRules.label(String(target.dropLast(1)))
        } else {
            raw = nil
        }
        guard let prefix = raw, prefix.count >= 4 else { return nil }
        return prefix
    }

    private static func uniqueMatch(for target: String, in rows: [(id: String, title: String)]) -> Match? {
        guard let found = WindowObjectRules.uniqueSessionID(matchingWindowTitle: target, in: rows) else {
            return nil
        }
        return Match(id: found.id, title: found.title)
    }

    private static func queryRows(
        db: OpaquePointer,
        sql: String,
        bindings: [String]
    ) -> [(id: String, title: String)] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        for (index, value) in bindings.enumerated() {
            sqlite3_bind_text(stmt, Int32(index + 1), value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        return collectRows(stmt)
    }

    private static func queryRows(
        db: OpaquePointer,
        sql: String,
        intPrefixLength: Int,
        prefix: String
    ) -> [(id: String, title: String)] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(intPrefixLength))
        sqlite3_bind_text(stmt, 2, prefix, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        return collectRows(stmt)
    }

    private static func queryRowsWithCwdPrefix(
        db: OpaquePointer,
        sql: String,
        cwd: String,
        intPrefixLength: Int,
        prefix: String
    ) -> [(id: String, title: String)] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, cwd, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        sqlite3_bind_int(stmt, 2, Int32(intPrefixLength))
        sqlite3_bind_text(stmt, 3, prefix, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        return collectRows(stmt)
    }

    private static func collectRows(_ stmt: OpaquePointer) -> [(id: String, title: String)] {
        var rows: [(id: String, title: String)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let idPtr = sqlite3_column_text(stmt, 0),
                  let titlePtr = sqlite3_column_text(stmt, 1) else { continue }
            let id = String(cString: idPtr)
            let title = String(cString: titlePtr)
            rows.append((id: id, title: title))
        }
        return rows
    }
}
