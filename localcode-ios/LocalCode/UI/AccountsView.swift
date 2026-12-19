import SwiftUI

/// The AI accounts the user can connect, the same four the website offers.
enum Accounts {
    struct Provider: Identifiable {
        let id: String
        let name: String
        let company: String
        let keyHint: String
        let keyURL: URL
    }

    static let all: [Provider] = [
        Provider(id: "openai", name: "ChatGPT", company: "OpenAI", keyHint: "starts with sk-",
                 keyURL: URL(string: "https://platform.openai.com/api-keys")!),
        Provider(id: "anthropic", name: "Claude", company: "Anthropic", keyHint: "starts with sk-ant-",
                 keyURL: URL(string: "https://console.anthropic.com/settings/keys")!),
        Provider(id: "google", name: "Gemini", company: "Google", keyHint: "from Google AI Studio",
                 keyURL: URL(string: "https://aistudio.google.com/apikey")!),
        Provider(id: "openrouter", name: "OpenRouter", company: "OpenRouter", keyHint: "one key for hundreds of models",
                 keyURL: URL(string: "https://openrouter.ai/keys")!),
    ]

    /// How this phone connected a provider ("plan" or "key"), only to label it. The server keeps the sign-in.
    static func via(_ id: String, server: String) -> String? {
        UserDefaults.standard.string(forKey: "lc.via.\(id)@\(server)")
    }

    static func setVia(_ id: String, server: String, _ value: String?) {
        UserDefaults.standard.set(value, forKey: "lc.via.\(id)@\(server)")
    }
}

struct AccountsView: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var allowed: Set<String>?
    @State private var chatGPTMethod: Int?
    @State private var loadError: String?
    @State private var keyFor: Accounts.Provider?
    @State private var busyID: String?
    @State private var signIn: SignInState?
    @State private var signInTask: Task<Void, Never>?
    @State private var message: String?

    struct SignInState {
        var url: URL?
        var code: String?
        var instructions = ""
        var error: String?
        var opened = false
    }

    private var server: String { store.connection?.baseURL ?? "" }
    private var shown: [Accounts.Provider] {
        Accounts.all.filter { allowed == nil || allowed!.contains($0.id) }
    }

    var body: some View {
        Form {
            Section {
                Text("Sign in with your ChatGPT plan, or add an API key. Sign-ins and keys stay on your Local Code server, never in this app, and the provider bills your account for what you use.")
                    .font(.footnote)
                    .foregroundStyle(Theme.weak)
            }
            if let loadError {
                Section { Text(loadError).foregroundStyle(Theme.danger) }
            } else if allowed?.isEmpty == true {
                Section { Text("Your Local Code server does not allow own accounts yet. Update it to the latest version.").foregroundStyle(Theme.weak) }
            }
            ForEach(shown) { p in
                Section { providerRow(p) }
            }
            if let message {
                Section { Text(message).font(.footnote).foregroundStyle(Theme.weak) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle("AI accounts")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onDisappear { signInTask?.cancel() }
        .sheet(item: $keyFor) { p in
            KeySheet(provider: p) { key in await save(key: key, for: p) }
        }
    }

    @ViewBuilder
    private func providerRow(_ p: Accounts.Provider) -> some View {
        let on = store.connectedProviders.contains(p.id)
        let via = Accounts.via(p.id, server: server)
        let plan = p.id == "openai" && chatGPTMethod != nil
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(p.name).font(.headline)
                Spacer()
                if on {
                    Label("Connected", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                }
            }
            Text(on ? (via == "plan" ? "Signed in with your ChatGPT plan. Its models are in the model list."
                       : via == "key" ? "API key saved. Its models are in the model list." : "Its models are in the model list.")
                 : plan ? "Sign in with your Plus or Pro plan, or use an API key."
                 : p.id == "anthropic" ? "Pro and Max plans only work in Anthropic's own apps, so Claude needs an API key."
                 : "API key, \(p.keyHint).")
                .font(.footnote)
                .foregroundStyle(Theme.weak)
        }
        .padding(.vertical, 2)

        if busyID == p.id {
            HStack { ProgressView(); Text("Working…").foregroundStyle(Theme.weak) }
        } else if on {
            Button(p.id == "openai" && via == "plan" ? "Sign out" : "Remove", role: .destructive) {
                Task { await remove(p) }
            }
        } else {
            if plan {
                if let s = signIn {
                    signInPanel(s)
                } else {
                    Button { startSignIn() } label: { Label("Sign in with ChatGPT", systemImage: "person.badge.key") }
                }
            }
            Button { keyFor = p } label: { Label("Add API key", systemImage: "key") }
            Button { openURL(p.keyURL) } label: { Label("Get a key", systemImage: "arrow.up.right.square") }
                .foregroundStyle(Theme.weak)
        }
    }

    @ViewBuilder
    private func signInPanel(_ s: SignInState) -> some View {
        if let err = s.error {
            Text(err).foregroundStyle(Theme.danger)
            Button("Try again") { startSignIn() }
            Button("Close", role: .cancel) { cancelSignIn() }
        } else if s.url == nil {
            HStack { ProgressView(); Text("Getting a sign-in code from OpenAI…").foregroundStyle(Theme.weak) }
            Button("Cancel", role: .cancel) { cancelSignIn() }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Sign in at OpenAI with the ChatGPT account that has Plus or Pro, then enter this code there:")
                    .font(.footnote)
                Text(s.code ?? s.instructions)
                    .font(.system(.title2, design: .monospaced).weight(.semibold))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 8)
                    .background(Theme.raised2, in: RoundedRectangle(cornerRadius: 10))
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("This page continues by itself once you are signed in. The code works for 15 minutes.")
                        .font(.caption)
                        .foregroundStyle(Theme.weak)
                }
            }
            Button {
                if let c = s.code { UIPasteboard.general.string = c }
                if let u = s.url { openURL(u) }
                signIn?.opened = true
            } label: {
                Label(s.opened ? "Open OpenAI again" : s.code != nil ? "Copy code and open OpenAI" : "Open OpenAI",
                      systemImage: "safari")
            }
            Button("Cancel", role: .cancel) { cancelSignIn() }
        }
    }

    private func load() async {
        guard let api = store.server else { return }
        do {
            let o = try await api.accountOptions()
            allowed = o.allowed
            chatGPTMethod = o.chatGPTMethod
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func startSignIn() {
        guard let api = store.server, let method = chatGPTMethod else { return }
        signInTask?.cancel()
        signIn = SignInState()
        signInTask = Task {
            do {
                let start = try await api.startChatGPTSignIn(method: method)
                guard !Task.isCancelled else { return }
                let code = start.instructions.range(of: #"(?i)code:\s*([A-Z0-9-]{4,24})"#, options: .regularExpression)
                    .map { String(start.instructions[$0]).components(separatedBy: CharacterSet(charactersIn: ": ")).last ?? "" }
                signIn?.url = start.url
                signIn?.instructions = start.instructions
                signIn?.code = (code?.isEmpty == false) ? code : nil
                let deadline = Date().addingTimeInterval(15 * 60)
                var done = false
                while !done && Date() < deadline && !Task.isCancelled {
                    do {
                        done = try await api.finishChatGPTSignIn(method: method)
                        if !done { break }
                    } catch let e as URLError where e.code != .cancelled {
                        // A long wait can be cut by the network; the server keeps the sign-in open.
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                    }
                }
                guard !Task.isCancelled else { return }
                if done {
                    Accounts.setVia("openai", server: server, "plan")
                    signIn = nil
                    busyID = "openai"
                    await store.accountsChanged()
                    busyID = nil
                    message = "Signed in with ChatGPT. Pick a ChatGPT model in the model list."
                } else {
                    signIn?.error = Date() < deadline ? "OpenAI did not finish the sign-in. Try again." : "The code ran out. Try again for a new one."
                }
            } catch {
                if !Task.isCancelled { signIn?.error = "The sign-in failed: " + error.localizedDescription }
            }
        }
    }

    private func cancelSignIn() {
        signInTask?.cancel()
        signInTask = nil
        signIn = nil
    }

    private func save(key: String, for p: Accounts.Provider) async -> String? {
        guard let api = store.server else { return "Not connected" }
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard k.range(of: #"^[\x21-\x7e]{8,400}$"#, options: .regularExpression) != nil else {
            return "That does not look like an API key. Copy it again, without spaces."
        }
        if k.lowercased().hasPrefix("sk-ant-oat") {
            return "This is a Claude Pro or Max sign-in token. Anthropic allows those only in its own apps. Create an API key in the Claude Console instead."
        }
        if k.range(of: #"^eyJ[\w-]+\.[\w-]+\."#, options: .regularExpression) != nil {
            return "This is a sign-in token, not an API key."
        }
        do {
            try await api.saveKey(provider: p.id, key: k)
            Accounts.setVia(p.id, server: server, "key")
            await store.accountsChanged()
            if !store.connectedProviders.contains(p.id) {
                return "Saved, but your server does not offer \(p.name) models yet. Update your Local Code server."
            }
            message = "\(p.name) key saved. Its models are in the model list."
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func remove(_ p: Accounts.Provider) async {
        guard let api = store.server else { return }
        busyID = p.id
        defer { busyID = nil }
        do {
            try await api.removeAccount(provider: p.id)
            Accounts.setVia(p.id, server: server, nil)
            await store.accountsChanged()
            message = "\(p.name) removed."
        } catch {
            message = error.localizedDescription
        }
    }
}

struct KeySheet: View {
    let provider: Accounts.Provider
    let onSave: (String) async -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var error: String?
    @State private var saving = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Paste your \(provider.name) API key", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focused)
                } footer: {
                    Text("\(provider.company) bills API use separately from its plans. The key goes to your Local Code server only.")
                }
                if let error {
                    Section { Text(error).foregroundStyle(Theme.danger) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle("\(provider.name) key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() } else {
                        Button("Save") {
                            saving = true
                            Task {
                                let e = await onSave(key)
                                saving = false
                                if let e { error = e; key = "" } else { dismiss() }
                            }
                        }
                        .disabled(key.isEmpty)
                    }
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
        .tint(Theme.accent)
    }
}
