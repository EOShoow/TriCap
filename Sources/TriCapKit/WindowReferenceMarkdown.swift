import Foundation

/// The user-facing clipboard reference retains the URL and the original window's identity.
/// App metadata is treated as literal Markdown text.
public enum WindowReferenceMarkdown {
    public static func clipboardText(for references: [String]) -> String {
        references.map { reference in
            let endsInQuote = reference.split(separator: "\n").last?.hasPrefix("> ") == true
            let closingBreak = endsInQuote ? "\n\n" : "\n"
            return "{\n\(reference)\(closingBreak)}\n"
        }.joined(separator: "\n")
    }

    public static func window(_ reference: WindowReference) -> String {
        let object = reference.object
        let app = singleLine(reference.applicationName) ?? reference.bundleIdentifier
        let title = singleLine(object?.name) ?? singleLine(reference.windowTitle)
        let link = usableLink(object?.url) ?? reference.url
        let location = windowLocation(reference)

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
            return literalList(heading) + "\n" + location
        }

        let heading = literalList([app, title].compactMap { $0 })
        return render([heading, location], object: object, url: nil)
    }

    public static func object(_ reference: WindowObjectReference) -> String {
        let link = usableLink(reference.url)
        let isMessage = reference.messageId != nil || link?.contains("/client/message/") == true
        let fallback = reference.kind == .codex ? "Codex 聊天" : (isMessage ? "飞书消息" : "飞书引用")
        let title = singleLine(reference.name) ?? fallback
        let heading = link.map { hyperlink(title, url: $0) } ?? escape(title)
        return render([heading], object: reference, url: link)
    }

    private static func render(_ heading: [String], object: WindowObjectReference?, url: String?) -> String {
        guard let object else { return heading.joined(separator: "\n") }
        var lines = heading
        let linked = WindowObjectRules.appLink(url)
        let identifiers = [
            ("群", object.chatId, linked?.chatId), ("消息", object.messageId, linked?.messageId),
            ("聊天", object.threadId, linked?.threadId)
        ]
        let details = identifiers.compactMap { label, value, linkedValue -> String? in
            guard let value = singleLine(value), value != linkedValue else { return nil }
            return "\(label) \(code(value))"
        }
        if !details.isEmpty { lines.append(details.joined(separator: " · ")) }

        let selectedPaths = object.paths?.compactMap(WindowObjectRules.filePath) ?? []
        let currentPath = WindowObjectRules.filePath(object.path)
        let workspace = WindowObjectRules.filePath(object.workspace)
        if let workspace, workspace != currentPath, !selectedPaths.contains(workspace) {
            lines.append("工作区 \(code(workspace))")
        }
        if let currentPath, !selectedPaths.isEmpty, !selectedPaths.contains(currentPath),
           !selectedPaths.allSatisfy({ URL(fileURLWithPath: $0).deletingLastPathComponent().path == currentPath }) {
            lines.append("目录 \(code(currentPath))")
        }
        let paths = selectedPaths.isEmpty ? [currentPath].compactMap { $0 } : selectedPaths
        if paths.count > 1 { lines.append("") }
        for path in paths {
            var value = code(path)
            if let line = object.line, path == object.path {
                value += " 第 \(line) 行"
                if let end = object.endLine, end > line { value += "至第 \(end) 行" }
            }
            lines.append(paths.count > 1 ? "- \(value)" : value)
        }
        if let selection = WindowReference.visibleText(object.selectedText) {
            let quote = selection.components(separatedBy: .newlines).map { "> \(escape($0))" }
            lines.append("")
            lines.append(contentsOf: quote)
        }
        return lines.joined(separator: "\n")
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
        return parts.filter { seen.insert($0).inserted }.map(escape).joined(separator: " · ")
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

    private static func escape(_ text: String) -> String {
        let markdown: Set<Character> = ["\\", "[", "]", "`", "*", "_", "~", "<", ">", "&", "#", "|"]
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
