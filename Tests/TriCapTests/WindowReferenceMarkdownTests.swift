import CoreGraphics
import Foundation
import Testing
import TriCapKit

@Suite struct WindowReferenceMarkdownTests {
    @Test func clipboardSeparatesReferenceFromPromptWithBracesAndNewline() throws {
        let reference = try makeReference(app: "Safari", bundle: "com.apple.Safari", title: "参考文档",
                                          url: "https://example.com/doc")
        var batch = WindowReferenceBatch()
        batch.add(reference, at: Date(), changeCount: 1)
        #expect(batch.markdown() == "{\n\(WindowReferenceMarkdown.window(reference))\n}\n")
    }

    @Test func clipboardKeepsMultipleBraceBlocksAndClosesAfterQuotes() {
        let entries = ["[网页](https://example.com)", "选区\n\n> 文字"]
        #expect(WindowReferenceMarkdown.clipboardText(for: entries) == "{\n[网页](https://example.com)\n}\n\n{\n选区\n\n> 文字\n\n}\n")
    }

    @Test func webReferenceKeepsOneLinkAndExactWindowIdentity() throws {
        let page = "https://example.feishu.cn/docx/Example?view=detail#section"
        var object = WindowObjectReference(kind: .browser)
        object.url = page
        let reference = try makeReference(
            app: "Google Chrome", bundle: "com.google.Chrome", title: "光互连指南 - 飞书云文档", url: page, object: object
        )

        let text = WindowReferenceMarkdown.window(reference)
        #expect(text == """
        [光互连指南](\(page))
        窗口 `31752` · PID `32143` · App `com.google.Chrome` · 来源 `lab-mac.local`
        """)
        #expect(text.components(separatedBy: page).count == 2)
    }

    @Test func differentObjectAndPageLinksRemainDistinct() throws {
        let message = "https://applink.feishu.cn/client/message/link/open?token=sample"
        let page = "https://example.com/thread"
        var object = WindowObjectReference(kind: .feishu)
        object.name = "待回复的消息"
        object.url = message
        object.chatId = "oc_fixture"
        object.messageId = "om_fixture"
        let reference = try makeReference(app: "飞书", bundle: "com.electron.lark", url: page, object: object)
        let text = WindowReferenceMarkdown.window(reference)
        #expect(text.hasPrefix("[待回复的消息](\(message))"))
        #expect(text.contains("[所在网页](\(page))"))
        #expect(text.contains("群 `oc_fixture` · 消息 `om_fixture`"))
    }

    @Test func remoteReferenceKeepsRemoteAndViewerWindowIDsSeparate() throws {
        var object = WindowObjectReference(kind: .remoteDesktop)
        object.remote = RemoteWindowReference(host: "Win001", transport: .rdp, sessionId: "3",
                                              windowId: "0x34", app: "AEDT", title: "工程窗口")
        let reference = try makeReference(app: "Monitor VNC", bundle: "local.xjgh.monitor-vnc.rdp", object: object)

        #expect(WindowReferenceMarkdown.window(reference) == """
        Win001 · AEDT · 工程窗口 · RDP 3 · 远端窗口 0x34
        窗口 `31752` · PID `32143` · App `local.xjgh.monitor-vnc.rdp` · 来源 `lab-mac.local`
        """)
    }

    @Test func markdownEscapesTitlesAndKeepsSelectionAsAQuote() throws {
        let page = "https://example.com/A(B)"
        var object = WindowObjectReference(kind: .browser)
        object.selectedText = "第一行\n> 引用符号"
        let reference = try makeReference(app: "Safari", bundle: "com.apple.Safari", title: "A [B]", url: page, object: object)
        let text = WindowReferenceMarkdown.window(reference)
        #expect(text.hasPrefix(#"[A \[B\]](<https://example.com/A(B)>)"#))
        #expect(text.hasSuffix("> 第一行\n> \\> 引用符号"))
        let rendered = try AttributedString(markdown: text)
        #expect(rendered.runs.contains { $0.link?.absoluteString == page })
    }

    @Test func fileReferenceRetainsWorkspaceAndSelectedLines() throws {
        var object = WindowObjectReference(kind: .editor)
        object.name = "README.md"
        object.path = "/work/docs/README.md"
        object.workspace = "/work"
        object.line = 8
        object.endLine = 12
        let reference = try makeReference(app: "Code", bundle: "com.microsoft.VSCode", object: object)
        let text = WindowReferenceMarkdown.window(reference)
        #expect(text.contains("工作区 `/work`"))
        #expect(text.contains("`/work/docs/README.md` 第 8 行至第 12 行"))
    }

    private func makeReference(app: String, bundle: String, title: String? = nil,
                               url: String? = nil, object: WindowObjectReference? = nil) throws -> WindowReference {
        let window = WindowCandidate(id: 31752, frame: .zero, bundleIdentifier: bundle, title: title,
                                     applicationName: app, processID: 32143)
        return try #require(WindowReference(window: window, sourceHost: "lab-mac.local", url: url, object: object))
    }
}
