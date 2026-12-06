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
        let pageURL: String?
        let sessionTitle: String?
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
        fileprivate var window: WindowIdentity?
    }

    public struct Selection {
        public let text: String
        public let batchID: UUID?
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

    public enum CopyIfUnchangedResult: Equatable, Sendable {
        case copied(changeCount: Int)
        case pasteboardChanged
        case writeFailed(restoredChangeCount: Int?)
    }

    public enum TemporaryWriteSettlement: Equatable, Sendable {
        /// Published a newer authorized capture; callers must NOT treat this as an equivalent restore of prior content.
        case publishedNewCapture(changeCount: Int)
        /// Left user-pasted temporary content intact; callers must NOT restore prior content.
        case preservedPastedTemp(changeCount: Int)
        /// Resynced the remaining owned auto-batch after drag consumption.
        case resyncedRemaining(changeCount: Int)
        /// Caller should restore its saved pre-write snapshot if applicable.
        case needsExternalRestore
        /// An internal settlement write cleared the pasteboard (`claimedChangeCount`) and then failed `setString`;
        /// caller should restore `savedBefore` using `claimedChangeCount` regardless of `resyncAllBefore`.
        case writeFailed(claimedChangeCount: Int)

        public var isSettled: Bool {
            switch self {
            case .publishedNewCapture, .preservedPastedTemp, .resyncedRemaining:
                return true
            case .needsExternalRestore, .writeFailed:
                return false
            }
        }
    }

    public enum RestoredPasteboardKind: Equatable, Sendable {
        case external
        case explicitCopy
        case autoSynced
    }

    public struct CaptureToken: Sendable, Equatable {
        public let generation: UUID
        public let batchID: UUID
        public let atChangeCount: Int
        public let capturedAt: TimeInterval
        public let explicitCopyVersion: UInt64
        public let sequence: UInt64
    }

    public static let batchContinuationWindow: TimeInterval = 30

    public private(set) var items: [Item] = []
    public private(set) var selectedIDs: Set<Item.ID> = []
    public private(set) var editingID: Item.ID?
    public private(set) var generation = UUID()
    public var batchDelivered: Bool { deliveredBatchID == currentBatchID }
    public private(set) var lastCaptureAt: TimeInterval?
    public private(set) var lastActivityAt: TimeInterval?

    private let pasteboard: NSPasteboard?
    @ObservationIgnored private let clock: () -> TimeInterval
    @ObservationIgnored private var currentBatchID = UUID()
    @ObservationIgnored private var appliedBatchID: UUID?
    @ObservationIgnored private var deliveredBatchID: UUID?
    @ObservationIgnored private var pasteboardBatchID: UUID?
    @ObservationIgnored private var pasteboardIsExplicitCopy = false
    @ObservationIgnored private var inFlightCaptureCount = 0
    @ObservationIgnored private var batchEntryChangeCounts: Set<Int> = []
    @ObservationIgnored private var writtenChangeCount: Int?
    @ObservationIgnored private var explicitCopyVersion: UInt64 = 0
    public var explicitCopyVersionSnapshot: UInt64 { explicitCopyVersion }
    @ObservationIgnored private var eventSequence: UInt64 = 0
    @ObservationIgnored private var lastCaptureSequence: UInt64 = 0
    @ObservationIgnored private var temporaryPasteboardWrite: TemporaryWrite?
    @ObservationIgnored private var pendingRestore: (startedBatchID: UUID?, equivalentCounts: Set<Int>, lockedPasteSequence: UInt64?, preWritePasteboardBatchID: UUID?)?
    @ObservationIgnored private var restoredChain: (currentCount: Int, equivalentCounts: Set<Int>, batchID: UUID?)?
    @ObservationIgnored private var pasteLockedPasteboard: (changeCounts: Set<Int>, pasteSequence: UInt64)?

    private struct TemporaryWrite {
        let changeCount: Int
        let previousChangeCount: Int?
        let inheritedEquivalentCounts: Set<Int>
        let inheritedBatchID: UUID?
        let preWritePasteboardBatchID: UUID?
        let ownedBefore: Bool
        let resyncAllOnEnd: Bool
        let tempContentBatchID: UUID
        let explicitCopyVersionBefore: UInt64
        var pastedDuringTemp: Bool = false
        var lastPasteSequence: UInt64 = 0
        var startedBatchID: UUID? = nil
        var completedAuthorizedBatchID: UUID? = nil
        var completedAuthorizedSequence: UInt64 = 0
    }

    /// A nil pasteboard keeps fixtures and offscreen views independent of the system clipboard.
    public init(pasteboard: NSPasteboard? = nil, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.pasteboard = pasteboard
        self.clock = clock
    }

    /// Remaining seconds until the shelf becomes eligible for idle auto-dismiss under the monotonic clock.
    public func remainingIdleTime(at now: TimeInterval? = nil, window: TimeInterval = batchContinuationWindow) -> TimeInterval {
        guard let lastActivityAt else { return window }
        let current = now ?? clock()
        return max(0, window - (current - lastActivityAt))
    }

    @discardableResult
    public func add(title: String, text: String, summary: String = "", generation: UUID? = nil,
                    at now: TimeInterval? = nil) -> Item.ID? {
        guard generation == nil || generation == self.generation else { return nil }
        let timestamp = now ?? clock()
        if items.isEmpty {
            appliedBatchID = currentBatchID
        }
        lastCaptureAt = timestamp
        lastActivityAt = timestamp
        deliveredBatchID = nil
        return append(Item(title: title, summary: summary, text: text.trimmingCharacters(in: .newlines), window: nil))
    }

    /// Starts a capture at gesture time so rapid back-to-back ⌘⌘ presses share the same batch ID
    /// and are protected from idle expiration while resolving asynchronously.
    public func beginCapture(atChangeCount: Int, at now: TimeInterval? = nil) -> CaptureToken {
        let timestamp = now ?? clock()
        eventSequence &+= 1
        let seq = eventSequence
        let startsNew = shouldStartNewBatch(atChangeCount: atChangeCount, at: timestamp)
        if startsNew {
            currentBatchID = UUID()
            batchEntryChangeCounts = [atChangeCount]
        } else {
            batchEntryChangeCounts.insert(atChangeCount)
        }
        if var temp = temporaryPasteboardWrite, atChangeCount == temp.changeCount {
            temp.startedBatchID = currentBatchID
            temporaryPasteboardWrite = temp
        }
        lastCaptureAt = timestamp
        lastActivityAt = timestamp
        lastCaptureSequence = seq
        inFlightCaptureCount += 1
        return CaptureToken(generation: generation, batchID: currentBatchID,
                            atChangeCount: atChangeCount, capturedAt: timestamp,
                            explicitCopyVersion: explicitCopyVersion, sequence: seq)
    }

    /// Balances `beginCapture` if resolving the window reference fails or aborts before `collect`.
    public func cancelCapture(_ token: CaptureToken) {
        guard token.generation == self.generation else { return }
        inFlightCaptureCount = max(0, inFlightCaptureCount - 1)
    }

    /// Convenience entry point for synchronous captures (primarily tests).
    @discardableResult
    public func collect(_ reference: WindowReference, generation: UUID, atChangeCount: Int,
                        at now: TimeInterval? = nil) -> Capture? {
        guard generation == self.generation else { return nil }
        let token = beginCapture(atChangeCount: atChangeCount, at: now)
        return collect(reference, token: token)
    }

    /// Completes an asynchronous capture started with `beginCapture`.
    /// Preserves newer external clipboard writes, newer explicit copies, and delivered batch pasteboards,
    /// while ignoring captures superseded by Clear All or a newer batch.
    @discardableResult
    public func collect(_ reference: WindowReference, token: CaptureToken) -> Capture? {
        guard token.generation == self.generation else { return nil }
        inFlightCaptureCount = max(0, inFlightCaptureCount - 1)
        guard token.batchID == currentBatchID else { return nil }
        if appliedBatchID != token.batchID {
            items.removeAll()
            selectedIDs.removeAll()
            editingID = nil
            appliedBatchID = token.batchID
        }
        if let existingActivity = lastActivityAt {
            lastActivityAt = max(existingActivity, token.capturedAt)
        } else {
            lastActivityAt = token.capturedAt
        }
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
        let pageURL = (object?.kind == .browser || reference.url != nil)
            ? WindowReference.visibleText(object?.url ?? reference.url)
            : nil
        let isSessionCapable = object?.kind == .antigravity || object?.kind == .codex || object?.kind == .editor
        // For `.editor`, `object?.name` is the active filename rather than the conversation title.
        let resolvedSessionTitle: String? = if object?.kind == .editor {
            WindowReference.visibleText(reference.windowTitle)
        } else {
            WindowReference.visibleText(object?.name) ?? WindowReference.visibleText(reference.windowTitle)
        }
        let sessionTitle: String? = (sessionID == nil && isSessionCapable) ? resolvedSessionTitle : nil
        let target = object.flatMap { object -> FeishuTarget? in
            guard object.kind == .feishu, object.url != nil || object.approval != nil || attachment != nil else { return nil }
            return FeishuTarget(url: object.url, serial: object.approval?.serial, attachment: attachment)
        }
        // The mail header does not expose a stable message ID.
        let identity = mail == nil ? WindowIdentity(windowID: reference.windowID, processID: reference.processID,
                                                    sessionID: sessionID, pageURL: pageURL,
                                                    sessionTitle: sessionTitle, feishuTarget: target) : nil
        let text = WindowReferenceMarkdown.clipboardText(for: [WindowReferenceMarkdown.window(reference)])
            .trimmingCharacters(in: .newlines)

        let id: Item.ID
        let matchIndex: Int?
        if let identity {
            if let exact = items.firstIndex(where: { $0.window == identity }) {
                matchIndex = exact
            } else if sessionID != nil, isSessionCapable, let resolvedSessionTitle {
                // Upgrade a uniquely matching unresolved placeholder from the same window instead of splitting into two dots.
                let placeholder = WindowIdentity(windowID: reference.windowID, processID: reference.processID,
                                                 sessionID: nil, pageURL: pageURL,
                                                 sessionTitle: resolvedSessionTitle, feishuTarget: target)
                let candidates = items.indices.filter { items[$0].window == placeholder }
                matchIndex = candidates.count == 1 ? candidates[0] : nil
            } else {
                matchIndex = nil
            }
        } else {
            matchIndex = nil
        }
        if let index = matchIndex {
            items[index].title = title
            items[index].summary = summary
            items[index].text = text
            items[index].sessionID = sessionID
            items[index].window = identity
            items[index].revision = UUID()
            id = items[index].id
        } else {
            id = append(Item(title: title, summary: summary, text: text, sessionID: sessionID, window: identity))
        }
        // Do not mutate the system pasteboard if this batch was already delivered via ⌘V
        // (keeps repeated ⌘V identical), if the user made a newer explicit manual copy, or if
        // the user pasted temporary content after this capture was triggered.
        if token.batchID == deliveredBatchID || token.explicitCopyVersion != explicitCopyVersion {
            return Capture(itemID: id, pasteboardWriteFailed: false)
        }
        if let locked = pasteLockedPasteboard, let pasteboard,
           locked.changeCounts.contains(pasteboard.changeCount), token.sequence < locked.pasteSequence {
            return Capture(itemID: id, pasteboardWriteFailed: false)
        }
        if var temp = temporaryPasteboardWrite, let pasteboard, pasteboard.changeCount == temp.changeCount {
            let authorizedForTemp = (token.atChangeCount == temp.changeCount)
                || temp.inheritedEquivalentCounts.contains(token.atChangeCount)
                || (temp.inheritedBatchID != nil && token.batchID == temp.inheritedBatchID)
                || (temp.ownedBefore && token.atChangeCount == writtenChangeCount)
            if authorizedForTemp {
                temp.completedAuthorizedBatchID = token.batchID
                temp.completedAuthorizedSequence = token.sequence
                temporaryPasteboardWrite = temp
            }
            return Capture(itemID: id, pasteboardWriteFailed: false)
        }
        return Capture(itemID: id, pasteboardWriteFailed: !syncAll(authorizedChangeCount: token.atChangeCount, batchID: token.batchID))
    }

    private func append(_ item: Item) -> Item.ID {
        items.append(item)
        if editingID == nil { editingID = item.id }
        return item.id
    }

    public func edit(_ id: Item.ID?) {
        editingID = items.first(where: { $0.id == id })?.id ?? items.last?.id
        if !items.isEmpty { lastActivityAt = clock() }
    }

    public func toggleSelection(_ id: Item.ID) {
        guard items.contains(where: { $0.id == id }) else { return }
        if selectedIDs.remove(id) == nil { selectedIDs.insert(id) }
        lastActivityAt = clock()
    }

    public func clearSelection() {
        selectedIDs.removeAll()
        if !items.isEmpty { lastActivityAt = clock() }
    }

    public func setText(_ text: String, for id: Item.ID) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].text != text else { return }
        items[index].text = text
        items[index].revision = UUID()
        lastActivityAt = clock()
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
        if items.isEmpty {
            if inFlightCaptureCount == 0 {
                deliveredBatchID = nil
                lastCaptureAt = nil
                lastActivityAt = nil
                appliedBatchID = nil
                batchEntryChangeCounts.removeAll()
            }
        } else {
            lastActivityAt = clock()
        }
        _ = syncAll()
    }

    /// Marks the batch currently on the pasteboard as pasted so the next ⌘⌘ starts a fresh batch.
    /// Does not clear the pasteboard, allowing repeated ⌘V pastes of the same batch, and does not
    /// prematurely mark an unrelated newer in-flight batch as delivered.
    public func notePaste(at now: TimeInterval? = nil) {
        let timestamp = now ?? clock()
        eventSequence &+= 1
        let seq = eventSequence
        if var temp = temporaryPasteboardWrite, let pasteboard, pasteboard.changeCount == temp.changeCount {
            temp.pastedDuringTemp = true
            temp.lastPasteSequence = seq
            temporaryPasteboardWrite = temp
            deliveredBatchID = temp.tempContentBatchID
            if !items.isEmpty { lastActivityAt = timestamp }
            return
        }
        if var locked = pasteLockedPasteboard, let pasteboard, locked.changeCounts.contains(pasteboard.changeCount) {
            locked.pasteSequence = seq
            pasteLockedPasteboard = locked
            if !items.isEmpty { lastActivityAt = timestamp }
            return
        }
        if pasteboard != nil {
            guard ownsPasteboard else { return }
            deliveredBatchID = pasteboardBatchID ?? currentBatchID
        } else {
            guard !items.isEmpty else { return }
            deliveredBatchID = currentBatchID
        }
        if !items.isEmpty { lastActivityAt = timestamp }
    }

    /// Refreshes the inactivity timestamp while the user is interacting with the shelf.
    /// Does not extend the ⌘⌘ batch continuation window (`lastCaptureAt`).
    public func noteInteraction(at now: TimeInterval? = nil) {
        guard !items.isEmpty else { return }
        lastActivityAt = now ?? clock()
    }

    /// Clears the shelf once it has been idle for `window` seconds without touching the pasteboard.
    /// Never expires while a ⌘⌘ capture is still resolving in flight.
    @discardableResult
    public func expireIfIdle(at now: TimeInterval? = nil, window: TimeInterval = batchContinuationWindow) -> Bool {
        guard !items.isEmpty, inFlightCaptureCount == 0, let lastActivityAt else { return false }
        let current = now ?? clock()
        guard current - lastActivityAt >= window else { return false }
        clear()
        return true
    }

    /// Discards pending captures started before Clear All as well as the dots on screen.
    public func clear() {
        generation = UUID()
        items.removeAll()
        selectedIDs.removeAll()
        editingID = nil
        deliveredBatchID = nil
        lastCaptureAt = nil
        lastActivityAt = nil
        appliedBatchID = nil
        inFlightCaptureCount = 0
        batchEntryChangeCounts.removeAll()
        pendingRestore = nil
        restoredChain = nil
        pasteLockedPasteboard = nil
        currentBatchID = UUID()
    }

    /// Registers a temporary pasteboard write (such as Drop-to-Paste), recording ownership,
    /// the dragged selection's original batch ID, and the transitive equivalence set of pre-write
    /// changeCounts so chained restores and paste locks remain exact.
    public func beginTemporaryPasteboardWrite(
        changeCount: Int,
        ownedBefore: Bool,
        resyncAllOnEnd: Bool? = nil,
        contentBatchID: UUID? = nil,
        previousChangeCount: Int? = nil
    ) {
        let shouldResyncAll = resyncAllOnEnd ?? (ownedBefore && !pasteboardIsExplicitCopy)
        var inheritedCounts: Set<Int> = []
        var inheritedBatchID: UUID? = nil
        if let prev = previousChangeCount {
            inheritedCounts.insert(prev)
            if let chain = restoredChain, chain.currentCount == prev {
                inheritedCounts.formUnion(chain.equivalentCounts)
                if chain.batchID == currentBatchID {
                    inheritedBatchID = chain.batchID
                }
            }
            if var locked = pasteLockedPasteboard, locked.changeCounts.contains(prev) {
                locked.changeCounts.insert(changeCount)
                pasteLockedPasteboard = locked
            }
        }
        temporaryPasteboardWrite = TemporaryWrite(
            changeCount: changeCount,
            previousChangeCount: previousChangeCount,
            inheritedEquivalentCounts: inheritedCounts,
            inheritedBatchID: inheritedBatchID,
            preWritePasteboardBatchID: ownedBefore ? pasteboardBatchID : nil,
            ownedBefore: ownedBefore,
            resyncAllOnEnd: shouldResyncAll,
            tempContentBatchID: contentBatchID ?? appliedBatchID ?? currentBatchID,
            explicitCopyVersionBefore: explicitCopyVersion
        )
        pendingRestore = nil
    }

    /// Ends a temporary pasteboard write and returns the exact settlement outcome (including the
    /// claimed changeCount written, so callers never re-read `pasteboard.changeCount` after writing).
    @discardableResult
    public func endTemporaryPasteboardWrite(expectedChangeCount: Int) -> TemporaryWriteSettlement {
        let state = temporaryPasteboardWrite
        if state?.changeCount == expectedChangeCount {
            temporaryPasteboardWrite = nil
        }
        guard let state, state.changeCount == expectedChangeCount,
              let pasteboard, pasteboard.changeCount == expectedChangeCount else {
            pendingRestore = nil
            return .needsExternalRestore
        }
        let inheritedLockSeq: UInt64? = {
            guard let locked = pasteLockedPasteboard, locked.changeCounts.contains(state.changeCount) else { return nil }
            return locked.pasteSequence
        }()
        let hasNewerAuthorizedCompletion =
            state.completedAuthorizedBatchID == currentBatchID &&
            appliedBatchID == currentBatchID &&
            explicitCopyVersion == state.explicitCopyVersionBefore &&
            currentBatchID != deliveredBatchID &&
            (!state.pastedDuringTemp || state.completedAuthorizedSequence > state.lastPasteSequence) &&
            (inheritedLockSeq == nil || state.completedAuthorizedSequence > inheritedLockSeq!)

        if hasNewerAuthorizedCompletion, let all {
            let attempt = writeAttempt(all.text, to: pasteboard, batchID: currentBatchID, isExplicitCopy: false)
            if attempt.wrote {
                pendingRestore = nil
                pasteLockedPasteboard = nil
                restoredChain = nil
                return .publishedNewCapture(changeCount: attempt.claimedCount)
            }
            pendingRestore = (
                startedBatchID: state.startedBatchID ?? state.inheritedBatchID,
                equivalentCounts: state.inheritedEquivalentCounts,
                lockedPasteSequence: inheritedLockSeq,
                preWritePasteboardBatchID: state.preWritePasteboardBatchID
            )
            return .writeFailed(claimedChangeCount: attempt.claimedCount)
        }
        // If the user pressed real ⌘V while the temporary content was on the pasteboard (and no newer
        // capture was triggered afterwards), leave that content intact and lock it against older in-flight captures.
        if state.pastedDuringTemp {
            pendingRestore = (
                startedBatchID: state.startedBatchID ?? state.inheritedBatchID,
                equivalentCounts: state.inheritedEquivalentCounts,
                lockedPasteSequence: state.lastPasteSequence,
                preWritePasteboardBatchID: state.preWritePasteboardBatchID
            )
            pasteLockedPasteboard = (changeCounts: [state.changeCount], pasteSequence: state.lastPasteSequence)
            return .preservedPastedTemp(changeCount: state.changeCount)
        }
        // If an explicit manual copy occurred before or during the temporary write, do not overwrite it with `all`.
        if !state.resyncAllOnEnd || explicitCopyVersion != state.explicitCopyVersionBefore {
            pendingRestore = (
                startedBatchID: state.startedBatchID ?? state.inheritedBatchID,
                equivalentCounts: state.inheritedEquivalentCounts,
                lockedPasteSequence: inheritedLockSeq,
                preWritePasteboardBatchID: state.preWritePasteboardBatchID
            )
            return .needsExternalRestore
        }
        // Auto-synced batch owned before temp write: resync remaining items while preserving delivery state.
        guard let all else {
            pendingRestore = nil
            restoredChain = nil
            return .needsExternalRestore
        }
        let attempt = writeAttempt(all.text, to: pasteboard, batchID: appliedBatchID ?? currentBatchID, isExplicitCopy: false)
        if attempt.wrote {
            pendingRestore = nil
            restoredChain = nil
            return .resyncedRemaining(changeCount: attempt.claimedCount)
        }
        pendingRestore = (
            startedBatchID: state.startedBatchID ?? state.inheritedBatchID,
            equivalentCounts: state.inheritedEquivalentCounts,
            lockedPasteSequence: inheritedLockSeq,
            preWritePasteboardBatchID: state.preWritePasteboardBatchID
        )
        return .writeFailed(claimedChangeCount: attempt.claimedCount)
    }

    /// Cancels an active temporary pasteboard write (e.g., when `setString` fails) without resyncing `all`,
    /// preparing `pendingRestore` so the caller can restore the exact pre-write pasteboard snapshot.
    public func cancelTemporaryPasteboardWrite(expectedChangeCount: Int) {
        let state = temporaryPasteboardWrite
        if state?.changeCount == expectedChangeCount {
            temporaryPasteboardWrite = nil
        }
        guard let state, state.changeCount == expectedChangeCount else {
            pendingRestore = nil
            return
        }
        let inheritedLockSeq: UInt64? = {
            guard let locked = pasteLockedPasteboard, locked.changeCounts.contains(state.changeCount) else { return nil }
            return locked.pasteSequence
        }()
        pendingRestore = (
            startedBatchID: state.startedBatchID ?? state.inheritedBatchID,
            equivalentCounts: state.inheritedEquivalentCounts,
            lockedPasteSequence: inheritedLockSeq,
            preWritePasteboardBatchID: state.preWritePasteboardBatchID
        )
    }

    /// Records the changeCount produced when restoring a saved pasteboard snapshot after Drop-to-Paste.
    /// Re-claims pasteboard ownership and original batch ID if restoring a TriCap copy, extends any active paste lock,
    /// and transitively preserves write authorization across chained restores of the same underlying clipboard.
    public func noteTemporaryPasteboardRestored(changeCount: Int, restoredKind: RestoredPasteboardKind = .external) {
        switch restoredKind {
        case .external:
            break
        case .explicitCopy:
            writtenChangeCount = changeCount
            pasteboardIsExplicitCopy = true
            if let preBatch = pendingRestore?.preWritePasteboardBatchID {
                pasteboardBatchID = preBatch
            }
        case .autoSynced:
            writtenChangeCount = changeCount
            pasteboardIsExplicitCopy = false
            if let preBatch = pendingRestore?.preWritePasteboardBatchID {
                pasteboardBatchID = preBatch
            }
        }
        if let pending = pendingRestore {
            if let lockSeq = pending.lockedPasteSequence {
                var counts = pasteLockedPasteboard?.changeCounts ?? []
                counts.insert(changeCount)
                pasteLockedPasteboard = (changeCounts: counts, pasteSequence: lockSeq)
            }
            if inFlightCaptureCount > 0 {
                let activeBatchID = (pending.startedBatchID == currentBatchID) ? pending.startedBatchID : nil
                var equivalents = pending.equivalentCounts
                equivalents.insert(changeCount)
                if activeBatchID != nil || !pending.equivalentCounts.isEmpty {
                    restoredChain = (currentCount: changeCount, equivalentCounts: equivalents, batchID: activeBatchID)
                    if activeBatchID != nil || !pending.equivalentCounts.isDisjoint(with: batchEntryChangeCounts) {
                        batchEntryChangeCounts.insert(changeCount)
                    }
                }
            }
        }
        pendingRestore = nil
    }

    public func noteTemporaryPasteboardRestored(changeCount: Int, restoredExplicitCopy: Bool) {
        noteTemporaryPasteboardRestored(
            changeCount: changeCount,
            restoredKind: restoredExplicitCopy ? .explicitCopy : .external
        )
    }

    private func shouldStartNewBatch(atChangeCount: Int, at now: TimeInterval) -> Bool {
        guard !items.isEmpty || inFlightCaptureCount > 0 else { return true }
        if batchDelivered { return true }
        if let locked = pasteLockedPasteboard, locked.changeCounts.contains(atChangeCount),
           lastCaptureSequence < locked.pasteSequence {
            return true
        }
        if let temp = temporaryPasteboardWrite, temp.changeCount == atChangeCount,
           temp.pastedDuringTemp, lastCaptureSequence < temp.lastPasteSequence {
            return true
        }
        if let lastCaptureAt, now - lastCaptureAt >= Self.batchContinuationWindow {
            return true
        }
        if pasteboard != nil {
            let matchesWritten = atChangeCount == writtenChangeCount
            let matchesTempForBatch = temporaryPasteboardWrite.map { temp -> Bool in
                guard atChangeCount == temp.changeCount else { return false }
                if temp.ownedBefore { return true }
                return !temp.inheritedEquivalentCounts.isDisjoint(with: batchEntryChangeCounts)
            } ?? false
            let matchesBatchEntry = batchEntryChangeCounts.contains(atChangeCount)
            if !(matchesWritten || matchesTempForBatch || matchesBatchEntry) {
                return true
            }
        }
        return false
    }

    public var all: Selection? { makeSelection(items) }

    public var ownsPasteboard: Bool {
        guard let writtenChangeCount else { return false }
        return pasteboard?.changeCount == writtenChangeCount
    }

    /// True only when the pasteboard currently holds TriCap's auto-synced batch (not a manual explicit copy).
    public var ownsAutoSyncedPasteboard: Bool {
        ownsPasteboard && !pasteboardIsExplicitCopy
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

    /// Copies a raw session ID without claiming reference-batch clipboard ownership.
    @discardableResult
    public func copySessionID(for id: Item.ID, at now: TimeInterval? = nil) -> Bool {
        guard let pasteboard, let value = sessionID(for: id) else { return false }
        pasteboard.clearContents()
        let wrote = pasteboard.setString(value, forType: .string)
        if wrote {
            writtenChangeCount = nil
            pasteboardBatchID = nil
            pasteboardIsExplicitCopy = false
            explicitCopyVersion &+= 1
            lastActivityAt = now ?? clock()
        }
        return wrote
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

    /// A user explicitly clicked Copy, so this write can take ownership of the clipboard
    /// while refreshing shelf idle time and preserving any existing batch delivery boundary.
    @discardableResult
    public func copy(_ selection: Selection, at now: TimeInterval? = nil) -> Bool {
        guard let pasteboard else { return false }
        let wrote = write(selection.text, to: pasteboard, batchID: selection.batchID ?? appliedBatchID ?? currentBatchID, isExplicitCopy: true)
        if wrote {
            explicitCopyVersion &+= 1
            lastActivityAt = now ?? clock()
        }
        return wrote
    }

    /// Fallback copy used after an async wait (such as Drop-to-Paste activation failure):
    /// only writes if no newer manual or external copy modified the pasteboard in the meantime,
    /// and restores the pre-write snapshot (including ownership, capture auth, and paste lock) if `setString` fails.
    @discardableResult
    public func copyIfUnchanged(_ selection: Selection, expectedChangeCount: Int, at now: TimeInterval? = nil) -> CopyIfUnchangedResult {
        guard let pasteboard else { return .writeFailed(restoredChangeCount: nil) }
        guard pasteboard.changeCount == expectedChangeCount else { return .pasteboardChanged }
        let saved: [[(NSPasteboard.PasteboardType, Data)]] = (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }.filter { !$0.isEmpty }
        let previousOwned = (writtenChangeCount == expectedChangeCount)
        let previousExplicit = pasteboardIsExplicitCopy
        let previousBatch = pasteboardBatchID
        // Best-effort final guard immediately before `clearContents()` (NSPasteboard has no atomic CAS).
        guard pasteboard.changeCount == expectedChangeCount else { return .pasteboardChanged }
        let claimedCount = pasteboard.clearContents()
        let wrote = pasteboard.setString(selection.text, forType: .string)
        if wrote {
            writtenChangeCount = claimedCount
            pasteboardBatchID = selection.batchID ?? appliedBatchID ?? currentBatchID
            pasteboardIsExplicitCopy = true
            pasteLockedPasteboard = nil
            restoredChain = nil
            explicitCopyVersion &+= 1
            lastActivityAt = now ?? clock()
            return .copied(changeCount: claimedCount)
        }
        var restoredClaimedCount: Int? = nil
        if pasteboard.changeCount == claimedCount {
            let restoredCount = pasteboard.clearContents()
            let restoredOK: Bool
            if saved.isEmpty {
                restoredOK = true
            } else {
                let restoredItems: [NSPasteboardItem] = saved.map { pairs in
                    let item = NSPasteboardItem()
                    for (type, data) in pairs { item.setData(data, forType: type) }
                    return item
                }
                restoredOK = pasteboard.writeObjects(restoredItems)
            }
            if restoredOK {
                restoredClaimedCount = restoredCount
                if previousOwned {
                    writtenChangeCount = restoredCount
                    pasteboardIsExplicitCopy = previousExplicit
                    pasteboardBatchID = previousBatch
                }
                if var locked = pasteLockedPasteboard, locked.changeCounts.contains(expectedChangeCount) {
                    locked.changeCounts.insert(restoredCount)
                    pasteLockedPasteboard = locked
                }
                if inFlightCaptureCount > 0 {
                    var equivalents: Set<Int> = [expectedChangeCount, restoredCount]
                    var inheritedBatch: UUID? = nil
                    if let existing = restoredChain, existing.currentCount == expectedChangeCount {
                        equivalents.formUnion(existing.equivalentCounts)
                        if existing.batchID == currentBatchID { inheritedBatch = existing.batchID }
                    }
                    restoredChain = (currentCount: restoredCount, equivalentCounts: equivalents, batchID: inheritedBatch)
                    if inheritedBatch != nil || !equivalents.isDisjoint(with: batchEntryChangeCounts) {
                        batchEntryChangeCounts.insert(restoredCount)
                    }
                }
            }
        }
        return .writeFailed(restoredChangeCount: restoredClaimedCount)
    }

    private func makeSelection(_ candidates: [Item]) -> Selection? {
        let valid = candidates.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !valid.isEmpty else { return nil }
        return Selection(
            text: WindowReferenceMarkdown.joinClipboardBlocks(valid.map(\.text)),
            batchID: appliedBatchID ?? currentBatchID,
            items: valid
        )
    }

    private func syncAll(authorizedChangeCount: Int? = nil, batchID: UUID? = nil) -> Bool {
        guard let pasteboard, let all else { return true }
        let count = pasteboard.changeCount
        if let temp = temporaryPasteboardWrite, count == temp.changeCount {
            return true
        }
        let targetBatchID = batchID ?? appliedBatchID ?? currentBatchID
        let matchesRestored = restoredChain.map { chain -> Bool in
            guard chain.currentCount == count else { return false }
            let matchesBatch = chain.batchID != nil && chain.batchID == targetBatchID
            let matchesEquivalent = authorizedChangeCount.map { chain.equivalentCounts.contains($0) } ?? false
            return matchesBatch || matchesEquivalent
        } ?? false
        if matchesRestored { restoredChain = nil }
        guard count == writtenChangeCount || count == authorizedChangeCount || matchesRestored else { return true }
        return write(all.text, to: pasteboard, batchID: targetBatchID, isExplicitCopy: false)
    }

    private func write(_ text: String, to pasteboard: NSPasteboard, batchID: UUID, isExplicitCopy: Bool) -> Bool {
        writeAttempt(text, to: pasteboard, batchID: batchID, isExplicitCopy: isExplicitCopy).wrote
    }

    private func writeAttempt(_ text: String, to pasteboard: NSPasteboard, batchID: UUID, isExplicitCopy: Bool) -> (claimedCount: Int, wrote: Bool) {
        let claimedCount = pasteboard.clearContents()
        let wrote = pasteboard.setString(text, forType: .string)
        writtenChangeCount = wrote ? claimedCount : nil
        pasteboardBatchID = wrote ? batchID : nil
        pasteboardIsExplicitCopy = wrote && isExplicitCopy
        if wrote {
            pasteLockedPasteboard = nil
            restoredChain = nil
        }
        return (claimedCount: claimedCount, wrote: wrote)
    }
}
