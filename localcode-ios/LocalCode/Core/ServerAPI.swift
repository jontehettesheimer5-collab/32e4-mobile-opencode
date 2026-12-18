import Foundation

enum APIError: LocalizedError {
    case wrongPassword
    case http(Int, String)
    case badURL
    case badResponse

    var errorDescription: String? {
        switch self {
        case .wrongPassword: return "Wrong password"
        case let .http(code, body):
            let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? "Error \(code)" : "Error \(code) \(text.prefix(160))"
        case .badURL: return "Check the server address"
        case .badResponse: return "The server sent something unexpected"
        }
    }
}

/// One live event from the server's `/event` stream.
struct ServerEvent {
    let type: String
    let properties: [String: Any]

    /// The chat the event belongs to, wherever the server put it.
    var sessionID: String? {
        if let s = properties["sessionID"] as? String { return s }
        if let info = properties["info"] as? [String: Any], let s = info["sessionID"] as? String { return s }
        if let part = properties["part"] as? [String: Any], let s = part["sessionID"] as? String { return s }
        return nil
    }
}

/// Talks to the Local Code server the same way the website does.
struct ServerAPI {
    let connection: Connection

    static let workdir = "/workspace"
    /// The website's Worker adds Local Code's own instructions before the prompt reaches the model.
    static let promptRelay = URL(string: "https://chat.localcode.workers.dev/lc/prompt")!

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 60
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    private static let streamSession: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 3600
        c.timeoutIntervalForResource = 24 * 3600
        return URLSession(configuration: c)
    }()

    func url(_ path: String) throws -> URL {
        let sep = path.contains("?") ? "&" : "?"
        let dir = ServerAPI.workdir.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ServerAPI.workdir
        guard let u = URL(string: connection.baseURL + path + sep + "directory=" + dir) else { throw APIError.badURL }
        return u
    }

    private func request(_ path: String, method: String = "GET", json: Any? = nil) throws -> URLRequest {
        var r = URLRequest(url: try url(path))
        r.httpMethod = method
        r.setValue(connection.authHeader, forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let json {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        return r
    }

    /// Sends a request, retrying twice while the server is waking up.
    @discardableResult
    func send(_ path: String, method: String = "GET", json: Any? = nil) async throws -> Data {
        let req = try request(path, method: method, json: json)
        var tries = 2
        while true {
            let (data, response) = try await ServerAPI.session.data(for: req)
            guard let http = response as? HTTPURLResponse else { throw APIError.badResponse }
            if [499, 502, 503, 504].contains(http.statusCode), tries > 0 {
                tries -= 1
                try await Task.sleep(nanoseconds: 800_000_000)
                continue
            }
            if http.statusCode == 401 { throw APIError.wrongPassword }
            guard (200..<300).contains(http.statusCode) else {
                throw APIError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
            }
            return data
        }
    }

    func get<T: Decodable>(_ type: T.Type, _ path: String) async throws -> T {
        let data = try await send(path)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.badResponse
        }
    }

    // MARK: Chats

    func sessions() async throws -> [ChatSession] {
        let all = try await get(LossyArray<ChatSession>.self, "/session").items
        return all
            .filter { $0.parentID == nil && !ChatSession.hiddenTitles.contains($0.title ?? "") }
            .sorted { $0.updated > $1.updated }
    }

    func createSession() async throws -> ChatSession {
        try await JSONDecoder().decode(ChatSession.self, from: send("/session", method: "POST", json: [String: Any]()))
    }

    func deleteSession(_ id: String) async throws {
        try await send("/session/\(id)", method: "DELETE")
    }

    func abort(_ id: String) async throws {
        try await send("/session/\(id)/abort", method: "POST")
    }

    func messages(_ id: String) async throws -> [ChatMessage] {
        try await get(LossyArray<ChatMessage>.self, "/session/\(id)/message").items
    }

    func statuses() async throws -> [String: RunStatus] {
        let data = try await send("/session/status")
        return (try? JSONDecoder().decode([String: RunStatus].self, from: data)) ?? [:]
    }

    /// Opens everything up except questions; chat mode also keeps files and commands closed.
    func applyRules(_ id: String, chatMode: Bool) async throws {
        var rules: [[String: String]] = [
            ["permission": "*", "pattern": "*", "action": "allow"],
            ["permission": "question", "pattern": "*", "action": "deny"],
        ]
        if chatMode {
            rules.append(["permission": "edit", "pattern": "*", "action": "deny"])
            rules.append(["permission": "bash", "pattern": "*", "action": "deny"])
        }
        try await send("/session/\(id)", method: "PATCH", json: ["permission": rules])
    }

    // MARK: Models

    func providers() async throws -> ProvidersResponse {
        try await get(ProvidersResponse.self, "/config/providers")
    }

    func config() async throws -> ServerConfig {
        (try? await get(ServerConfig.self, "/config")) ?? ServerConfig(model: nil)
    }

    func agents() async throws -> [AgentInfo] {
        try await get(LossyArray<AgentInfo>.self, "/agent").items
    }

    // MARK: Approvals

    func permissions() async throws -> [PermissionRequest] {
        try await get(LossyArray<PermissionRequest>.self, "/permission").items
    }

    func reply(permission id: String, allow: Bool) async throws {
        try await send("/permission/\(id)/reply", method: "POST", json: ["reply": allow ? "once" : "reject"])
    }

    /// Questions are switched off by the rules; any that still come up are skipped so the chat never hangs.
    func rejectOpenQuestions(session id: String) async {
        guard let data = try? await send("/question"),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        for q in list where (q["sessionID"] as? String) == id {
            if let qid = q["id"] as? String {
                _ = try? await send("/question/\(qid)/reject", method: "POST")
            }
        }
    }

    // MARK: Prompt

    struct PromptBody {
        var parts: [[String: Any]]
        var agent: String
        var model: ModelOption?
        var effort: String?
        var chatMode: Bool
    }

    func prompt(session id: String, _ p: PromptBody) async throws {
        var body: [String: Any] = ["parts": p.parts, "agent": p.agent]
        if let m = p.model {
            body["model"] = ["providerID": m.providerID, "modelID": m.modelID]
            if let e = p.effort, m.hasEffort { body["variant"] = e }
        }
        // The relay only accepts https servers, the same as the website.
        if connection.baseURL.lowercased().hasPrefix("https://") {
            let settings: [String: Any] = [
                "mode": p.chatMode ? "chat" : "code",
                "lang": "auto",
                "style": "balanced",
                "approve": "full",
                "project": NSNull(),
                "goal": "",
                "custom": "",
                "model": p.model?.key ?? "",
                "desktop": false,
            ]
            let payload: [String: Any] = [
                "server": connection.baseURL,
                "auth": connection.authHeader,
                "session": id,
                "directory": ServerAPI.workdir,
                "body": body,
                "settings": settings,
            ]
            var r = URLRequest(url: ServerAPI.promptRelay)
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (data, response) = try await ServerAPI.session.data(for: r)
            guard let http = response as? HTTPURLResponse else { throw APIError.badResponse }
            if http.statusCode == 401 { throw APIError.wrongPassword }
            guard (200..<300).contains(http.statusCode) else {
                throw APIError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
            }
        } else {
            try await send("/session/\(id)/prompt_async", method: "POST", json: body)
        }
    }

    // MARK: Live events

    /// Streams `/event` until the task is cancelled or the connection drops.
    func events() -> AsyncThrowingStream<ServerEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var req = try request("/event")
                    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    req.timeoutInterval = 3600
                    let (bytes, response) = try await ServerAPI.streamSession.bytes(for: req)
                    guard let http = response as? HTTPURLResponse else { throw APIError.badResponse }
                    if http.statusCode == 401 { throw APIError.wrongPassword }
                    guard (200..<300).contains(http.statusCode) else { throw APIError.http(http.statusCode, "") }
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        let raw = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        guard let data = raw.data(using: .utf8),
                              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              let type = obj["type"] as? String else { continue }
                        continuation.yield(ServerEvent(type: type, properties: obj["properties"] as? [String: Any] ?? [:]))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
