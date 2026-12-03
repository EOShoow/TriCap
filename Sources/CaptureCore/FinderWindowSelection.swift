import AppKit
import TriCapKit

@MainActor
enum FinderWindowSelection {
    struct Selection {
        let folder: String?
        let paths: [String]
        let permissionDenied: Bool
    }

    static func read(for window: WindowCandidate) -> Selection {
        let unavailable = Selection(folder: nil, paths: [], permissionDenied: false)
        guard window.bundleIdentifier == "com.apple.finder",
              let height = NSScreen.screens.first?.frame.height,
              let appleScript = NSAppleScript(source: script) else { return unavailable }
        var error: NSDictionary?
        let result = appleScript.executeAndReturnError(&error) as NSAppleEventDescriptor?
        if let error {
            return Selection(folder: nil, paths: [], permissionDenied: error[NSAppleScript.errorNumber] as? Int == -1743)
        }
        guard let result, result.numberOfItems == 3, let bounds = result.atIndex(1), bounds.numberOfItems == 4,
              let paths = result.atIndex(3) else { return unavailable }
        let left = CGFloat(bounds.atIndex(1)?.int32Value ?? 0)
        let top = CGFloat(bounds.atIndex(2)?.int32Value ?? 0)
        let right = CGFloat(bounds.atIndex(3)?.int32Value ?? 0)
        let bottom = CGFloat(bounds.atIndex(4)?.int32Value ?? 0)
        let frame = CoordinateConverter.appKitRect(
            fromQuartzRect: CGRect(x: left, y: top, width: right - left, height: bottom - top),
            primaryHeightInPoints: height
        )
        guard WindowAccessibility.framesMatch(frame, window.frame) else { return unavailable }
        let pathURLs = (0..<min(paths.numberOfItems, 32)).compactMap { index in
            WindowObjectRules.filePath(paths.atIndex(index + 1)?.stringValue)
        }
        return Selection(folder: WindowObjectRules.filePath(result.atIndex(2)?.stringValue),
                         paths: pathURLs, permissionDenied: false)
    }

    private static let script = """
    tell application id "com.apple.finder"
        with timeout of 2 seconds
            if (count of Finder windows) is 0 then return {}
            set targetWindow to front Finder window
            set windowID to id of targetWindow
            set windowBounds to bounds of targetWindow
            set folderURL to ""
            try
                set folderURL to URL of (target of targetWindow)
            end try
            set selectedItems to selection
            set selectedURLs to {}
            repeat with itemIndex from 1 to (count of selectedItems)
                if itemIndex > 32 then exit repeat
                try
                    set end of selectedURLs to URL of (item itemIndex of selectedItems)
                end try
            end repeat
            if (id of front Finder window) is not windowID then return {}
            if (bounds of front Finder window) is not windowBounds then return {}
            return {windowBounds, folderURL, selectedURLs}
        end timeout
    end tell
    """
}
