import Foundation
import Testing
@testable import TriCapKit

@Suite("OneDrive file references")
struct OneDriveFileReferenceTests {
    private func data(_ changes: [String: Any] = [:]) throws -> Data {
        var value: [String: Any] = [
            "kind": "onedrive-file", "schemaVersion": 1, "mode": "snapshot", "sourceHost": "Air.local",
            "name": "项目.pdf", "url": "https://onedrive.live.com/?id=file", "driveId": "drive", "itemId": "file",
            "parentId": "parent", "size": 123, "sha256": String(repeating: "a", count: 64), "cTag": "v1",
        ]
        value.merge(changes) { _, new in new }
        return try JSONSerialization.data(withJSONObject: value)
    }

    @Test("A private file reference round-trips without download credentials")
    func roundTrip() throws {
        let reference = try OneDriveFileReference.decode(data())
        let text = try reference.json()
        #expect(reference.name == "项目.pdf" && reference.size == 123)
        #expect(try OneDriveFileReference.decode(Data(text.utf8)) == reference)
        #expect(!text.contains("access_token") && !text.contains("downloadUrl"))
    }

    @Test("Malformed, oversized and foreign-provider references are rejected")
    func rejectsInvalidPayloads() throws {
        for change: [String: Any] in [
            ["kind": "command"], ["schemaVersion": 2], ["mode": "live"], ["itemId": ""],
            ["size": -1], ["size": 50 * 1024 * 1024 + 1], ["sha256": "../x"],
            ["url": "https://evil.example/file"], ["url": "http://onedrive.live.com/file"],
        ] {
            let invalid = try data(change)
            #expect(throws: (any Error).self) { try OneDriveFileReference.decode(invalid) }
        }
    }

    @Test("Filenames cannot break a JSON line or Markdown fence")
    func escapesUntrustedFilename() throws {
        let reference = try OneDriveFileReference.decode(data(["name": "\"\n```项目.pdf"]))
        let text = try reference.json()
        #expect(!text.contains("\n") && !text.contains("`"))
        #expect(try OneDriveFileReference.decode(Data(text.utf8)).name == reference.name)
    }
}
