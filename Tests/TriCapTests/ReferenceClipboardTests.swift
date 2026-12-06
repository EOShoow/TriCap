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

    @Test func distinctBrowserTabsAndUnresolvedSessionTitlesKeepSeparateDotsInSameWindow() throws {
        try withPasteboard { clipboard, board in
            var tab1 = WindowObjectReference(kind: .browser)
            tab1.url = "https://100.119.136.36:59109/c/11111111-1111-1111-1111-111111111111"
            var tab2 = WindowObjectReference(kind: .browser)
            tab2.url = "https://100.119.136.36:59109/c/22222222-2222-2222-2222-222222222222"

            let b1 = try #require(collect(window(30, pid: 300, title: "Tab 1", object: tab1), into: clipboard, using: board))
            let b2 = try #require(collect(window(30, pid: 300, title: "Tab 2", object: tab2), into: clipboard, using: board))
            let b1Again = try #require(collect(window(30, pid: 300, title: "Tab 1 refreshed", object: tab1), into: clipboard, using: board))
            #expect(b1.itemID != b2.itemID)
            #expect(b1Again.itemID == b1.itemID)

            var agyNoID1 = WindowObjectReference(kind: .antigravity)
            agyNoID1.name = "Session Alpha"
            var agyNoID2 = WindowObjectReference(kind: .antigravity)
            agyNoID2.name = "Session Beta"
            let s1 = try #require(collect(window(40, pid: 400, title: "Session Alpha", object: agyNoID1), into: clipboard, using: board))
            let s2 = try #require(collect(window(40, pid: 400, title: "Session Beta", object: agyNoID2), into: clipboard, using: board))
            #expect(s1.itemID != s2.itemID)

            // Upgrading an unresolved session dot once its sessionID resolves updates in place instead of duplicating.
            var agyResolved1 = agyNoID1
            agyResolved1.conversationId = "d5a3e230-9803-4431-926b-86bd6904ad86"
            let s1Upgraded = try #require(collect(window(40, pid: 400, title: "Session Alpha", object: agyResolved1), into: clipboard, using: board))
            #expect(s1Upgraded.itemID == s1.itemID)
            #expect(clipboard.sessionID(for: s1.itemID) == "d5a3e230-9803-4431-926b-86bd6904ad86")
            #expect(clipboard.items.count == 4)
        }
    }

    @Test func startsFreshBatchAfterPasteWithoutClearingCurrentPasteboard() {
        withPasteboard { clipboard, board in
            let start: TimeInterval = 1_000
            let first = window(12, title: "First")
            let second = window(13, title: "Second")
            let third = window(14, title: "Third")

            collect(first, into: clipboard, using: board, at: start)
            collect(second, into: clipboard, using: board, at: start + 5)
            #expect(clipboard.items.count == 2)
            #expect(board.string(forType: .string) == blocks(first, second))

            clipboard.notePaste(at: start + 8)
            #expect(clipboard.batchDelivered)
            // Repeated ⌘V still pastes the delivered batch.
            #expect(board.string(forType: .string) == blocks(first, second))

            // Next ⌘⌘ starts a fresh batch instead of appending onto the delivered one.
            collect(third, into: clipboard, using: board, at: start + 12)
            #expect(!clipboard.batchDelivered)
            #expect(clipboard.items.count == 1)
            #expect(board.string(forType: .string) == blocks(third))
        }
    }

    @Test func startsFreshBatchAfterThirtySecondTimeout() {
        withPasteboard { clipboard, board in
            let start: TimeInterval = 2_000
            let first = window(12, title: "First")
            let second = window(13, title: "Second")
            let third = window(14, title: "Third")

            #expect(ReferenceClipboard.batchContinuationWindow == 30)
            collect(first, into: clipboard, using: board, at: start)
            collect(second, into: clipboard, using: board, at: start + 29)
            #expect(clipboard.items.count == 2)
            #expect(board.string(forType: .string) == blocks(first, second))

            // 31 seconds after the previous capture exceeds the 30-second batch window.
            collect(third, into: clipboard, using: board, at: start + 60)
            #expect(clipboard.items.count == 1)
            #expect(board.string(forType: .string) == blocks(third))
        }
    }

    @Test func startsFreshBatchAfterExternalClipboardCopy() {
        withPasteboard { clipboard, board in
            let start: TimeInterval = 3_000
            let first = window(12, title: "First")
            let second = window(13, title: "Second")
            let third = window(14, title: "Third")

            collect(first, into: clipboard, using: board, at: start)
            collect(second, into: clipboard, using: board, at: start + 3)
            #expect(clipboard.items.count == 2)

            externalCopy("Copied something else", to: board)
            collect(third, into: clipboard, using: board, at: start + 6)
            #expect(clipboard.items.count == 1)
            #expect(board.string(forType: .string) == blocks(third))
        }
    }

    @Test func expiresIdleShelfAfterThirtySecondsWithoutClearingPasteboard() {
        withPasteboard { clipboard, board in
            let start: TimeInterval = 4_000
            let first = window(12, title: "First")

            collect(first, into: clipboard, using: board, at: start)
            #expect(!clipboard.expireIfIdle(at: start + 29))
            #expect(clipboard.items.count == 1)

            clipboard.noteInteraction(at: start + 25)
            #expect(!clipboard.expireIfIdle(at: start + 54))
            #expect(clipboard.items.count == 1)

            #expect(clipboard.expireIfIdle(at: start + 55))
            #expect(clipboard.items.isEmpty)
            #expect(board.string(forType: .string) == blocks(first))
        }
    }

    @Test func rapidConcurrentCapturesAfterExistingItemStayInSameBatch() {
        withPasteboard { clipboard, board in
            let start: TimeInterval = 5_000
            let first = window(12, title: "First")
            let second = window(13, title: "Second")
            let third = window(14, title: "Third")

            collect(first, into: clipboard, using: board, at: start)
            let sharedCount = board.changeCount

            // Both B and C start before B finishes writing to the pasteboard.
            let tokenB = clipboard.beginCapture(atChangeCount: sharedCount, at: start + 2)
            let tokenC = clipboard.beginCapture(atChangeCount: sharedCount, at: start + 2.1)

            #expect(clipboard.collect(second, token: tokenB) != nil)
            #expect(board.string(forType: .string) == blocks(first, second))

            #expect(clipboard.collect(third, token: tokenC) != nil)
            #expect(clipboard.items.count == 3)
            #expect(board.string(forType: .string) == blocks(first, second, third))
        }
    }

    @Test func inFlightCapturePreservesDeliveryBoundaryAndSurvivesIdleCheck() throws {
        try withPasteboard { clipboard, board in
            let start: TimeInterval = 6_000
            let first = window(12, title: "First")
            let second = window(13, title: "Second")
            let third = window(14, title: "Third")

            // 1) Pasting A while B is still resolving keeps pasteboard at A (repeated ⌘V identical)
            //    and keeps batchDelivered true so C starts fresh.
            let firstID = try #require(collect(first, into: clipboard, using: board, at: start)).itemID
            let tokenB = clipboard.beginCapture(atChangeCount: board.changeCount, at: start + 4)
            clipboard.notePaste(at: start + 4.5)
            #expect(clipboard.batchDelivered)
            #expect(clipboard.collect(second, token: tokenB) != nil)
            #expect(clipboard.batchDelivered)
            #expect(board.string(forType: .string) == blocks(first))

            collect(third, into: clipboard, using: board, at: start + 6)
            #expect(clipboard.items.count == 1)
            #expect(board.string(forType: .string) == blocks(third))

            // 2) Removing the last dot A while B is still in flight after ⌘V must not lose delivery boundary.
            let deliveredID = try #require(collect(first, into: clipboard, using: board, at: start + 10)).itemID
            let tokenB2 = clipboard.beginCapture(atChangeCount: board.changeCount, at: start + 11)
            clipboard.notePaste(at: start + 11.5)
            clipboard.remove(deliveredID)
            #expect(clipboard.batchDelivered)
            #expect(clipboard.collect(second, token: tokenB2) != nil)
            #expect(clipboard.batchDelivered)
            collect(third, into: clipboard, using: board, at: start + 12)
            #expect(clipboard.items.count == 1)
            #expect(board.string(forType: .string) == blocks(third))

            // 3) An in-flight capture started at 29s prevents idle expiry at 30s, and cancelCapture releases protection.
            let tokenLate = clipboard.beginCapture(atChangeCount: board.changeCount, at: start + 41)
            #expect(!clipboard.expireIfIdle(at: start + 75))
            clipboard.cancelCapture(tokenLate)
            #expect(clipboard.expireIfIdle(at: start + 75))
            #expect(clipboard.items.isEmpty)

            // 4) UI interaction extends shelf idle time without extending the 30s ⌘⌘ batch window.
            collect(first, into: clipboard, using: board, at: start + 100)
            clipboard.noteInteraction(at: start + 120)
            #expect(!clipboard.expireIfIdle(at: start + 131))
            collect(second, into: clipboard, using: board, at: start + 131)
            #expect(clipboard.items.count == 1)
            #expect(board.string(forType: .string) == blocks(second))
            _ = firstID
        }
    }

    @Test func temporaryDropAutoPasteWritePreservesBatchExternalCopyAndRealPaste() throws {
        try withPasteboard { clipboard, board in
            let start: TimeInterval = 7_000
            let first = window(12, title: "First")
            let second = window(13, title: "Second")
            let third = window(14, title: "Third")

            let firstID = try #require(collect(first, into: clipboard, using: board, at: start)).itemID
            collect(second, into: clipboard, using: board, at: start + 2)

            // 1) Owned pasteboard: ⌘⌘ during 180ms temporary write stays in batch without clobbering temp text.
            let dragged = try #require(clipboard.dragSelection(from: firstID))
            board.clearContents()
            #expect(board.setString(dragged.text, forType: .string))
            let tempCount = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(changeCount: tempCount, ownedBefore: true)

            let tokenC = clipboard.beginCapture(atChangeCount: tempCount, at: start + 2.1)
            #expect(clipboard.collect(third, token: tokenC) != nil)
            #expect(clipboard.items.count == 3)
            #expect(board.string(forType: .string) == dragged.text)

            clipboard.completeDrag(dragged, operation: .copy, screenPoint: outsideShelf, shelfFrame: shelf, retaining: false)
            #expect(clipboard.endTemporaryPasteboardWrite(expectedChangeCount: tempCount).isSettled)
            #expect(board.string(forType: .string) == blocks(second, third))

            // 2) Real ⌘V during owned temporary write marks batch delivered and leaves pasted temp text intact.
            let secondID = try #require(clipboard.items.first?.id)
            let draggedSecond = try #require(clipboard.dragSelection(from: secondID))
            board.clearContents()
            #expect(board.setString(draggedSecond.text, forType: .string))
            let tempCount2 = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(changeCount: tempCount2, ownedBefore: true)
            clipboard.notePaste(at: start + 4)
            #expect(clipboard.batchDelivered)
            clipboard.completeDrag(draggedSecond, operation: .copy, screenPoint: outsideShelf, shelfFrame: shelf, retaining: false)
            #expect(clipboard.endTemporaryPasteboardWrite(expectedChangeCount: tempCount2).isSettled)
            #expect(clipboard.batchDelivered)
            #expect(board.string(forType: .string) == draggedSecond.text)

            // Next ⌘⌘ starts fresh.
            collect(first, into: clipboard, using: board, at: start + 5)
            #expect(clipboard.items.count == 1)
            #expect(board.string(forType: .string) == blocks(first))

            // 3) External copy before Drop-to-Paste (ownedBefore == false): ⌘⌘ during temp write starts
            //    a fresh batch [third] and publishes [third] when temp write ends instead of restoring X.
            let aID = try #require(clipboard.items.first?.id)
            collect(second, into: clipboard, using: board, at: start + 6)
            externalCopy("External X", to: board)
            let draggedA = try #require(clipboard.dragSelection(from: aID))
            board.clearContents()
            #expect(board.setString(draggedA.text, forType: .string))
            let tempCount3 = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(changeCount: tempCount3, ownedBefore: false)

            let tokenFresh = clipboard.beginCapture(atChangeCount: tempCount3, at: start + 7)
            #expect(clipboard.collect(third, token: tokenFresh) != nil)
            #expect(clipboard.items.count == 1)
            clipboard.completeDrag(draggedA, operation: .copy, screenPoint: outsideShelf, shelfFrame: shelf, retaining: false)
            #expect(clipboard.endTemporaryPasteboardWrite(expectedChangeCount: tempCount3).isSettled)
            #expect(board.string(forType: .string) == blocks(third))

            // 4) Real ⌘V during external-owned temporary write also registers delivery and keeps pasted temp text.
            let thirdID = try #require(clipboard.items.first?.id)
            externalCopy("External Y", to: board)
            let draggedThird = try #require(clipboard.dragSelection(from: thirdID))
            board.clearContents()
            #expect(board.setString(draggedThird.text, forType: .string))
            let tempCount4 = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(changeCount: tempCount4, ownedBefore: false)
            clipboard.notePaste(at: start + 8)
            #expect(clipboard.batchDelivered)
            #expect(clipboard.endTemporaryPasteboardWrite(expectedChangeCount: tempCount4).isSettled)
            #expect(board.string(forType: .string) == draggedThird.text)
        }
    }

    @Test func repeatedPasteOfPreviousBatchAndRestoredExternalCopyRespectBatchBoundaries() throws {
        try withPasteboard { clipboard, board in
            let start: TimeInterval = 7_500
            let first = window(12, title: "First")
            let second = window(13, title: "Second")
            let third = window(14, title: "Third")
            let fourth = window(15, title: "Fourth")

            // 1) Repeated ⌘V of A while new batch B is still resolving must not mark B delivered.
            collect(first, into: clipboard, using: board, at: start)
            clipboard.notePaste(at: start + 1)
            let tokenB = clipboard.beginCapture(atChangeCount: board.changeCount, at: start + 2)
            #expect(!clipboard.batchDelivered)
            clipboard.notePaste(at: start + 2.5) // User pastes A a second time while B resolves.
            #expect(!clipboard.batchDelivered)
            #expect(clipboard.collect(second, token: tokenB) != nil)
            #expect(clipboard.items.count == 1)
            #expect(board.string(forType: .string) == blocks(second))

            // 2) Old in-flight B started before external copy X must NOT overwrite X when Drop-to-Paste restores X.
            let oldID = try #require(clipboard.items.first?.id)
            let tokenOld = clipboard.beginCapture(atChangeCount: board.changeCount, at: start + 4)
            externalCopy("External X", to: board)
            let draggedOld = try #require(clipboard.dragSelection(from: oldID))
            board.clearContents()
            #expect(board.setString(draggedOld.text, forType: .string))
            let tempCount = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(changeCount: tempCount, ownedBefore: false)
            #expect(!clipboard.endTemporaryPasteboardWrite(expectedChangeCount: tempCount).isSettled)
            externalCopy("External X", to: board)
            clipboard.noteTemporaryPasteboardRestored(changeCount: board.changeCount)
            #expect(clipboard.collect(third, token: tokenOld) != nil)
            #expect(board.string(forType: .string) == "External X")

            // 3) New C started during temp write + D started right after restore stay together as [C, D].
            collect(first, into: clipboard, using: board, at: start + 10)
            let fID = try #require(clipboard.items.first?.id)
            externalCopy("External Z", to: board)
            let draggedF = try #require(clipboard.dragSelection(from: fID))
            board.clearContents()
            #expect(board.setString(draggedF.text, forType: .string))
            let tempCount2 = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(changeCount: tempCount2, ownedBefore: false)
            let tokenC = clipboard.beginCapture(atChangeCount: tempCount2, at: start + 11)
            #expect(!clipboard.endTemporaryPasteboardWrite(expectedChangeCount: tempCount2).isSettled)
            externalCopy("External Z", to: board)
            let restoredCount = board.changeCount
            clipboard.noteTemporaryPasteboardRestored(changeCount: restoredCount)
            let tokenD = clipboard.beginCapture(atChangeCount: restoredCount, at: start + 11.5)
            #expect(clipboard.collect(third, token: tokenC) != nil)
            #expect(clipboard.collect(fourth, token: tokenD) != nil)
            #expect(clipboard.items.count == 2)
            #expect(board.string(forType: .string) == blocks(third, fourth))

            // 4) Drop-to-Paste after an explicit manual copy does NOT overwrite the manual copy with in-flight C.
            let cID = try #require(clipboard.items.first?.id)
            let dID = try #require(clipboard.items.last?.id)
            let tokenSlow = clipboard.beginCapture(atChangeCount: board.changeCount, at: start + 15)
            let manualD = try #require(clipboard.selection(for: dID))
            #expect(clipboard.copy(manualD, at: start + 15.5))
            #expect(clipboard.ownsPasteboard)
            #expect(!clipboard.ownsAutoSyncedPasteboard)

            let draggedC = try #require(clipboard.dragSelection(from: cID))
            board.clearContents()
            #expect(board.setString(draggedC.text, forType: .string))
            let tempCount3 = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(changeCount: tempCount3, ownedBefore: true, resyncAllOnEnd: false)
            #expect(clipboard.collect(first, token: tokenSlow) != nil)
            #expect(!clipboard.endTemporaryPasteboardWrite(expectedChangeCount: tempCount3).isSettled)
            // Caller restores the saved explicit copy `manualD` instead of writing `all`.
            board.clearContents()
            #expect(board.setString(manualD.text, forType: .string))
            clipboard.noteTemporaryPasteboardRestored(changeCount: board.changeCount, restoredExplicitCopy: true)
            #expect(board.string(forType: .string) == blocks(fourth))
            #expect(clipboard.ownsPasteboard)
            #expect(!clipboard.ownsAutoSyncedPasteboard)
        }
    }

    @Test func emptyShelfPasteTempPasteOrderingAndCancelledCaptureDuringManualCopyAreSafe() throws {
        try withPasteboard { clipboard, board in
            let start: TimeInterval = 7_800
            let first = window(12, title: "First")
            let second = window(13, title: "Second")
            let third = window(14, title: "Third")

            // 1) A on pasteboard, B in flight, remove last dot A, then ⌘V -> delivery is still recorded and B does not overwrite A.
            let aID = try #require(collect(first, into: clipboard, using: board, at: start)).itemID
            let tokenB = clipboard.beginCapture(atChangeCount: board.changeCount, at: start + 1)
            clipboard.remove(aID)
            #expect(clipboard.items.isEmpty)
            clipboard.notePaste(at: start + 1.5)
            #expect(clipboard.batchDelivered)
            #expect(clipboard.collect(second, token: tokenB) != nil)
            #expect(board.string(forType: .string) == blocks(first))

            // 2) Temp write A over external X: B starts first, then user presses real ⌘V (pasting A), then B resolves.
            //    Paste happened AFTER B started -> endTemporaryPasteboardWrite preserves A for repeated ⌘V,
            //    and B is NOT falsely marked delivered.
            let freshAID = try #require(collect(first, into: clipboard, using: board, at: start + 5)).itemID
            externalCopy("External X", to: board)
            let draggedA = try #require(clipboard.dragSelection(from: freshAID))
            board.clearContents()
            #expect(board.setString(draggedA.text, forType: .string))
            let temp1 = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(changeCount: temp1, ownedBefore: false)
            let tokenB2 = clipboard.beginCapture(atChangeCount: temp1, at: start + 6)
            clipboard.notePaste(at: start + 6.1)
            #expect(!clipboard.batchDelivered)
            #expect(clipboard.collect(second, token: tokenB2) != nil)
            #expect(clipboard.endTemporaryPasteboardWrite(expectedChangeCount: temp1).isSettled)
            #expect(board.string(forType: .string) == draggedA.text)

            // 3) Temp write A over external X: user presses real ⌘V first, THEN B starts and resolves -> B publishes.
            let secondID = try #require(collect(second, into: clipboard, using: board, at: start + 10)).itemID
            externalCopy("External Y", to: board)
            let draggedSecond = try #require(clipboard.dragSelection(from: secondID))
            board.clearContents()
            #expect(board.setString(draggedSecond.text, forType: .string))
            let temp2 = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(changeCount: temp2, ownedBefore: false)
            clipboard.notePaste(at: start + 11)
            let tokenThird = clipboard.beginCapture(atChangeCount: temp2, at: start + 11.1)
            #expect(!clipboard.batchDelivered)
            #expect(clipboard.collect(third, token: tokenThird) != nil)
            #expect(clipboard.endTemporaryPasteboardWrite(expectedChangeCount: temp2).isSettled)
            #expect(board.string(forType: .string) == blocks(third))

            // 4) Cancelled same-batch capture during temp write must NOT let blocked in-flight C overwrite manual copy B.
            let item1ID = try #require(collect(first, into: clipboard, using: board, at: start + 15)).itemID
            let item2ID = try #require(collect(second, into: clipboard, using: board, at: start + 16)).itemID
            let tokenSlowC = clipboard.beginCapture(atChangeCount: board.changeCount, at: start + 17)
            let manualSecond = try #require(clipboard.selection(for: item2ID))
            #expect(clipboard.copy(manualSecond, at: start + 17.5))

            let draggedItem1 = try #require(clipboard.dragSelection(from: item1ID))
            board.clearContents()
            #expect(board.setString(draggedItem1.text, forType: .string))
            let temp3 = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(changeCount: temp3, ownedBefore: true, resyncAllOnEnd: false)
            let cancelledToken = clipboard.beginCapture(atChangeCount: temp3, at: start + 18)
            clipboard.cancelCapture(cancelledToken)
            #expect(clipboard.collect(third, token: tokenSlowC) != nil)
            #expect(!clipboard.endTemporaryPasteboardWrite(expectedChangeCount: temp3).isSettled)
        }
    }

    @Test func lateResolutionAfterTempPasteStaleDragBatchAndPreTempAuthorizedCapturesWorkCleanly() throws {
        try withPasteboard { clipboard, board in
            let start: TimeInterval = 7_900
            let first = window(12, title: "First")
            let second = window(13, title: "Second")
            let third = window(14, title: "Third")

            // 1) B starts during temp write of A, user presses real ⌘V (pasting A), temp write ends,
            //    and B resolves AFTER temp write ends -> pasteboard MUST stay A.
            let aID = try #require(collect(first, into: clipboard, using: board, at: start)).itemID
            externalCopy("External 1", to: board)
            let draggedA = try #require(clipboard.dragSelection(from: aID))
            let prev1 = board.changeCount
            board.clearContents()
            #expect(board.setString(draggedA.text, forType: .string))
            let temp1 = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(
                changeCount: temp1, ownedBefore: false,
                contentBatchID: draggedA.batchID, previousChangeCount: prev1
            )
            let tokenLateB = clipboard.beginCapture(atChangeCount: temp1, at: start + 1)
            clipboard.notePaste(at: start + 1.1)
            #expect(clipboard.endTemporaryPasteboardWrite(expectedChangeCount: temp1).isSettled)
            #expect(board.string(forType: .string) == draggedA.text)
            #expect(clipboard.collect(second, token: tokenLateB) != nil)
            #expect(board.string(forType: .string) == draggedA.text)

            // 2) Dragged A carries its original batchID: if B becomes current batch before A writes temp,
            //    pasting A must NOT mark B delivered.
            let a2ID = try #require(collect(first, into: clipboard, using: board, at: start + 5)).itemID
            let draggedA2 = try #require(clipboard.dragSelection(from: a2ID))
            externalCopy("External 2", to: board)
            collect(second, into: clipboard, using: board, at: start + 6)
            let prev2 = board.changeCount
            board.clearContents()
            #expect(board.setString(draggedA2.text, forType: .string))
            let temp2 = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(
                changeCount: temp2, ownedBefore: true,
                contentBatchID: draggedA2.batchID, previousChangeCount: prev2
            )
            clipboard.notePaste(at: start + 6.5)
            #expect(!clipboard.batchDelivered)
            #expect(clipboard.endTemporaryPasteboardWrite(expectedChangeCount: temp2).isSettled)

            // 3A) External X -> C starts BEFORE temp write -> C resolves DURING temp write -> end publishes C.
            let cSeedID = try #require(collect(first, into: clipboard, using: board, at: start + 10)).itemID
            let draggedSeed = try #require(clipboard.dragSelection(from: cSeedID))
            externalCopy("External X", to: board)
            let prevX = board.changeCount
            let tokenC1 = clipboard.beginCapture(atChangeCount: prevX, at: start + 11)
            board.clearContents()
            #expect(board.setString(draggedSeed.text, forType: .string))
            let temp3 = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(
                changeCount: temp3, ownedBefore: false,
                contentBatchID: draggedSeed.batchID, previousChangeCount: prevX
            )
            #expect(clipboard.collect(third, token: tokenC1) != nil)
            #expect(clipboard.endTemporaryPasteboardWrite(expectedChangeCount: temp3).isSettled)
            #expect(board.string(forType: .string) == blocks(third))

            // 3B) External Y -> C starts BEFORE temp write -> temp write restores Y -> C resolves AFTER restore -> publishes C.
            let cSeed2ID = try #require(collect(first, into: clipboard, using: board, at: start + 15)).itemID
            let draggedSeed2 = try #require(clipboard.dragSelection(from: cSeed2ID))
            externalCopy("External Y", to: board)
            let prevY = board.changeCount
            let tokenC2 = clipboard.beginCapture(atChangeCount: prevY, at: start + 16)
            board.clearContents()
            #expect(board.setString(draggedSeed2.text, forType: .string))
            let temp4 = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(
                changeCount: temp4, ownedBefore: false,
                contentBatchID: draggedSeed2.batchID, previousChangeCount: prevY
            )
            #expect(!clipboard.endTemporaryPasteboardWrite(expectedChangeCount: temp4).isSettled)
            externalCopy("External Y", to: board)
            clipboard.noteTemporaryPasteboardRestored(changeCount: board.changeCount)
            #expect(clipboard.collect(third, token: tokenC2) != nil)
            #expect(board.string(forType: .string) == blocks(third))
        }
    }

    @Test func chainedTempWritesPreservePasteLockRestoreChainBatchContinuationAndFallbackCopyBatchID() throws {
        try withPasteboard { clipboard, board in
            let start: TimeInterval = 8_500
            let first = window(12, title: "First")
            let second = window(13, title: "Second")
            let third = window(14, title: "Third")
            let fourth = window(15, title: "Fourth")

            // 1) Paste lock from 1st temp write survives a 2nd temp write so older in-flight B cannot overwrite A.
            let aID = try #require(collect(first, into: clipboard, using: board, at: start)).itemID
            let draggedA = try #require(clipboard.dragSelection(from: aID))
            externalCopy("External 1", to: board)
            let prev1 = board.changeCount
            board.clearContents()
            #expect(board.setString(draggedA.text, forType: .string))
            let temp1 = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(
                changeCount: temp1, ownedBefore: false,
                contentBatchID: draggedA.batchID, previousChangeCount: prev1
            )
            let tokenOlderB = clipboard.beginCapture(atChangeCount: temp1, at: start + 1)
            clipboard.notePaste(at: start + 1.1)
            #expect(clipboard.endTemporaryPasteboardWrite(expectedChangeCount: temp1).isSettled)
            #expect(board.string(forType: .string) == draggedA.text)

            // 2nd temp write begins while B is still in flight, then B finishes during 2nd temp write.
            let prev2 = board.changeCount
            board.clearContents()
            #expect(board.setString(blocks(third), forType: .string))
            let temp2 = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(
                changeCount: temp2, ownedBefore: false,
                contentBatchID: draggedA.batchID, previousChangeCount: prev2
            )
            #expect(clipboard.collect(second, token: tokenOlderB) != nil)
            #expect(!clipboard.endTemporaryPasteboardWrite(expectedChangeCount: temp2).isSettled)
            board.clearContents()
            #expect(board.setString(draggedA.text, forType: .string))
            clipboard.noteTemporaryPasteboardRestored(changeCount: board.changeCount)
            #expect(board.string(forType: .string) == draggedA.text)

            // 2) Two consecutive restores of X transitively preserve C's authorization.
            let seedID = try #require(collect(first, into: clipboard, using: board, at: start + 5)).itemID
            let draggedSeed = try #require(clipboard.dragSelection(from: seedID))
            externalCopy("External X", to: board)
            let countX0 = board.changeCount
            let tokenC = clipboard.beginCapture(atChangeCount: countX0, at: start + 6)

            // 1st temp write + restore X
            board.clearContents()
            #expect(board.setString(draggedSeed.text, forType: .string))
            let t1 = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(
                changeCount: t1, ownedBefore: false,
                contentBatchID: draggedSeed.batchID, previousChangeCount: countX0
            )
            #expect(!clipboard.endTemporaryPasteboardWrite(expectedChangeCount: t1).isSettled)
            externalCopy("External X", to: board)
            let countX1 = board.changeCount
            clipboard.noteTemporaryPasteboardRestored(changeCount: countX1)

            // 2nd temp write + restore X
            board.clearContents()
            #expect(board.setString(draggedSeed.text, forType: .string))
            let t2 = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(
                changeCount: t2, ownedBefore: false,
                contentBatchID: draggedSeed.batchID, previousChangeCount: countX1
            )
            #expect(!clipboard.endTemporaryPasteboardWrite(expectedChangeCount: t2).isSettled)
            externalCopy("External X", to: board)
            clipboard.noteTemporaryPasteboardRestored(changeCount: board.changeCount)

            #expect(clipboard.collect(third, token: tokenC) != nil)
            #expect(board.string(forType: .string) == blocks(third))

            // 3) External Y -> C starts on Y -> temp write covers Y -> D starts during temp write -> [C, D] stay together.
            let seed2ID = try #require(collect(first, into: clipboard, using: board, at: start + 10)).itemID
            let draggedSeed2 = try #require(clipboard.dragSelection(from: seed2ID))
            externalCopy("External Y", to: board)
            let countY = board.changeCount
            let tokenC2 = clipboard.beginCapture(atChangeCount: countY, at: start + 11)
            board.clearContents()
            #expect(board.setString(draggedSeed2.text, forType: .string))
            let tY = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(
                changeCount: tY, ownedBefore: false,
                contentBatchID: draggedSeed2.batchID, previousChangeCount: countY
            )
            let tokenD2 = clipboard.beginCapture(atChangeCount: tY, at: start + 11.5)
            #expect(clipboard.collect(third, token: tokenC2) != nil)
            #expect(clipboard.collect(fourth, token: tokenD2) != nil)
            #expect(clipboard.endTemporaryPasteboardWrite(expectedChangeCount: tY).isSettled)
            #expect(clipboard.items.count == 2)
            #expect(board.string(forType: .string) == blocks(third, fourth))

            // 4) Fallback copy(staleSelectionA) after B became current batch must use A's batchID.
            let oldAID = try #require(collect(first, into: clipboard, using: board, at: start + 15)).itemID
            let staleA = try #require(clipboard.dragSelection(from: oldAID))
            externalCopy("External Z", to: board)
            collect(second, into: clipboard, using: board, at: start + 16)
            #expect(clipboard.copy(staleA, at: start + 16.5))
            clipboard.notePaste(at: start + 17)
            #expect(!clipboard.batchDelivered)
        }
    }

    @Test func midTempCaptureSurvivesChainedRestoreAndPostPasteCaptureStartsFresh() throws {
        try withPasteboard { clipboard, board in
            let start: TimeInterval = 9_500
            let first = window(12, title: "First")
            let second = window(13, title: "Second")
            let third = window(14, title: "Third")

            // 1A) C starts during 1st temp write -> 1st restores X -> 2nd temp write runs -> C resolves DURING 2nd temp write.
            let seedID = try #require(collect(first, into: clipboard, using: board, at: start)).itemID
            let draggedSeed = try #require(clipboard.dragSelection(from: seedID))
            externalCopy("External X", to: board)
            let x0 = board.changeCount
            board.clearContents()
            #expect(board.setString(draggedSeed.text, forType: .string))
            let t1 = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(
                changeCount: t1, ownedBefore: false,
                contentBatchID: draggedSeed.batchID, previousChangeCount: x0
            )
            let tokenC1 = clipboard.beginCapture(atChangeCount: t1, at: start + 1)
            #expect(!clipboard.endTemporaryPasteboardWrite(expectedChangeCount: t1).isSettled)
            externalCopy("External X", to: board)
            let x1 = board.changeCount
            clipboard.noteTemporaryPasteboardRestored(changeCount: x1)

            board.clearContents()
            #expect(board.setString(draggedSeed.text, forType: .string))
            let t2 = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(
                changeCount: t2, ownedBefore: false,
                contentBatchID: draggedSeed.batchID, previousChangeCount: x1
            )
            #expect(clipboard.collect(third, token: tokenC1) != nil)
            #expect(clipboard.endTemporaryPasteboardWrite(expectedChangeCount: t2).isSettled)
            #expect(board.string(forType: .string) == blocks(third))

            // 1B) Same, but C resolves AFTER 2nd restore of X.
            let seed2ID = try #require(collect(first, into: clipboard, using: board, at: start + 5)).itemID
            let draggedSeed2 = try #require(clipboard.dragSelection(from: seed2ID))
            externalCopy("External Y", to: board)
            let y0 = board.changeCount
            board.clearContents()
            #expect(board.setString(draggedSeed2.text, forType: .string))
            let ty1 = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(
                changeCount: ty1, ownedBefore: false,
                contentBatchID: draggedSeed2.batchID, previousChangeCount: y0
            )
            let tokenC2 = clipboard.beginCapture(atChangeCount: ty1, at: start + 6)
            #expect(!clipboard.endTemporaryPasteboardWrite(expectedChangeCount: ty1).isSettled)
            externalCopy("External Y", to: board)
            let y1 = board.changeCount
            clipboard.noteTemporaryPasteboardRestored(changeCount: y1)

            board.clearContents()
            #expect(board.setString(draggedSeed2.text, forType: .string))
            let ty2 = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(
                changeCount: ty2, ownedBefore: false,
                contentBatchID: draggedSeed2.batchID, previousChangeCount: y1
            )
            #expect(!clipboard.endTemporaryPasteboardWrite(expectedChangeCount: ty2).isSettled)
            externalCopy("External Y", to: board)
            clipboard.noteTemporaryPasteboardRestored(changeCount: board.changeCount)
            #expect(clipboard.collect(third, token: tokenC2) != nil)
            #expect(board.string(forType: .string) == blocks(third))

            // 2) Temp write A -> B starts -> real ⌘V pastes A -> B resolves (suppressed) -> next ⌘⌘ C starts fresh [C].
            let aID = try #require(collect(first, into: clipboard, using: board, at: start + 10)).itemID
            let draggedA = try #require(clipboard.dragSelection(from: aID))
            externalCopy("External Z", to: board)
            let z0 = board.changeCount
            board.clearContents()
            #expect(board.setString(draggedA.text, forType: .string))
            let tz = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(
                changeCount: tz, ownedBefore: false,
                contentBatchID: draggedA.batchID, previousChangeCount: z0
            )
            let tokenB = clipboard.beginCapture(atChangeCount: tz, at: start + 11)
            clipboard.notePaste(at: start + 11.1)
            #expect(clipboard.endTemporaryPasteboardWrite(expectedChangeCount: tz).isSettled)
            #expect(clipboard.collect(second, token: tokenB) != nil)
            #expect(board.string(forType: .string) == draggedA.text)

            collect(third, into: clipboard, using: board, at: start + 12)
            #expect(clipboard.items.count == 1)
            #expect(board.string(forType: .string) == blocks(third))
        }
    }

    @Test func repeatedPasteOnPasteLockedContentAndGuardedFallbackCopyWorkCleanly() throws {
        try withPasteboard { clipboard, board in
            let start: TimeInterval = 9_800
            let first = window(12, title: "First")
            let second = window(13, title: "Second")
            let third = window(14, title: "Third")

            // 1) Temp write A -> real ⌘V -> B starts (still in flight) -> temp write ends (paste-locked A) ->
            //    user presses real ⌘V AGAIN on A -> B resolves -> next ⌘⌘ C must start fresh [C], not [B, C].
            let aID = try #require(collect(first, into: clipboard, using: board, at: start)).itemID
            let draggedA = try #require(clipboard.dragSelection(from: aID))
            externalCopy("External 1", to: board)
            let prev1 = board.changeCount
            board.clearContents()
            #expect(board.setString(draggedA.text, forType: .string))
            let t1 = board.changeCount
            clipboard.beginTemporaryPasteboardWrite(
                changeCount: t1, ownedBefore: false,
                contentBatchID: draggedA.batchID, previousChangeCount: prev1
            )
            clipboard.notePaste(at: start + 1)
            let tokenB = clipboard.beginCapture(atChangeCount: t1, at: start + 1.1)
            #expect(clipboard.endTemporaryPasteboardWrite(expectedChangeCount: t1).isSettled)
            // Second real ⌘V on paste-locked A advances paste sequence past B.
            clipboard.notePaste(at: start + 1.5)
            #expect(clipboard.collect(second, token: tokenB) != nil)
            #expect(board.string(forType: .string) == draggedA.text)

            collect(third, into: clipboard, using: board, at: start + 2)
            #expect(clipboard.items.count == 1)
            #expect(board.string(forType: .string) == blocks(third))

            // 2) Delayed fallback copyIfUnchanged preserves a newer manual copy made while waiting.
            let id1 = try #require(collect(first, into: clipboard, using: board, at: start + 5)).itemID
            let id2 = try #require(collect(second, into: clipboard, using: board, at: start + 6)).itemID
            let sel1 = try #require(clipboard.selection(for: id1))
            let sel2 = try #require(clipboard.selection(for: id2))
            let initialCount = board.changeCount
            #expect(clipboard.copy(sel2, at: start + 6.5))
            #expect(clipboard.copyIfUnchanged(sel1, expectedChangeCount: initialCount, at: start + 7) == .pasteboardChanged)
            #expect(board.string(forType: .string) == blocks(second))

            // When unchanged, copyIfUnchanged succeeds and preserves sel1's batchID.
            let unchangedCount = board.changeCount
            #expect(clipboard.copyIfUnchanged(sel1, expectedChangeCount: unchangedCount, at: start + 7.5) == .copied(changeCount: board.changeCount))
            #expect(board.string(forType: .string) == blocks(first))

            // 3) Cancelling a failed temp write restores exact pre-write content (A, not A+B) and autoSynced ownership.
            clipboard.clear()
            collect(first, into: clipboard, using: board, at: start + 10)
            let tokenB2 = clipboard.beginCapture(atChangeCount: board.changeCount, at: start + 11)
            clipboard.notePaste(at: start + 11.1)
            #expect(clipboard.collect(second, token: tokenB2) != nil)
            // Pasteboard still has A while shelf has [A, B].
            #expect(board.string(forType: .string) == blocks(first))
            let prevCount = board.changeCount
            let claimedCount = board.clearContents()
            clipboard.beginTemporaryPasteboardWrite(
                changeCount: claimedCount, ownedBefore: true, resyncAllOnEnd: true,
                contentBatchID: sel1.batchID, previousChangeCount: prevCount
            )
            clipboard.cancelTemporaryPasteboardWrite(expectedChangeCount: claimedCount)
            board.clearContents()
            #expect(board.setString(blocks(first), forType: .string))
            clipboard.noteTemporaryPasteboardRestored(changeCount: board.changeCount, restoredKind: .autoSynced)
            #expect(board.string(forType: .string) == blocks(first))
            #expect(clipboard.ownsAutoSyncedPasteboard)
        }
    }

    @Test func manualCopyAndCopySessionIDRespectBatchDeliveryOwnershipAndInFlightCaptures() throws {
        try withPasteboard { clipboard, board in
            let start: TimeInterval = 8_000
            var agy = WindowObjectReference(kind: .antigravity)
            agy.conversationId = "e5c0a6a9-6265-4057-8538-e33ec52be219"
            let first = window(12, title: "First", object: agy)
            let second = window(13, title: "Second")
            let third = window(14, title: "Third")

            let firstID = try #require(collect(first, into: clipboard, using: board, at: start)).itemID
            collect(second, into: clipboard, using: board, at: start + 2)
            clipboard.notePaste(at: start + 3)
            #expect(clipboard.batchDelivered)

            // 1) Manual Copy refreshes idle activity but does not reopen the delivered batch.
            let all = try #require(clipboard.all)
            #expect(clipboard.copy(all, at: start + 4))
            #expect(clipboard.batchDelivered)
            collect(third, into: clipboard, using: board, at: start + 5)
            #expect(clipboard.items.count == 1)
            #expect(board.string(forType: .string) == blocks(third))

            // 2) An older in-flight capture must not overwrite a newer explicit manual copy.
            let aID = try #require(collect(first, into: clipboard, using: board, at: start + 6)).itemID
            let tokenSlow = clipboard.beginCapture(atChangeCount: board.changeCount, at: start + 7)
            let singleA = try #require(clipboard.selection(for: aID))
            #expect(clipboard.copy(singleA, at: start + 7.5))
            #expect(board.string(forType: .string) == blocks(first))
            #expect(clipboard.collect(second, token: tokenSlow) != nil)
            #expect(board.string(forType: .string) == blocks(first))

            // 3) Copying a raw session ID relinquishes reference-batch ownership so a subsequent ⌘⌘ starts fresh.
            let idDot = try #require(collect(first, into: clipboard, using: board, at: start + 10)).itemID
            #expect(clipboard.copySessionID(for: idDot, at: start + 11))
            #expect(!clipboard.ownsPasteboard)
            #expect(board.string(forType: .string) == "e5c0a6a9-6265-4057-8538-e33ec52be219")
            collect(second, into: clipboard, using: board, at: start + 12)
            #expect(clipboard.items.count == 1)
            #expect(board.string(forType: .string) == blocks(second))
            _ = firstID
        }
    }

    @Test func thirtySecondBoundaryIsConsistentAcrossBatchAndIdleExpiry() {
        withPasteboard { clipboard, board in
            let start: TimeInterval = 9_000
            let first = window(12, title: "First")
            let second = window(13, title: "Second")
            let third = window(14, title: "Third")

            collect(first, into: clipboard, using: board, at: start)
            #expect(!clipboard.expireIfIdle(at: start + 29.999))
            collect(second, into: clipboard, using: board, at: start + 29.999)
            #expect(clipboard.items.count == 2)

            // Exactly 30.000s after `second` starts a fresh batch.
            collect(third, into: clipboard, using: board, at: start + 59.999)
            #expect(clipboard.items.count == 1)
            #expect(board.string(forType: .string) == blocks(third))

            // Exactly 30.000s of inactivity expires the shelf.
            #expect(!clipboard.expireIfIdle(at: start + 89.998))
            #expect(clipboard.expireIfIdle(at: start + 89.999))
            #expect(clipboard.items.isEmpty)
        }
    }

    @Test func pasteShortcutMatcherHandlesLayoutsAndRejectsWrongModifiers() {
        #expect(DoubleCommandTap.isPasteShortcut(
            charactersIgnoringModifiers: "v", keyCode: 0x09,
            command: true, shift: false, option: false, control: false, function: false
        ))
        #expect(DoubleCommandTap.isPasteShortcut(
            charactersIgnoringModifiers: "V", keyCode: 0x2F,
            command: true, shift: true, option: true, control: false, function: false
        ))
        #expect(DoubleCommandTap.isPasteShortcut(
            charactersIgnoringModifiers: "v", keyCode: 0x2F,
            command: true, shift: true, option: false, control: false, function: false
        ))
        #expect(DoubleCommandTap.isPasteShortcut(
            charactersIgnoringModifiers: nil, keyCode: 0x09,
            command: true, shift: false, option: false, control: false, function: false
        ))
        // Reject bare ⌥⌘V, ⌃⌘V, Fn⌘V, plain v, and ⌘C.
        #expect(!DoubleCommandTap.isPasteShortcut(
            charactersIgnoringModifiers: "v", keyCode: 0x09,
            command: true, shift: false, option: true, control: false, function: false
        ))
        #expect(!DoubleCommandTap.isPasteShortcut(
            charactersIgnoringModifiers: "v", keyCode: 0x09,
            command: true, shift: false, option: false, control: true, function: false
        ))
        #expect(!DoubleCommandTap.isPasteShortcut(
            charactersIgnoringModifiers: "v", keyCode: 0x09,
            command: true, shift: false, option: false, control: false, function: true
        ))
        #expect(!DoubleCommandTap.isPasteShortcut(
            charactersIgnoringModifiers: "v", keyCode: 0x09,
            command: false, shift: false, option: false, control: false, function: false
        ))
        #expect(!DoubleCommandTap.isPasteShortcut(
            charactersIgnoringModifiers: "c", keyCode: 0x08,
            command: true, shift: false, option: false, control: false, function: false
        ))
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
                         using board: NSPasteboard, at now: TimeInterval? = nil) -> ReferenceClipboard.Capture? {
        clipboard.collect(reference, generation: clipboard.generation, atChangeCount: board.changeCount, at: now)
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
