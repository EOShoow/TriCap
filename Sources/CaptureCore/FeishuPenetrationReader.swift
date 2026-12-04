import ApplicationServices
import Foundation
import TriCapKit

@MainActor
enum FeishuPenetrationReader {
    struct Tree<Node> {
        let children: (Node) -> [Node]
        let role: (Node) -> String?
        let url: (Node) -> String?
        let title: (Node) -> String?
        let text: (Node) -> String?
        let markers: (Node) -> [String]
        let same: (Node, Node) -> Bool
    }

    enum Target<Node> {
        case mail(Node)
        case page(WindowObjectReference)
        case conversation([Node])
    }

    private static let webAreaRole = "AXWebArea"
    private static let linkRole = "AXLink"
    private static let headerMarkers: Set<String> = ["ud__layout__header", "at__page-wrapper__header"]
    private static let contentMarker = "at__page-wrapper__content"
    private static let attachmentMarkers: Set<String> = ["at__commentable-form-item__wrap", "ud__form__item__control"]
    private static let filenameExtensions: Set<String> = [
        "pdf", "docx", "doc", "xlsx", "xls", "pptx", "ppt", "zip", "rar", "7z", "csv", "txt", "md", "png", "jpg", "jpeg",
    ]
    private static let serialPattern = try! NSRegularExpression(pattern: #"编号\s*[:：]\s*([A-Za-z0-9_-]+)"#)

    static func read<Node>(in window: Node, at hit: [Node], focused: () -> [Node], tree: Tree<Node>) -> Target<Node> {
        if let area = webArea(in: hit, tree: tree) {
            if let target = page(area, chain: hit, tree: tree) { return target }
            // A hit in the chat plane wins even if the drawer still owns keyboard focus.
            let focus = focused()
            let sameArea = webArea(in: focus, tree: tree).map { tree.same($0, area) } ?? false
            return .conversation(sameArea ? hit + focus : hit)
        }

        let focus = focused()
        if let area = webArea(in: focus, tree: tree) {
            if let target = page(area, chain: focus, tree: tree) { return target }
            if isConversationPage(tree.url(area)) { return .conversation(focus) }
        }

        return scan(window, tree: tree, depth: 12, limit: 80, crossWebAreas: true) { node in
            tree.role(node) == webAreaRole ? page(node, chain: [], tree: tree) : nil
        } ?? .conversation(focus)
    }

    private static func webArea<Node>(in chain: [Node], tree: Tree<Node>) -> Node? {
        chain.first { tree.role($0) == webAreaRole }
    }

    private static func isConversationPage(_ raw: String?) -> Bool {
        guard let raw, let url = URL(string: raw) else { return false }
        if url.isFileURL { return url.pathComponents.contains("messenger-chat") }
        return url.path.hasPrefix("/client/") && WindowObjectRules.appLink(raw)?.kind == .feishu
    }

    private static func page<Node>(_ area: Node, chain: [Node], tree: Tree<Node>) -> Target<Node>? {
        let raw = tree.url(area)
        if FeishuMailReader.isMailPage(raw) { return .mail(area) }
        guard var reference = WindowObjectRules.appLink(raw), reference.kind == .feishu,
              reference.url != nil, reference.approval != nil || !isConversationPage(raw) else { return nil }

        reference.attachment = attachment(for: chain, in: tree)
        if reference.approval != nil {
            let approval = approvalDetails(in: area, chain: chain, tree: tree)
            reference.approval = approval
            reference.name = approval.title
        } else {
            reference.name = WindowObjectRules.label(tree.title(area)) ?? scan(area, tree: tree, depth: 3, limit: 24) {
                tree.role($0) == kAXHeadingRole ? WindowObjectRules.label(tree.text($0)) : nil
            }
        }
        return .page(reference)
    }

    private static func approvalDetails<Node>(in area: Node, chain: [Node], tree: Tree<Node>) -> FeishuApprovalReference {
        var header: Node?
        var content: Node?
        var detailRoot: Node?
        for node in chain {
            if tree.role(node) == webAreaRole { break }
            let markers = tree.markers(node)
            if header == nil, !headerMarkers.isDisjoint(with: markers) { header = node }
            if content == nil, markers.contains(contentMarker) { content = node }
            if markers.contains("ud__layout") || markers.contains(where: { $0.contains("detail-display") || $0.contains("detail-pure") }) {
                detailRoot = node
            }
        }
        if header == nil || content == nil {
            let root = detailRoot ?? area
            let depth = detailRoot == nil ? 12 : 4
            let limit = detailRoot == nil ? 180 : 48
            let _: Bool? = scan(root, tree: tree, depth: depth, limit: limit) { node in
                let markers = tree.markers(node)
                if header == nil, !headerMarkers.isDisjoint(with: markers) { header = node }
                if content == nil, markers.contains(contentMarker) { content = node }
                return header != nil && content != nil ? true : nil
            }
        }
        let serial = scan(header ?? detailRoot ?? area, tree: tree, depth: 4, limit: 28) { node in
            tree.role(node) == kAXStaticTextRole ? approvalSerial(tree.text(node)) : nil
        }
        let title = scan(content ?? detailRoot ?? area, tree: tree, depth: 4, limit: 28) { node -> String? in
            let role = tree.role(node)
            guard role == kAXHeadingRole || (content != nil && role == kAXStaticTextRole),
                  let label = WindowObjectRules.label(tree.text(node) ?? tree.title(node), limit: 160),
                  approvalSerial(label) == nil, filename(label) == nil,
                  !["审批详情", "飞书审批", "Approval details"].contains(label) else { return nil }
            return label
        }
        return FeishuApprovalReference(title: title, serial: serial)
    }

    private static func approvalSerial(_ text: String?) -> String? {
        guard let text = WindowObjectRules.label(text, limit: 160),
              let match = serialPattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    private static func attachment<Node>(for chain: [Node], in tree: Tree<Node>) -> String? {
        for (distance, node) in chain.prefix(5).enumerated() {
            let role = tree.role(node)
            if role == webAreaRole { break }
            let markers = tree.markers(node)
            if markers.contains(contentMarker) || !headerMarkers.isDisjoint(with: markers) { break }
            if let exact = filename(of: node, tree: tree) { return exact }

            let fileContainer = !attachmentMarkers.isDisjoint(with: markers) || markers.contains {
                ["attachment", "file-item", "file-card", "file-row"].contains(where: $0.contains)
            }
            let nearRow = distance <= 2 && [kAXGroupRole, kAXRowRole, kAXButtonRole, linkRole].contains(role ?? "")
            guard fileContainer || nearRow else { continue }
            if !fileContainer, tree.children(node).count > 5 { continue }
            var names: Set<String> = []
            let _: Bool? = scan(node, tree: tree, depth: fileContainer ? 6 : 2, limit: 32) { child in
                if let name = filename(of: child, tree: tree) { names.insert(name) }
                return names.count > 1 ? true : nil
            }
            if names.count == 1 { return names.first }
            if names.count > 1 { return nil }
        }
        return nil
    }

    private static func filename<Node>(of node: Node, tree: Tree<Node>) -> String? {
        guard let role = tree.role(node), [kAXStaticTextRole, linkRole, kAXButtonRole].contains(role) else { return nil }
        return filename(tree.text(node) ?? tree.title(node))
    }

    private static func filename(_ raw: String?) -> String? {
        guard let raw, raw.count <= 255,
              !raw.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              let name = WindowObjectRules.label(raw, limit: 255), !name.contains("/"), !name.contains("\\"),
              !name.contains("…"), !name.contains("..."), let dot = name.lastIndex(of: "."), dot != name.startIndex,
              filenameExtensions.contains(name[name.index(after: dot)...].lowercased()) else { return nil }
        return name
    }

    /// Breadth-first traversal with a finite AX budget and an explicit web-view boundary.
    private static func scan<Node, Result>(
        _ root: Node, tree: Tree<Node>, depth: Int, limit: Int, crossWebAreas: Bool = false,
        _ match: (Node) -> Result?
    ) -> Result? {
        var queue = [(node: root, level: 0)]
        var index = 0
        while index < queue.count {
            let (node, level) = queue[index]
            index += 1
            if level > 0, !crossWebAreas, tree.role(node) == webAreaRole { continue }
            if let result = match(node) { return result }
            if level < depth, queue.count < limit {
                queue += tree.children(node).prefix(limit - queue.count).map { ($0, level + 1) }
            }
        }
        return nil
    }
}
