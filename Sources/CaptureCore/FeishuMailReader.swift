import ApplicationServices
import Foundation
import TriCapKit

@MainActor
enum FeishuMailReader {
    static func isMailPage(_ raw: String?) -> Bool {
        guard let raw, let url = URL(string: raw), url.isFileURL, url.host?.isEmpty != false,
              url.pathExtension == "html" else { return false }
        return url.pathComponents.dropLast().suffix(4).elementsEqual(["Resources", "webcontent", "mail", "mail"])
    }

    static func read(_ area: AXUIElement, in ax: WindowAccessibility) -> FeishuMailReference? {
        header(in: area, children: { ax.children($0, limit: 12) }, role: ax.role) { element in
            ax.string(element, kAXValueAttribute) ?? ax.string(element, kAXTitleAttribute)
        }
    }

    /// The mail web view exposes the list and open reader as siblings. The reader header
    /// has a subject followed by the message cards. Read the first card's header only.
    static func header<Node>(
        in area: Node, children: (Node) -> [Node], role: (Node) -> String?, text: (Node) -> String?
    ) -> FeishuMailReference? {
        let readers = children(area).flatMap { shell in
            let panes = children(shell)
            return zip(panes, panes.dropFirst()).compactMap { listPane, readerPane -> Node? in
                children(listPane).contains { role($0) == kAXListRole } ? readerPane : nil
            }
        }
        guard readers.count == 1, let reader = readers.first else { return nil }
        let headers = children(reader).compactMap { section -> (subject: Node, cards: Node)? in
            let parts = children(section)
            guard parts.count >= 2, role(parts[0]) == kAXStaticTextRole,
                  role(parts[1]) == kAXGroupRole else { return nil }
            return (parts[0], parts[1])
        }
        guard headers.count == 1, let header = headers.first,
              let card = children(header.cards).first,
              let envelope = children(card).first,
              let subject = metadata(text(header.subject), limit: 500) else { return nil }

        let fields = children(envelope)
        guard fields.count >= 2, role(fields[0]) == kAXGroupRole, role(fields[1]) == kAXStaticTextRole,
              let sentAt = metadata(text(fields[1]), limit: 80),
              sentAt.range(of: #"[0-9]{1,2}:[0-9]{2}"#, options: .regularExpression) != nil else {
            return FeishuMailReference(subject: subject)
        }
        let senderNode = children(fields[0]).first { role($0) == kAXStaticTextRole }
        let sender = senderNode.flatMap { metadata(text($0), limit: 200) }
        return FeishuMailReference(subject: subject, sender: sender, sentAt: sentAt)
    }

    private static func metadata(_ value: String?, limit: Int) -> String? {
        WindowObjectRules.label(value, limit: limit)?.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
