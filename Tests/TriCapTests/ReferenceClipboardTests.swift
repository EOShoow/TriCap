import AppKit
import Testing
import TriCapKit

@MainActor
@Suite struct ReferenceClipboardTests {
    @Test func copiesTheEditedIncludedReferencesInCaptureOrder() throws {
        let clipboard = ReferenceClipboard()
        clipboard.add(title: "First", text: "{\nOriginal first reference\n}\n")
        clipboard.add(title: "Second", text: "{\nSecond reference\n}\n")
        clipboard.add(title: "Third", text: "{\nThird reference\n}\n")
        let first = clipboard.items[0].id
        let second = clipboard.items[1].id
        let third = clipboard.items[2].id
        clipboard.setText("    Edited first reference", for: first)
        clipboard.toggleSelection(first)
        clipboard.toggleSelection(third)

        let selected = try #require(clipboard.selection)
        #expect(selected.count == 2)
        #expect(selected.text == "    Edited first reference\n\n{\nThird reference\n}\n")

        clipboard.toggleSelection(second)
        #expect(clipboard.selection?.count == 3)
        #expect(clipboard.selection?.text.contains("    Edited first reference") == true)
    }

    @Test func blankAndRemovedReferencesDoNotProduceAnEmptyClipboardWrite() throws {
        let clipboard = ReferenceClipboard()
        clipboard.add(title: "First", text: "Copy this")
        clipboard.add(title: "Second", text: "Then this")
        let first = clipboard.items[0].id
        let second = clipboard.items[1].id
        clipboard.setText("  \n", for: first)
        clipboard.remove(second)
        #expect(clipboard.items.count == 1)
        #expect(clipboard.selection == nil)
    }

    @Test func copiesCompactReferencesWithoutBlankRows() {
        let clipboard = ReferenceClipboard()
        clipboard.add(title: "First", text: "{First · 窗口 `1`}\n")
        clipboard.add(title: "Second", text: "{Second · 窗口 `2`}\n")
        #expect(clipboard.selection?.text == "{First · 窗口 `1`}\n{Second · 窗口 `2`}\n")
    }

    @Test func clearingPreventsAnOlderAsynchronousCaptureFromReturning() {
        let clipboard = ReferenceClipboard()
        let previousGeneration = clipboard.generation
        clipboard.add(title: "First", text: "Old selection", generation: previousGeneration)
        clipboard.clear()
        clipboard.add(title: "Pending", text: "Resolved after clear", generation: previousGeneration)
        #expect(clipboard.items.isEmpty)
        clipboard.add(title: "Current", text: "New selection", generation: clipboard.generation)
        #expect(clipboard.selection?.text == "New selection\n")
    }

    @Test func opensTheCapturedItemByIDEvenWhenTitlesMatch() throws {
        let clipboard = ReferenceClipboard()
        let first = try #require(clipboard.add(title: "Same title", text: "Earlier reference"))
        let latest = try #require(clipboard.add(title: "Same title", text: "Latest reference"))
        #expect(clipboard.editingID == first)

        clipboard.edit(latest)
        #expect(clipboard.editingID == latest)
        clipboard.setText("Edited latest text", for: latest)
        #expect(clipboard.items.first?.text == "Earlier reference")
        #expect(clipboard.items.last?.text == "Edited latest text")

        clipboard.remove(latest)
        clipboard.edit(latest)
        #expect(clipboard.editingID == first)
        clipboard.clear()
        #expect(clipboard.editingID == nil)
    }

    @Test func collectsDotsAndCopiesEveryReferenceEvenWhenSomeDotsAreSelected() throws {
        try withPasteboard { clipboard, board in
            let first = window(12, title: "First")
            let second = window(13, title: "Second")
            let third = window(14, title: "Third")
            let startingCount = board.changeCount
            let firstID = try #require(clipboard.collect(first, generation: clipboard.generation,
                                                         atChangeCount: startingCount)).itemID
            #expect(clipboard.items.map(\.id) == [firstID])
            #expect(board.string(forType: .string) == blocks(first))
            clipboard.toggleSelection(firstID)

            // A second capture may have started before the first finished writing.
            clipboard.collect(second, generation: clipboard.generation, atChangeCount: startingCount)
            #expect(board.string(forType: .string) == blocks(first, second))

            externalCopy("Earlier external copy", to: board)
            collect(third, into: clipboard, using: board)
            #expect(clipboard.items.count == 3)
            #expect(clipboard.selectedIDs == [firstID])
            #expect(board.string(forType: .string) == blocks(first, second, third))
            #expect(board.string(forType: .string)?.split(separator: "\n").count == 3)
        }
    }

    @Test func refreshesTheSameNonMailWindowInPlaceAndChecksTheProcessID() throws {
        try withPasteboard { clipboard, board in
            let first = window(12, title: "First")
            let second = window(13, title: "Second")
            let refreshed = window(12, title: "Refreshed")
            let reusedWindowID = window(12, pid: 99, title: "Separate app")
            let firstID = try #require(collect(first, into: clipboard, using: board)).itemID
            let secondID = try #require(collect(second, into: clipboard, using: board)).itemID
            clipboard.toggleSelection(firstID)
            clipboard.edit(firstID)
            externalCopy("Earlier external copy", to: board)

            let result = try #require(collect(refreshed, into: clipboard, using: board))
            #expect(result.itemID == firstID)
            #expect(clipboard.items.map(\.id) == [firstID, secondID])
            #expect(clipboard.items.first?.title == "Refreshed — Example")
            #expect(clipboard.items.first?.summary == "Example · 窗口 12")
            #expect(clipboard.selectedIDs == [firstID])
            #expect(clipboard.editingID == firstID)
            collect(reusedWindowID, into: clipboard, using: board)
            #expect(clipboard.items.count == 3)
            #expect(board.string(forType: .string) == blocks(refreshed, second, reusedWindowID))
        }
    }

    @Test func keepsSameWindowFeishuMailIncludingIdenticalHeaders() throws {
        try withPasteboard { clipboard, board in
            let ordinary = window(12, title: "Mail list")
            var mail = WindowObjectReference(kind: .feishu)
            mail.mail = FeishuMailReference(subject: "Same subject", sender: "Sample Sender", sentAt: "10:30")
            let first = window(12, title: "Mail", object: mail)
            mail.mail = FeishuMailReference(subject: "Other subject", sender: "Another Sender")
            let later = window(12, title: "Mail", object: mail)
            let ordinaryID = try #require(collect(ordinary, into: clipboard, using: board)).itemID
            for reference in [first, first, later] { collect(reference, into: clipboard, using: board) }
            let refreshed = window(12, title: "Updated list")
            #expect(collect(refreshed, into: clipboard, using: board)?.itemID == ordinaryID)

            #expect(clipboard.items.count == 4)
            #expect(Set(clipboard.items.map(\.id)).count == 4)
            #expect(clipboard.items[1].title == "Same subject")
            #expect(clipboard.items[1].summary == "飞书邮箱 · Sample Sender · 10:30")
            #expect(board.string(forType: .string) == blocks(refreshed, first, first, later))
        }
    }

    @Test func preservesANewerExternalCopyDuringCaptureAndAfterRemoval() throws {
        try withPasteboard { clipboard, board in
            let first = window(12, title: "First")
            let second = window(13, title: "Second")
            let firstID = try #require(collect(first, into: clipboard, using: board)).itemID
            let startingCount = board.changeCount
            externalCopy("Newer external copy", to: board)
            let externalCount = board.changeCount

            clipboard.collect(second, generation: clipboard.generation, atChangeCount: startingCount)
            #expect(clipboard.items.count == 2)
            clipboard.remove(firstID)
            #expect(clipboard.items.count == 1)
            #expect(board.changeCount == externalCount)
            #expect(board.string(forType: .string) == "Newer external copy")

            let all = try #require(clipboard.all)
            #expect(clipboard.copy(all))
            #expect(clipboard.ownsPasteboard)
            #expect(board.string(forType: .string) == blocks(second))
        }
    }

    @Test func removingDotsResynchronizesOwnedClipboardAndEmptyShelfKeepsLastCopy() throws {
        try withPasteboard { clipboard, board in
            let first = window(12, title: "First")
            let second = window(13, title: "Second")
            let third = window(14, title: "Third")
            collect(first, into: clipboard, using: board)
            let secondID = try #require(collect(second, into: clipboard, using: board)).itemID
            collect(third, into: clipboard, using: board)

            clipboard.toggleSelection(secondID)
            clipboard.removeSelectionOrLast()
            #expect(clipboard.items.count == 2)
            #expect(clipboard.selectedIDs.isEmpty)
            #expect(board.string(forType: .string) == blocks(first, third))

            clipboard.removeSelectionOrLast()
            #expect(board.string(forType: .string) == blocks(first))
            let countWithOneDot = board.changeCount
            clipboard.removeSelectionOrLast()
            #expect(clipboard.items.isEmpty)
            #expect(clipboard.editingID == nil)
            #expect(board.changeCount == countWithOneDot)

            collect(third, into: clipboard, using: board)
            let generation = clipboard.generation
            let countBeforeClear = board.changeCount
            clipboard.toggleSelection(try #require(clipboard.items.first).id)
            clipboard.clear()
            #expect(clipboard.collect(second, generation: generation, atChangeCount: countBeforeClear) == nil)
            #expect(clipboard.items.isEmpty)
            #expect(clipboard.selectedIDs.isEmpty)
            #expect(clipboard.dragSelection(from: nil) == nil)
            #expect(board.changeCount == countBeforeClear)
        }
    }

    @Test func buildsSingleSelectedAndAllDragPayloadsWithoutWritingTheClipboard() throws {
        try withPasteboard { clipboard, board in
            let first = try #require(clipboard.add(title: "One", text: "{One}"))
            let second = try #require(clipboard.add(title: "Two", text: "{Two}"))
            let third = try #require(clipboard.add(title: "Three", text: "{Three}"))
            let blank = try #require(clipboard.add(title: "Blank", text: " \n"))
            clipboard.toggleSelection(third)
            clipboard.toggleSelection(first)
            externalCopy("Leave this here", to: board)
            let count = board.changeCount

            let single = try #require(clipboard.dragSelection(from: second))
            #expect(single.text == "{Two}\n")
            #expect(single.singleTitle == "Two")
            let selected = try #require(clipboard.dragSelection(from: third))
            #expect(selected.text == "{One}\n{Three}\n")
            #expect(selected.count == 2)
            #expect(selected.singleTitle == nil)
            #expect(clipboard.dragSelection(from: blank) == nil)
            #expect(clipboard.dragSelection(from: nil)?.text == selected.text)
            #expect(clipboard.all?.text == "{One}\n{Two}\n{Three}\n")
            #expect(clipboard.selection(for: third)?.text == "{Three}\n")

            let dragBoard = NSPasteboard.withUniqueName()
            defer { dragBoard.releaseGlobally() }
            #expect(dragBoard.writeObjects([selected.text as NSString]))
            #expect(dragBoard.string(forType: .string) == selected.text)
            #expect(board.changeCount == count)
            #expect(board.string(forType: .string) == "Leave this here")

            clipboard.clearSelection()
            #expect(clipboard.selection?.text == clipboard.all?.text)
        }
    }

    @Test func acceptsExternalDropAndSyncsOnlyTheRemainingOwnedReferences() throws {
        try withPasteboard { clipboard, board in
            let first = window(12, title: "First")
            let second = window(13, title: "Second")
            let third = window(14, title: "Third")
            let firstID = try #require(collect(first, into: clipboard, using: board)).itemID
            let secondID = try #require(collect(second, into: clipboard, using: board)).itemID
            let thirdID = try #require(collect(third, into: clipboard, using: board)).itemID
            clipboard.toggleSelection(thirdID)
            clipboard.toggleSelection(firstID)

            let picked = try #require(clipboard.dragSelection(from: firstID))
            clipboard.completeDrag(picked, operation: .copy, screenPoint: outsideShelf, shelfFrame: shelf, retaining: false)
            #expect(clipboard.items.map(\.id) == [secondID])
            #expect(clipboard.selectedIDs.isEmpty)
            #expect(board.string(forType: .string) == blocks(second))

            let all = try #require(clipboard.dragSelection(from: nil))
            let count = board.changeCount
            clipboard.completeDrag(all, operation: .copy, screenPoint: outsideShelf, shelfFrame: shelf, retaining: false)
            #expect(clipboard.items.isEmpty)
            #expect(board.changeCount == count)
        }
    }

    @Test func retainsTheDotsForOptionCancelledAndOnShelfDrops() throws {
        try withPasteboard { clipboard, board in
            let reference = window(12, title: "First")
            let itemID = try #require(collect(reference, into: clipboard, using: board)).itemID
            clipboard.toggleSelection(itemID)
            let selection = try #require(clipboard.dragSelection(from: itemID))
            let count = board.changeCount
            clipboard.completeDrag(selection, operation: .copy, screenPoint: outsideShelf, shelfFrame: shelf, retaining: true)
            clipboard.completeDrag(selection, operation: [], screenPoint: outsideShelf, shelfFrame: shelf, retaining: false)
            clipboard.completeDrag(selection, operation: .copy, screenPoint: shelf.origin, shelfFrame: shelf, retaining: false)
            #expect(clipboard.items.map(\.id) == [itemID])
            #expect(clipboard.selectedIDs == [itemID])
            #expect(board.changeCount == count)
        }
    }

    @Test func successfulDropKeepsNewerWindowCapturesAndExternalClipboard() throws {
        try withPasteboard { clipboard, board in
            let first = window(12, title: "First")
            let second = window(13, title: "Second")
            let refreshed = window(12, title: "Refreshed")
            let third = window(14, title: "Third")
            collect(first, into: clipboard, using: board)
            collect(second, into: clipboard, using: board)
            let selection = try #require(clipboard.dragSelection(from: nil))
            collect(refreshed, into: clipboard, using: board)
            collect(third, into: clipboard, using: board)
            externalCopy("Copied while dragging", to: board)
            let count = board.changeCount

            clipboard.completeDrag(selection, operation: .copy, screenPoint: outsideShelf, shelfFrame: shelf, retaining: false)
            #expect(clipboard.all?.text == blocks(refreshed, third))
            #expect(board.changeCount == count)
            #expect(board.string(forType: .string) == "Copied while dragging")
        }
    }

    @Test func dropTargetPolicyDetectsUnoccludedAntigravityAndSkipsOtherApps() {
        #expect(ReferenceDropTargetPolicy.needsAutoPaste(bundleIdentifier: "com.google.antigravity"))
        #expect(ReferenceDropTargetPolicy.needsAutoPaste(bundleIdentifier: "com.google.antigravity-ide"))
        #expect(!ReferenceDropTargetPolicy.needsAutoPaste(bundleIdentifier: "com.openai.codex"))
        #expect(!ReferenceDropTargetPolicy.needsAutoPaste(bundleIdentifier: nil))

        let own = ReferenceDropTargetPolicy.WindowEntry(
            processID: 100, layer: 0, bounds: CGRect(x: 0, y: 0, width: 1200, height: 800), bundleIdentifier: "app.tricap.TriCap"
        )
        let menuBar = ReferenceDropTargetPolicy.WindowEntry(
            processID: 200, layer: 25, bounds: CGRect(x: 0, y: 0, width: 1200, height: 800), bundleIdentifier: "com.apple.WindowServer"
        )
        let agy = ReferenceDropTargetPolicy.WindowEntry(
            processID: 300, layer: 0, bounds: CGRect(x: 0, y: 0, width: 1000, height: 700), bundleIdentifier: "com.google.antigravity"
        )
        let codex = ReferenceDropTargetPolicy.WindowEntry(
            processID: 400, layer: 0, bounds: CGRect(x: 500, y: 0, width: 600, height: 700), bundleIdentifier: "com.openai.codex"
        )

        let agyHit = ReferenceDropTargetPolicy.topmostWindow(
            at: CGPoint(x: 200, y: 300), in: [own, menuBar, codex, agy], ignoringProcessID: 100
        )
        #expect(agyHit?.bundleIdentifier == "com.google.antigravity")

        let occludedHit = ReferenceDropTargetPolicy.topmostWindow(
            at: CGPoint(x: 700, y: 300), in: [own, menuBar, codex, agy], ignoringProcessID: 100
        )
        #expect(occludedHit?.bundleIdentifier == "com.openai.codex")
        #expect(!ReferenceDropTargetPolicy.needsAutoPaste(bundleIdentifier: occludedHit?.bundleIdentifier))
    }

    @Test func keepsChatApprovalAndEachAttachmentSeparateInTheSameWindow() throws {
        try withPasteboard { clipboard, board in
            let chat = window(18, title: "示例会话", object: WindowObjectReference(kind: .feishu))
            var approval = WindowObjectReference(kind: .feishu)
            approval.url = "https://approval.feishu.cn/desktop/sidebar#/task-detail/fixture-1"
            approval.approval = FeishuApprovalReference(title: "示例合同审批", serial: "FIX-01")
            let panel = window(18, title: "示例会话", object: approval)
            approval.attachment = "Fixture A.pdf"
            let first = window(18, title: "示例会话", object: approval)
            approval.attachment = "Fixture B.pdf"
            let second = window(18, title: "示例会话", object: approval)
            approval.url = "https://approval.feishu.cn/desktop/sidebar#/task-detail/fixture-2"
            let otherApproval = window(18, title: "示例会话", object: approval)
            for reference in [chat, panel, first, second, otherApproval] {
                collect(reference, into: clipboard, using: board)
            }
            #expect(clipboard.items.count == 5)
            let ids = clipboard.items.map(\.id)
            clipboard.toggleSelection(ids[2])
            #expect(collect(first, into: clipboard, using: board)?.itemID == ids[2])
            #expect(clipboard.items.map(\.id) == ids)
            #expect(clipboard.selectedIDs == [ids[2]])
            #expect(clipboard.items[1].title == "示例合同审批")
            #expect(clipboard.items[1].summary == "飞书审批 · 编号 FIX-01")
            #expect(clipboard.items[2].title == "Fixture A.pdf")
            #expect(clipboard.items[2].summary == "飞书审批 · 示例合同审批 · 编号 FIX-01")
            #expect(board.string(forType: .string) == blocks(chat, panel, first, second, otherApproval))
        }
    }

    @Test func shelfHandleCopiesOrDragsTheSameOrderedSelectionAndOffersBothTextTypes() throws {
        try withPasteboard { clipboard, board in
            let first = try #require(clipboard.add(title: "One", text: "{One}"))
            clipboard.add(title: "Two", text: "{Two}")
            let last = try #require(clipboard.add(title: "Three", text: "{Three}"))
            #expect(clipboard.shelfHandle == .all(3))
            #expect(clipboard.dragSelection(from: nil)?.count == 3)
            clipboard.toggleSelection(last)
            clipboard.toggleSelection(first)
            #expect(clipboard.shelfHandle == .selected(2))
            let copied = try #require(clipboard.selection)
            let dragged = try #require(clipboard.dragSelection(from: nil))
            #expect(clipboard.copy(copied))
            #expect(board.string(forType: .string) == "{One}\n{Three}\n")
            #expect(dragged.text == copied.text)

            let item = dragged.dragPasteboardItem()
            let utf8 = NSPasteboard.PasteboardType("public.utf8-plain-text")
            let plain = NSPasteboard.PasteboardType("public.plain-text")
            #expect(Set(item.types) == [utf8, plain])
            #expect(item.string(forType: utf8) == copied.text)
            #expect(item.string(forType: plain) == copied.text)
            #expect(ReferenceClipboard.Selection.dragOperations == [.copy, .generic, .move])
            clipboard.completeDrag(dragged, operation: .move, screenPoint: outsideShelf, shelfFrame: shelf, retaining: true)
            #expect(clipboard.shelfHandle == .selected(2))
            clipboard.completeDrag(dragged, operation: .generic, screenPoint: outsideShelf, shelfFrame: shelf, retaining: false)
            #expect(clipboard.shelfHandle == .all(1))
            #expect(board.string(forType: .string) == "{Two}\n")
        }
    }

    @Test func distinctSessionsInTheSameWindowKeepSeparateDotsAndSupportCopySessionID() throws {
        try withPasteboard { clipboard, board in
            var agy1 = WindowObjectReference(kind: .antigravity)
            agy1.name = "会话 A"
            agy1.conversationId = "e5c0a6a9-6265-4057-8538-e33ec52be219"
            var agy2 = WindowObjectReference(kind: .antigravity)
            agy2.name = "会话 B"
            agy2.conversationId = "b41cdbb1-9d48-49e4-8932-a972c4f09062"

            var feishu1 = WindowObjectReference(kind: .feishu)
            feishu1.name = "研发群 A"
            feishu1.chatId = "oc_group_a"
            var feishu2 = WindowObjectReference(kind: .feishu)
            feishu2.name = "研发群 B"
            feishu2.chatId = "oc_group_b"

            let cap1 = try #require(collect(window(10, pid: 100, title: "A", object: agy1), into: clipboard, using: board))
            let cap2 = try #require(collect(window(10, pid: 100, title: "B", object: agy2), into: clipboard, using: board))
            // Repeating session A updates in place rather than appending a third dot
            let cap1Again = try #require(collect(window(10, pid: 100, title: "A updated", object: agy1), into: clipboard, using: board))
            #expect(cap1Again.itemID == cap1.itemID)
            #expect(cap1.itemID != cap2.itemID)

            let f1 = try #require(collect(window(20, pid: 200, title: "飞书", object: feishu1), into: clipboard, using: board))
            let f2 = try #require(collect(window(20, pid: 200, title: "飞书", object: feishu2), into: clipboard, using: board))
            #expect(f1.itemID != f2.itemID)
            #expect(clipboard.items.count == 4)

            #expect(clipboard.sessionID(for: cap1.itemID) == "e5c0a6a9-6265-4057-8538-e33ec52be219")
            #expect(clipboard.sessionID(for: f2.itemID) == "oc_group_b")
            #expect(clipboard.copySessionID(for: cap1.itemID))
            #expect(board.string(forType: .string) == "e5c0a6a9-6265-4057-8538-e33ec52be219")
            #expect(clipboard.copySessionID(for: f2.itemID))
            #expect(board.string(forType: .string) == "oc_group_b")
        }
    }

    private let shelf = CGRect(x: 50, y: 50, width: 180, height: 50)
    private let outsideShelf = CGPoint(x: 500, y: 500)

    private func withPasteboard(_ test: (ReferenceClipboard, NSPasteboard) throws -> Void) rethrows {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        try test(ReferenceClipboard(pasteboard: board), board)
    }

    private func externalCopy(_ text: String, to board: NSPasteboard) {
        board.clearContents()
        #expect(board.setString(text, forType: .string))
    }

    @discardableResult
    private func collect(_ reference: WindowReference, into clipboard: ReferenceClipboard,
                         using board: NSPasteboard) -> ReferenceClipboard.Capture? {
        clipboard.collect(reference, generation: clipboard.generation, atChangeCount: board.changeCount)
    }

    private func window(_ id: UInt32, pid: Int32 = 42, title: String, object: WindowObjectReference? = nil) -> WindowReference {
        let candidate = WindowCandidate(id: id, frame: CGRect(x: 0, y: 0, width: 700, height: 400),
                                        level: 0, isOnScreen: true, bundleIdentifier: "example.window", title: title,
                                        applicationName: "Example", processID: pid)
        return WindowReference(window: candidate, sourceHost: "Sample Mac", object: object)!
    }

    private func blocks(_ references: WindowReference...) -> String {
        WindowReferenceMarkdown.clipboardText(for: references.map(WindowReferenceMarkdown.window))
    }
}
