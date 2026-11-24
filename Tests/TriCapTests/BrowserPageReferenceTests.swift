import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import CaptureCore
@testable import TriCapKit

@Suite("Browser references across computers")
struct BrowserPageReferenceTests {
    private let page = "https://example.feishu.cn/docx/Example?view=detail#section-2"
    private let frame = CGRect(x: -1200, y: 150, width: 1000, height: 700)

    private func window(title: String = "Project — 飞书云文档") -> WindowCandidate {
        WindowCandidate(
            id: 42, frame: frame, bundleIdentifier: "com.google.Chrome", title: title,
            applicationName: "Google Chrome", processID: 501
        )
    }

    @Test("Document queries and anchors survive unchanged")
    func preservesDocumentAddress() {
        #expect(BrowserPageReference.webURL(page) == page)
        #expect(BrowserPageReference.webURL("  \(page)\n") == page)
        #expect(BrowserPageReference.webURL("https://example.com/项目?q=%E4%B8%AD#结果")
            == "https://example.com/项目?q=%E4%B8%AD#结果")
    }

    @Test("Local pages, credentials and malformed URLs are not exported as cross-computer links", arguments: [
        "", "example.com/docx/123", "chrome://newtab/", "chrome-extension://extension/page",
        "about:blank", "file:///Users/name/private.pdf", "javascript:alert(1)",
        "http://localhost:3000", "https://LOCALHOST./test", "http://app.localhost/test",
        "http://127.0.0.1:8080", "http://127.1.2.3/test", "http://[::1]:3000",
        "http://[0:0:0:0:0:0:0:1]/", "https://user:password@example.com/doc",
        "https://user@example.com/", "https:///", "https://example.com/\nnext",
    ])
    func rejectsNonPortableAddress(_ address: String) {
        #expect(BrowserPageReference.webURL(address) == nil)
    }

    @Test("The browser snapshot must match both the selected title and its frame")
    func rejectsDifferentWindowOrTab() {
        let window = window()
        #expect(BrowserPageReference.matchingURL(page, title: window.title, frame: frame, for: window) == page)
        #expect(BrowserPageReference.matchingURL(page, title: "Another tab", frame: frame, for: window) == nil)
        #expect(BrowserPageReference.matchingURL(page, title: window.title, frame: frame.offsetBy(dx: 30, dy: 0), for: window) == nil)
        #expect(BrowserPageReference.matchingURL(page, title: nil, frame: frame, for: window) == nil)
        #expect(BrowserPageReference.matchingURL(page, title: "", frame: frame, for: self.window(title: "")) == nil)
    }

    @Test("Feishu watermark characters do not prevent the same window from matching")
    func matchesWatermarkedTitle() {
        let window = window(title: "\u{200B}\u{2060}Project — 飞书云文档")
        #expect(BrowserPageReference.matchingURL(page, title: "Project — 飞书云文档", frame: frame, for: window) == page)
    }

    @Test("Clipboard JSON carries the source host and browser URL with the local identity")
    func includesCrossComputerContext() throws {
        let reference = try #require(WindowReference(window: window(), sourceHost: "Air.local", url: page))
        let json = try reference.json()
        let payload = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        #expect(payload["sourceHost"] as? String == "Air.local")
        #expect(payload["url"] as? String == page)
        #expect(payload["windowId"] as? Int == 42)
        #expect(payload["pid"] as? Int == 501)
        #expect(!json.contains("\n"))
    }

    @Test("A missing or rejected URL preserves the source host and original window reference")
    func degradesToWindowIdentity() throws {
        let reference = try #require(WindowReference(window: window(), sourceHost: "Air.local", url: "chrome://newtab/"))
        let payload = try #require(JSONSerialization.jsonObject(with: Data(try reference.json().utf8)) as? [String: Any])
        #expect(payload["sourceHost"] as? String == "Air.local")
        #expect(payload["title"] as? String == window().title)
        #expect(payload["url"] == nil)
    }

    @Test("Host names and URLs remain escaped data in one JSON line")
    func escapesContext() throws {
        let url = "https://example.com/?q=`code`&value=%22"
        let reference = try #require(WindowReference(window: window(), sourceHost: "Air\"\n`name`", url: url))
        let json = try reference.json()
        #expect(!json.contains("`") && !json.contains("\n"))
        let payload = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        #expect(payload["url"] as? String == url)
    }

    @Test("Copying a different tab in the same window refreshes its URL rather than duplicating it")
    func refreshesBrowserURLInBatch() throws {
        var batch = WindowReferenceBatch()
        let start = Date(timeIntervalSince1970: 1_794_500_000)
        batch.add(try #require(WindowReference(window: window(), sourceHost: "Air.local", url: page)), at: start, changeCount: 10)
        batch.didWrite(changeCount: 11)
        let nextPage = "https://example.feishu.cn/docx/Next"
        let result = batch.add(
            try #require(WindowReference(window: window(title: "Next"), sourceHost: "Air.local", url: nextPage)),
            at: start.addingTimeInterval(5), changeCount: 11
        )
        #expect(result == .alreadyIncluded)
        #expect(batch.references.count == 1)
        #expect(batch.references.first?.url == nextPage)
        #expect(!(try batch.text()).contains("section-2"))
    }

    @Test("Non-browser app identities do not produce executable script text")
    @MainActor func rejectsUnsupportedBrowser() {
        #expect(BrowserWindowURL.scriptSource(bundleIdentifier: "com.example.Editor") == nil)
        #expect(BrowserWindowURL.scriptSource(bundleIdentifier: "com.google.Chrome\"\nactivate") == nil)
    }

    @Test("The installed Chrome and Safari adapters compile without reading browser data", arguments: ["com.google.Chrome", "com.apple.Safari"])
    @MainActor func compilesBrowserAdapter(_ bundle: String) throws {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) != nil else { return }
        let source = try #require(BrowserWindowURL.scriptSource(bundleIdentifier: bundle))
        let script = try #require(NSAppleScript(source: source))
        var error: NSDictionary?
        #expect(script.compileAndReturnError(&error))
        #expect(error == nil)
    }
}
