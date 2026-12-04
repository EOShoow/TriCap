import ApplicationServices
import Testing
import TriCapKit
@testable import CaptureCore

@MainActor
@Suite struct FeishuPenetrationReaderTests {
    private final class Node {
        let role: String
        let text: String?
        let title: String?
        let url: String?
        let markers: [String]
        let children: [Node]

        init(_ role: String = kAXGroupRole, text: String? = nil, title: String? = nil, url: String? = nil,
             markers: [String] = [], children: [Node] = []) {
            self.role = role
            self.text = text
            self.title = title
            self.url = url
            self.markers = markers
            self.children = children
        }
    }

    private let tree = FeishuPenetrationReader.Tree<Node>(children: \.children, role: \.role, url: \.url, title: \.title,
                                                        text: \.text, markers: \.markers, same: { $0 === $1 })
    private let approvalURL = "https://approval.feishu.cn/desktop/web/sidebar/detail#/task-detail/demo-42?from=fixture"
    private let chat = Node("AXWebArea", url: "file:///Fixture/Resources/webcontent/messenger-chat/zh-CN.html")

    @Test func extractsApprovalMetadataAndExactAttachmentUnderPointer() throws {
        let picked = Node(kAXStaticTextRole, text: "Demo Contract A.PDF")
        let other = Node(kAXStaticTextRole, text: "Demo Contract B.pdf")
        let control = Node(markers: ["ud__form__item__control"], children: [picked, other])
        let approval = approvalPage(with: [control])
        let window = Node(kAXWindowRole, children: [chat, approval])
        let target = FeishuPenetrationReader.read(in: window, at: [picked, control, approval, window],
                                                  focused: { [chat, window] }, tree: tree)
        guard case .page(let object) = target else { Issue.record("Expected the approval page"); return }
        #expect(object.url == approvalURL)
        #expect(object.approval == FeishuApprovalReference(title: "示例合同审批", serial: "DEMO-42_A"))
        #expect(object.attachment == "Demo Contract A.PDF")
        #expect(object.name == "示例合同审批")
    }

    @Test func findsFilenameInFourthAncestorOfTheHoveredControl() {
        let icon = Node(kAXImageRole)
        let button = Node(kAXButtonRole, text: "下载", children: [icon])
        let actions = Node(children: [button])
        let accessory = Node(children: [actions])
        let filename = Node(kAXStaticTextRole, text: "Demo Drawing 02.docx")
        let row = Node(markers: ["fixture-attachment-row"], children: [accessory, Node(children: [filename])])
        let page = approvalPage(with: [row])
        let window = Node(kAXWindowRole, children: [page])
        guard case .page(let object) = FeishuPenetrationReader.read(in: window,
            at: [icon, button, actions, accessory, row, page], focused: { [] }, tree: tree) else {
            Issue.record("Expected the approval page"); return
        }
        #expect(object.attachment == "Demo Drawing 02.docx")
    }

    @Test func keepsAmbiguousOrTruncatedAttachmentCandidatesAtPageLevel() {
        let ambiguous = Node(markers: ["at__commentable-form-item__wrap"], children: [
            Node(kAXStaticTextRole, text: "Fixture A.pdf"), Node(kAXStaticTextRole, text: "Fixture B.pdf"),
        ])
        let clipped = Node(kAXStaticTextRole, text: "Fixture….pdf")
        let page = approvalPage(with: [ambiguous, clipped])
        let window = Node(kAXWindowRole, children: [page])
        for hit in [[ambiguous, page], [clipped, page], [page]] {
            guard case .page(let object) = FeishuPenetrationReader.read(in: window, at: hit, focused: { [] }, tree: tree) else {
                Issue.record("Expected the approval page"); continue
            }
            #expect(object.attachment == nil)
        }
    }

    @Test func penetratesAnEmbeddedDocumentWithoutBorrowingApprovalMetadata() {
        let filename = Node(kAXStaticTextRole, text: "Fixture Notes.md")
        let wiki = Node("AXWebArea", title: "示例知识库文档", url: "https://fixture.larksuite.com/wiki/ExamplePage",
                        children: [filename])
        let drawer = approvalPage(with: [])
        let window = Node(kAXWindowRole, children: [drawer, wiki])
        guard case .page(let object) = FeishuPenetrationReader.read(
            in: window, at: [filename, wiki], focused: { [drawer] }, tree: tree
        ) else { Issue.record("Expected the document page"); return }
        #expect(object.url == wiki.url)
        #expect(object.name == wiki.title)
        #expect(object.attachment == "Fixture Notes.md")
        #expect(object.approval == nil)
    }

    @Test func leavesExplicitChatHitInChatEvenWhenTheDrawerHasFocus() {
        let message = Node(kAXStaticTextRole, text: "Demo chat text")
        let drawer = approvalPage(with: [])
        let window = Node(kAXWindowRole, children: [chat, drawer])
        guard case .conversation(let chain) = FeishuPenetrationReader.read(
            in: window, at: [message, chat, window], focused: { [drawer, window] }, tree: tree
        ) else { Issue.record("Expected the chat context"); return }
        #expect(chain.count == 3)
        #expect(!chain.contains { $0 === drawer })
    }

    @Test func outsidePointerPrefersFocusedPageThenFallsBackWithinTheWindow() {
        let wiki = Node("AXWebArea", title: "示例文档", url: "https://fixture.larkoffice.com/docx/ExampleDoc")
        let drawer = approvalPage(with: [])
        let shell = Node("AXWebArea", url: "file:///Fixture/Resources/webcontent/messenger/zh-CN.html",
                         children: [chat, drawer, wiki])
        let window = Node(kAXWindowRole, children: [shell])
        guard case .page(let focused) = FeishuPenetrationReader.read(in: window, at: [], focused: { [wiki] }, tree: tree),
              case .page(let fallback) = FeishuPenetrationReader.read(in: window, at: [], focused: { [shell] }, tree: tree)
        else { Issue.record("Expected focused and fallback pages"); return }
        #expect(focused.url == wiki.url)
        #expect(fallback.url == drawer.url)
        #expect(fallback.attachment == nil)
    }

    @Test func routesThePackagedMailAreaToTheExistingMailReader() {
        let mail = Node("AXWebArea", url: "file:///Fixture/Resources/webcontent/mail/mail/zh-CN.html")
        let window = Node(kAXWindowRole, children: [chat, mail])
        guard case .mail(let area) = FeishuPenetrationReader.read(in: window, at: [mail], focused: { [chat] }, tree: tree)
        else { Issue.record("Expected the mail reader"); return }
        #expect(area === mail)
    }

    @Test func penetratesDeepApprovalDrawerAndNestedAttachmentControlPastSiblingList() {
        let leafName = Node(kAXStaticTextRole, text: "Fixture Deep Contract.pdf")
        let nested4 = Node(children: [leafName])
        let nested3 = Node(children: [nested4])
        let input = Node(markers: ["ud__form__item__control__input"], children: [nested3])
        let control = Node(markers: ["ud__form__item__control"], children: [input])
        let wrap = Node(markers: ["at__commentable-form-item__wrap"], children: [
            Node(children: [Node(kAXStaticTextRole, text: "附件")]),
            control,
        ])
        let form = Node(markers: ["at__form-container"], children: [wrap])
        let content = Node(markers: ["at__page-wrapper__content"], children: [
            Node(kAXStaticTextRole, text: "示例深层审批"),
            form,
        ])
        let header = Node(markers: ["ud__layout__header", "at__page-wrapper__header"], children: [
            Node(children: [Node(kAXStaticTextRole, text: "编号：DEEP-2026-01")]),
        ])
        let innerLayout = Node(markers: ["ud__layout"], children: [content])
        let outerLayout = Node(markers: ["ud__layout"], children: [header, innerLayout])
        let display = Node(markers: ["_detail-display_fixture"], children: [outerLayout])
        let pure = Node(markers: ["_detail-pure_fixture"], children: [display])
        let inner = Node(children: [pure])
        let wrapper = Node(children: [inner])
        let siblingList = Node(children: (0..<40).map { Node(kAXStaticTextRole, text: "发起时间 12-01 09:\($0)") })
        let app = Node(children: [siblingList, wrapper])
        let area = Node("AXWebArea", url: approvalURL, children: [Node(children: [app])])
        let window = Node(kAXWindowRole, children: [area])

        let hitChain = [wrap, form, content, innerLayout, outerLayout, display, pure, inner, wrapper, app, area, window]
        guard case .page(let object) = FeishuPenetrationReader.read(in: window, at: hitChain, focused: { [] }, tree: tree) else {
            Issue.record("Expected deep approval penetration"); return
        }
        #expect(object.url == approvalURL)
        #expect(object.approval == FeishuApprovalReference(title: "示例深层审批", serial: "DEEP-2026-01"))
        #expect(object.attachment == "Fixture Deep Contract.pdf")
    }

    private func approvalPage(with attachments: [Node]) -> Node {
        let header = Node(markers: ["ud__layout__header"], children: [Node(kAXStaticTextRole, text: "编号： DEMO-42_A")])
        let body = Node(markers: ["at__page-wrapper__content"], children: [
            Node(kAXStaticTextRole, text: "示例合同审批"), Node(kAXStaticTextRole, text: "编号：BODY-DO-NOT-USE"),
        ] + attachments)
        return Node("AXWebArea", url: approvalURL, children: [Node(children: [header, body])])
    }
}
