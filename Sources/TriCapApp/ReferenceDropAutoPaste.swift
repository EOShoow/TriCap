import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import TriCapKit

/// Delivers a dragged reference via click-to-focus + ⌘V when dropped onto apps (such as
/// Antigravity) whose dropzone consumes external plain-text drags without inserting text.
///
/// Never posts Return/Enter; never alters external clipboard contents permanently; degrades to a
/// clipboard copy + notice if Accessibility is unavailable or focus cannot be confirmed.
@MainActor
enum ReferenceDropAutoPaste {
    struct Target {
        let pid: pid_t
        let bundleIdentifier: String
        let bundleURL: URL?
    }

    private static let virtualKeyV: CGKeyCode = 0x09
    /// Tags synthetic ⌘V events posted by Drop-to-Paste so `DoubleCommandMonitor` ignores them.
    static let syntheticPasteUserData: Int64 = 0x54524350
    /// Serializes overlapping Drop-to-Paste deliveries so the second drop never snapshots the first's temporary pasteboard.
    private static var pendingDelivery: Task<Void, Never>?
    /// Maps each internal delivery's pre-write changeCount to its settled/restored changeCount so
    /// queued deliveries only inherit authorization when the chain traces back to their own enqueue baseline.
    private static var internalTransitions: [Int: Int] = [:]

    private static func recordInternalTransition(from: Int, to: Int) {
        if internalTransitions.count > 64 { internalTransitions.removeAll() }
        internalTransitions[from] = to
    }

    private static func tracesToEnqueue(from enqueueCount: Int, to currentCount: Int) -> Bool {
        var cursor = enqueueCount
        var steps = 0
        while cursor != currentCount, steps < 32, let next = internalTransitions[cursor] {
            cursor = next
            steps += 1
        }
        return cursor == currentCount
    }

    /// Inspects the topmost normal window under the AppKit `dropPoint` and returns a target only
    /// when that app requires Drop-to-Paste fallback.
    static func targetIfNeeded(atAppKitPoint dropPoint: CGPoint) -> (target: Target, quartzPoint: CGPoint)? {
        guard let primaryHeight = NSScreen.screens.first?.frame.height else { return nil }
        let quartzPoint = CoordinateConverter.flipY(point: dropPoint, primaryHeightInPoints: primaryHeight)
        guard let rawList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return nil }

        var appCache: [pid_t: NSRunningApplication] = [:]
        let entries: [ReferenceDropTargetPolicy.WindowEntry] = rawList.compactMap { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? Int32,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else { return nil }
            let app = appCache[pid] ?? {
                let resolved = NSRunningApplication(processIdentifier: pid)
                if let resolved { appCache[pid] = resolved }
                return resolved
            }()
            return ReferenceDropTargetPolicy.WindowEntry(
                processID: pid,
                layer: layer,
                bounds: bounds,
                bundleIdentifier: app?.bundleIdentifier
            )
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard let hit = ReferenceDropTargetPolicy.topmostWindow(
            at: quartzPoint, in: entries, ignoringProcessID: ownPID
        ), ReferenceDropTargetPolicy.needsAutoPaste(bundleIdentifier: hit.bundleIdentifier),
              let bundleID = hit.bundleIdentifier else {
            return nil
        }

        let app = appCache[hit.processID] ?? NSRunningApplication(processIdentifier: hit.processID)
        return (Target(pid: hit.processID, bundleIdentifier: bundleID, bundleURL: app?.bundleURL), quartzPoint)
    }

    /// Focuses `quartzPoint` inside `target` and pastes `selection.text` with ⌘V, then reconciles
    /// the clipboard and shelf dot state.
    static func deliver(
        _ selection: ReferenceClipboard.Selection,
        operation: NSDragOperation,
        dropPoint: CGPoint,
        quartzPoint: CGPoint,
        shelfFrame: CGRect,
        retaining: Bool,
        target: Target,
        clipboard: ReferenceClipboard,
        onNotice: @escaping (String, Bool) -> Void
    ) {
        let enqueueChangeCount = NSPasteboard.general.changeCount
        let enqueueExplicitVersion = clipboard.explicitCopyVersionSnapshot
        let previousDelivery = pendingDelivery
        pendingDelivery = Task { @MainActor in
            await previousDelivery?.value
            let currentCount = NSPasteboard.general.changeCount
            let unchangedSinceEnqueue =
                tracesToEnqueue(from: enqueueChangeCount, to: currentCount) &&
                clipboard.explicitCopyVersionSnapshot == enqueueExplicitVersion
            let authorizedFallbackCount: Int? = unchangedSinceEnqueue ? currentCount : nil

            @MainActor func fallbackCopy(successNotice: String, preservedNotice: String) {
                guard let expectedCount = authorizedFallbackCount else {
                    onNotice(preservedNotice, true)
                    return
                }
                switch clipboard.copyIfUnchanged(selection, expectedChangeCount: expectedCount) {
                case .copied:
                    onNotice(successNotice, true)
                case .pasteboardChanged:
                    onNotice(preservedNotice, true)
                case .writeFailed(let restoredCount):
                    if let restoredCount {
                        recordInternalTransition(from: expectedCount, to: restoredCount)
                        onNotice("写入剪贴板失败，已保留原剪贴板，请重试。", true)
                    } else {
                        onNotice("写入剪贴板失败，原剪贴板未能恢复，请重试。", true)
                    }
                }
            }
            guard AXIsProcessTrusted() else {
                fallbackCopy(
                    successNotice: "已复制到剪贴板，请按 ⌘V 粘贴（开启辅助功能后拖入 Antigravity 可自动落字）。",
                    preservedNotice: "未开启辅助功能；剪贴板已有新内容，未覆盖当前剪贴板。"
                )
                return
            }

            let activated = await ensureFrontmost(target)
            guard activated else {
                fallbackCopy(
                    successNotice: "未能切到 Antigravity，已复制到剪贴板，请直接 ⌘V。",
                    preservedNotice: "未能切到 Antigravity；剪贴板已有新内容，已保留当前剪贴板。"
                )
                return
            }

            // Click the exact drop point so the composer under the cursor receives keyboard focus.
            guard postLeftClick(at: quartzPoint) else {
                fallbackCopy(
                    successNotice: "未能聚焦落点，已复制到剪贴板，请直接 ⌘V。",
                    preservedNotice: "未能聚焦落点；剪贴板已有新内容，已保留当前剪贴板。"
                )
                return
            }
            try? await Task.sleep(for: .milliseconds(90))

            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid else {
                fallbackCopy(
                    successNotice: "焦点已切换，已复制到剪贴板，请直接 ⌘V。",
                    preservedNotice: "焦点已切换；剪贴板已有新内容，已保留当前剪贴板。"
                )
                return
            }

            let pasteboard = NSPasteboard.general
            let previousChangeCount = pasteboard.changeCount
            let ownedBefore = clipboard.ownsPasteboard
            let resyncAllBefore = clipboard.ownsAutoSyncedPasteboard
            let savedBefore = snapshotPasteboard(pasteboard)
            let restoredKindBefore: ReferenceClipboard.RestoredPasteboardKind =
                ownedBefore ? (resyncAllBefore ? .autoSynced : .explicitCopy) : .external
            // Best-effort final guard immediately before `clearContents()` (NSPasteboard has no atomic CAS).
            guard pasteboard.changeCount == previousChangeCount else {
                onNotice("剪贴板已被外部更新，已中止自动补粘。", true)
                return
            }

            let claimedCount = pasteboard.clearContents()
            let setOK = pasteboard.setString(selection.text, forType: .string)
            // Always key temporary ownership to `claimedCount`, never re-reading `pasteboard.changeCount`
            // after `setString` (which could belong to a concurrent external write Y).
            if pasteboard.changeCount != claimedCount {
                onNotice("剪贴板已被外部更新，已中止自动补粘。", true)
                return
            }
            clipboard.beginTemporaryPasteboardWrite(
                changeCount: claimedCount,
                ownedBefore: ownedBefore,
                resyncAllOnEnd: resyncAllBefore,
                contentBatchID: selection.batchID,
                previousChangeCount: previousChangeCount
            )
            guard setOK else {
                clipboard.cancelTemporaryPasteboardWrite(expectedChangeCount: claimedCount)
                if let restoredCount = restorePasteboard(pasteboard, savedExternal: savedBefore, expectedCount: claimedCount) {
                    recordInternalTransition(from: previousChangeCount, to: restoredCount)
                    clipboard.noteTemporaryPasteboardRestored(
                        changeCount: restoredCount,
                        restoredKind: restoredKindBefore
                    )
                    onNotice("写入剪贴板失败，已保留原剪贴板，请重试。", true)
                } else {
                    onNotice("写入剪贴板失败，原剪贴板未能恢复，请重试。", true)
                }
                return
            }

            @MainActor func settleTemporaryWrite() {
                switch clipboard.endTemporaryPasteboardWrite(expectedChangeCount: claimedCount) {
                case .resyncedRemaining(let resyncedCount):
                    recordInternalTransition(from: previousChangeCount, to: resyncedCount)
                case .publishedNewCapture, .preservedPastedTemp:
                    // A newer capture or user-pasted temp content replaced prior clipboard content;
                    // do NOT extend authorization for older queued drops from `previousChangeCount`.
                    break
                case .needsExternalRestore:
                    if !resyncAllBefore,
                       let restoredCount = restorePasteboard(pasteboard, savedExternal: savedBefore, expectedCount: claimedCount) {
                        recordInternalTransition(from: previousChangeCount, to: restoredCount)
                        clipboard.noteTemporaryPasteboardRestored(
                            changeCount: restoredCount,
                            restoredKind: restoredKindBefore
                        )
                    }
                case .writeFailed(let failedClaimedCount):
                    if let restoredCount = restorePasteboard(pasteboard, savedExternal: savedBefore, expectedCount: failedClaimedCount) {
                        recordInternalTransition(from: previousChangeCount, to: restoredCount)
                        clipboard.noteTemporaryPasteboardRestored(
                            changeCount: restoredCount,
                            restoredKind: restoredKindBefore
                        )
                    }
                }
            }

            guard postCommandV() else {
                settleTemporaryWrite()
                onNotice("系统未接受粘贴按键，请直接 ⌘V。", true)
                return
            }

            // Give Electron/Chromium enough time to read the pasteboard before we restore/resync.
            try? await Task.sleep(for: .milliseconds(180))

            clipboard.completeDrag(
                selection,
                operation: operation,
                screenPoint: dropPoint,
                shelfFrame: shelfFrame,
                retaining: retaining
            )

            settleTemporaryWrite()
        }
    }

    private static func ensureFrontmost(_ target: Target) async -> Bool {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid {
            try? await Task.sleep(for: .milliseconds(50))
            return true
        }
        guard let url = target.bundleURL else { return false }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.addsToRecentItems = false
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        } catch {
            return false
        }
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid {
                try? await Task.sleep(for: .milliseconds(90))
                return true
            }
            try? await Task.sleep(for: .milliseconds(40))
        }
        return false
    }

    private static func postLeftClick(at point: CGPoint) -> Bool {
        let source = CGEventSource(stateID: .combinedSessionState)
        guard let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
        else { return false }
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }

    private static func postCommandV() -> Bool {
        let keyCode = currentLayoutKeyCodeForV() ?? virtualKeyV
        let source = CGEventSource(stateID: .combinedSessionState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.setIntegerValueField(.eventSourceUserData, value: Self.syntheticPasteUserData)
        up.setIntegerValueField(.eventSourceUserData, value: Self.syntheticPasteUserData)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }

    /// Resolves the physical keycode that produces `"v"` under the active keyboard layout's
    /// Command layer (so layouts like Dvorak/Colemak receive the right ⌘V), falling back to ANSI 0x09.
    private static func currentLayoutKeyCodeForV() -> CGKeyCode? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let rawLayout = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(rawLayout).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes -> CGKeyCode? in
            guard let layoutPtr = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            let keyboardType = UInt32(LMGetKbdType())
            let commandMod = UInt32(cmdKey >> 8) & 0xFF
            for code in UInt16(0)..<UInt16(128) {
                var deadKeyState: UInt32 = 0
                var chars = [UniChar](repeating: 0, count: 4)
                var length = 0
                let status = UCKeyTranslate(
                    layoutPtr, code, UInt16(kUCKeyActionDown), commandMod,
                    keyboardType, OptionBits(kUCKeyTranslateNoDeadKeysMask),
                    &deadKeyState, chars.count, &length, &chars
                )
                if status == noErr, length == 1,
                   String(utf16CodeUnits: chars, count: length).lowercased() == "v" {
                    return CGKeyCode(code)
                }
            }
            return nil
        }
    }

    private static func snapshotPasteboard(_ pasteboard: NSPasteboard) -> [[(NSPasteboard.PasteboardType, Data)]] {
        (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in
                item.data(forType: type).map { (type, $0) }
            }
        }.filter { !$0.isEmpty }
    }

    @discardableResult
    private static func restorePasteboard(
        _ pasteboard: NSPasteboard,
        savedExternal: [[(NSPasteboard.PasteboardType, Data)]]?,
        expectedCount: Int
    ) -> Int? {
        guard let savedExternal, pasteboard.changeCount == expectedCount else { return nil }
        let claimedCount = pasteboard.clearContents()
        guard !savedExternal.isEmpty else { return claimedCount }
        let items: [NSPasteboardItem] = savedExternal.map { pairs in
            let item = NSPasteboardItem()
            for (type, data) in pairs { item.setData(data, forType: type) }
            return item
        }
        return pasteboard.writeObjects(items) ? claimedCount : nil
    }
}
