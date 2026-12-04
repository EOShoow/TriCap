import ApplicationServices
import Foundation
import Testing
import TriCapKit
@testable import CaptureCore

@MainActor
@Suite struct FeishuMailReaderTests {
    private struct Node {
        var role = String(kAXGroupRole)
        var text: String? = nil
        var children: [Node] = []
    }

    @Test func scopesReadToThePackagedMailPage() {
        let path = "file:///Applications/Lark.app/Contents/Frameworks/Lark%20Framework.framework/Versions/Current/Resources/webcontent/mail/mail/zh-CN.html"
        #expect(FeishuMailReader.isMailPage(path + "#/lms/lms-normal"))
        #expect(!FeishuMailReader.isMailPage("https://example.org/Resources/webcontent/mail/mail/zh-CN.html"))
        #expect(!FeishuMailReader.isMailPage(path.replacingOccurrences(of: "/mail/mail/", with: "/im/chat/")))
    }

    @Test func readsTheOpenMailHeaderWithoutReadingTheListOrBody() {
        let area = mailPage(reader: Node(children: [
            Node(children: [Node(role: kAXButtonRole)]),
            Node(children: [
                label("Selected mail 主题"),
                Node(children: [Node(children: [
                    Node(children: [Node(children: [label("Test Sender")]), label("昨天 22:08")]),
                    Node(children: [label("Body content")])
                ])])
            ])
        ]))
        var read: [String] = []
        let result = FeishuMailReader.header(in: area, children: \.children, role: \.role) { node in
            if let value = node.text { read.append(value) }
            return node.text
        }
        #expect(result == FeishuMailReference(subject: "Selected mail 主题", sender: "Test Sender", sentAt: "昨天 22:08"))
        #expect(read == ["Selected mail 主题", "昨天 22:08", "Test Sender"])
    }

    @Test func handlesAHeaderWithoutSenderMetadataAndAnEmptyReader() {
        let area = mailPage(reader: Node(children: [
            Node(children: [label("Subject only"), Node(children: [Node(children: [Node()])])])
        ]))
        let result = FeishuMailReader.header(in: area, children: \.children, role: \.role, text: \.text)
        #expect(result == FeishuMailReference(subject: "Subject only"))
        let empty = mailPage(reader: Node(children: [Node(children: [label("No selected mail")])]))
        #expect(FeishuMailReader.header(in: empty, children: \.children, role: \.role, text: \.text) == nil)
    }

    private func mailPage(reader: Node) -> Node {
        let list = Node(role: kAXListRole, children: [Node(children: [label("Unselected mail"), label("Preview")])])
        return Node(role: "AXWebArea", children: [Node(children: [Node(), Node(children: [list]), reader])])
    }

    private func label(_ text: String) -> Node {
        Node(role: kAXStaticTextRole, text: text)
    }
}
