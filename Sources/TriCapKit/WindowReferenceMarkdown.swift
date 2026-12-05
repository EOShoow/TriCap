import Foundation

/// The user-facing clipboard reference retains the URL and the original window's identity.
/// App metadata is treated as literal Markdown text.
public enum WindowReferenceMarkdown {
    public static func clipboardText(for references: [String]) -> String {
        let blocks = references.map { reference in
            // A blank line after a list or quote keeps the closing brace outside that Markdown block.
            reference.contains(where: \.isNewline) ? "{\(reference)\n\n}" : "{\(reference)}"
        }
        return joinClipboardBlocks(blocks)
    }

    static func joinClipboardBlocks(_ blocks: [String]) -> String {
        let compact = blocks.allSatisfy {
            $0.first == "{" && $0.last == "}" && !$0.contains(where: \.isNewline)
        }
        let text = blocks.joined(separator: compact ? "\n" : "\n\n")
        return text.isEmpty || text.hasSuffix("\n") ? text : text + "\n"
    }

    public static func window(_ reference: WindowReference) -> String {
        let object = reference.object
        let app = singleLine(reference.applicationName) ?? reference.bundleIdentifier
        let title = singleLine(object?.name) ?? singleLine(reference.windowTitle)
        let link = usableLink(object?.url) ?? reference.url
        let location = windowLocation(reference)

        if let mail = object?.mail {
            let heading = literalList(["飞书邮箱", singleLine(mail.subject)].compactMap { $0 })
            let sender = singleLine(mail.sender).map { "发件人 \($0)" }
            let time = singleLine(mail.sentAt).map { "时间 \($0)" }
            let details = literalList([sender, time].compactMap { $0 })
            return [heading, details, location].filter { !$0.isEmpty }.joined(separator: " · ")
        }

        if let approval = object?.approval {
            return (approvalFields(approval, attachment: object?.attachment, url: link) + [location])
                .joined(separator: " · ")
        }

        if let link {
            let label = linkTitle(title, app: app, url: link)
            var lines = [hyperlink(label, url: link), location]
            if let page = reference.url, page != link { lines.append(hyperlink("所在网页", url: page)) }
            return render(lines, object: object, url: link)
        }

        if let remote = object?.remote {
            let remoteTitle = [singleLine(remote.host), singleLine(remote.app), singleLine(remote.title)]
                .compactMap { $0 }
            let session = singleLine(remote.sessionId).map { "\(remote.transport.rawValue.uppercased()) \($0)" }
                ?? remote.transport.rawValue.uppercased()
            var heading = remoteTitle + [session]
            if let window = singleLine(remote.windowId) { heading.append("远端窗口 \(window)") }
            return literalList(heading) + " · " + location
        }

        let heading = literalList([app, title].compactMap { $0 })
        return render([heading, location], object: object, url: nil)
    }

    public static func object(_ reference: WindowObjectReference) -> String {
        let link = usableLink(reference.url)
        if let approval = reference.approval {
            return approvalFields(approval, attachment: reference.attachment, url: link).joined(separator: " · ")
        }
        let isMessage = reference.messageId != nil || link?.contains("/client/message/") == true
        let fallback = reference.kind == .codex ? "Codex 聊天" : (isMessage ? "飞书消息" : "飞书引用")
        let title = singleLine(reference.name) ?? fallback
        let heading = link.map { hyperlink(title, url: $0) } ?? escape(title)
        return render([heading], object: reference, url: link)
    }

    private static func approvalFields(_ approval: FeishuApprovalReference, attachment: String?, url: String?) -> [String] {
        let label = ["飞书审批", singleLine(approval.title)].compactMap { $0 }.joined(separator: " · ")
        let title = url.map { hyperlink(label, url: $0) } ?? escape(label)
        return [title, singleLine(approval.serial).map { "编号 \(code($0))" },
                singleLine(attachment).map { "附件 \(code($0))" }].compactMap { $0 }
    }

    private static func render(_ heading: [String], object: WindowObjectReference?, url: String?) -> String {
        guard let object else { return heading.joined(separator: " · ") }
        var fields = heading
        var blocks: [String] = []
        let linked = WindowObjectRules.appLink(url)
        let identifiers = [
            ("会话", object.conversationId, nil),
            ("群", object.chatId, linked?.chatId), ("消息", object.messageId, linked?.messageId),
            ("聊天", object.threadId, linked?.threadId)
        ]
        let details = identifiers.compactMap { label, value, linkedValue -> String? in
            guard let value = singleLine(value), value != linkedValue else { return nil }
            return "\(label) \(code(value))"
        }
        fields.append(contentsOf: details)
        if let attachment = singleLine(object.attachment) { fields.append("附件 \(code(attachment))") }

        let selectedPaths = object.paths?.compactMap(WindowObjectRules.filePath) ?? []
        let currentPath = WindowObjectRules.filePath(object.path)
        let workspace = WindowObjectRules.filePath(object.workspace)
        if let workspace, workspace != currentPath, !selectedPaths.contains(workspace) {
            fields.append("工作区 \(code(workspace))")
        }
        if let currentPath, !selectedPaths.isEmpty, !selectedPaths.contains(currentPath),
           !selectedPaths.allSatisfy({ URL(fileURLWithPath: $0).deletingLastPathComponent().path == currentPath }) {
            fields.append("目录 \(code(currentPath))")
        }
        let paths = selectedPaths.isEmpty ? [currentPath].compactMap { $0 } : selectedPaths
        let fileReferences = paths.map { path in
            var value = code(path)
            if let line = object.line, path == object.path {
                value += " 第 \(line) 行"
                if let end = object.endLine, end > line { value += "至第 \(end) 行" }
            }
            return value
        }
        if fileReferences.count > 1 {
            blocks.append(fileReferences.map { "- \($0)" }.joined(separator: "\n"))
        } else {
            fields.append(contentsOf: fileReferences)
        }
        if let selection = WindowReference.visibleText(object.selectedText) {
            let quote = selection.components(separatedBy: .newlines).map { "> \(escape($0, escapeBraces: false))" }
            blocks.append(quote.joined(separator: "\n"))
        }
        return ([fields.joined(separator: " · ")] + blocks).joined(separator: "\n\n")
    }

    private static func windowLocation(_ reference: WindowReference) -> String {
        var parts = ["窗口 \(code(String(reference.windowID)))", "PID \(code(String(reference.processID)))",
                     "App \(code(reference.bundleIdentifier))"]
        if let host = singleLine(reference.sourceHost) { parts.append("来源 \(code(host))") }
        return parts.joined(separator: " · ")
    }

    private static func singleLine(_ text: String?) -> String? {
        let words = WindowReference.visibleText(text)?.split(whereSeparator: \.isWhitespace) ?? []
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    private static func literalList(_ parts: [String]) -> String {
        var seen: Set<String> = []
        return parts.filter { seen.insert($0).inserted }.map { escape($0) }.joined(separator: " · ")
    }

    private static func linkTitle(_ title: String?, app: String, url: String) -> String {
        var label = title ?? URLComponents(string: url)?.host ?? app
        let site = WindowObjectRules.appLink(url)
        let suffixes = [" - \(app)", " — \(app)"]
            + (site?.kind == .feishu ? [" - 飞书云文档", " — 飞书云文档", " - Lark Docs", " — Lark Docs"] : [])
        for suffix in suffixes where label.hasSuffix(suffix) {
            if let shortened = singleLine(String(label.dropLast(suffix.count))) { label = shortened }
        }
        return label
    }

    private static func usableLink(_ text: String?) -> String? {
        if let link = BrowserPageReference.webURL(text) ?? WindowObjectRules.appLink(text)?.url { return link }
        guard let text, let parts = URLComponents(string: text), parts.url != nil,
              !text.unicodeScalars.contains(where: CharacterSet.whitespacesAndNewlines.contains),
              ["smb", "afp", "zspace"].contains(parts.scheme ?? ""),
              parts.host != nil, parts.user == nil, parts.password == nil else { return nil }
        return text
    }

    private static func hyperlink(_ label: String, url: String) -> String {
        let destination = url.replacingOccurrences(of: "\\", with: "%5C")
            .replacingOccurrences(of: "<", with: "%3C").replacingOccurrences(of: ">", with: "%3E")
        let address = destination.contains("(") || destination.contains(")") ? "<\(destination)>" : destination
        return "[\(escape(label))](\(address))"
    }

    private static func escape(_ text: String, escapeBraces: Bool = true) -> String {
        var markdown: Set<Character> = ["\\", "[", "]", "`", "*", "_", "~", "<", ">", "&", "#", "|"]
        if escapeBraces { markdown.formUnion(["{", "}"]) }
        return text.reduce(into: "") { result, character in
            if markdown.contains(character) { result.append("\\") }
            result.append(character)
        }
    }

    private static func code(_ text: String) -> String {
        let run = text.split(whereSeparator: { $0 != "`" }).map(\.count).max() ?? 0
        let delimiter = String(repeating: "`", count: run + 1)
        let content = text.first == "`" || text.last == "`" ? " \(text) " : text
        return delimiter + content + delimiter
    }
}
