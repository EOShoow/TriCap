import AppKit
import Foundation
import TriCapKit

/// Reads only the front browser window's selected tab when the user copies its reference.
/// No activation, tab changes, page JavaScript, keystrokes, clipboard reads, or network calls.
@MainActor
public enum BrowserWindowURL {
    public struct Result: Sendable {
        public let url: String?
        public let localConversationID: String?
        public let permissionDenied: Bool

        public init(url: String?, localConversationID: String? = nil, permissionDenied: Bool) {
            self.url = url
            self.localConversationID = localConversationID
            self.permissionDenied = permissionDenied
        }
    }

    /// A fixed allowlist also keeps app names and window titles out of executable script text.
    private static let chromiumBrowsers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.Chrome.canary",
        "com.microsoft.edgemac", "com.brave.Browser",
    ]

    public static func read(for window: WindowCandidate) -> Result {
        let unavailable = Result(url: nil, permissionDenied: false)
        guard let bundle = window.bundleIdentifier,
              let source = scriptSource(bundleIdentifier: bundle),
              let pid = window.processID,
              NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == bundle,
              let primaryHeight = NSScreen.screens.first?.frame.height,
              let script = NSAppleScript(source: source) else { return unavailable }

        var error: NSDictionary?
        let result = script.executeAndReturnError(&error) as NSAppleEventDescriptor?
        if let error {
            // Error descriptions can contain private page names and URLs; never log them.
            return Result(url: nil, permissionDenied: (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue == -1743)
        }
        guard let result, result.numberOfItems == 3,
              let url = result.atIndex(1)?.stringValue,
              let title = result.atIndex(2)?.stringValue,
              let bounds = result.atIndex(3), bounds.numberOfItems == 4 else { return unavailable }
        let left = CGFloat(bounds.atIndex(1)?.int32Value ?? 0)
        let top = CGFloat(bounds.atIndex(2)?.int32Value ?? 0)
        let right = CGFloat(bounds.atIndex(3)?.int32Value ?? 0)
        let bottom = CGFloat(bounds.atIndex(4)?.int32Value ?? 0)
        guard right > left, bottom > top else { return unavailable }
        let frame = CoordinateConverter.appKitRect(
            fromQuartzRect: CGRect(x: left, y: top, width: right - left, height: bottom - top),
            primaryHeightInPoints: primaryHeight
        )
        let matched = BrowserPageReference.matchesWindow(title: title, frame: frame, for: window)
        return Result(
            url: matched ? BrowserPageReference.webURL(url) : nil,
            localConversationID: matched
                ? WindowObjectRules.antigravityConversationID(from: url, allowPrivateHostWithProject: true)
                : nil,
            permissionDenied: false
        )
    }

    /// Internal for compile-only tests; no browser permission is requested by those tests.
    static func scriptSource(bundleIdentifier: String) -> String? {
        let tab: String
        if chromiumBrowsers.contains(bundleIdentifier) {
            tab = "active tab"
        } else if bundleIdentifier == "com.apple.Safari" || bundleIdentifier == "com.apple.SafariTechnologyPreview" {
            tab = "current tab"
        } else {
            return nil
        }
        return """
        tell application id "\(bundleIdentifier)"
            with timeout of 2 seconds
                if (count of windows) is 0 then return {}
                set targetWindow to front window
                set titleBefore to name of targetWindow
                set boundsBefore to bounds of targetWindow
                set pageURL to URL of \(tab) of targetWindow
                if (name of targetWindow) is not titleBefore then return {}
                if (bounds of targetWindow) is not boundsBefore then return {}
                return {pageURL, titleBefore, boundsBefore}
            end timeout
        end tell
        """
    }
}
