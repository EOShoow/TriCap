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
        #expect(batch.markdown() == "{\(WindowReferenceMarkdown.window(reference))}\n")
    }

    @Test func clipboardKeepsMultipleBraceBlocksAndClosesAfterQuotes() {
        let entries = ["[网页](https://example.com)", "选区\n\n> 文字"]
        #expect(WindowReferenceMarkdown.clipboardText(for: entries) == "{[网页](https://example.com)}\n\n{选区\n\n> 文字\n\n}\n")
        #expect(WindowReferenceMarkdown.clipboardText(for: ["项目 A", "项目 B"]) == "{项目 A}\n{项目 B}\n")
    }

    @Test func ordinaryWindowKeepsEveryLocatorOnOneLine() throws {
        let reference = try makeReference(app: "系统设置", bundle: "com.apple.systempreferences", title: "输入监控")
        let text = WindowReferenceMarkdown.clipboardText(for: [WindowReferenceMarkdown.window(reference)])
        #expect(text == "{系统设置 · 输入监控 · 窗口 `31752` · PID `32143` · App `com.apple.systempreferences` · 来源 `lab-mac.local`}\n")
    }

    @Test func bracesInsideTheTitleStayLiteral() throws {
        let reference = try makeReference(app: "Editor", bundle: "com.example.editor", title: "Checklist {rev 2}")
        let text = WindowReferenceMarkdown.clipboardText(for: [WindowReferenceMarkdown.window(reference)])
        #expect(text.hasPrefix(#"{Editor · Checklist \{rev 2\} · 窗口"#))
        let rendered = try AttributedString(markdown: text)
        #expect(String(rendered.characters).contains("Checklist {rev 2}"))
    }

    @Test func webReferenceKeepsOneLinkAndExactWindowIdentity() throws {
        let page = "https://example.feishu.cn/docx/Example?view=detail#section"
        var object = WindowObjectReference(kind: .browser)
        object.url = page
        let reference = try makeReference(
            app: "Google Chrome", bundle: "com.google.Chrome", title: "光互连指南 - 飞书云文档", url: page, object: object
        )

        let text = WindowReferenceMarkdown.window(reference)
        #expect(text == "[光互连指南](\(page)) · 窗口 `31752` · PID `32143` · App `com.google.Chrome` · 来源 `lab-mac.local`")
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

    @Test func approvalLinkSerialAndAttachmentStayOnOneLineAndEncodeAsMetadata() throws {
        let url = "https://approval.feishu.cn/desktop/sidebar#/task-detail/fixture-42"
        var object = try #require(WindowObjectRules.appLink(url))
        object.approval = FeishuApprovalReference(title: "示例合同审批", serial: "FIX-42")
        object.attachment = "Sample Contract.pdf"
        let reference = try makeReference(app: "飞书", bundle: "com.electron.lark", object: object)
        let locator = "窗口 `31752` · PID `32143` · App `com.electron.lark` · 来源 `lab-mac.local`"
        #expect(WindowReferenceMarkdown.clipboardText(for: [WindowReferenceMarkdown.window(reference)])
                == "{[飞书审批 · 示例合同审批](\(url)) · 编号 `FIX-42` · 附件 `Sample Contract.pdf` · \(locator)}\n")
        let json = try reference.json()
        #expect(json.contains(#""approval":{"serial":"FIX-42","title":"示例合同审批"}"#))
        #expect(json.contains(#""attachment":"Sample Contract.pdf""#))

        let bare = try #require(WindowObjectRules.appLink(url))
        #expect(WindowReferenceMarkdown.object(bare) == "[飞书审批](\(url))")
        let bareWindow = try makeReference(app: "飞书", bundle: "com.electron.lark", title: "外层窗口", object: bare)
        #expect(WindowReferenceMarkdown.window(bareWindow) == "[飞书审批](\(url)) · \(locator)")
    }

    @Test func embeddedDocumentAttachmentAppearsInItsWindowReference() throws {
        let url = "https://example.feishu.cn/wiki/Fixture"
        var object = try #require(WindowObjectRules.appLink(url))
        object.name = "示例文档"
        object.attachment = "Fixture.csv"
        let reference = try makeReference(app: "飞书", bundle: "com.electron.lark", object: object)
        let markdown = WindowReferenceMarkdown.window(reference)
        #expect(markdown.hasPrefix("[示例文档](\(url)) · 窗口"))
        #expect(markdown.hasSuffix(" · 附件 `Fixture.csv`"))
        #expect(!markdown.contains("\n"))
    }

    @Test func remoteReferenceKeepsRemoteAndViewerWindowIDsSeparate() throws {
        var object = WindowObjectReference(kind: .remoteDesktop)
        object.remote = RemoteWindowReference(host: "Win001", transport: .rdp, sessionId: "3",
                                              windowId: "0x34", app: "AEDT", title: "工程窗口")
        let reference = try makeReference(app: "Monitor VNC", bundle: "local.xjgh.monitor-vnc.rdp", object: object)

        let remote = "Win001 · AEDT · 工程窗口 · RDP 3 · 远端窗口 0x34"
        let viewer = "窗口 `31752` · PID `32143` · App `local.xjgh.monitor-vnc.rdp` · 来源 `lab-mac.local`"
        #expect(WindowReferenceMarkdown.window(reference) == "\(remote) · \(viewer)")
    }

    @Test func markdownEscapesTitlesAndKeepsSelectionAsAQuote() throws {
        let page = "https://example.com/A(B)"
        var object = WindowObjectReference(kind: .browser)
        object.selectedText = "第一行\n> 引用符号 {内容}"
        let reference = try makeReference(app: "Safari", bundle: "com.apple.Safari", title: "A [B]", url: page, object: object)
        let text = WindowReferenceMarkdown.window(reference)
        #expect(text.hasPrefix(#"[A \[B\]](<https://example.com/A(B)>)"#))
        #expect(text.hasSuffix("> 第一行\n> \\> 引用符号 {内容}"))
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
        #expect(!text.contains("\n"))
    }

    @Test func multipleFilePathsRemainDistinctAndKeepTheClosingBraceOutsideTheList() throws {
        var object = WindowObjectReference(kind: .finder)
        object.paths = ["/work/my notes.md", "/work/{todo}.txt"]
        let reference = try makeReference(app: "Finder", bundle: "com.apple.finder", object: object)
        let text = WindowReferenceMarkdown.clipboardText(for: [WindowReferenceMarkdown.window(reference)])
        #expect(text.hasSuffix("\n\n- `/work/my notes.md`\n- `/work/{todo}.txt`\n\n}\n"))
    }

    @Test func antigravityAndCodexSessionIDsAppearOnOneLineAndInJSON() throws {
        var agy = WindowObjectReference(kind: .antigravity)
        agy.name = "20261205 Copying Tricap Session IDs"
        agy.conversationId = "e5c0a6a9-6265-4057-8538-e33ec52be219"
        let agyRef = try makeReference(app: "Antigravity", bundle: "com.google.antigravity", object: agy)
        let agyLine = WindowReferenceMarkdown.window(agyRef)
        #expect(agyLine.contains("会话 `e5c0a6a9-6265-4057-8538-e33ec52be219`"))
        #expect(!agyLine.contains("\n"))
        #expect(try agyRef.json().contains(#""conversationId":"e5c0a6a9-6265-4057-8538-e33ec52be219""#))

        var codex = WindowObjectReference(kind: .codex)
        codex.name = "计算坦克世界圣诞箱子收益"
        codex.threadId = "01a2450a-303b-7822-a962-c46ff882e5d5"
        let codexRef = try makeReference(app: "ChatGPT", bundle: "com.openai.codex", object: codex)
        let codexLine = WindowReferenceMarkdown.window(codexRef)
        #expect(codexLine.contains("聊天 `01a2450a-303b-7822-a962-c46ff882e5d5`"))
        #expect(!codexLine.contains("\n"))
    }

    private func makeReference(app: String, bundle: String, title: String? = nil,
                               url: String? = nil, object: WindowObjectReference? = nil) throws -> WindowReference {
        let window = WindowCandidate(id: 31752, frame: .zero, bundleIdentifier: bundle, title: title,
                                     applicationName: app, processID: 32143)
        return try #require(WindowReference(window: window, sourceHost: "lab-mac.local", url: url, object: object))
    }
}
