import Darwin
import Foundation
import TriCapKit

enum RemoteWindowContext {
    private struct Host: Codable {
        let host: String
        let transport: RemoteWindowReference.Transport
    }

    private struct Request: Codable {
        let id: UUID
        let issuedAt: TimeInterval
    }

    private struct Reply: Codable {
        let id: UUID
        let sessionId: String?
        let windowId: String?
        let app: String?
        let title: String?
    }

    static func read(pid: pid_t, fallback: WindowObjectReference?) async -> WindowObjectReference? {
        await Task.detached(priority: .userInitiated) { lookup(pid: pid, fallback: fallback) }.value
    }

    static func outerWindow(_ window: WindowCandidate) -> WindowObjectReference {
        var object = WindowObjectReference(kind: .remoteDesktop)
        let suffix = " — Monitor VNC"
        if let title = window.title, title.hasSuffix(suffix) {
            let host = String(title.dropLast(suffix.count))
            if validHost(host) {
                let transport: RemoteWindowReference.Transport = window.bundleIdentifier == "local.xjgh.monitor-vnc.rdp"
                    ? .rdp : .vnc
                object.remote = RemoteWindowReference(host: host, transport: transport)
            }
        }
        return object
    }

    private static func lookup(pid: pid_t, fallback: WindowObjectReference?) -> WindowObjectReference? {
        let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return fallback }
        var matches: [(URL, Host)] = []
        for name in entries where name.hasPrefix("monitor-vnc-ui.") {
            let directory = root.appending(path: name, directoryHint: .isDirectory)
            guard ownedDirectory(directory.path),
                  let data = readFile(directory.appending(path: "context-host.json")),
                  let host = try? JSONDecoder().decode(Host.self, from: data), validHost(host.host),
                  matchesWindow(pid, host: host, directory: directory) else { continue }
            matches.append((directory, host))
        }
        guard matches.count == 1, let (directory, host) = matches.first else { return fallback }
        if let expected = fallback?.remote, expected.host != host.host || expected.transport != host.transport { return fallback }
        var object = WindowObjectReference(kind: .remoteDesktop)
        object.remote = RemoteWindowReference(host: host.host, transport: host.transport)
        let request = Request(id: UUID(), issuedAt: Date().timeIntervalSince1970)
        do {
            try JSONEncoder().encode(request).write(to: directory.appending(path: "context-request.json"), options: .atomic)
        } catch { return object }
        let deadline = ProcessInfo.processInfo.systemUptime + (host.transport == .rdp ? 2.6 : 3.2)
        while ProcessInfo.processInfo.systemUptime < deadline {
            guard matchesWindow(pid, host: host, directory: directory) else { return object }
            if let data = readFile(directory.appending(path: "context-reply.json")),
               let reply = try? JSONDecoder().decode(Reply.self, from: data), reply.id == request.id {
                object.remote = RemoteWindowReference(host: host.host, transport: host.transport,
                    sessionId: WindowObjectRules.label(reply.sessionId), windowId: WindowObjectRules.label(reply.windowId),
                    app: WindowObjectRules.label(reply.app), title: WindowObjectRules.label(reply.title))
                break
            }
            Thread.sleep(forTimeInterval: 0.04)
        }
        return object
    }

    private static func matchesWindow(_ pid: pid_t, host: Host, directory: URL) -> Bool {
        guard let data = readFile(directory.appending(path: "window")), let text = String(data: data, encoding: .utf8) else {
            return false
        }
        let fields = text.split(whereSeparator: \.isWhitespace)
        guard fields.count == 2, fields[1] == String(pid) else { return false }
        return host.transport == .rdp ? fields[0] == "rdp" : ["vnc", "tiger"].contains(fields[0])
    }

    private static func validHost(_ name: String) -> Bool {
        (1...100).contains(name.utf8.count) && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
    }

    private static func ownedDirectory(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_uid == geteuid()
            && info.st_mode & S_IFMT == S_IFDIR && info.st_mode & 0o777 == 0o700
    }

    private static func readFile(_ url: URL) -> Data? {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_uid == geteuid(),
              info.st_mode & S_IFMT == S_IFREG, (1...8192).contains(info.st_size) else { return nil }
        return try? file.read(upToCount: Int(info.st_size))
    }
}
