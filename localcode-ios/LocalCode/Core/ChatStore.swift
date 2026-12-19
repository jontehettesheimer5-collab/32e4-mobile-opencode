import Foundation
import Observation
import SwiftUI

struct ImageAttachment: Identifiable, Equatable {
    let id = UUID()
    let data: Data
    let mime: String

    var dataURL: String { "data:\(mime);base64,\(data.base64EncodedString())" }
}

struct FileAttachment: Identifiable, Equatable {
    let id = UUID()
    let name: String
    let data: Data
}

/// Everything the app shows, and the actions that change it.
@MainActor
@Observable
final class ChatStore {
    // Connection
    private(set) var connection: Connection?
    private var api: ServerAPI? { connection.map(ServerAPI.init) }

    // Chats
    private(set) var sessions: [ChatSession] = []
    private(set) var current: ChatSession?
    private(set) var messages: [ChatMessage] = []
    private(set) var busyIDs: Set<String> = []
    private(set) var permissions: [PermissionRequest] = []
    private(set) var loadingChat = false
    /// What the user just sent, shown until the server has it.
    private(set) var pendingText: String?
    private var pendingUserCount = 0
    /// When the user sent the message the current reply answers.
    private(set) var sentAt: Date?
    var errorMessage: String?

    // Models and modes
    private(set) var models: [ModelOption] = []
    /// Providers with a working sign-in or key on the server.
    private(set) var connectedProviders: Set<String> = []
    /// Set while files are being saved to the workspace before a message goes out.
    private(set) var uploading = false
    private var defaultModelKey: String?
    private var agentNames: Set<String> = ["build"]
    var selectedKey: String? {
        didSet { UserDefaults.standard.set(selectedKey, forKey: "lc.model") }
    }
    var chatMode: Bool {
        didSet { UserDefaults.standard.set(chatMode, forKey: "lc.chatMode") }
    }
    var effort: String {
        didSet { UserDefaults.standard.set(effort, forKey: "lc.effort") }
    }

    private var rulesApplied: [String: Bool] = [:]
    private var eventTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var listTask: Task<Void, Never>?

    init() {
        connection = ConnectionStore.load()
        selectedKey = UserDefaults.standard.string(forKey: "lc.model")
        chatMode = UserDefaults.standard.bool(forKey: "lc.chatMode")
        effort = UserDefaults.standard.string(forKey: "lc.effort") ?? "medium"
    }

    var isLive: Bool { eventTask != nil }
    var isBusy: Bool { current.map { busyIDs.contains($0.id) } ?? false }
    var selectedModel: ModelOption? {
        models.first { $0.key == selectedKey } ?? models.first { $0.key == defaultModelKey } ?? models.first
    }
    var hasChatAgent: Bool { agentNames.contains("chat") }

    // MARK: Sign in

    /// Checks the server and password, then keeps them in the Keychain.
    func signIn(_ c: Connection) async throws {
        let probe = ServerAPI(connection: c)
        _ = try await probe.sessions()
        ConnectionStore.save(c)
        connection = c
        rulesApplied = [:]
        await start()
    }

    func signOut() {
        stop()
        ConnectionStore.clear()
        connection = nil
        sessions = []
        current = nil
        messages = []
        models = []
        permissions = []
        busyIDs = []
    }

    // MARK: Lifecycle

    func start() async {
        guard api != nil else { return }
        startEvents()
        startPolling()
        async let list: Void = loadSessions()
        async let models: Void = loadModels()
        _ = await (list, models)
        await refresh()
    }

    func stop() {
        eventTask?.cancel(); eventTask = nil
        pollTask?.cancel(); pollTask = nil
        refreshTask?.cancel(); refreshTask = nil
    }

    private func startEvents() {
        eventTask?.cancel()
        eventTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let api = self?.api else { return }
                do {
                    for try await event in api.events() {
                        self?.handle(event)
                    }
                } catch {
                    if Task.isCancelled { return }
                }
                // The stream dropped: catch up, then listen again.
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if Task.isCancelled { return }
                await self?.loadSessions()
                await self?.refresh()
            }
        }
    }

    /// A slow safety net while a reply is running, in case the event stream stalls.
    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard let self, !Task.isCancelled else { return }
                if self.isBusy {
                    await self.refresh()
                    await self.syncStatus()
                }
            }
        }
    }

    // MARK: Loading

    func loadSessions() async {
        guard let api else { return }
        do {
            let list = try await api.sessions()
            sessions = list
            if let cur = current, let fresh = list.first(where: { $0.id == cur.id }) {
                current = fresh
            }
            await syncStatus()
        } catch {
            report(error)
        }
    }

    private func syncStatus() async {
        guard let api, let status = try? await api.statuses() else { return }
        busyIDs = Set(status.filter { $0.value.type == "busy" || $0.value.type == "retry" }.map(\.key))
    }

    func loadModels() async {
        guard let api else { return }
        do {
            async let providers = api.providers()
            async let config = api.config()
            async let agents = api.agents()
            let (p, c) = try await (providers, config)
            models = ModelCatalog.options(from: p, configModel: c.model)
            connectedProviders = Set(p.providers.map(\.id))
            defaultModelKey = ModelCatalog.defaultModel(models, configModel: c.model, defaults: p.defaults)?.key
            if let list = try? await agents {
                agentNames = Set(list.filter { $0.mode != "subagent" && $0.hidden != true }.map(\.name))
            }
            if chatMode && !hasChatAgent { chatMode = false }
        } catch {
            report(error)
        }
    }

    /// Reloads the open chat from the server, which is the authority on its history.
    func refresh() async {
        guard let api, let id = current?.id else { return }
        do {
            let list = try await api.messages(id)
            guard current?.id == id else { return }
            messages = list
            if pendingText != nil, list.filter(\.isUser).count > pendingUserCount {
                pendingText = nil
            }
            permissions = (try? await api.permissions())?.filter { $0.sessionID == id } ?? []
        } catch {
            report(error)
        }
    }

    private func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    private func scheduleListReload() {
        listTask?.cancel()
        listTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            await self?.loadSessions()
        }
    }

    // MARK: Events

    private func handle(_ e: ServerEvent) {
        switch e.type {
        case "session.created", "session.updated", "session.deleted":
            scheduleListReload()
        case "session.status":
            if let sid = e.sessionID, let status = e.properties["status"] as? [String: Any], let type = status["type"] as? String {
                setBusy(sid, type == "busy" || type == "retry")
            }
        case "session.idle":
            if let sid = e.sessionID { setBusy(sid, false) }
        case "message.part.delta":
            if applyDelta(e.properties) { return }
        case "message.part.updated":
            if applyPart(e.properties) { return }
        default:
            break
        }
        if let sid = e.sessionID, sid == current?.id, e.type != "message.part.delta" {
            scheduleRefresh()
        }
    }

    private func setBusy(_ id: String, _ busy: Bool) {
        if busy { busyIDs.insert(id) } else {
            let was = busyIDs.remove(id) != nil
            if id == current?.id { sentAt = nil }
            if id == current?.id {
                scheduleRefresh()
                if was && UserDefaults.standard.object(forKey: Prefs.haptics) as? Bool ?? true {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
            }
        }
    }

    /// Appends streamed text to the part it belongs to, so replies appear word by word.
    private func applyDelta(_ p: [String: Any]) -> Bool {
        guard let sid = p["sessionID"] as? String, sid == current?.id,
              let partID = p["partID"] as? String,
              let delta = p["delta"] as? String,
              (p["field"] as? String ?? "text") == "text" else { return false }
        for mi in messages.indices {
            if let pi = messages[mi].parts.firstIndex(where: { $0.id == partID }) {
                messages[mi].parts[pi].text = (messages[mi].parts[pi].text ?? "") + delta
                return true
            }
        }
        scheduleRefresh()
        return true
    }

    private func applyPart(_ p: [String: Any]) -> Bool {
        guard let raw = p["part"] as? [String: Any],
              (raw["sessionID"] as? String) == current?.id,
              let messageID = raw["messageID"] as? String,
              let data = try? JSONSerialization.data(withJSONObject: raw),
              let part = try? JSONDecoder().decode(MessagePart.self, from: data),
              let mi = messages.firstIndex(where: { $0.id == messageID }) else { return false }
        if let pi = messages[mi].parts.firstIndex(where: { $0.id == part.id }) {
            messages[mi].parts[pi] = part
        } else {
            messages[mi].parts.append(part)
        }
        return true
    }

    // MARK: Actions

    func open(_ s: ChatSession) {
        guard s.id != current?.id else { return }
        current = s
        sentAt = nil
        messages = []
        permissions = []
        pendingText = nil
        loadingChat = true
        Task {
            await refresh()
            loadingChat = false
        }
    }

    func newChat() {
        current = nil
        messages = []
        permissions = []
        pendingText = nil
    }

    func delete(_ s: ChatSession) async {
        guard let api else { return }
        do {
            try await api.deleteSession(s.id)
            sessions.removeAll { $0.id == s.id }
            if current?.id == s.id { newChat() }
        } catch {
            report(error)
        }
    }

    func send(text raw: String, images: [ImageAttachment], files: [FileAttachment] = []) async {
        guard let api else { return }
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !images.isEmpty || !files.isEmpty else { return }
        do {
            var session = current
            if session == nil {
                let s = try await api.createSession()
                sessions.insert(s, at: 0)
                current = s
                messages = []
                session = s
            }
            guard let id = session?.id else { return }
            pendingUserCount = messages.filter(\.isUser).count
            sentAt = Date()
            pendingText = text.isEmpty ? files.map(\.name).joined(separator: ", ") : text
            busyIDs.insert(id)

            if !files.isEmpty {
                uploading = true
                defer { uploading = false }
                var saved: [String] = []
                for f in files { saved.append(try await api.upload(name: f.name, data: f.data)) }
                let list = saved.map { "`\($0)`" }.joined(separator: ", ")
                text += (text.isEmpty ? "" : "\n\n") + "Attached file\(saved.count > 1 ? "s" : "") (already saved in the workspace): " + list
            }

            let chat = chatMode && hasChatAgent
            if rulesApplied[id] != chat {
                try? await api.applyRules(id, chatMode: chat)
                rulesApplied[id] = chat
            }

            var parts: [[String: Any]] = []
            if !text.isEmpty { parts.append(["type": "text", "text": text]) }
            for (i, img) in images.enumerated() {
                parts.append(["type": "file", "mime": img.mime, "filename": "photo-\(i + 1).jpg", "url": img.dataURL])
            }
            let model = selectedModel
            try await api.prompt(session: id, ServerAPI.PromptBody(
                parts: parts,
                agent: chat ? "chat" : "build",
                model: model,
                effort: model?.hasEffort == true ? effort : nil,
                chatMode: chat,
                answers: AnswerSettings.load()
            ))
            try? await Task.sleep(nanoseconds: 800_000_000)
            await refresh()
            await loadSessions()
        } catch {
            if let id = current?.id { busyIDs.remove(id) }
            pendingText = nil
            report(error)
        }
    }

    func rename(_ s: ChatSession, to title: String) async {
        guard let api else { return }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        do {
            try await api.rename(s.id, title: t)
            await loadSessions()
        } catch {
            report(error)
        }
    }

    /// The server client for screens that talk to it directly (settings, files, usage).
    var server: ServerAPI? { api }

    /// After a sign-in or key change: the server reloads its providers, then the model list follows.
    func accountsChanged() async {
        await api?.reloadProviders()
        await loadModels()
    }

    func stopReply() async {
        guard let api, let id = current?.id else { return }
        do {
            try await api.abort(id)
        } catch {
            report(error)
        }
        busyIDs.remove(id)
        sentAt = nil
        await refresh()
    }

    func answer(_ p: PermissionRequest, allow: Bool) async {
        guard let api else { return }
        permissions.removeAll { $0.id == p.id }
        do {
            try await api.reply(permission: p.id, allow: allow)
        } catch {
            report(error)
        }
        await refresh()
    }

    private func report(_ error: Error) {
        if error is CancellationError { return }
        if let u = error as? URLError, u.code == .cancelled { return }
        errorMessage = error.localizedDescription
    }
}
