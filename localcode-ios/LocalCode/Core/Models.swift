import Foundation

/// Any JSON value, for server fields whose shape varies (tool input, metadata).
enum JSONValue: Decodable, Equatable, Hashable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let v = try? c.decode(Bool.self) { self = .bool(v); return }
        if let v = try? c.decode(Double.self) { self = .number(v); return }
        if let v = try? c.decode(String.self) { self = .string(v); return }
        if let v = try? c.decode([JSONValue].self) { self = .array(v); return }
        if let v = try? c.decode([String: JSONValue].self) { self = .object(v); return }
        self = .null
    }

    subscript(key: String) -> JSONValue? {
        if case let .object(o) = self { return o[key] }
        return nil
    }

    var string: String? {
        switch self {
        case let .string(s): return s
        case let .number(n): return n == n.rounded() ? String(Int(n)) : String(n)
        case let .bool(b): return b ? "true" : "false"
        default: return nil
        }
    }
}

/// Decodes an array and skips the elements that do not decode, so one odd item never hides the rest.
struct LossyArray<Element: Decodable>: Decodable {
    var items: [Element]
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var out: [Element] = []
        while !c.isAtEnd {
            if let v = try? c.decode(Element.self) {
                out.append(v)
            } else {
                _ = try? c.decode(JSONValue.self)
            }
        }
        items = out
    }
}

private extension KeyedDecodingContainer {
    func soft<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }
}

struct ChatSession: Decodable, Identifiable, Hashable {
    let id: String
    var title: String?
    var parentID: String?
    var created: Double
    var updated: Double
    var additions: Int = 0
    var deletions: Int = 0

    private enum CodingKeys: String, CodingKey { case id, title, parentID, time, summary }
    private enum TimeKeys: String, CodingKey { case created, updated }
    private enum SummaryKeys: String, CodingKey { case additions, deletions }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = c.soft(String.self, .title)
        parentID = c.soft(String.self, .parentID)
        let t = try? c.nestedContainer(keyedBy: TimeKeys.self, forKey: .time)
        created = t?.soft(Double.self, .created) ?? 0
        updated = t?.soft(Double.self, .updated) ?? created
        if let sum = try? c.nestedContainer(keyedBy: SummaryKeys.self, forKey: .summary) {
            additions = sum.soft(Int.self, .additions) ?? 0
            deletions = sum.soft(Int.self, .deletions) ?? 0
        }
    }

    init(id: String, title: String?) {
        self.id = id
        self.title = title
        parentID = nil
        created = Date().timeIntervalSince1970 * 1000
        updated = created
    }

    /// Titles the engine gives a chat before it has one read as "New chat".
    var displayTitle: String {
        guard let t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty,
              !t.hasPrefix("New session - ") else { return "New chat" }
        return t
    }

    /// Helper chats the web app also hides.
    static let hiddenTitles: Set<String> = ["plugins", "admin", "upload", "t"]
}

struct ToolState: Equatable {
    var status: String?
    var title: String?
    var input: JSONValue?
    var output: String?
    var error: String?
}

struct MessagePart: Decodable, Identifiable, Equatable {
    let id: String
    let type: String
    var text: String?
    var synthetic: Bool
    var tool: String?
    var state: ToolState?
    var mime: String?
    var url: String?
    var filename: String?

    private enum CodingKeys: String, CodingKey { case id, type, text, synthetic, tool, state, mime, url, filename }
    private enum StateKeys: String, CodingKey { case status, title, input, output, error }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        type = try c.decode(String.self, forKey: .type)
        text = c.soft(String.self, .text)
        synthetic = c.soft(Bool.self, .synthetic) ?? false
        tool = c.soft(String.self, .tool)
        mime = c.soft(String.self, .mime)
        url = c.soft(String.self, .url)
        filename = c.soft(String.self, .filename)
        if let s = try? c.nestedContainer(keyedBy: StateKeys.self, forKey: .state) {
            state = ToolState(
                status: s.soft(String.self, .status),
                title: s.soft(String.self, .title),
                input: s.soft(JSONValue.self, .input),
                output: s.soft(String.self, .output),
                error: s.soft(String.self, .error)
            )
        }
    }
}

struct ChatMessage: Decodable, Identifiable, Equatable {
    let id: String
    let role: String
    var created: Double
    var completed: Double?
    var errorText: String?
    var parts: [MessagePart]
    var modelID: String?
    var providerID: String?
    var agent: String?
    var cost: Double = 0
    var tokens: Int = 0

    var isUser: Bool { role == "user" }

    private enum CodingKeys: String, CodingKey { case info, parts }
    private enum InfoKeys: String, CodingKey { case id, role, time, error, modelID, providerID, mode, agent, cost, tokens }
    private enum TimeKeys: String, CodingKey { case created, completed }
    private enum TokenKeys: String, CodingKey { case input, output, reasoning }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let info = try c.nestedContainer(keyedBy: InfoKeys.self, forKey: .info)
        id = try info.decode(String.self, forKey: .id)
        role = try info.decode(String.self, forKey: .role)
        let t = try? info.nestedContainer(keyedBy: TimeKeys.self, forKey: .time)
        created = t?.soft(Double.self, .created) ?? 0
        completed = t?.soft(Double.self, .completed)
        if let err = info.soft(JSONValue.self, .error) {
            errorText = err["data"]?["message"]?.string ?? err["name"]?.string ?? "Something went wrong"
        }
        parts = c.soft(LossyArray<MessagePart>.self, .parts)?.items ?? []
        modelID = info.soft(String.self, .modelID)
        providerID = info.soft(String.self, .providerID)
        agent = info.soft(String.self, .agent) ?? info.soft(String.self, .mode)
        cost = info.soft(Double.self, .cost) ?? 0
        if let tk = try? info.nestedContainer(keyedBy: TokenKeys.self, forKey: .tokens) {
            tokens = Int((tk.soft(Double.self, .input) ?? 0) + (tk.soft(Double.self, .output) ?? 0) + (tk.soft(Double.self, .reasoning) ?? 0))
        }
    }
}

struct PermissionRequest: Decodable, Identifiable, Equatable {
    let id: String
    let sessionID: String
    var permission: String
    var patterns: [String]
    var metadata: JSONValue?

    private enum CodingKeys: String, CodingKey { case id, sessionID, permission, patterns, metadata }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        sessionID = try c.decode(String.self, forKey: .sessionID)
        permission = c.soft(String.self, .permission) ?? "action"
        patterns = c.soft([String].self, .patterns) ?? []
        metadata = c.soft(JSONValue.self, .metadata)
    }

    /// What the agent wants to do, in a few words.
    var headline: String {
        let path = metadata?["filepath"]?.string ?? metadata?["filePath"]?.string ?? patterns.first ?? ""
        let name = path.split(separator: "/").last.map(String.init) ?? path
        switch permission {
        case "edit": return name.isEmpty ? "Change a file" : "Change \(name)"
        case "bash": return "Run a command"
        case "webfetch": return "Open a web page"
        case "external_directory": return "Use a folder outside the workspace"
        default: return "Use \(permission)"
        }
    }

    var detail: String? {
        switch permission {
        case "bash": return metadata?["command"]?.string ?? patterns.joined(separator: "\n")
        case "webfetch": return metadata?["url"]?.string ?? patterns.joined(separator: "\n")
        case "edit": return metadata?["diff"]?.string
        default: return patterns.isEmpty ? nil : patterns.joined(separator: "\n")
        }
    }
}

struct ProviderModel: Decodable {
    let id: String
    var name: String?
    var variants: [String]

    private enum CodingKeys: String, CodingKey { case id, name, variants }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.soft(String.self, .name)
        if let v = c.soft([String: JSONValue].self, .variants) {
            variants = Array(v.keys)
        } else {
            variants = c.soft([String].self, .variants) ?? []
        }
    }
}

struct Provider: Decodable {
    let id: String
    var name: String?
    var models: [String: ProviderModel]

    private enum CodingKeys: String, CodingKey { case id, name, models }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.soft(String.self, .name)
        models = c.soft([String: ProviderModel].self, .models) ?? [:]
    }
}

struct ProvidersResponse: Decodable {
    var providers: [Provider]
    var defaults: [String: String]

    private enum CodingKeys: String, CodingKey { case providers, defaults = "default" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        providers = c.soft(LossyArray<Provider>.self, .providers)?.items ?? []
        defaults = c.soft([String: String].self, .defaults) ?? [:]
    }
}

struct ServerConfig: Decodable {
    var model: String?
}

struct AgentInfo: Decodable {
    let name: String
    var mode: String?
    var hidden: Bool?
}

/// One session's run state from `GET /session/status`.
struct RunStatus: Decodable {
    var type: String
}
