import CoreGraphics
import Darwin
import Foundation
import SQLite3
import Testing
import TriCapKit
@testable import CaptureCore

@Suite struct WindowObjectReferenceTests {
    @Test func safeAppLinksAndOpaqueTokens() throws {
        let message = try #require(WindowObjectRules.appLink(
            "https://applink.feishu.cn/client/message/link/open?token=opaque%2Bvalue"
        ))
        #expect(message.url?.hasSuffix("token=opaque%2Bvalue") == true)
        #expect(message.messageId == nil)
        #expect(message.chatId == nil)
        #expect(WindowObjectRules.appLink("https://feishu.cn.example.com/client/chat/open?openChatId=oc_123") == nil)
        #expect(WindowObjectRules.appLink("https://user@feishu.cn/client/chat/open?openChatId=oc_123") == nil)
        #expect(WindowObjectRules.appLink("https://applink.feishu.cn/client/chat/open?openChatId=oc_123")?.chatId == "oc_123")
        #expect(WindowObjectRules.appLink("https://applink.feishu.cn/client/chat/open?openChatId=oc_123&chat_id=oc_456")?.chatId == nil)
        #expect(WindowObjectRules.appLink("codex://threads/00000000-0000-4000-8000-000000000001")?.threadId
                == "00000000-0000-4000-8000-000000000001")
    }

    @Test func acceptsFeishuApprovalRoutesAndExpandedPageTypesWithStrictOrigins() throws {
        for domain in ["feishu.cn", "larksuite.com", "larkoffice.com"] {
            let sidePage = "https://approval.\(domain)/desktop/web/sidebar/detail#/task-detail/FIX-17?from=fixture"
            let reference = try #require(WindowObjectRules.appLink(sidePage))
            #expect(reference.url == sidePage)
            #expect(reference.approval == FeishuApprovalReference())
        }
        for path in ["desktop", "approval", "file", "minutes", "mindnotes", "slides"] {
            #expect(WindowObjectRules.appLink("https://fixture.feishu.cn/\(path)/Sample") != nil)
        }
        #expect(WindowObjectRules.appLink("https://fixture.feishu.cn/approval/demo")?.approval != nil)
        #expect(WindowObjectRules.appLink("https://fixture.feishu.cn/open/approval/demo")?.approval != nil)
        #expect(WindowObjectRules.appLink("https://fixture.feishu.cn/desktop/example#/task-detail/FIX-17")?.approval != nil)
        #expect(WindowObjectRules.appLink("https://fixture.feishu.cn/docs/example#/task-detail/FIX-17") == nil)
        #expect(WindowObjectRules.appLink("https://fixture.feishu.cn/desktop/example?route=/task-detail/FIX-17")?.approval == nil)
        for rejected in ["http://approval.feishu.cn/desktop/example", "https://approval.feishu.cn.evil.example/desktop/example",
                         "https://fixture:credential@approval.feishu.cn/desktop/example",
                         "https://approval.feishu.cn:8080/desktop/example"] {
            #expect(WindowObjectRules.appLink(rejected) == nil)
        }
    }

    @Test func groupLookupRequiresUniqueExactNameAndCompleteResults() {
        let first = #"{"chat_id":"oc_123","name":"Design Group"}"#
        let second = #"{"chat_id":"oc_456","name":"Design Group"}"#
        func page(_ groups: String, complete: Bool) -> Data {
            Data("""
            {"ok":true,"data":{"chats":[\(groups)]},"meta":{"pagination":{"complete":\(complete)}}}
            """.utf8)
        }
        #expect(WindowObjectRules.exactChatID(in: page(first, complete: true), named: "Design Group") == "oc_123")
        #expect(WindowObjectRules.exactChatID(in: page(first, complete: false), named: "Design Group") == nil)
        #expect(WindowObjectRules.exactChatID(in: page(first + "," + second, complete: true), named: "Design Group") == nil)
        #expect(WindowObjectRules.exactChatID(in: page(first, complete: true), named: "Design") == nil)
    }

    @Test func windowCanCarryMetadataWithoutAWindowTitle() throws {
        let window = WindowCandidate(id: 7, frame: CGRect(x: 1, y: 1, width: 800, height: 600),
                                     bundleIdentifier: "com.tencent.xinWeChat", processID: 20)
        let object = WindowObjectReference(kind: .wechat)
        let reference = try #require(WindowReference(window: window, sourceHost: "TestMac", object: object))
        let json = try reference.json()
        #expect(json.contains(#""object":{"kind":"wechat"}"#))
        #expect(json.contains(#""windowId":7"#))
        #expect(!json.contains(#""title""#))
    }

    @Test func remoteContextReadsMatchingSessionAndRejectsDifferentHost() async throws {
        let directory = URL(fileURLWithPath: "/private/tmp/monitor-vnc-ui.\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let pid = getpid()
        try Data("vnc \(pid)\n".utf8).write(to: directory.appending(path: "window"))
        try Data(#"{"host":"fake-linux","transport":"vnc"}"#.utf8).write(to: directory.appending(path: "context-host.json"))
        let answer = Task.detached {
            let request = directory.appending(path: "context-request.json")
            for _ in 0..<100 {
                if let data = try? Data(contentsOf: request),
                   let envelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let id = envelope["id"] as? String {
                    let response = """
                    {"id":"\(id)","sessionId":":99","windowId":"0x12","title":"Fixture","app":"Editor"}
                    """
                    try? Data(response.utf8).write(to: directory.appending(path: "context-reply.json"), options: .atomic)
                    return
                }
                try? await Task.sleep(for: .milliseconds(15))
            }
        }
        let result = await RemoteWindowContext.read(pid: pid, fallback: nil)
        await answer.value
        #expect(result?.remote == RemoteWindowReference(host: "fake-linux", transport: .vnc,
                         sessionId: ":99", windowId: "0x12", app: "Editor", title: "Fixture"))

        var other = WindowObjectReference(kind: .remoteDesktop)
        other.remote = RemoteWindowReference(host: "different-linux", transport: .vnc)
        #expect(await RemoteWindowContext.read(pid: pid, fallback: other) == other)
    }

    @Test func antigravityURLAndTitleRulesExtractLocalConversationIDOnly() {
        let uuid = "e5c0a6a9-6265-4057-8538-e33ec52be219"
        #expect(WindowObjectRules.antigravityConversationID(
            from: "https://127.0.0.1:59109/c/\(uuid.uppercased())?project=b24d6274-70fb-4529-8cdf-dc6492b4b52b"
        ) == uuid)
        #expect(WindowObjectRules.antigravityConversationID(
            from: "http://localhost:8080/c/\(uuid)/"
        ) == uuid)
        #expect(WindowObjectRules.antigravityConversationID(from: "https://example.com/c/\(uuid)") == nil)
        #expect(WindowObjectRules.antigravityConversationID(from: "https://127.0.0.1:59109/c/not-a-uuid") == nil)
        #expect(WindowObjectRules.antigravityConversationID(from: "https://127.0.0.1:59109/other/\(uuid)") == nil)
        #expect(WindowObjectRules.cleanAntigravityTitle("20261205 Copying Tricap Session IDs - Antigravity")
                == "20261205 Copying Tricap Session IDs")
        #expect(WindowObjectRules.cleanAntigravityTitle("20261204 Update Stuck At ... — Antigravity")
                == "20261204 Update Stuck At ...")
    }

    @Test func uniqueSessionIDMatchingHandlesExactTruncatedAndAmbiguousTitles() {
        let candidates = [
            (id: "id-1", title: "20261204 Update Stuck At 63 Percent"),
            (id: "id-2", title: "20261205 Copying Tricap Session IDs"),
            (id: "id-3", title: "Duplicate Session"),
            (id: "id-4", title: "Duplicate Session"),
        ]
        #expect(WindowObjectRules.uniqueSessionID(matchingWindowTitle: "20261205 Copying Tricap Session IDs", in: candidates)?.id == "id-2")
        #expect(WindowObjectRules.uniqueSessionID(matchingWindowTitle: "20261204 Update Stuck At ...", in: candidates)?.id == "id-1")
        #expect(WindowObjectRules.uniqueSessionID(matchingWindowTitle: "20261204 Update Stuck At…", in: candidates)?.id == "id-1")
        #expect(WindowObjectRules.uniqueSessionID(matchingWindowTitle: "Duplicate Session", in: candidates) == nil)
        #expect(WindowObjectRules.uniqueSessionID(matchingWindowTitle: "202...", in: candidates) == nil)
    }

    @Test func localSessionLookupReadsAntigravityAndCodexIndexesSafely() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "tricap-session-lookup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. Antigravity SQLite
        let agyDB = dir.appending(path: "conversation_summaries.db")
        try executeSQL(at: agyDB, statements: [
            "CREATE TABLE conversation_summaries (conversation_id TEXT PRIMARY KEY, title TEXT NOT NULL);",
            "INSERT INTO conversation_summaries VALUES ('e5c0a6a9-6265-4057-8538-e33ec52be219', '20261205 Copying Tricap Session IDs');",
            "INSERT INTO conversation_summaries VALUES ('b41cdbb1-9d48-49e4-8932-a972c4f09062', '20261204 Update Stuck At 63 Percent');",
            "INSERT INTO conversation_summaries VALUES ('dup-1', 'Same Title');",
            "INSERT INTO conversation_summaries VALUES ('dup-2', 'Same Title');",
        ])
        #expect(SessionIDLookup.lookupAntigravitySync(windowTitle: "20261205 Copying Tricap Session IDs", databaseURL: agyDB)
                == SessionIDLookup.Match(id: "e5c0a6a9-6265-4057-8538-e33ec52be219", title: "20261205 Copying Tricap Session IDs"))
        #expect(SessionIDLookup.lookupAntigravitySync(windowTitle: "20261204 Update Stuck At ...", databaseURL: agyDB)
                == SessionIDLookup.Match(id: "b41cdbb1-9d48-49e4-8932-a972c4f09062", title: "20261204 Update Stuck At 63 Percent"))
        #expect(SessionIDLookup.lookupAntigravitySync(windowTitle: "Same Title", databaseURL: agyDB) == nil)

        // 2. Codex session_index.jsonl (latest rename wins) + state_5.sqlite fallback with cwd
        let codexIndex = dir.appending(path: "session_index.jsonl")
        let indexContent = """
        {"id":"01a23fd6-efff-7c73-b129-5a4b9e98f74d","thread_name":"旧标题","updated_at":"2026-12-04T06:56:26Z"}
        {"id":"01a23fd6-efff-7c73-b129-5a4b9e98f74d","thread_name":"20261204 查找版图上传 SOP","updated_at":"2026-12-04T07:07:43Z"}
        {"id":"01a2450a-303b-7822-a962-c46ff882e5d5","thread_name":"计算坦克世界圣诞箱子收益","updated_at":"2026-12-05T07:10:37Z"}
        """
        try Data(indexContent.utf8).write(to: codexIndex)

        let codexDB = dir.appending(path: "state_5.sqlite")
        try executeSQL(at: codexDB, statements: [
            "CREATE TABLE threads (id TEXT PRIMARY KEY, cwd TEXT NOT NULL, title TEXT NOT NULL);",
            "INSERT INTO threads VALUES ('01a2393b-200a-70b1-a525-ca05f838683b', '/Users/eoshow/Code/041_AI4Gaming', '坦克世界360 有mac版本吗');",
            "INSERT INTO threads VALUES ('01a29999-200a-70b1-a525-ca05f838683b', '/Users/eoshow/Code/other', '坦克世界360 有mac版本吗');",
        ])

        #expect(SessionIDLookup.lookupCodexSync(title: "20261204 查找版图上传 SOP", workspacePath: nil,
                                                indexURL: codexIndex, databaseURL: codexDB)
                == SessionIDLookup.Match(id: "01a23fd6-efff-7c73-b129-5a4b9e98f74d", title: "20261204 查找版图上传 SOP"))
        // Old renamed title should no longer match
        #expect(SessionIDLookup.lookupCodexSync(title: "旧标题", workspacePath: nil,
                                                indexURL: codexIndex, databaseURL: codexDB) == nil)
        // Duplicate title across workspaces resolves uniquely when cwd is provided
        #expect(SessionIDLookup.lookupCodexSync(title: "坦克世界360 有mac版本吗", workspacePath: "/Users/eoshow/Code/041_AI4Gaming",
                                                indexURL: codexIndex, databaseURL: codexDB)
                == SessionIDLookup.Match(id: "01a2393b-200a-70b1-a525-ca05f838683b", title: "坦克世界360 有mac版本吗"))
        #expect(SessionIDLookup.lookupCodexSync(title: "坦克世界360 有mac版本吗", workspacePath: nil,
                                                indexURL: codexIndex, databaseURL: codexDB) == nil)
    }

    @Test func selectsActiveAntigravityWebAreaAmongMultiplePinnedTabs() throws {
        let stale = WindowObjectRules.AntigravityWebAreaCandidate(
            conversationID: "b41cdbb1-9d48-49e4-8932-a972c4f09062",
            title: "20261204 Update Stuck At 63 Percent - 041_AI4Gaming - Antigravity",
            frame: CGRect(x: 0, y: 0, width: 1600, height: 870),
            isPriority: false,
            order: 0
        )
        let active = WindowObjectRules.AntigravityWebAreaCandidate(
            conversationID: "d5a3e230-9803-4431-926b-86bd6904ad86",
            title: "20261206 TriCap看板动效与Air版本核查 - 044_TriCap - Antigravity",
            frame: CGRect(x: 0, y: 0, width: 1600, height: 870),
            isPriority: false,
            order: 1
        )
        // Matching windowTitle picks the active pinned tab, never the first stale DOM web area.
        let picked = WindowObjectRules.selectAntigravityWebArea(
            candidates: [stale, active],
            windowTitle: "20261206 TriCap看板动效..."
        )
        #expect(picked?.conversationID == active.conversationID)

        // When only a stale web area exists whose title contradicts windowTitle, return nil so DB lookup resolves it.
        let contradicted = WindowObjectRules.selectAntigravityWebArea(
            candidates: [stale],
            windowTitle: "20261206 TriCap看板动效..."
        )
        #expect(contradicted == nil)

        // Ambiguous workspace-stripped titles ("Plan - Alpha" vs "Plan - Beta") must return nil, never guess.
        let planA = WindowObjectRules.AntigravityWebAreaCandidate(
            conversationID: "11111111-1111-1111-1111-111111111111",
            title: "Plan - Alpha - Antigravity",
            frame: CGRect(x: 0, y: 0, width: 1200, height: 800),
            isPriority: true,
            order: 0
        )
        let planB = WindowObjectRules.AntigravityWebAreaCandidate(
            conversationID: "22222222-2222-2222-2222-222222222222",
            title: "Plan - Beta - Antigravity",
            frame: CGRect(x: 0, y: 0, width: 1200, height: 800),
            isPriority: false,
            order: 1
        )
        #expect(WindowObjectRules.selectAntigravityWebArea(candidates: [planA, planB], windowTitle: "Plan") == nil)
        #expect(WindowObjectRules.selectAntigravityWebArea(candidates: [planA, planB], windowTitle: "Plan - ...") == nil)
        // Single candidate "Plan - Beta" must NEVER match "Plan - Alpha" by stripping both sides.
        #expect(WindowObjectRules.selectAntigravityWebArea(candidates: [planB], windowTitle: "Plan - Alpha") == nil)
        // Incomplete scan must not accept a non-priority fuzzy match.
        #expect(WindowObjectRules.selectAntigravityWebArea(candidates: [planB], windowTitle: "Plan", scanComplete: false) == nil)
        // Generic/empty window title refuses non-priority cached web areas, accepting only a unique priority hit.
        #expect(WindowObjectRules.selectAntigravityWebArea(candidates: [planB], windowTitle: "Antigravity") == nil)
        #expect(WindowObjectRules.selectAntigravityWebArea(candidates: [planB], windowTitle: nil) == nil)
        #expect(WindowObjectRules.selectAntigravityWebArea(candidates: [planA, planB], windowTitle: "Antigravity")?.conversationID == planA.conversationID)
        // Conflicting priority hits (even if one temporarily reports zero size) must return nil.
        let zeroSizePriorityB = WindowObjectRules.AntigravityWebAreaCandidate(
            conversationID: planB.conversationID,
            title: planB.title,
            frame: .zero,
            isPriority: true,
            order: 2
        )
        #expect(WindowObjectRules.selectAntigravityWebArea(candidates: [planA, zeroSizePriorityB], windowTitle: "Antigravity") == nil)
        // Loopback IPv6 [::1] extracts conversation ID even when URLComponents retains brackets.
        #expect(
            WindowObjectRules.antigravityConversationID(
                from: "https://[::1]:59109/c/d5a3e230-9803-4431-926b-86bd6904ad86",
                allowPrivateHostWithProject: true
            ) == "d5a3e230-9803-4431-926b-86bd6904ad86"
        )

        // Private/Tailscale IPv4 & IPv6 ULA with ?project=<uuid> extract UUID; spoofed/public hosts are rejected.
        #expect(
            WindowObjectRules.antigravityConversationID(
                from: "https://100.119.136.36:59109/c/d5a3e230-9803-4431-926b-86bd6904ad86?project=b24d6274-70fb-4529-8cdf-dc6492b4b52b",
                allowPrivateHostWithProject: true
            ) == "d5a3e230-9803-4431-926b-86bd6904ad86"
        )
        #expect(
            WindowObjectRules.antigravityConversationID(
                from: "https://[fd7a:115c:a1e0::1]:59109/c/d5a3e230-9803-4431-926b-86bd6904ad86?project=b24d6274-70fb-4529-8cdf-dc6492b4b52b",
                allowPrivateHostWithProject: true
            ) == "d5a3e230-9803-4431-926b-86bd6904ad86"
        )
        #expect(
            WindowObjectRules.antigravityConversationID(
                from: "https://10.2.3.4.example.com:59109/c/d5a3e230-9803-4431-926b-86bd6904ad86?project=b24d6274-70fb-4529-8cdf-dc6492b4b52b",
                allowPrivateHostWithProject: true
            ) == nil
        )
        #expect(
            WindowObjectRules.antigravityConversationID(
                from: "https://[2001:4860:4860::8888]:59109/c/d5a3e230-9803-4431-926b-86bd6904ad86?project=b24d6274-70fb-4529-8cdf-dc6492b4b52b",
                allowPrivateHostWithProject: true
            ) == nil
        )
        #expect(
            WindowObjectRules.antigravityConversationID(
                from: "https://chatgpt.com/c/d5a3e230-9803-4431-926b-86bd6904ad86?project=b24d6274-70fb-4529-8cdf-dc6492b4b52b",
                allowPrivateHostWithProject: true
            ) == nil
        )
    }

    @Test func codexDatabaseLookupReadsDisplayedNameColumnAndAntigravityStripsWorkspaceSuffix() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "tricap-session-v2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let agyDB = dir.appending(path: "conversation_summaries.db")
        try executeSQL(at: agyDB, statements: [
            "CREATE TABLE conversation_summaries (conversation_id TEXT, title TEXT);",
            "INSERT INTO conversation_summaries VALUES ('d5a3e230-9803-4431-926b-86bd6904ad86', '20261206 TriCap看板动效与Air版本核查');",
            "INSERT INTO conversation_summaries VALUES ('aaaa1111-1111-1111-1111-111111111111', 'Plan - Long Alpha');",
            "INSERT INTO conversation_summaries VALUES ('bbbb2222-2222-2222-2222-222222222222', 'Plan - Long Beta');",
            "INSERT INTO conversation_summaries VALUES ('cccc3333-3333-3333-3333-333333333333', 'Plan');",
            "INSERT INTO conversation_summaries VALUES ('dddd4444-4444-4444-4444-444444444444', 'Cafe\u{0301} Review Notes');"
        ])
        #expect(
            SessionIDLookup.lookupAntigravitySync(
                windowTitle: "20261206 TriCap看板动效与Air版本核查 - 044_TriCap - Antigravity",
                databaseURL: agyDB
            ) == SessionIDLookup.Match(id: "d5a3e230-9803-4431-926b-86bd6904ad86", title: "20261206 TriCap看板动效与Air版本核查")
        )
        // Ambiguous prefix on "Plan - Long..." must stop instead of stripping to "Plan" and returning cccc3333.
        #expect(
            SessionIDLookup.lookupAntigravitySync(
                windowTitle: "Plan - Long…",
                databaseURL: agyDB
            ) == nil
        )
        // Decomposed Unicode accent prefix matches SQLite substr scalar length cleanly.
        #expect(
            SessionIDLookup.lookupAntigravitySync(
                windowTitle: "Cafe\u{0301} Rev...",
                databaseURL: agyDB
            ) == SessionIDLookup.Match(id: "dddd4444-4444-4444-4444-444444444444", title: "Cafe\u{0301} Review Notes")
        )

        let codexIndex = dir.appending(path: "empty_index.jsonl")
        let codexDB = dir.appending(path: "state_5.sqlite")
        try executeSQL(at: codexDB, statements: [
            "CREATE TABLE threads (id TEXT, name TEXT, title TEXT, cwd TEXT);",
            "INSERT INTO threads VALUES ('01a2086b-bc7d-7dc1-849e-a363c8541baa', '查看可用 skill', '你有几个skill', '/Users/eoshow/Code/044_TriCap');",
            "INSERT INTO threads VALUES ('11111111-1111-1111-1111-111111111111', 'Shared', 'First prompt A', '/Users/eoshow/Code/044_TriCap');",
            "INSERT INTO threads VALUES ('22222222-2222-2222-2222-222222222222', 'Shared', 'First prompt B', '/Users/eoshow/Code/044_TriCap');",
            "INSERT INTO threads VALUES ('33333333-3333-3333-3333-333333333333', 'Other', 'Shared', '/Users/eoshow/Code/044_TriCap');"
        ])
        #expect(
            SessionIDLookup.lookupCodexSync(
                title: "查看可用 skill",
                workspacePath: nil,
                indexURL: codexIndex,
                databaseURL: codexDB
            ) == SessionIDLookup.Match(id: "01a2086b-bc7d-7dc1-849e-a363c8541baa", title: "查看可用 skill")
        )
        // Ambiguous `name = Shared` must return nil and NEVER fall back to `title = Shared` (33333333).
        #expect(
            SessionIDLookup.lookupCodexSync(
                title: "Shared",
                workspacePath: "/Users/eoshow/Code/044_TriCap",
                indexURL: codexIndex,
                databaseURL: codexDB
            ) == nil
        )
    }

    private func executeSQL(at url: URL, statements: [String]) throws {
        var db: OpaquePointer?
        #expect(sqlite3_open(url.path, &db) == SQLITE_OK)
        defer { if let db { sqlite3_close(db) } }
        for sql in statements {
            #expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        }
    }
}
