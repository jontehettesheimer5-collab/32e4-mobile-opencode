import SwiftUI

struct SettingsView: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Prefs.appearance) private var appearance = Appearance.system.rawValue
    @AppStorage(Prefs.textSize) private var textSize = TextSize.medium.rawValue
    @AppStorage(Prefs.language) private var language = "auto"
    @AppStorage(Prefs.length) private var length = "balanced"
    @AppStorage(Prefs.custom) private var custom = ""
    @AppStorage(Prefs.showReasoning) private var showReasoning = true
    @AppStorage(Prefs.showTools) private var showTools = true
    @AppStorage(Prefs.hidePaths) private var hidePaths = true
    @AppStorage(Prefs.haptics) private var haptics = true
    @State private var confirmsSignOut = false
    @State private var serverState = "Checking…"
    @State private var serverOK: Bool?

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }

    private var ownCount: Int { store.connectedProviders.intersection(Accounts.all.map(\.id)).count }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { AccountsView() } label: {
                        row("person.crop.circle", "AI accounts", ownCount == 0 ? "Add ChatGPT, Claude…" : "\(ownCount) connected")
                    }
                    NavigationLink { UsageView() } label: {
                        row("gauge.with.dots.needle.33percent", "ChatGPT usage", "Plan limits")
                    }
                    NavigationLink { StatsView() } label: {
                        row("chart.bar", "Stats", "Chats, answers, tokens")
                    }
                }

                Section {
                    Picker("Language", selection: $language) {
                        Text("Auto").tag("auto")
                        Text("Deutsch").tag("de")
                        Text("English").tag("en")
                    }
                    Picker("Answer length", selection: $length) {
                        Text("Short").tag("short")
                        Text("Balanced").tag("balanced")
                        Text("Detailed").tag("detailed")
                    }
                    NavigationLink { CustomInstructionsView(text: $custom) } label: {
                        HStack {
                            Text("Custom instructions")
                            Spacer()
                            Text(custom.isEmpty ? "None" : "On").foregroundStyle(Theme.weak)
                        }
                    }
                } header: {
                    Text("Answers")
                }

                Section("Chat") {
                    Toggle("Show thinking", isOn: $showReasoning)
                    Toggle("Show tool steps", isOn: $showTools)
                    Toggle(isOn: $hidePaths) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Short file names")
                            Text("Shows report.pdf instead of the whole server path").font(.caption).foregroundStyle(Theme.weak)
                        }
                    }
                    Toggle("Vibrate when an answer is done", isOn: $haptics)
                }

                Section("Look") {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(Appearance.allCases) { a in Text(a.label).tag(a.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    Picker("Text size", selection: $textSize) {
                        ForEach(TextSize.allCases) { t in Text(t.label).tag(t.rawValue) }
                    }
                }

                Section("Server") {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(serverOK == nil ? Theme.weak : serverOK! ? Color.green : Theme.danger)
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.connection?.hostLabel ?? "")
                            Text(serverState).font(.caption).foregroundStyle(Theme.weak)
                        }
                        Spacer()
                        Button("Check") { Task { await check() } }
                            .buttonStyle(.borderless)
                    }
                    LabeledContent("Username", value: store.connection?.user ?? "")
                }

                Section {
                    Button("Sign out", role: .destructive) { confirmsSignOut = true }
                } footer: {
                    Text("Your chats stay on the server.")
                }

                Section {
                    LabeledContent("Version", value: version)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Sign out of this server?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) {
                    dismiss()
                    store.signOut()
                }
            }
            .task { await check() }
        }
        .tint(Theme.accent)
    }

    private func row(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .frame(width: 24)
                .foregroundStyle(Theme.text)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(Theme.weak)
            }
        }
    }

    private func check() async {
        guard let api = store.server else { return }
        serverOK = nil
        serverState = "Checking…"
        let start = Date()
        do {
            let v = try await api.health()
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            serverOK = true
            serverState = "Online" + (v.map { ", v\($0)" } ?? "") + ", \(ms) ms"
        } catch {
            serverOK = false
            serverState = error.localizedDescription
        }
    }
}

struct CustomInstructionsView: View {
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        Form {
            Section {
                TextEditor(text: $text)
                    .frame(minHeight: 200)
                    .focused($focused)
                    .onChange(of: text) { _, v in
                        if v.count > 1500 { text = String(v.prefix(1500)) }
                    }
            } footer: {
                Text("Local Code follows these in every chat. For example: I am learning Python, explain each step. Use TypeScript for web projects. \(text.count)/1500")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle("Custom instructions")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !text.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button("Clear") { text = "" }
                }
            }
        }
        .onAppear { focused = text.isEmpty }
    }
}

enum TextSize: String, CaseIterable, Identifiable {
    case small, medium, large, xlarge
    var id: String { rawValue }
    var label: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        case .xlarge: return "Extra large"
        }
    }
    var dynamic: DynamicTypeSize {
        switch self {
        case .small: return .medium
        case .medium: return .large
        case .large: return .xLarge
        case .xlarge: return .xxLarge
        }
    }
}
