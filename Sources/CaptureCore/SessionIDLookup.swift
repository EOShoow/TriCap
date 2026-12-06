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

    private enum LookupOutcome {
        case unique(Match)
        case ambiguous
        case none
        case error(Int32)
    }

    private enum QueryOutcome {
        case rows([(id: String, title: String)])
        case error(Int32)
    }

    static func lookupAntigravitySync(windowTitle: String?, databaseURL: URL) -> Match? {
        let targets = WindowObjectRules.antigravityTitleCandidates(from: windowTitle)
        guard !targets.isEmpty else { return nil }
        return withReadOnlySQLite(at: databaseURL) { db in
            for target in targets {
                switch queryAntigravityTitle(db: db, target: target) {
                case .unique(let match): return .unique(match)
                case .ambiguous: return .ambiguous
                case .error(let code): return .error(code)
                case .none: continue
                }
            }
            return .none
        }
    }

    private static func queryAntigravityTitle(db: OpaquePointer, target: String) -> LookupOutcome {
        switch queryRows(
            db: db,
            sql: "SELECT conversation_id, title FROM conversation_summaries WHERE title = ?1 LIMIT 2",
            bindings: [target]
        ) {
        case .error(let code): return .error(code)
        case .rows(let exact):
            let outcome = classify(target: target, rows: exact)
            switch outcome {
            case .unique, .ambiguous: return outcome
            case .none, .error: break
            }
        }

        guard let prefix = truncatedPrefix(of: target) else { return .none }
        switch queryRows(
            db: db,
            sql: "SELECT conversation_id, title FROM conversation_summaries WHERE substr(title, 1, ?1) = ?2 LIMIT 2",
            intPrefixLength: prefix.unicodeScalars.count,
            prefix: prefix
        ) {
        case .error(let code): return .error(code)
        case .rows(let prefixed): return classify(target: target, rows: prefixed)
        }
    }

    static func lookupCodexSync(
        title rawTitle: String?,
        workspacePath: String?,
        indexURL: URL,
        databaseURL: URL
    ) -> Match? {
        guard let target = WindowObjectRules.label(rawTitle) else { return nil }

        // Query authoritative SQLite database first (supports `name`, `title`, and `cwd` scoping).
        let dbOutcome = runReadOnlySQLite(at: databaseURL) { db in
            if let cwd = WindowObjectRules.filePath(workspacePath) {
                let scoped = queryCodexThreads(db: db, target: target, cwd: cwd)
                switch scoped {
                case .unique, .ambiguous, .error: return scoped
                case .none: break
                }
            }
            return queryCodexThreads(db: db, target: target, cwd: nil)
        }
        switch dbOutcome {
        case .unique(let match):
            return match
        case .ambiguous:
            return nil
        case .none, .error:
            return lookupCodexIndex(title: target, indexURL: indexURL)
        }
    }

    private static func withReadOnlySQLite(at databaseURL: URL, body: (OpaquePointer) -> LookupOutcome) -> Match? {
        if case .unique(let match) = runReadOnlySQLite(at: databaseURL, body: body) { return match }
        return nil
    }

    private static func runReadOnlySQLite(at databaseURL: URL, body: (OpaquePointer) -> LookupOutcome) -> LookupOutcome {
        guard FileManager.default.isReadableFile(atPath: databaseURL.path) else { return .none }
        var db: OpaquePointer?
        let openRC = sqlite3_open_v2(databaseURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
        guard openRC == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return .error(openRC)
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 150)
        return body(db)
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

    private static func queryCodexThreads(db: OpaquePointer, target: String, cwd: String?) -> LookupOutcome {
        let byName = queryCodexColumn(db: db, column: "name", target: target, cwd: cwd)
        switch byName {
        case .unique, .ambiguous:
            return byName
        case .error(let code) where code != SQLITE_ERROR:
            // Propagate real I/O or CANTOPEN errors; only fall back to `title` on missing-column SQLITE_ERROR or `.none`.
            return .error(code)
        case .none, .error:
            return queryCodexColumn(db: db, column: "title", target: target, cwd: cwd)
        }
    }

    private static func queryCodexColumn(db: OpaquePointer, column: String, target: String, cwd: String?) -> LookupOutcome {
        let exactSQL = cwd == nil
            ? "SELECT id, \(column) FROM threads WHERE \(column) = ?1 LIMIT 2"
            : "SELECT id, \(column) FROM threads WHERE cwd = ?1 AND \(column) = ?2 LIMIT 2"
        let exactBindings = cwd == nil ? [target] : [cwd!, target]
        switch queryRows(db: db, sql: exactSQL, bindings: exactBindings) {
        case .error(let code): return .error(code)
        case .rows(let exact):
            let outcome = classify(target: target, rows: exact)
            switch outcome {
            case .unique, .ambiguous: return outcome
            case .none, .error: break
            }
        }

        guard let prefix = truncatedPrefix(of: target) else { return .none }
        let prefixedOutcome: QueryOutcome
        if let cwd {
            prefixedOutcome = queryRowsWithCwdPrefix(
                db: db,
                sql: "SELECT id, \(column) FROM threads WHERE cwd = ?1 AND substr(\(column), 1, ?2) = ?3 LIMIT 2",
                cwd: cwd,
                intPrefixLength: prefix.unicodeScalars.count,
                prefix: prefix
            )
        } else {
            prefixedOutcome = queryRows(
                db: db,
                sql: "SELECT id, \(column) FROM threads WHERE substr(\(column), 1, ?1) = ?2 LIMIT 2",
                intPrefixLength: prefix.unicodeScalars.count,
                prefix: prefix
            )
        }
        switch prefixedOutcome {
        case .error(let code): return .error(code)
        case .rows(let prefixed): return classify(target: target, rows: prefixed)
        }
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

    private static func classify(target: String, rows: [(id: String, title: String)]) -> LookupOutcome {
        guard !rows.isEmpty else { return .none }
        if let found = WindowObjectRules.uniqueSessionID(matchingWindowTitle: target, in: rows) {
            return .unique(Match(id: found.id, title: found.title))
        }
        let distinctIDs = Set(rows.compactMap { WindowObjectRules.label($0.id, limit: 128) })
        return distinctIDs.count > 1 ? .ambiguous : .none
    }

    private static func queryRows(
        db: OpaquePointer,
        sql: String,
        bindings: [String]
    ) -> QueryOutcome {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else { return .error(rc) }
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
    ) -> QueryOutcome {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else { return .error(rc) }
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
    ) -> QueryOutcome {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else { return .error(rc) }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, cwd, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        sqlite3_bind_int(stmt, 2, Int32(intPrefixLength))
        sqlite3_bind_text(stmt, 3, prefix, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        return collectRows(stmt)
    }

    private static func collectRows(_ stmt: OpaquePointer) -> QueryOutcome {
        var rows: [(id: String, title: String)] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                guard let idPtr = sqlite3_column_text(stmt, 0),
                      let titlePtr = sqlite3_column_text(stmt, 1) else { continue }
                rows.append((id: String(cString: idPtr), title: String(cString: titlePtr)))
            } else if rc == SQLITE_DONE {
                return .rows(rows)
            } else {
                return .error(rc)
            }
        }
    }
}
