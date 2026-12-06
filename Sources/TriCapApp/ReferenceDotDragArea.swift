import AppKit
import SwiftUI
import TriCapKit

struct ReferenceDotDragArea: NSViewRepresentable {
    let clipboard: ReferenceClipboard
    let item: ReferenceClipboard.Item?
    let onCopy: (ReferenceClipboard.Selection) -> Void
    let onEdit: (ReferenceClipboard.Item.ID?) -> Void
    let onHover: (ReferenceClipboard.Item.ID, NSView, Bool) -> Void
    var onNotice: (String, Bool) -> Void = { _, _ in }
    var onInteractionChange: (Bool) -> Void = { _ in }

    func makeNSView(context: Context) -> ReferenceDotDragSource {
        ReferenceDotDragSource(clipboard: clipboard)
    }

    func updateNSView(_ view: ReferenceDotDragSource, context: Context) {
        view.itemID = item?.id
        view.onCopy = onCopy
        view.onEdit = onEdit
        view.onHover = onHover
        view.onNotice = onNotice
        view.onInteractionChange = onInteractionChange
        if let item {
            view.setAccessibilityLabel(item.title)
            view.setAccessibilityHelp(item.summary)
        } else {
            switch clipboard.shelfHandle {
            case .all(let count): view.setAccessibilityLabel("全部 \(count) 条引用")
            case .selected(let count): view.setAccessibilityLabel("已选 \(count) 条引用")
            }
            view.setAccessibilityHelp("拖出或单击复制引用")
        }
        view.setAccessibilitySelected(item.map { clipboard.selectedIDs.contains($0.id) } ?? false)
    }
}

/// One SwiftUI dot or all-handle. AppKit owns the press, drag session and context menu.
final class ReferenceDotDragSource: NSView, NSDraggingSource, NSMenuDelegate {
    var itemID: ReferenceClipboard.Item.ID?
    var onCopy: (ReferenceClipboard.Selection) -> Void = { _ in }
    var onEdit: (ReferenceClipboard.Item.ID?) -> Void = { _ in }
    var onHover: (ReferenceClipboard.Item.ID, NSView, Bool) -> Void = { _, _, _ in }
    var onNotice: (String, Bool) -> Void = { _, _ in }
    var onInteractionChange: (Bool) -> Void = { _ in }

    private struct Lift {
        let selection: ReferenceClipboard.Selection
        let shelfFrame: CGRect
        let keepAtPickup: Bool
    }

    private let clipboard: ReferenceClipboard
    private var pressLocation: CGPoint?
    private var holdingPressInteraction = false
    private var lastDotClick: (id: ReferenceClipboard.Item.ID, time: TimeInterval, wasSelected: Bool)?
    private var hoverTracking: NSTrackingArea?
    private var lift: Lift?
    private weak var dragWindow: NSWindow?

    init(clipboard: ReferenceClipboard) {
        self.clipboard = clipboard
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let tracking = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                      owner: self, userInfo: nil)
        addTrackingArea(tracking)
        hoverTracking = tracking
    }

    override func mouseEntered(with event: NSEvent) {
        if let itemID, lift == nil { onHover(itemID, self, true) }
    }

    override func mouseExited(with event: NSEvent) {
        if let itemID { onHover(itemID, self, false) }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, holdingPressInteraction {
            holdingPressInteraction = false
            onInteractionChange(false)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func mouseDown(with event: NSEvent) {
        pressLocation = event.locationInWindow
        if !holdingPressInteraction {
            holdingPressInteraction = true
            onInteractionChange(true)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if holdingPressInteraction {
            holdingPressInteraction = false
            onInteractionChange(false)
        }
        guard pressLocation != nil else { return }
        pressLocation = nil
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        guard let itemID else {
            lastDotClick = nil
            press()
            return
        }
        let isSelected = clipboard.selectedIDs.contains(itemID)
        if let lastDotClick, lastDotClick.id == itemID, event.clickCount > 1,
           event.timestamp - lastDotClick.time <= NSEvent.doubleClickInterval {
            self.lastDotClick = nil
            // A single click responds immediately. Restore just this dot before opening its editor.
            if isSelected != lastDotClick.wasSelected { clipboard.toggleSelection(itemID) }
            onEdit(itemID)
        } else {
            lastDotClick = (itemID, event.timestamp, isSelected)
            press()
        }
    }

    override func accessibilityPerformPress() -> Bool {
        press()
        return true
    }

    private func press() {
        if let itemID { clipboard.toggleSelection(itemID) }
        else if let selection = clipboard.selection { onCopy(selection) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressLocation else { return }
        let delta = event.locationInWindow
        guard hypot(delta.x - start.x, delta.y - start.y) > 4 else { return }
        pressLocation = nil
        lastDotClick = nil
        guard let window, let selection = clipboard.dragSelection(from: itemID) else { return }
        if let itemID { onHover(itemID, self, false) }

        let image = Self.dragImage(for: selection)
        let item = NSDraggingItem(pasteboardWriter: selection.dragPasteboardItem())
        item.setDraggingFrame(CGRect(x: bounds.midX - image.size.width / 2,
                                     y: bounds.midY - image.size.height / 2,
                                     width: image.size.width, height: image.size.height), contents: image)
        lift = Lift(selection: selection, shelfFrame: window.frame, keepAtPickup: event.modifierFlags.contains(.option))
        dragWindow = window
        if holdingPressInteraction {
            // Hand off the active interaction hold seamlessly from press to drag session.
            holdingPressInteraction = false
        } else {
            onInteractionChange(true)
        }
        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .none
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        ReferenceClipboard.Selection.dragOperations
    }

    // Option controls shelf retention, independent of the drop operation negotiated by AppKit.
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        guard let lift else { return }
        self.lift = nil
        let shelfFrame = dragWindow?.frame ?? lift.shelfFrame
        dragWindow = nil
        defer { onInteractionChange(false) }
        let dropPoint = NSEvent.mouseLocation
        let retaining = lift.keepAtPickup || NSEvent.modifierFlags.contains(.option)
        if !operation.isEmpty, !shelfFrame.contains(dropPoint),
           let autoPaste = ReferenceDropAutoPaste.targetIfNeeded(atAppKitPoint: dropPoint) {
            ReferenceDropAutoPaste.deliver(
                lift.selection,
                operation: operation,
                dropPoint: dropPoint,
                quartzPoint: autoPaste.quartzPoint,
                shelfFrame: shelfFrame,
                retaining: retaining,
                target: autoPaste.target,
                clipboard: clipboard,
                onNotice: onNotice
            )
            return
        }
        clipboard.completeDrag(lift.selection, operation: operation, screenPoint: dropPoint, shelfFrame: shelfFrame,
                               retaining: retaining)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let itemID else { return nil }
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        let copy = menu.addItem(withTitle: "复制此条", action: #selector(copyItem), keyEquivalent: "")
        copy.target = self
        copy.isEnabled = clipboard.selection(for: itemID) != nil
        if clipboard.sessionID(for: itemID) != nil {
            let copyID = menu.addItem(withTitle: "复制会话 ID", action: #selector(copySessionID), keyEquivalent: "")
            copyID.target = self
        }
        menu.addItem(withTitle: "编辑…", action: #selector(editItem), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "移除", action: #selector(removeItem), keyEquivalent: "").target = self
        onHover(itemID, self, false)
        return menu
    }

    func menuWillOpen(_ menu: NSMenu) { onInteractionChange(true) }

    func menuDidClose(_ menu: NSMenu) { onInteractionChange(false) }

    @objc private func copyItem() {
        if let itemID, let selection = clipboard.selection(for: itemID) { onCopy(selection) }
    }

    @objc private func copySessionID() {
        guard let itemID else { return }
        if clipboard.copySessionID(for: itemID) {
            onNotice("已复制会话 ID", false)
        } else {
            onNotice("复制会话 ID 失败", true)
        }
    }

    @objc private func editItem() { if let itemID { onEdit(itemID) } }

    @objc private func removeItem() { if let itemID { clipboard.remove(itemID) } }

    static func dragImage(for selection: ReferenceClipboard.Selection) -> NSImage {
        let title = selection.singleTitle?.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let text = (title?.isEmpty == false ? title : nil) ?? "\(selection.count) 条引用"
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph,
        ]
        let label = NSAttributedString(string: text, attributes: attributes)
        let size = CGSize(width: min(260, ceil(label.size().width) + 35), height: 30)
        return NSImage(size: size, flipped: false) { rect in
            let pill = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 14, yRadius: 14)
            NSColor(srgbRed: 0.13, green: 0.24, blue: 0.39, alpha: 1).setFill()
            pill.fill()
            NSColor.white.withAlphaComponent(0.30).setStroke()
            pill.stroke()
            NSColor(srgbRed: 0.58, green: 0.82, blue: 1, alpha: 1).setFill()
            NSBezierPath(ovalIn: CGRect(x: 11, y: rect.midY - 3, width: 6, height: 6)).fill()
            let textHeight = ceil(label.size().height)
            label.draw(in: CGRect(x: 23, y: floor((rect.height - textHeight) / 2),
                                  width: rect.width - 33, height: textHeight))
            return true
        }
    }
}
