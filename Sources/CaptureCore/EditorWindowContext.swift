import Darwin
import Foundation
import TriCapKit

enum EditorWindowContext {
    private struct Report: Decodable {
        let path: String
        let workspace: String?
        let line: Int
        let endLine: Int
    }

    static func read(app: String) async -> WindowObjectReference? {
        await Task.detached(priority: .userInitiated) { lookup(app: app) }.value
    }

    private static func lookup(app: String) -> WindowObjectReference? {
        let directory = "/private/tmp/tricap-editor-\(geteuid())"
        guard owned(directory, type: S_IFDIR, privateDirectory: true),
              let sockets = try? FileManager.default.contentsOfDirectory(atPath: directory), sockets.count <= 32 else { return nil }
        var reports: [Report] = []
        for name in sockets where name.hasPrefix("\(app)-") && name.hasSuffix(".sock") {
            let path = "\(directory)/\(name)"
            guard owned(path, type: S_IFSOCK), let data = reply(at: path),
                  let report = try? JSONDecoder().decode(Report.self, from: data) else { continue }
            reports.append(report)
        }
        guard reports.count == 1, let report = reports.first, let path = WindowObjectRules.filePath(report.path),
              (1...10_000_000).contains(report.line), report.endLine >= report.line, report.endLine <= 10_000_000 else {
            return nil
        }
        var object = WindowObjectReference(kind: .editor)
        object.name = URL(fileURLWithPath: path).lastPathComponent
        object.path = path
        object.workspace = WindowObjectRules.filePath(report.workspace)
        object.line = report.line
        object.endLine = report.endLine
        return object
    }

    private static func owned(_ path: String, type: mode_t, privateDirectory: Bool = false) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_uid == geteuid() && info.st_mode & S_IFMT == type
            && (!privateDirectory || info.st_mode & 0o777 == 0o700)
    }

    private static func reply(at path: String) -> Data? {
        var address = sockaddr_un()
        let bytes = path.utf8CString
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        let length = MemoryLayout<sockaddr_un>.size - MemoryLayout.size(ofValue: address.sun_path) + bytes.count
        address.sun_len = UInt8(length)
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            bytes.withUnsafeBytes { destination.copyBytes(from: $0) }
        }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        guard fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0 else { return nil }
        let connection = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(length))
            }
        }
        guard connection == 0 || errno == EINPROGRESS else { return nil }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.12
        var response = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while ProcessInfo.processInfo.systemUptime < deadline && response.count <= 8192 {
            let got = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if got == 0 { return response.isEmpty ? nil : response }
            if got > 0 { response.append(contentsOf: buffer.prefix(got)); continue }
            guard errno == EAGAIN || errno == EWOULDBLOCK else { return nil }
            var wait = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            _ = poll(&wait, 1, 15)
        }
        return nil
    }
}
