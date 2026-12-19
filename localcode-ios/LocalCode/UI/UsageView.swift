import SwiftUI

/// How much of the ChatGPT plan's limits is used, as OpenAI reports it for the signed-in account.
struct UsageView: View {
    @Environment(ChatStore.self) private var store
    @State private var loading = true
    @State private var error: String?
    @State private var plan: String?
    @State private var windows: [UsageWindow] = []
    @State private var credits: String?
    @State private var checked: Date?

    struct UsageWindow: Identifiable {
        let id: String
        let title: String
        let used: Double
        let resetsAt: Date?
    }

    var body: some View {
        Form {
            if loading && windows.isEmpty {
                Section { HStack { ProgressView(); Text("Asking OpenAI…").foregroundStyle(Theme.weak) } }
            } else if let error {
                Section {
                    Text(error).foregroundStyle(Theme.weak)
                    NavigationLink("AI accounts") { AccountsView() }
                }
            } else {
                if let plan {
                    Section { LabeledContent("Plan", value: plan) }
                }
                Section {
                    ForEach(windows) { w in windowRow(w) }
                } footer: {
                    if let checked {
                        Text("From OpenAI, checked \(checked.formatted(date: .omitted, time: .shortened)). Local Code 2 and 3 are free and do not count here.")
                    }
                }
                if let credits {
                    Section { LabeledContent("Credits", value: credits) }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle("ChatGPT usage")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(loading)
                    .accessibilityLabel("Check again")
            }
        }
        .refreshable { await load() }
        .task { await load() }
    }

    private func windowRow(_ w: UsageWindow) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(w.title).font(.headline)
                Spacer()
                Text("\(Int(w.used.rounded()))% used")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(w.used >= 90 ? Theme.danger : Theme.muted)
            }
            ProgressView(value: min(max(w.used, 0), 100), total: 100)
                .tint(w.used >= 90 ? Theme.danger : Theme.text)
            if let r = w.resetsAt {
                Text("Resets \(r.formatted(.relative(presentation: .named)))")
                    .font(.caption)
                    .foregroundStyle(Theme.weak)
            }
        }
        .padding(.vertical, 4)
    }

    private func load() async {
        guard let api = store.server else { return }
        loading = true
        defer { loading = false }
        do {
            let r = try await api.chatGPTUsage()
            if let e = r["error"] as? String {
                windows = []
                switch e {
                case "not-signed-in":
                    error = "Sign in with your ChatGPT Plus or Pro plan under AI accounts first. API keys have no plan limits to show."
                case "http-401", "http-403":
                    error = "OpenAI wants a fresh sign-in. Send one message with a ChatGPT model, then check again. If it stays, sign in again under AI accounts."
                case "network":
                    error = "Your server could not reach OpenAI right now. Try again in a moment."
                default:
                    error = "OpenAI did not share the limits right now (\(e)). Try again later."
                }
                return
            }
            error = nil
            plan = (r["plan_type"] as? String).map { $0.prefix(1).uppercased() + $0.dropFirst() }
            let rate = r["rate_limit"] as? [String: Any] ?? [:]
            var out: [UsageWindow] = []
            for key in ["primary_window", "secondary_window"] {
                guard let w = rate[key] as? [String: Any] else { continue }
                let used = (w["used_percent"] as? Double) ?? Double(w["used_percent"] as? Int ?? 0)
                let secs = (w["limit_window_seconds"] as? Double) ?? Double(w["limit_window_seconds"] as? Int ?? 0)
                var reset: Date?
                if let at = (w["reset_at"] as? Double) ?? (w["reset_at"] as? Int).map(Double.init) {
                    reset = Date(timeIntervalSince1970: at)
                } else if let after = (w["reset_after_seconds"] as? Double) ?? (w["reset_after_seconds"] as? Int).map(Double.init) {
                    reset = Date().addingTimeInterval(after)
                }
                out.append(UsageWindow(id: key, title: title(seconds: secs, fallback: key == "primary_window" ? "Short limit" : "Weekly limit"),
                                       used: used, resetsAt: reset))
            }
            windows = out
            if out.isEmpty { error = "OpenAI sent no limits for this plan." }
            if let c = r["credits"] as? [String: Any] {
                if c["unlimited"] as? Bool == true { credits = "Unlimited" }
                else if let b = c["balance"] { credits = "\(b)" }
                else { credits = nil }
            }
            checked = Date()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func title(seconds: Double, fallback: String) -> String {
        guard seconds > 0 else { return fallback }
        let hours = seconds / 3600
        if hours >= 24 * 6 { return "Weekly limit" }
        if hours >= 24 { return "\(Int((hours / 24).rounded()))-day limit" }
        return "\(Int(hours.rounded()))-hour limit"
    }
}
