import Darwin
import Foundation

/// Optional metadata about the item visible in a window when the user copies its reference.
public struct WindowObjectReference: Equatable, Sendable, Encodable {
    public enum Kind: String, Sendable, Encodable {
        case wechat, feishu, browser, finder, nas, codex, antigravity, editor, remoteDesktop
    }

    public let kind: Kind
    public var name: String?
    public var url: String?
    public var paths: [String]?
    public var path: String?
    public var workspace: String?
    public var threadId: String?
    public var conversationId: String?
    public var chatId: String?
    public var messageId: String?
    public var mail: FeishuMailReference?
    public var approval: FeishuApprovalReference?
    public var attachment: String?
    public var selectedText: String?
    public var line: Int?
    public var endLine: Int?
    public var remote: RemoteWindowReference?

    public init(kind: Kind) { self.kind = kind }

    /// The primary session identifier across Antigravity, Codex, and Feishu chats.
    public var sessionID: String? {
        WindowReference.visibleText(conversationId)
            ?? WindowReference.visibleText(threadId)
            ?? WindowReference.visibleText(chatId)
    }

    public func json() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
            .replacingOccurrences(of: "`", with: "\\u0060")
    }
}

public struct FeishuMailReference: Equatable, Sendable, Encodable {
    public let subject: String
    public let sender: String?
    public let sentAt: String?

    public init(subject: String, sender: String? = nil, sentAt: String? = nil) {
        self.subject = subject
        self.sender = sender
        self.sentAt = sentAt
    }
}

public struct FeishuApprovalReference: Equatable, Sendable, Encodable {
    public let title: String?
    public let serial: String?

    public init(title: String? = nil, serial: String? = nil) {
        self.title = title
        self.serial = serial
    }
}

public struct RemoteWindowReference: Equatable, Sendable, Codable {
    public enum Transport: String, Sendable, Codable { case vnc, rdp }

    public let host: String
    public let transport: Transport
    public let sessionId: String?
    public let windowId: String?
    public let app: String?
    public let title: String?

    public init(host: String, transport: Transport, sessionId: String? = nil,
                windowId: String? = nil, app: String? = nil, title: String? = nil) {
        self.host = host
        self.transport = transport
        self.sessionId = sessionId
        self.windowId = windowId
        self.app = app
        self.title = title
    }
}

public enum WindowObjectRules {
    private static let feishuDomains = ["feishu.cn", "larksuite.com", "larkoffice.com"]
    private static let feishuPaths = [
        "/client/", "/docx/", "/wiki/", "/sheets/", "/base/", "/drive/",
        "/desktop/", "/approval/", "/file/", "/minutes/", "/mindnotes/", "/slides/", "/task-detail/",
    ]

    public static func appLink(_ raw: String?) -> WindowObjectReference? {
        guard let raw, (1...4096).contains(raw.utf8.count) else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var feishu = WindowObjectReference(kind: .feishu)
        if let id = feishuID(text, prefix: "oc_") {
            feishu.chatId = id
            return feishu
        }
        if let id = feishuID(text, prefix: "om_") {
            feishu.messageId = id
            return feishu
        }
        guard let parts = URLComponents(string: text), let host = parts.host?.lowercased(),
              parts.user == nil, parts.password == nil, parts.port == nil else { return nil }
        if parts.scheme == "codex", host == "threads", let id = UUID(uuidString: String(parts.path.dropFirst())) {
            var codex = WindowObjectReference(kind: .codex)
            let thread = id.uuidString.lowercased()
            codex.threadId = thread
            codex.url = "codex://threads/\(thread)"
            return codex
        }
        let approvalPath = parts.path.contains("/approval/") || parts.path.contains("/task-detail/")
        guard parts.scheme?.lowercased() == "https", let url = BrowserPageReference.webURL(text),
              feishuDomains.contains(where: {
                  host == $0 || host.hasSuffix(".\($0)")
              }), approvalPath || feishuPaths.contains(where: { parts.path.hasPrefix($0) }) else { return nil }
        feishu.url = url
        let fragmentPath = parts.fragment?.split(separator: "?", maxSplits: 1).first ?? ""
        let approvalRoute = approvalPath || fragmentPath.contains("/approval/") || fragmentPath.contains("/task-detail/")
        if approvalRoute || feishuDomains.contains(where: { host == "approval.\($0)" }) {
            feishu.approval = FeishuApprovalReference()
        }
        if parts.path.hasPrefix("/client/") {
            let items = parts.queryItems ?? []
            feishu.chatId = uniqueFeishuID(items, names: ["openChatId", "chat_id"], prefix: "oc_")
            feishu.messageId = uniqueFeishuID(items, names: ["messageId", "message_id", "openMessageId"], prefix: "om_")
        }
        return feishu
    }

    private static func uniqueFeishuID(_ items: [URLQueryItem], names: Set<String>, prefix: String) -> String? {
        let values = Set(items.filter { names.contains($0.name) }.compactMap { feishuID($0.value, prefix: prefix) })
        return values.count == 1 ? values.first : nil
    }

    public static func label(_ value: String?, limit: Int = 300) -> String? {
        guard let value, value.utf8.count <= limit * 4 else { return nil }
        return WindowReference.visibleText(String(value.prefix(limit)))
    }

    public static func filePath(_ value: String?) -> String? {
        guard let value, value.utf8.count <= 4096,
              !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        if value.hasPrefix("/") { return value }
        guard let url = URL(string: value), url.isFileURL,
              url.host == nil || url.host == "" || url.host == "localhost",
              url.query == nil, url.fragment == nil else { return nil }
        return url.path.hasPrefix("/") ? url.path : nil
    }

    public static func feishuID(_ raw: String?, prefix: String) -> String? {
        guard let raw, ["oc_", "om_"].contains(prefix), raw.hasPrefix(prefix),
              (4...96).contains(raw.utf8.count), raw.dropFirst(prefix.count).allSatisfy({ char in
                  char.isASCII && (char.isLetter || char.isNumber || char == "_")
              }) else { return nil }
        return raw
    }

    public struct AntigravityWebAreaCandidate: Equatable, Sendable {
        public let conversationID: String
        public let title: String?
        public let frame: CGRect?
        public let isPriority: Bool
        public let order: Int

        public init(conversationID: String, title: String? = nil, frame: CGRect? = nil,
                    isPriority: Bool = false, order: Int = 0) {
            self.conversationID = conversationID
            self.title = title
            self.frame = frame
            self.isPriority = isPriority
            self.order = order
        }

        var isVisible: Bool {
            guard let frame else { return true }
            return frame.width > 10 && frame.height > 10
        }

        var area: CGFloat {
            guard let frame else { return 0 }
            return max(0, frame.width) * max(0, frame.height)
        }
    }

    /// Extracts an Antigravity conversation UUID from its local AXWebArea URL (`https://127.0.0.1:<port>/c/<uuid>`),
    /// or optionally from a private/LAN/Tailscale browser URL carrying `?project=<uuid>`.
    public static func antigravityConversationID(from rawURL: String?, allowPrivateHostWithProject: Bool = false) -> String? {
        guard let rawURL, (1...4096).contains(rawURL.utf8.count),
              let parts = URLComponents(string: rawURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host?.lowercased(),
              parts.user == nil, parts.password == nil else { return nil }
        let bareHost = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let isLoopback = ["127.0.0.1", "localhost", "::1"].contains(bareHost)
        if !isLoopback {
            guard allowPrivateHostWithProject,
                  isPrivateOrLocalHost(host),
                  let project = parts.queryItems?.first(where: { $0.name == "project" })?.value,
                  UUID(uuidString: project) != nil else {
                return nil
            }
        }
        let segments = parts.path.split(separator: "/", omittingEmptySubsequences: true)
        guard segments.count == 2, segments[0] == "c", let uuid = UUID(uuidString: String(segments[1])) else {
            return nil
        }
        return uuid.uuidString.lowercased()
    }

    private static func isPrivateOrLocalHost(_ host: String) -> Bool {
        let stripped = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard !stripped.isEmpty else { return false }

        var ipv4 = in_addr()
        if inet_pton(AF_INET, stripped, &ipv4) == 1 {
            let value = UInt32(bigEndian: ipv4.s_addr)
            let b0 = (value >> 24) & 0xFF
            let b1 = (value >> 16) & 0xFF
            switch (b0, b1) {
            case (10, _), (192, 168): return true
            case (172, 16...31): return true
            case (100, 64...127): return true
            default: return false
            }
        }

        var ipv6 = in6_addr()
        if inet_pton(AF_INET6, stripped, &ipv6) == 1 {
            let bytes = withUnsafeBytes(of: &ipv6) { Array($0) }
            // ULA fc00::/7 (includes Tailscale fd7a:115c:a1e0::/48) or link-local fe80::/10
            let isULA = (bytes[0] & 0xFE) == 0xFC
            let isLinkLocal = bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80
            return isULA || isLinkLocal
        }

        // Reject malformed bracketed/colon strings that aren't valid IPv6 literals.
        guard !host.contains("["), !host.contains("]"), !host.contains(":") else { return false }
        if host.hasSuffix(".local") { return host.count > 6 }
        // Single-label LAN / Tailscale MagicDNS hostname (e.g. eoshow-mini).
        if !host.contains(".") {
            return host.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
        return false
    }

    public static func cleanAntigravityTitle(_ raw: String?) -> String? {
        guard var title = label(raw) else { return nil }
        for suffix in [" - Antigravity", " — Antigravity"] where title.hasSuffix(suffix) {
            if let shortened = label(String(title.dropLast(suffix.count))) { title = shortened }
        }
        return title
    }

    /// Returns normalized Antigravity title candidates for database lookup, ordered from most specific to workspace-stripped.
    public static func antigravityTitleCandidates(from raw: String?) -> [String] {
        guard let cleaned = cleanAntigravityTitle(raw), cleaned.lowercased() != "antigravity" else { return [] }
        var result = [cleaned]
        if let stripped = workspaceStrippedAntigravityTitle(cleaned), !result.contains(stripped) {
            result.append(stripped)
        }
        return result
    }

    private static func workspaceStrippedAntigravityTitle(_ cleaned: String) -> String? {
        guard let separatorRange = cleaned.range(of: " - ", options: .backwards) else { return nil }
        let prefix = String(cleaned[..<separatorRange.lowerBound])
        guard let stripped = label(prefix), stripped.count >= 2 else { return nil }
        return stripped
    }

    /// Selects the active Antigravity conversation AXWebArea among multiple tabs/panes.
    /// Accepts a tier only when matching candidates map to a single unique conversation ID;
    /// returns `nil` on ambiguity or title conflict so DB lookup by `windowTitle` can resolve it safely.
    public static func selectAntigravityWebArea(
        candidates: [AntigravityWebAreaCandidate],
        windowTitle: String?,
        scanComplete: Bool = true
    ) -> AntigravityWebAreaCandidate? {
        guard !candidates.isEmpty else { return nil }
        let visible = candidates.filter(\.isVisible)
        let pool = visible.isEmpty ? candidates : visible

        let cleanedWindow = cleanAntigravityTitle(windowTitle)
        let specificWindowTitle = (cleanedWindow?.lowercased() == "antigravity") ? nil : cleanedWindow

        func best(_ items: [AntigravityWebAreaCandidate]) -> AntigravityWebAreaCandidate? {
            items.max { lhs, rhs in
                if lhs.isPriority != rhs.isPriority { return !lhs.isPriority && rhs.isPriority }
                if lhs.area != rhs.area { return lhs.area < rhs.area }
                return lhs.order < rhs.order
            }
        }

        func uniqueIDBest(_ items: [AntigravityWebAreaCandidate]) -> (found: AntigravityWebAreaCandidate?, ambiguous: Bool) {
            let ids = Set(items.map(\.conversationID))
            if ids.count == 1 { return (best(items), false) }
            return (nil, ids.count > 1)
        }

        if let target = specificWindowTitle {
            // Tier 1: exact match on full cleaned title (no workspace stripping)
            let fullExact = pool.filter { cleanAntigravityTitle($0.title) == target }
            let t1 = uniqueIDBest(fullExact)
            if let hit = t1.found, scanComplete || hit.isPriority { return hit }
            if t1.ambiguous { return nil }

            // If the AX scan was truncated/timed out, do not infer uniqueness on fuzzy tiers.
            guard scanComplete else { return nil }

            // Tier 2: exact match after stripping trailing " - <workspace>" on ONE side only
            // (never match "Plan - Alpha" against "Plan - Beta" by stripping both sides).
            let targetStripped = workspaceStrippedAntigravityTitle(target)
            let strippedExact = pool.filter { candidate in
                guard let cFull = cleanAntigravityTitle(candidate.title) else { return false }
                let cStripped = workspaceStrippedAntigravityTitle(cFull)
                if let cStripped, cStripped == target { return true }
                if let targetStripped, cFull == targetStripped { return true }
                return false
            }
            let t2 = uniqueIDBest(strippedExact)
            if let hit = t2.found { return hit }
            if t2.ambiguous { return nil }

            // Tier 3: truncated prefix match ("..." or "…")
            let prefixMatches = pool.filter { titleMatchesPrefix($0.title, target: target) }
            let t3 = uniqueIDBest(prefixMatches)
            if let hit = t3.found { return hit }
            return nil
        }

        // Window title is absent or generic ("Antigravity"): never guess a non-priority cached web area;
        // check all priority candidates BEFORE size filtering so a conflicting zero-size focus/pointer hit is never silently dropped.
        let allPriority = candidates.filter(\.isPriority)
        let allPriorityResult = uniqueIDBest(allPriority)
        guard !allPriorityResult.ambiguous, allPriorityResult.found != nil else { return nil }
        return uniqueIDBest(pool.filter(\.isPriority)).found
    }

    private static func titleMatchesPrefix(_ candidateRaw: String?, target: String) -> Bool {
        let candidateTitles = antigravityTitleCandidates(from: candidateRaw)
        guard !candidateTitles.isEmpty else { return false }
        let targetCandidates = antigravityTitleCandidates(from: target)
        for c in candidateTitles {
            for t in targetCandidates {
                if let prefix = truncatedTitlePrefix(of: t), c.hasPrefix(prefix) { return true }
                if let prefix = truncatedTitlePrefix(of: c), t.hasPrefix(prefix) { return true }
            }
        }
        return false
    }

    private static func truncatedTitlePrefix(of title: String) -> String? {
        let raw: String?
        if title.hasSuffix("...") {
            raw = label(String(title.dropLast(3)))
        } else if title.hasSuffix("…") {
            raw = label(String(title.dropLast(1)))
        } else {
            raw = nil
        }
        guard let prefix = raw, prefix.count >= 4 else { return nil }
        return prefix
    }

    /// Matches a window or toolbar title against `(id, title)` candidates only when the result is unique.
    /// Supports exact match first, then unique prefix match when the visible title ends with `...` or `…`.
    public static func uniqueSessionID(
        matchingWindowTitle rawTitle: String?,
        in candidates: [(id: String, title: String)]
    ) -> (id: String, title: String)? {
        guard let target = label(rawTitle) else { return nil }
        var normalized: [(id: String, title: String)] = []
        normalized.reserveCapacity(candidates.count)
        for item in candidates {
            guard let id = label(item.id, limit: 128), let title = label(item.title) else { continue }
            normalized.append((id: id, title: title))
        }
        let exact = normalized.filter { $0.title == target }
        let exactIDs = Set(exact.map(\.id))
        if exactIDs.count == 1, let match = exact.first { return match }
        if exactIDs.count > 1 { return nil }

        let truncatedPrefix: String?
        if target.hasSuffix("...") {
            truncatedPrefix = label(String(target.dropLast(3)))
        } else if target.hasSuffix("…") {
            truncatedPrefix = label(String(target.dropLast(1)))
        } else {
            truncatedPrefix = nil
        }
        guard let prefix = truncatedPrefix, prefix.count >= 4 else { return nil }
        let prefixed = normalized.filter { $0.title.hasPrefix(prefix) }
        let prefixedIDs = Set(prefixed.map(\.id))
        guard prefixedIDs.count == 1, let match = prefixed.first else { return nil }
        return match
    }

    /// A fuzzy search is only useful when all results were read and one joined group exactly matches.
    public static func exactChatID(in data: Data, named name: String) -> String? {
        struct Group: Decodable { let chat_id: String; let name: String; let is_member: Bool? }
        struct Page: Decodable { let chats: [Group]; let has_more: Bool? }
        struct Pagination: Decodable { let complete: Bool }
        struct Meta: Decodable { let pagination: Pagination? }
        struct Response: Decodable { let ok: Bool; let data: Page; let meta: Meta? }
        guard let response = try? JSONDecoder().decode(Response.self, from: data), response.ok,
              response.data.has_more != true,
              response.meta?.pagination?.complete ?? (response.data.has_more == false) else { return nil }
        let matches = response.data.chats.filter { $0.is_member != false && label($0.name) == name }
        guard matches.count == 1 else { return nil }
        return feishuID(matches[0].chat_id, prefix: "oc_")
    }
}
