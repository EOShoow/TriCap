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
        let remotePID: pid_t?

        public func resolve() async -> WindowObjectReference? {
            if let remotePID {
                let fallback = object
                return await RemoteWindowContext.read(pid: remotePID, fallback: fallback)
            }
            if let editorApp, let editor = await EditorWindowContext.read(app: editorApp) { return editor }
            guard var result = object, result.chatId == nil, let exactFeishuGroup else { return object }
            result.chatId = await FeishuGroupLookup.id(exactName: exactFeishuGroup)
            return result
        }
    }

    public static func read(_ candidate: WindowCandidate) -> Snapshot {
        let ax = WindowAccessibility(candidate: candidate)
        let window = withWindowTitle(candidate, candidate.title ?? ax?.title)
        let bundleID = window.bundleIdentifier ?? ""
        var object: WindowObjectReference?
        var exactFeishuGroup: String?
        var editorApp: String?
        var remotePID: pid_t?
        var page: String?
        var automationDenied = false

        switch bundleID {
        case "com.tencent.xinWeChat", "com.tencent.WeChat", "com.tencent.flue.WeChatAppEx", "com.tencent.xinWeChat.xplayer":
            object = WindowObjectReference(kind: .wechat)
            object?.name = WindowObjectRules.label(window.title)
        case "com.electron.lark", "com.bytedance.ee.lark":
            (object, exactFeishuGroup) = feishu(window, ax)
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
        case "com.google.antigravity", "com.google.antigravity-ide", "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders":
            editorApp = bundleID == "com.google.antigravity-ide" ? "com.google.antigravity" : bundleID
            object = WindowObjectReference(kind: bundleID == "com.google.antigravity" ? .antigravity : .editor)
            object?.name = WindowObjectRules.label(window.title)
            object?.path = WindowObjectRules.filePath(ax?.document)
        case "local.xjgh.monitor-vnc", "local.xjgh.monitor-vnc.rdp", "com.tigervnc.tigervnc":
            remotePID = window.processID
            object = RemoteWindowContext.outerWindow(window)
        default:
            let browser = BrowserWindowURL.read(for: window)
            page = browser.url
            automationDenied = browser.permissionDenied
            if let page {
                object = WindowObjectReference(kind: .browser)
                object?.url = page
                // The AX web area must identify the same page. A selected address bar,
                // password field, or text from a different tab is never used.
                if BrowserPageReference.webURL(ax?.document) == page { object?.selectedText = ax?.selectedText }
            }
        }
        return Snapshot(window: window, url: page, automationDenied: automationDenied, object: object,
                        exactFeishuGroup: exactFeishuGroup, editorApp: editorApp, remotePID: remotePID)
    }

    private static func withWindowTitle(_ window: WindowCandidate, _ title: String?) -> WindowCandidate {
        WindowCandidate(id: window.id, frame: window.frame, level: window.level,
                        isOnScreen: window.isOnScreen, bundleIdentifier: window.bundleIdentifier, title: title,
                        applicationName: window.applicationName, processID: window.processID,
                        stackingIndex: window.stackingIndex)
    }

    private static func feishu(_ window: WindowCandidate, _ ax: WindowAccessibility?) -> (WindowObjectReference, String?) {
        var result = WindowObjectReference(kind: .feishu)
        result.name = WindowObjectRules.label(window.title)
        guard let ax else { return (result, nil) }
        for element in ax.focusedChain {
            let identifier = ax.string(element, kAXIdentifierAttribute)
            result.chatId = result.chatId ?? WindowObjectRules.feishuID(identifier, prefix: "oc_")
            result.messageId = result.messageId ?? WindowObjectRules.feishuID(identifier, prefix: "om_")
            result.url = result.url ?? feishuLink(ax.string(element, kAXURLAttribute))
            let labels = [ax.string(element, kAXTitleAttribute), ax.string(element, kAXDescriptionAttribute)]
            if labels.contains(where: { $0?.replacingOccurrences(of: " ", with: "").lowercased() == "群id" }),
               let id = WindowObjectRules.feishuID(ax.string(element, kAXValueAttribute), prefix: "oc_") {
                result.chatId = id
            }
        }
        result.url = result.url ?? feishuLink(ax.document)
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
        return ax.firstDescendant(limit: 120) { element in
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

    static func feishuLink(_ raw: String?) -> String? {
        guard let link = WindowObjectRules.appLink(raw), link.kind == .feishu else { return nil }
        return link.url
    }

    private static func codex(_ window: WindowCandidate, _ ax: WindowAccessibility?) -> WindowObjectReference {
        var result = WindowObjectReference(kind: .codex)
        result.name = WindowObjectRules.label(window.title)
        guard let ax else { return result }
        for element in ax.focusedChain {
            let directURL = ax.string(element, kAXDocumentAttribute) ?? ax.string(element, kAXURLAttribute)
            guard let link = WindowObjectRules.appLink(directURL), link.kind == .codex else { continue }
            result.threadId = link.threadId
            result.url = link.url
            return result
        }
        return result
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
