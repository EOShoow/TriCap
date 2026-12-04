import CoreGraphics
import Foundation

/// Decides when a completed drag-and-drop needs an Accessibility-assisted paste fallback.
///
/// Some Electron/WebView chat composers (notably Antigravity) accept macOS text drags at the
/// window dropzone layer (`operation != []`) and then discard `text/plain` when no files are
/// attached. Focusing the exact drop point and posting ⌘V delivers the text without altering
/// native drag-and-drop in apps that already insert plain text.
public enum ReferenceDropTargetPolicy {
    public struct WindowEntry: Equatable, Sendable {
        public let processID: Int32
        public let layer: Int
        public let bounds: CGRect
        public let bundleIdentifier: String?

        public init(processID: Int32, layer: Int, bounds: CGRect, bundleIdentifier: String?) {
            self.processID = processID
            self.layer = layer
            self.bounds = bounds
            self.bundleIdentifier = bundleIdentifier
        }
    }

    public static let autoPasteBundleIDs: Set<String> = [
        "com.google.antigravity",
        "com.google.antigravity-ide",
    ]

    public static func needsAutoPaste(bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return autoPasteBundleIDs.contains(bundleIdentifier)
    }

    /// Returns the topmost normal application window covering `quartzPoint`, skipping TriCap's own
    /// process and non-normal overlay/menu layers.
    public static func topmostWindow(
        at quartzPoint: CGPoint,
        in frontToBackWindows: [WindowEntry],
        ignoringProcessID: Int32
    ) -> WindowEntry? {
        frontToBackWindows.first { entry in
            entry.layer == 0
                && entry.processID != ignoringProcessID
                && entry.bounds.contains(quartzPoint)
        }
    }
}
