import AppKit
import ApplicationServices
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
        Task { @MainActor in
            guard AXIsProcessTrusted() else {
                _ = clipboard.copy(selection)
                onNotice("已复制到剪贴板，请按 ⌘V 粘贴（开启辅助功能后拖入 Antigravity 可自动落字）。", true)
                return
            }

            let activated = await ensureFrontmost(target)
            guard activated else {
                _ = clipboard.copy(selection)
                onNotice("未能切到 Antigravity，已复制到剪贴板，请直接 ⌘V。", true)
                return
            }

            // Click the exact drop point so the composer under the cursor receives keyboard focus.
            guard postLeftClick(at: quartzPoint) else {
                _ = clipboard.copy(selection)
                onNotice("未能聚焦落点，已复制到剪贴板，请直接 ⌘V。", true)
                return
            }
            try? await Task.sleep(for: .milliseconds(90))

            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid else {
                _ = clipboard.copy(selection)
                onNotice("焦点已切换，已复制到剪贴板，请直接 ⌘V。", true)
                return
            }

            let pasteboard = NSPasteboard.general
            let ownedBefore = clipboard.ownsPasteboard
            let savedExternal = ownedBefore ? nil : snapshotPasteboard(pasteboard)

            pasteboard.clearContents()
            guard pasteboard.setString(selection.text, forType: .string) else {
                onNotice("写入剪贴板失败，请重试。", true)
                return
            }
            let tempChangeCount = pasteboard.changeCount

            guard postCommandV() else {
                restorePasteboard(pasteboard, savedExternal: savedExternal, expectedCount: tempChangeCount)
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

            guard pasteboard.changeCount == tempChangeCount else { return }
            if ownedBefore {
                if let remaining = clipboard.all {
                    _ = clipboard.copy(remaining)
                }
            } else {
                restorePasteboard(pasteboard, savedExternal: savedExternal, expectedCount: tempChangeCount)
            }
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
        let source = CGEventSource(stateID: .combinedSessionState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: virtualKeyV, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: virtualKeyV, keyDown: false)
        else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }

    private static func snapshotPasteboard(_ pasteboard: NSPasteboard) -> [[(NSPasteboard.PasteboardType, Data)]] {
        (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in
                item.data(forType: type).map { (type, $0) }
            }
        }.filter { !$0.isEmpty }
    }

    private static func restorePasteboard(
        _ pasteboard: NSPasteboard,
        savedExternal: [[(NSPasteboard.PasteboardType, Data)]]?,
        expectedCount: Int
    ) {
        guard let savedExternal, !savedExternal.isEmpty, pasteboard.changeCount == expectedCount else { return }
        pasteboard.clearContents()
        let items: [NSPasteboardItem] = savedExternal.map { pairs in
            let item = NSPasteboardItem()
            for (type, data) in pairs { item.setData(data, forType: type) }
            return item
        }
        pasteboard.writeObjects(items)
    }
}
