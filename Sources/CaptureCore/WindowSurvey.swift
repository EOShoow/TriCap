import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit
import TriCapKit

/// Turns ScreenCaptureKit's window list into the pure ``WindowCandidate`` values the selection
/// overlay hit-tests against.
///
/// The conversion is the interesting part: `SCWindow.frame` is in **Quartz global points**
/// (top-left origin, +y down) while everything in the selection path works in **AppKit global
/// points** (bottom-left origin, +y up). Getting that flip wrong highlights a rectangle nowhere
/// near the window the pointer is over — and on a multi-display desktop with a display above or
/// left of the primary one, the coordinates are negative, which is exactly where a naive flip
/// falls apart.
public enum WindowSurvey {

    /// Snapshot the current window list, front to back.
    ///
    /// Called once when the selection overlay opens. Returns an empty array rather than throwing
    /// when the window list is unavailable: the overlay then degrades to free-form dragging only,
    /// which still works.
    @MainActor
    public static func currentWindows() async -> [WindowCandidate] {
        guard let primaryHeight = NSScreen.screens.first?.frame.height else { return [] }

        let content: SCShareableContent
        do {
            content = try await ScreenRecordingPermission.shareableContent()
        } catch {
            TriCapLog.selection.error(
                "window list unavailable: \(error.localizedDescription, privacy: .public) — free-form selection only"
            )
            return []
        }

        // ScreenCaptureKit does not return windows in stacking order: on 2026-11-19 it listed a
        // Feishu mail window ahead of the Feishu main window that was in front of it, and ⌘⌘
        // referenced the wrong one. The window server's own list is documented front to back.
        let order = WindowStacking.order(
            windowIDs: content.windows.map(\.windowID), frontToBack: onScreenWindowIDsFrontToBack()
        )
        return zip(content.windows, order).map { window, stackingIndex in
            candidate(from: window, stackingIndex: stackingIndex, primaryHeightInPoints: primaryHeight)
        }
    }

    /// On-screen window IDs, frontmost first, from `CGWindowListCopyWindowInfo`. IDs and order
    /// need no permission; empty if the window server gives nothing.
    private static func onScreenWindowIDsFrontToBack() -> [UInt32] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return info.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
    }

    /// Convert one `SCWindow`. Exposed for the self-test, which prints the conversion.
    @MainActor
    public static func candidate(
        from window: SCWindow,
        stackingIndex: Int,
        primaryHeightInPoints: CGFloat
    ) -> WindowCandidate {
        WindowCandidate(
            id: window.windowID,
            frame: CoordinateConverter.appKitRect(
                fromQuartzRect: window.frame,
                primaryHeightInPoints: primaryHeightInPoints
            ),
            level: window.windowLayer,
            isOnScreen: window.isOnScreen,
            bundleIdentifier: window.owningApplication?.bundleIdentifier,
            title: window.title,
            applicationName: window.owningApplication?.applicationName,
            processID: window.owningApplication?.processID,
            stackingIndex: stackingIndex
        )
    }
}
