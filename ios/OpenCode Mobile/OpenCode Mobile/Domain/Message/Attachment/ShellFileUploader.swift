import Foundation
import OpenCodeKit

/// Writes a file into the project folder on a v1 server that has no streamed upload route.
/// It uses a throwaway session's shell (`POST /session/{id}/shell`) so the bytes never enter
/// the chat's context, then deletes that session. The agent gets the file's path in the prompt.
nonisolated enum ShellFileUploader {
    private static let chunkSize = 60_000

    static func upload(
        fileURL: URL,
        filename: String,
        directory: String?,
        connection: ServerConnection,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> UploadedAttachment {
        let data = try Data(contentsOf: fileURL)
        let base64 = data.base64EncodedString()
        let safeName = sanitized(filename)
        let folder = directory?.isEmpty == false ? directory! : nil
        let target = folder.map { ($0.hasSuffix("/") ? String($0.dropLast()) : $0) + "/" + safeName } ?? safeName

        let session = try await request(connection, method: "POST", path: "/session", directory: folder,
                                        body: ["title": "upload"])
        guard let sessionID = (try? JSONSerialization.jsonObject(with: session) as? [String: Any])?["id"] as? String else {
            throw AttachmentUploadError.failed
        }
        defer {
            Task { _ = try? await request(connection, method: "DELETE", path: "/session/\(sessionID)", directory: folder, body: nil) }
        }

        let tmp = "/tmp/.lc-up-\(UUID().uuidString.lowercased()).b64"
        var offset = base64.startIndex
        var first = true
        if base64.isEmpty {
            try await shell(connection, sessionID: sessionID, directory: folder, command: ": > \(quoted(target))")
            onProgress(1)
            return UploadedAttachment(serverPath: target)
        }
        while offset < base64.endIndex {
            try Task.checkCancellation()
            let end = base64.index(offset, offsetBy: chunkSize, limitedBy: base64.endIndex) ?? base64.endIndex
            let chunk = base64[offset ..< end]
            let redirect = first ? ">" : ">>"
            var command = "printf %s '\(chunk)' \(redirect) \(tmp)"
            if end == base64.endIndex {
                command += " && mkdir -p \"$(dirname \(quoted(target)))\" && base64 -d \(tmp) > \(quoted(target)) && rm -f \(tmp)"
            }
            try await shell(connection, sessionID: sessionID, directory: folder, command: command)
            first = false
            offset = end
            onProgress(Double(base64.distance(from: base64.startIndex, to: end)) / Double(base64.count))
        }
        return UploadedAttachment(serverPath: target)
    }

    static func sanitized(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: "'", with: "_")
        return cleaned.isEmpty ? "file" : cleaned
    }

    private static func quoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func shell(_ connection: ServerConnection, sessionID: String, directory: String?, command: String) async throws {
        _ = try await request(connection, method: "POST", path: "/session/\(sessionID)/shell", directory: directory,
                              body: ["agent": "build", "command": command])
    }

    private static func request(
        _ connection: ServerConnection,
        method: String,
        path: String,
        directory: String?,
        body: [String: String]?
    ) async throws -> Data {
        let base = connection.baseURL.absoluteString.hasSuffix("/")
            ? String(connection.baseURL.absoluteString.dropLast())
            : connection.baseURL.absoluteString
        guard var components = URLComponents(string: base + path) else { throw AttachmentUploadError.failed }
        if let directory { components.queryItems = [URLQueryItem(name: "directory", value: directory)] }
        guard let url = components.url else { throw AttachmentUploadError.failed }
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.httpMethod = method
        if let password = connection.password {
            let token = Data("\(connection.username):\(password)".utf8).base64EncodedString()
            request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
            throw AttachmentUploadError.failed
        }
        return data
    }
}
