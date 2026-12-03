import AppKit
import CoreGraphics
import Foundation
import TriCapKit

/// The clipboard reference uses the window server's metadata only. No capture permission is
/// requested here. macOS may omit protected window names and still supplies the other metadata.
public enum WindowReferenceSurvey {
    @MainActor
    public static func frontWindow(frontmostProcessID: pid_t?, ownBundleID: String?) -> WindowCandidate? {
        guard let height = NSScreen.screens.first?.frame.height,
              let entries = CGWindowListCopyWindowInfo(
                  [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
              ) as? [[String: Any]] else { return nil }
        let windows = entries.enumerated().compactMap { index, item -> WindowCandidate? in
            guard let pid = (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  frontmostProcessID == nil || pid == frontmostProcessID,
                  let app = NSRunningApplication(processIdentifier: pid),
                  let id = (item[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let layer = (item[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  let bounds = item[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return WindowCandidate(id: id,
                                   frame: CoordinateConverter.appKitRect(fromQuartzRect: frame,
                                                                         primaryHeightInPoints: height),
                                   level: layer, bundleIdentifier: app.bundleIdentifier,
                                   title: item[kCGWindowName as String] as? String,
                                   applicationName: app.localizedName, processID: pid,
                                   stackingIndex: index)
        }
        return WindowReference.frontWindow(in: windows, frontmostProcessID: frontmostProcessID,
                                           ownBundleIdentifier: ownBundleID)
    }
}
