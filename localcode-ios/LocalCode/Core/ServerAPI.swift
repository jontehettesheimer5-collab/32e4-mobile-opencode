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
        var answers: AnswerSettings = .init()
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
                "lang": p.answers.language,
                "style": p.answers.length,
                "approve": "full",
                "project": NSNull(),
                "goal": "",
                "custom": String(p.answers.custom.prefix(1500)),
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

    func rename(_ id: String, title: String) async throws {
        try await send("/session/\(id)", method: "PATCH", json: ["title": title])
    }

    func health() async throws -> String? {
        let data = try await send("/global/health")
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return obj?["version"] as? String
    }

    // MARK: Server shell

    /// Runs a command on the server in a throwaway helper chat, so nothing lands in the user's chats.
    func shell(_ command: String) async throws -> String {
        let created = try await send("/session", method: "POST", json: ["title": "plugins"])
        guard let obj = try JSONSerialization.jsonObject(with: created) as? [String: Any],
              let sid = obj["id"] as? String else { throw APIError.badResponse }
        defer { Task { try? await send("/session/\(sid)", method: "DELETE") } }
        let data = try await send("/session/\(sid)/shell", method: "POST", json: ["agent": "build", "command": command])
        guard let msg = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
        let parts = msg["parts"] as? [[String: Any]] ?? []
        return parts.compactMap { p -> String? in
            let st = p["state"] as? [String: Any]
            return st?["output"] as? String ?? (st?["metadata"] as? [String: Any])?["output"] as? String
        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    // MARK: Files

    /// Saves a file in the workspace and returns its path. The bytes go through a helper chat
    /// in pieces, so they never enter the conversation's context.
    func upload(name: String, data: Data) async throws -> String {
        var clean = name.replacingOccurrences(of: "[^A-Za-z0-9_.\\-]+", with: "_", options: .regularExpression)
        while clean.hasPrefix(".") { clean.removeFirst() }
        if clean.isEmpty { clean = "file" }
        let dest = ServerAPI.workdir + "/" + clean
        let b64 = Array(data.base64EncodedString().utf8)
        let chunk = 60000
        let created = try await send("/session", method: "POST", json: ["title": "upload"])
        guard let obj = try JSONSerialization.jsonObject(with: created) as? [String: Any],
              let sid = obj["id"] as? String else { throw APIError.badResponse }
        defer { Task { try? await send("/session/\(sid)", method: "DELETE") } }
        let tmp = "/tmp/.up." + String(UUID().uuidString.prefix(8)) + ".b64"
        var offset = 0
        repeat {
            let end = min(offset + chunk, b64.count)
            let piece = String(decoding: b64[offset..<end], as: UTF8.self)
            var cmd = "printf %s '\(piece)' \(offset == 0 ? ">" : ">>") \(tmp)"
            offset = end
            if offset >= b64.count {
                cmd += " && mkdir -p \(ServerAPI.shellQuote(ServerAPI.workdir)) && base64 -d \(tmp) > \(ServerAPI.shellQuote(dest)) && rm \(tmp)"
            }
            try await send("/session/\(sid)/shell", method: "POST", json: ["agent": "build", "command": cmd])
        } while offset < b64.count
        return dest
    }

    /// Reads a file from the server. Files outside the workspace (for example in /tmp) are copied in first.
    func fileContent(_ path: String) async throws -> Data {
        do {
            return try await readFile(path)
        } catch APIError.http(500, _) where path.hasPrefix("/tmp/") && !path.contains("..") {
            let name = (path as NSString).lastPathComponent.replacingOccurrences(of: "[^A-Za-z0-9_.-]", with: "_", options: .regularExpression)
            let copy = ServerAPI.workdir + "/.lc-dl/" + String(UUID().uuidString.prefix(8)) + "-" + name
            _ = try await shell("mkdir -p \(ServerAPI.shellQuote(ServerAPI.workdir + "/.lc-dl")) && cp -- \(ServerAPI.shellQuote(path)) \(ServerAPI.shellQuote(copy))")
            defer { Task { _ = try? await shell("rm -f -- \(ServerAPI.shellQuote(copy))") } }
            return try await readFile(copy)
        }
    }

    private func readFile(_ path: String) async throws -> Data {
        let q = path.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? path
        let data = try await send("/file/content?path=" + q)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw APIError.badResponse }
        let content = obj["content"] as? String ?? ""
        if (obj["encoding"] as? String) == "base64" {
            guard let d = Data(base64Encoded: content, options: .ignoreUnknownCharacters) else { throw APIError.badResponse }
            return d
        }
        return Data(content.utf8)
    }

    // MARK: Own AI accounts

    /// Providers the server allows, and whether it offers the ChatGPT plan sign-in (its index).
    func accountOptions() async throws -> (allowed: Set<String>, chatGPTMethod: Int?) {
        let data = try await send("/provider")
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let all = (obj?["all"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        var method: Int?
        if let authData = try? await send("/provider/auth"),
           let auth = try? JSONSerialization.jsonObject(with: authData) as? [String: Any],
           let openai = auth["openai"] as? [[String: Any]] {
            method = openai.firstIndex { ($0["type"] as? String) == "oauth" && (($0["label"] as? String) ?? "").lowercased().contains("headless") }
        }
        return (Set(all), method)
    }

    func saveKey(provider: String, key: String) async throws {
        try await send("/auth/\(provider)", method: "PUT", json: ["type": "api", "key": key])
    }

    func removeAccount(provider: String) async throws {
        try await send("/auth/\(provider)", method: "DELETE")
    }

    /// Starts the ChatGPT Plus/Pro device sign-in and returns the OpenAI address and the instructions with the code.
    func startChatGPTSignIn(method: Int) async throws -> (url: URL, instructions: String) {
        let data = try await send("/provider/openai/oauth/authorize", method: "POST", json: ["method": method])
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = obj["url"] as? String, let url = URL(string: raw),
              url.scheme == "https", let host = url.host,
              host == "openai.com" || host.hasSuffix(".openai.com") || host == "chatgpt.com" || host.hasSuffix(".chatgpt.com")
        else { throw APIError.badResponse }
        return (url, obj["instructions"] as? String ?? "")
    }

    /// Waits until the user finished the sign-in at OpenAI. The server holds the request open.
    func finishChatGPTSignIn(method: Int) async throws -> Bool {
        var r = try request("/provider/openai/oauth/callback", method: "POST", json: ["method": method])
        r.timeoutInterval = 900
        let (data, response) = try await ServerAPI.streamSession.data(for: r)
        guard let http = response as? HTTPURLResponse else { throw APIError.badResponse }
        if http.statusCode == 401 { throw APIError.wrongPassword }
        guard (200..<300).contains(http.statusCode) else { throw APIError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "") }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) == "true"
    }

    /// Makes the server pick up new sign-ins and keys.
    func reloadProviders() async {
        _ = try? await send("/instance/dispose", method: "POST")
    }

    /// The ChatGPT plan's usage limits. The server asks OpenAI with its own sign-in,
    /// so the token never leaves the server; only the limit numbers come back.
    func chatGPTUsage() async throws -> [String: Any] {
        let js = #"const fs=require("fs"),os=require("os"),p=require("path");const dirs=[process.env.XDG_DATA_HOME&&p.join(process.env.XDG_DATA_HOME,"opencode"),p.join(os.homedir(),".local/share/opencode")].filter(Boolean);let a=null;for(const d of dirs){try{a=JSON.parse(fs.readFileSync(p.join(d,"auth.json"),"utf8")).openai;if(a)break}catch{}}if(!a||a.type!=="oauth"||!a.access){console.log(JSON.stringify({error:"not-signed-in"}));process.exit(0)}let id=a.accountId;if(!id){try{const c=JSON.parse(Buffer.from(a.access.split(".")[1],"base64url").toString());id=(c["https://api.openai.com/auth"]||{}).chatgpt_account_id}catch{}}const h={authorization:"Bearer "+a.access,"user-agent":"codex_cli_rs",accept:"application/json"};if(id)h["chatgpt-account-id"]=id;fetch("https://chatgpt.com/backend-api/wham/usage",{headers:h}).then(async r=>{let j=null;try{j=JSON.parse(await r.text())}catch{}console.log(JSON.stringify(r.ok&&j?{ok:true,plan_type:j.plan_type,rate_limit:j.rate_limit,credits:j.credits}:{error:"http-"+r.status}))}).catch(()=>console.log(JSON.stringify({error:"network"})))"#
        let out = try await shell("node -e " + ServerAPI.shellQuote(js))
        let line = out.split(separator: "\n").last.map(String.init) ?? out
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw APIError.badResponse }
        return obj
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
