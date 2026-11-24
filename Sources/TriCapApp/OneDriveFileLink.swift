import AppKit
import Foundation
import TriCapKit

@MainActor
enum OneDriveFileLink {
    enum Failure: LocalizedError {
        case notConfigured
        case unavailable
        case helper(String)
        var errorDescription: String? {
            switch self {
            case .notConfigured: "OneDrive file links are not connected yet. Complete the Air and Mini setup first."
            case .unavailable: "The OneDrive file-link helper is unavailable."
            case let .helper(message): message
            }
        }
    }

    static var home: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/TriCap/OneDrive", isDirectory: true)
    }

    static func uploadConfirmation(for file: URL) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Create a private OneDrive file link?"
        alert.informativeText = "A snapshot of “\(file.lastPathComponent)” will be uploaded to OneDrive/TriCap-References using your connected account. The original file stays in place. Mini will verify the downloaded snapshot. Maximum file size: 50 MiB."
        alert.addButton(withTitle: "Upload Snapshot and Copy Link")
        alert.addButton(withTitle: "Cancel")
        return alert
    }

    static func create(for file: URL) async throws -> OneDriveFileReference {
        guard FileManager.default.fileExists(atPath: home.appendingPathComponent("config.json").path),
              FileManager.default.fileExists(atPath: home.appendingPathComponent("rclone.conf").path) else {
            throw Failure.notConfigured
        }
        guard let resource = Bundle.main.resourceURL?.appendingPathComponent("onedrive-ref.py"),
              FileManager.default.fileExists(atPath: resource.path) else { throw Failure.unavailable }
        let arguments = [resource.path, "--home", home.path, "--cloud", "stage", file.path]
        let result = try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, data)
        }.value
        guard result.0 == 0 else {
            let payload = try? JSONSerialization.jsonObject(with: result.1) as? [String: String]
            throw Failure.helper(payload?["error"] ?? "OneDrive file link could not be created.")
        }
        return try OneDriveFileReference.decode(result.1)
    }
}
