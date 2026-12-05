import AppKit
import Observation

/// The ordered shelf, its selection, and its ownership of the system clipboard.
@MainActor
@Observable
public final class ReferenceClipboard {
    fileprivate struct WindowIdentity: Equatable {
        let windowID: UInt32
        let processID: Int32
        let sessionID: String?
        let feishuTarget: FeishuTarget?
    }

    fileprivate struct FeishuTarget: Equatable {
        let url: String?
        let serial: String?
        let attachment: String?
    }

    public struct Item: Identifiable {
        public let id = UUID()
        public fileprivate(set) var title: String
        public fileprivate(set) var summary: String
        public fileprivate(set) var text: String
        public fileprivate(set) var sessionID: String? = nil
        fileprivate var revision = UUID()
        fileprivate let window: WindowIdentity?
    }

    public struct Selection {
        public let text: String
        fileprivate let items: [Item]

        public var count: Int { items.count }
        public var singleTitle: String? { count == 1 ? items.first?.title : nil }

        public static var dragOperations: NSDragOperation { [.copy, .generic, .move] }

        @MainActor public func dragPasteboardItem() -> NSPasteboardItem {
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            item.setString(text, forType: NSPasteboard.PasteboardType("public.plain-text"))
            return item
        }
    }

    public enum ShelfHandle: Equatable {
        case all(Int)
        case selected(Int)
    }

    public struct Capture {
        public let itemID: Item.ID
        public let pasteboardWriteFailed: Bool
    }

    public private(set) var items: [Item] = []
    public private(set) var selectedIDs: Set<Item.ID> = []
    public private(set) var editingID: Item.ID?
    public private(set) var generation = UUID()

    private let pasteboard: NSPasteboard?
    @ObservationIgnored private var writtenChangeCount: Int?

    /// A nil pasteboard keeps fixtures and offscreen views independent of the system clipboard.
    public init(pasteboard: NSPasteboard? = nil) {
        self.pasteboard = pasteboard
    }

    @discardableResult
    public func add(title: String, text: String, summary: String = "", generation: UUID? = nil) -> Item.ID? {
        guard generation == nil || generation == self.generation else { return nil }
        return append(Item(title: title, summary: summary, text: text.trimmingCharacters(in: .newlines), window: nil))
    }

    /// Resolving a reference can take time. The gesture authorizes writing over the clipboard
    /// it saw, so a newer external copy is preserved even if the reference arrives afterwards.
    @discardableResult
    public func collect(_ reference: WindowReference, generation: UUID, atChangeCount: Int) -> Capture? {
        guard generation == self.generation else { return nil }
        let object = reference.object
        let mail = object?.mail
        let attachment = WindowReference.visibleText(object?.attachment)
        let app = reference.applicationName ?? reference.bundleIdentifier
        let title: String
        let details: [String?]
        if let mail {
            title = WindowReference.visibleText(mail.subject) ?? reference.displayName
            details = ["飞书邮箱", WindowReference.visibleText(mail.sender), WindowReference.visibleText(mail.sentAt)]
        } else if let approval = object?.approval {
            let approvalTitle = WindowReference.visibleText(approval.title)
            title = attachment ?? approvalTitle ?? "飞书审批"
            details = ["飞书审批", attachment == nil ? nil : approvalTitle, approval.serial.map { "编号 \($0)" }]
        } else if object?.kind == .feishu, object?.url != nil {
            let page = WindowReference.visibleText(object?.name)
            title = attachment ?? page ?? reference.displayName
            details = [app, attachment == nil ? nil : page, "窗口 \(reference.windowID)"]
        } else {
            title = reference.displayName
            details = [app, "窗口 \(reference.windowID)"]
        }
        let summary = details.compactMap { $0 }.joined(separator: " · ")
        let sessionID = object?.sessionID
        let target = object.flatMap { object -> FeishuTarget? in
            guard object.kind == .feishu, object.url != nil || object.approval != nil || attachment != nil else { return nil }
            return FeishuTarget(url: object.url, serial: object.approval?.serial, attachment: attachment)
        }
        // The mail header does not expose a stable message ID.
        let identity = mail == nil ? WindowIdentity(windowID: reference.windowID, processID: reference.processID,
                                                    sessionID: sessionID, feishuTarget: target) : nil
        let text = WindowReferenceMarkdown.clipboardText(for: [WindowReferenceMarkdown.window(reference)])
            .trimmingCharacters(in: .newlines)

        let id: Item.ID
        if let identity, let index = items.firstIndex(where: { $0.window == identity }) {
            items[index].title = title
            items[index].summary = summary
            items[index].text = text
            items[index].sessionID = sessionID
            items[index].revision = UUID()
            id = items[index].id
        } else {
            id = append(Item(title: title, summary: summary, text: text, sessionID: sessionID, window: identity))
        }
        return Capture(itemID: id, pasteboardWriteFailed: !syncAll(authorizedChangeCount: atChangeCount))
    }

    private func append(_ item: Item) -> Item.ID {
        items.append(item)
        if editingID == nil { editingID = item.id }
        return item.id
    }

    public func edit(_ id: Item.ID?) {
        editingID = items.first(where: { $0.id == id })?.id ?? items.last?.id
    }

    public func toggleSelection(_ id: Item.ID) {
        guard items.contains(where: { $0.id == id }) else { return }
        if selectedIDs.remove(id) == nil { selectedIDs.insert(id) }
    }

    public func clearSelection() {
        selectedIDs.removeAll()
    }

    public func setText(_ text: String, for id: Item.ID) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].text != text else { return }
        items[index].text = text
        items[index].revision = UUID()
        _ = syncAll()
    }

    public func remove(_ id: Item.ID) {
        remove(ids: [id])
    }

    /// Delete falls back to the latest item when the user hasn't selected any dots.
    public func removeSelectionOrLast() {
        if selectedIDs.isEmpty {
            if let id = items.last?.id { remove(id) }
        } else {
            remove(ids: selectedIDs)
        }
    }

    private func remove(ids: Set<Item.ID>) {
        let previousCount = items.count
        items.removeAll { ids.contains($0.id) }
        guard items.count != previousCount else { return }
        selectedIDs.subtract(ids)
        if let editingID, ids.contains(editingID) { edit(nil) }
        _ = syncAll()
    }

    /// Discards pending captures started before Clear All as well as the dots on screen.
    public func clear() {
        generation = UUID()
        items.removeAll()
        clearSelection()
        editingID = nil
    }

    public var all: Selection? { makeSelection(items) }

    public var ownsPasteboard: Bool {
        guard let writtenChangeCount else { return false }
        return pasteboard?.changeCount == writtenChangeCount
    }

    public var selection: Selection? {
        selectedIDs.isEmpty ? all : makeSelection(items.filter { selectedIDs.contains($0.id) })
    }

    public var shelfHandle: ShelfHandle {
        selectedIDs.isEmpty ? .all(items.count) : .selected(selectedIDs.count)
    }

    public func selection(for id: Item.ID) -> Selection? {
        makeSelection(items.filter { $0.id == id })
    }

    public func sessionID(for id: Item.ID) -> String? {
        items.first(where: { $0.id == id })?.sessionID
    }

    @discardableResult
    public func copySessionID(for id: Item.ID) -> Bool {
        guard let pasteboard, let value = sessionID(for: id) else { return false }
        return write(value, to: pasteboard)
    }

    /// The handle follows the current selection, while an unhighlighted dot lifts only itself.
    public func dragSelection(from id: Item.ID?) -> Selection? {
        guard let id else { return selection }
        return selectedIDs.contains(id) ? selection : selection(for: id)
    }

    public func completeDrag(_ selection: Selection, operation: NSDragOperation,
                             screenPoint: CGPoint, shelfFrame: CGRect, retaining: Bool) {
        guard !operation.isEmpty, !shelfFrame.contains(screenPoint), !retaining else { return }
        let liftedRevisions = Dictionary(uniqueKeysWithValues: selection.items.map { ($0.id, $0.revision) })
        // An edit or a new capture of the same window during the drag belongs to the shelf.
        let consumed = items.filter { liftedRevisions[$0.id] == $0.revision }
        remove(ids: Set(consumed.map(\.id)))
    }

    /// A user explicitly clicked Copy, so this write can take ownership of the clipboard.
    @discardableResult
    public func copy(_ selection: Selection) -> Bool {
        guard let pasteboard else { return false }
        return write(selection.text, to: pasteboard)
    }

    private func makeSelection(_ candidates: [Item]) -> Selection? {
        let valid = candidates.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !valid.isEmpty else { return nil }
        return Selection(text: WindowReferenceMarkdown.joinClipboardBlocks(valid.map(\.text)), items: valid)
    }

    private func syncAll(authorizedChangeCount: Int? = nil) -> Bool {
        guard let pasteboard, let all else { return true }
        let count = pasteboard.changeCount
        guard count == writtenChangeCount || count == authorizedChangeCount else { return true }
        return write(all.text, to: pasteboard)
    }

    private func write(_ text: String, to pasteboard: NSPasteboard) -> Bool {
        let claimedCount = pasteboard.clearContents()
        let wrote = pasteboard.setString(text, forType: .string)
        writtenChangeCount = wrote ? claimedCount : nil
        return wrote
    }
}
