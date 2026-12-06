import CoreGraphics
import Foundation

/// Rules for attaching a browser page to a window reference without borrowing another
/// window's URL or advertising a local browser page as a link for another computer.
public enum BrowserPageReference {
    /// Keep the original URL (including document queries and anchors). No network request is
    /// made: the receiving computer still needs connectivity, a login, and page permission.
    public static func webURL(_ rawValue: String?) -> String? {
        guard let rawValue else { return nil }
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.unicodeScalars.contains(where: {
            CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
        }), let components = URLComponents(string: value), components.url != nil,
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host?.lowercased(), !host.isEmpty,
              components.user == nil, components.password == nil else { return nil }

        // A loopback address on Air points at a different server (or nothing) on Mini.
        let hostName = host.trimmingCharacters(in: CharacterSet(charactersIn: ".[]"))
        guard hostName != "localhost", !hostName.hasSuffix(".localhost"),
              hostName != "127", !hostName.hasPrefix("127."),
              hostName != "::1", hostName != "0:0:0:0:0:0:0:1" else { return nil }
        return value
    }

    /// Both frames use AppKit global points. The browser's scripting window ID is not assumed
    /// to be a CGWindowID, so its front window must match the captured title AND frame.
    public static func matchesWindow(
        title: String?, frame: CGRect, for window: WindowCandidate
    ) -> Bool {
        guard let title = WindowReference.visibleText(title),
              title == WindowReference.visibleText(window.title),
              abs(frame.minX - window.frame.minX) <= 2,
              abs(frame.minY - window.frame.minY) <= 2,
              abs(frame.width - window.frame.width) <= 2,
              abs(frame.height - window.frame.height) <= 2 else { return false }
        return true
    }

    public static func matchingURL(
        _ url: String?, title: String?, frame: CGRect, for window: WindowCandidate
    ) -> String? {
        guard matchesWindow(title: title, frame: frame, for: window) else { return nil }
        return webURL(url)
    }
}
