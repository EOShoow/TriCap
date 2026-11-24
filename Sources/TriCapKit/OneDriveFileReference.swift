import Foundation

/// A private OneDrive snapshot reference. The receiver uses its own authorization and verifies
/// the bytes against SHA-256. No download token or local credential is part of this payload.
public struct OneDriveFileReference: Codable, Equatable, Sendable {
    public let kind: String
    public let schemaVersion: Int
    public let mode: String
    public let sourceHost: String
    public let name: String
    public let url: String
    public let driveId: String
    public let itemId: String
    public let parentId: String
    public let size: Int64
    public let sha256: String
    public let cTag: String?
    public let eTag: String?

    public static func decode(_ data: Data) throws -> Self {
        let value = try JSONDecoder().decode(Self.self, from: data)
        guard value.kind == "onedrive-file", value.schemaVersion == 1, value.mode == "snapshot",
              !value.sourceHost.isEmpty, !value.name.isEmpty,
              !value.driveId.isEmpty, !value.itemId.isEmpty, !value.parentId.isEmpty,
              (0...50 * 1024 * 1024).contains(value.size),
              value.sha256.count == 64,
              value.sha256.allSatisfy({ "0123456789abcdef".contains($0) }),
              BrowserPageReference.webURL(value.url) != nil,
              let components = URLComponents(string: value.url), components.scheme == "https",
              let host = components.host?.lowercased(),
              host == "onedrive.live.com" || host == "1drv.ms" || host.hasSuffix(".sharepoint.com") else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return value
    }

    public func json() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
            .replacingOccurrences(of: "`", with: "\\u0060")
    }
}
