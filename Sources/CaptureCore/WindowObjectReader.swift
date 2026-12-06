import AppKit
import ApplicationServices
import Foundation
import TriCapKit

@MainActor
public enum WindowObjectReader {
    public struct Snapshot: Sendable {
        public let window: WindowCandidate
        public let url: String?
        public let automationDenied: Bool
        let object: WindowObjectReference?
        let exactFeishuGroup: String?
        let editorApp: String?
        let sessionTitle: String?
        let remotePID: pid_t?

        public func resolve() async -> WindowObjectReference? {
            if let remotePID {
                let fallback = object
                return await RemoteWindowContext.read(pid: remotePID, fallback: fallback)
            }
            var resolved = object
            if let editorApp, var editor = await EditorWindowContext.read(app: editorApp) {
                if editor.conversationId == nil { editor.conversationId = resolved?.conversationId }
                if editor.name == nil { editor.name = resolved?.name }
                resolved = editor
            }
            if var result = resolved, (result.kind == .antigravity || editorApp == "com.google.antigravity"),
               result.conversationId == nil {
                let lookupTitle = sessionTitle ?? (result.kind == .antigravity ? result.name : nil) ?? window.title
                if let match = await SessionIDLookup.antigravityConversation(windowTitle: lookupTitle) {
                    result.conversationId = match.id
                    if result.kind == .antigravity { result.name = match.title }
                    return result
                }
                return result
            }
            if var result = resolved, result.kind == .codex, result.threadId == nil {
                if let match = await SessionIDLookup.codexThreadID(title: result.name ?? window.title,
                                                                   workspacePath: result.workspace) {
                    result.threadId = match.id
                    result.name = match.title
                    return result
                }
                return result
            }
            guard var result = resolved, result.chatId == nil, let exactFeishuGroup else { return resolved }
            result.chatId = await FeishuGroupLookup.id(exactName: exactFeishuGroup)
            return result
        }
    }

    /// `pointerLocation` is the position at the shortcut in AX global top-left coordinates.
    public static func read(_ candidate: WindowCandidate, pointerLocation: CGPoint? = nil) -> Snapshot {
        let ax = WindowAccessibility(candidate: candidate)
        let bundleID = candidate.bundleIdentifier ?? ""
        let preferAXTitle = ["com.google.antigravity", "com.google.antigravity-ide", "com.openai.codex", "com.openai.chat"]
            .contains(bundleID)
        let resolvedTitle = preferAXTitle ? (ax?.title ?? candidate.title) : (candidate.title ?? ax?.title)
        let window = withWindowTitle(candidate, resolvedTitle)
        var object: WindowObjectReference?
        var exactFeishuGroup: String?
        var editorApp: String?
        var sessionTitle: String?
        var remotePID: pid_t?
        var page: String?
        var automationDenied = false

        switch bundleID {
        case "com.tencent.xinWeChat", "com.tencent.WeChat", "com.tencent.flue.WeChatAppEx", "com.tencent.xinWeChat.xplayer":
            object = WindowObjectReference(kind: .wechat)
            object?.name = WindowObjectRules.label(window.title)
        case "com.electron.lark", "com.bytedance.ee.lark":
            (object, exactFeishuGroup) = feishu(window, ax, pointerLocation: pointerLocation)
        case "com.apple.finder":
            let selection = FinderWindowSelection.read(for: window)
            object = WindowObjectReference(kind: .finder)
            object?.path = selection.folder
            object?.paths = selection.paths.isEmpty ? nil : selection.paths
            automationDenied = selection.permissionDenied
        case "com.zentraedi.zspaceMacApp":
            object = nas(window, ax)
        case "com.openai.codex", "com.openai.chat":
            object = codex(window, ax)
        case "com.google.antigravity", "com.google.antigravity-ide":
            editorApp = "com.google.antigravity"
            sessionTitle = WindowObjectRules.cleanAntigravityTitle(window.title)
            object = antigravity(window, ax, pointerLocation: pointerLocation)
        case "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders":
            editorApp = bundleID
            object = WindowObjectReference(kind: .editor)
            object?.name = WindowObjectRules.label(window.title)
            object?.path = WindowObjectRules.filePath(ax?.document)
        case "local.xjgh.monitor-vnc", "local.xjgh.monitor-vnc.rdp", "com.tigervnc.tigervnc":
            remotePID = window.processID
            object = RemoteWindowContext.outerWindow(window)
        default:
            let browser = BrowserWindowURL.read(for: window)
            page = browser.url
            automationDenied = browser.permissionDenied
            if page != nil || browser.localConversationID != nil {
                object = WindowObjectReference(kind: .browser)
                object?.url = page
                if let conversationID = browser.localConversationID {
                    object?.conversationId = conversationID
                    if page == nil {
                        object?.name = WindowObjectRules.cleanAntigravityTitle(window.title)
                            ?? WindowObjectRules.label(window.title)
                    }
                }
                // The AX web area must identify the same page. A selected address bar,
                // password field, or text from a different tab is never used.
                if let page, BrowserPageReference.webURL(ax?.document) == page { object?.selectedText = ax?.selectedText }
            }
        }
        return Snapshot(window: window, url: page, automationDenied: automationDenied, object: object,
                        exactFeishuGroup: exactFeishuGroup, editorApp: editorApp, sessionTitle: sessionTitle,
                        remotePID: remotePID)
    }

    private static func withWindowTitle(_ window: WindowCandidate, _ title: String?) -> WindowCandidate {
        WindowCandidate(id: window.id, frame: window.frame, level: window.level,
                        isOnScreen: window.isOnScreen, bundleIdentifier: window.bundleIdentifier, title: title,
                        applicationName: window.applicationName, processID: window.processID,
                        stackingIndex: window.stackingIndex)
    }

    private static func feishu(_ window: WindowCandidate, _ ax: WindowAccessibility?,
                               pointerLocation: CGPoint?) -> (WindowObjectReference, String?) {
        var result = WindowObjectReference(kind: .feishu)
        result.name = WindowObjectRules.label(window.title)
        guard let ax else { return (result, nil) }

        let tree = FeishuPenetrationReader.Tree<AXUIElement>(
            children: { ax.children($0, limit: 16) }, role: ax.role,
            url: { ax.string($0, kAXURLAttribute) }, title: { ax.string($0, kAXTitleAttribute) },
            text: { ax.string($0, kAXValueAttribute) ?? ax.string($0, kAXTitleAttribute) },
            markers: ax.pageMarkers, same: { CFEqual($0, $1) }
        )
        let hit = pointerLocation.map(ax.hitChain(at:)) ?? []
        let conversation: [AXUIElement]
        switch FeishuPenetrationReader.read(in: ax.window, at: hit, focused: { ax.focusedChain(limit: 24) }, tree: tree) {
        case .page(let page):
            return (page, nil)
        case .mail(let area):
            result.mail = FeishuMailReader.read(area, in: ax)
            return (result, nil)
        case .conversation(let chain):
            conversation = chain
        }
        for element in conversation {
            let identifier = ax.string(element, kAXIdentifierAttribute)
            result.chatId = result.chatId ?? WindowObjectRules.feishuID(identifier, prefix: "oc_")
            result.messageId = result.messageId ?? WindowObjectRules.feishuID(identifier, prefix: "om_")
            result.url = result.url ?? feishuConversationLink(ax.string(element, kAXURLAttribute))
                ?? feishuConversationLink(ax.string(element, kAXDocumentAttribute))
            let labels = [ax.string(element, kAXTitleAttribute), ax.string(element, kAXDescriptionAttribute)]
            if labels.contains(where: { $0?.replacingOccurrences(of: " ", with: "").lowercased() == "群id" }),
               let id = WindowObjectRules.feishuID(ax.string(element, kAXValueAttribute), prefix: "oc_") {
                result.chatId = id
            }
        }
        if let link = WindowObjectRules.appLink(result.url), link.kind == .feishu {
            result.chatId = result.chatId ?? link.chatId
            result.messageId = result.messageId ?? link.messageId
        }
        if let (group, identifier) = feishuSelectedGroup(ax) {
            result.name = group ?? result.name
            result.chatId = result.chatId ?? identifier
            return (result, group)
        }
        return (result, nil)
    }

    private static func feishuSelectedGroup(_ ax: WindowAccessibility) -> (String?, String?)? {
        let conversationLists: Set<String> = ["会话列表", "消息列表", "聊天列表", "chat list", "conversation list"]
        return ax.firstDescendant(limit: 250) { element in
            guard let role = ax.role(element) else { return nil }
            let title = ax.string(element, kAXTitleAttribute) ?? ax.string(element, kAXDescriptionAttribute)
            if [kAXTextFieldRole, kAXStaticTextRole].contains(role),
               let title, ["群id", "groupid", "chatid"].contains(title.filter { !$0.isWhitespace }.lowercased()),
               let identifier = WindowObjectRules.feishuID(ax.string(element, kAXValueAttribute), prefix: "oc_") {
                return (nil, identifier)
            }
            guard [kAXListRole, kAXOutlineRole, kAXTableRole, kAXGroupRole].contains(role),
                  let title, conversationLists.contains(title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) else {
                return nil
            }
            let rows = ax.children(element, kAXSelectedRowsAttribute, limit: 2)
            let active = rows.isEmpty ? ax.children(element, kAXSelectedChildrenAttribute, limit: 2) : rows
            guard active.count == 1, let row = active.first else { return nil }
            let identifier = WindowObjectRules.feishuID(ax.string(row, kAXIdentifierAttribute), prefix: "oc_")
            // The row's title is used as a query. A description can contain a preview of the latest message.
            let name = WindowObjectRules.label(ax.string(row, kAXTitleAttribute), limit: 100)
            if name == nil && identifier == nil { return nil }
            return (name, identifier)
        }
    }

    private static func feishuConversationLink(_ raw: String?) -> String? {
        guard let link = WindowObjectRules.appLink(raw), link.kind == .feishu, link.approval == nil, let url = link.url,
              URLComponents(string: url)?.path.hasPrefix("/client/") == true else { return nil }
        return url
    }

    private static func antigravity(_ window: WindowCandidate, _ ax: WindowAccessibility?,
                                    pointerLocation: CGPoint?) -> WindowObjectReference {
        var result = WindowObjectReference(kind: .antigravity)
        result.name = WindowObjectRules.cleanAntigravityTitle(window.title) ?? WindowObjectRules.label(window.title)
        result.path = WindowObjectRules.filePath(ax?.document)
        guard let ax else { return result }

        let priorityElements = (pointerLocation.map(ax.hitChain(at:)) ?? []) + ax.focusedChain(limit: 24)
        var seen: [AXUIElement] = []
        var candidates: [WindowObjectRules.AntigravityWebAreaCandidate] = []

        func extractCandidate(from element: AXUIElement, isPriority: Bool) -> WindowObjectRules.AntigravityWebAreaCandidate? {
            guard ax.role(element) == "AXWebArea",
                  !seen.contains(where: { CFEqual($0, element) }),
                  let id = WindowObjectRules.antigravityConversationID(from: ax.string(element, kAXURLAttribute)) else {
                return nil
            }
            let title = WindowObjectRules.cleanAntigravityTitle(ax.string(element, kAXTitleAttribute))
            let frame = ax.frame(of: element)
            if title != nil && frame != nil {
                seen.append(element)
            }
            return .init(
                conversationID: id,
                title: title,
                frame: frame,
                isPriority: isPriority,
                order: candidates.count
            )
        }

        for element in priorityElements {
            if let candidate = extractCandidate(from: element, isPriority: true) {
                candidates.append(candidate)
            }
        }
        // Single-pass scan extracts attributes immediately while within the AX deadline.
        let scan = ax.descendants(limit: 400, childLimit: 64) { element -> WindowObjectRules.AntigravityWebAreaCandidate? in
            extractCandidate(from: element, isPriority: false)
        }
        candidates.append(contentsOf: scan.matches)

        if let selected = WindowObjectRules.selectAntigravityWebArea(
            candidates: candidates,
            windowTitle: window.title,
            scanComplete: scan.complete
        ) {
            result.conversationId = selected.conversationID
            result.name = selected.title ?? result.name
        }
        return result
    }

    private static func codex(_ window: WindowCandidate, _ ax: WindowAccessibility?) -> WindowObjectReference {
        var result = WindowObjectReference(kind: .codex)
        result.name = WindowObjectRules.label(window.title)
        result.workspace = WindowObjectRules.filePath(window.title)
        guard let ax else { return result }
        for element in ax.focusedChain {
            let directURL = ax.string(element, kAXDocumentAttribute) ?? ax.string(element, kAXURLAttribute)
            guard let link = WindowObjectRules.appLink(directURL), link.kind == .codex else { continue }
            result.threadId = link.threadId
            result.url = link.url
            return result
        }
        if let toolbarTitle = codexToolbarTitle(ax) {
            result.name = toolbarTitle
        }
        return result
    }

    private static func codexToolbarTitle(_ ax: WindowAccessibility) -> String? {
        let toolbarNames: Set<String> = ["聊天工具栏", "chat toolbar"]
        return ax.firstDescendant(limit: 160) { element in
            guard ax.role(element) == kAXToolbarRole,
                  let title = ax.string(element, kAXTitleAttribute) ?? ax.string(element, kAXDescriptionAttribute),
                  toolbarNames.contains(title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) else {
                return nil
            }
            var queue = ax.children(element, limit: 20)
            var index = 0
            while index < queue.count, index < 40 {
                let node = queue[index]
                if ax.role(node) == kAXStaticTextRole,
                   let text = WindowObjectRules.label(ax.string(node, kAXValueAttribute) ?? ax.string(node, kAXTitleAttribute)) {
                    return text
                }
                if queue.count < 40 { queue += ax.children(node, limit: min(10, 40 - queue.count)) }
                index += 1
            }
            return nil
        }
    }

    private static func nas(_ window: WindowCandidate, _ ax: WindowAccessibility?) -> WindowObjectReference {
        var result = WindowObjectReference(kind: .nas)
        result.name = WindowObjectRules.label(window.title)
        guard let ax else { return result }
        result.path = WindowObjectRules.filePath(ax.document)
        if let document = ax.document, let parts = URLComponents(string: document),
           ["smb", "afp", "zspace"].contains(parts.scheme?.lowercased() ?? ""),
           parts.user == nil, parts.password == nil, parts.host != nil {
            result.url = document
        }
        for element in ax.focusedChain {
            let rows = ax.children(element, kAXSelectedRowsAttribute, limit: 16)
            let items = rows.isEmpty ? ax.children(element, kAXSelectedChildrenAttribute, limit: 16) : rows
            guard !items.isEmpty else { continue }
            let paths = items.compactMap { WindowObjectRules.filePath(ax.string($0, kAXURLAttribute)) }
            if !paths.isEmpty { result.paths = paths }
            if items.count == 1 {
                result.name = WindowObjectRules.label(ax.string(items[0], kAXTitleAttribute)) ?? result.name
            }
            break
        }
        return result
    }
}
