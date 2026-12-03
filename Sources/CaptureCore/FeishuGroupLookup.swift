import Darwin
import Foundation
import TriCapKit

enum FeishuGroupLookup {
    static func id(exactName name: String) async -> String? {
        await Task.detached(priority: .userInitiated) { lookup(exactName: name) }.value
    }

    private static func lookup(exactName name: String) -> String? {
        let binaries = ["/opt/homebrew/bin/lark-cli", "/usr/local/bin/lark-cli"]
        guard let binary = binaries.first(where: FileManager.default.isExecutableFile(atPath:)),
              name.count <= 64, !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            return nil
        }
        let directory = FileManager.default.temporaryDirectory.appending(path: "tricap-group-\(UUID().uuidString)")
        let file = directory.appending(path: "result.json")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { return nil }
        defer { try? FileManager.default.removeItem(at: directory) }
        guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let output = try? FileHandle(forWritingTo: file) else { return nil }
        defer { try? output.close() }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["im", "+chat-search", "--as", "user", "--query=\(name)", "--disable-search-by-user",
                             "--search-types", "private,external,public_joined", "--page-size", "100", "--page-all",
                             "--page-limit", "2", "--format", "json"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let deadline = ProcessInfo.processInfo.systemUptime + 2.5
        while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
            Thread.sleep(forTimeInterval: 0.025)
        }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
            process.waitUntilExit()
            return nil
        }
        guard process.terminationStatus == 0,
              let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 256_000,
              let data = try? Data(contentsOf: file) else { return nil }
        return WindowObjectRules.exactChatID(in: data, named: name)
    }
}
