import CoreGraphics
import Darwin
import Foundation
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
}
