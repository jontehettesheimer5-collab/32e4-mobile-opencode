import Charts
import SwiftUI

/// Usage counted from the user's own chats on their server, like the website's Stats.
struct StatsView: View {
    @Environment(ChatStore.self) private var store
    @State private var stats: Stats?
    @State private var error: String?

    struct Stats {
        var chats = 0, answers = 0, tokens = 0, steps = 0, added = 0, removed = 0
        var cost = 0.0
        var avgSeconds = 0.0
        var perDay: [Day] = []
        var models: [Count] = []
        var tools: [Count] = []
        var code = 0, chat = 0
        var counted = 0
    }

    struct Day: Identifiable { let id: Date; let n: Int }
    struct Count: Identifiable { let id: String; let n: Int }

    var body: some View {
        ScrollView {
            if let stats {
                content(stats)
            } else if let error {
                Text(error).foregroundStyle(Theme.danger).padding()
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Counting your chats…").foregroundStyle(Theme.weak)
                }
                .padding(.top, 60)
            }
        }
        .background(Theme.bg)
        .navigationTitle("Stats")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func content(_ s: Stats) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                kpi("\(s.chats)", "Chats")
                kpi("\(s.answers)", "Answers")
                kpi(short(s.tokens), "Tokens")
                kpi(duration(s.avgSeconds), "Avg answer time")
                kpi("+\(short(s.added))", "Lines added")
                kpi("−\(short(s.removed))", "Lines removed")
                kpi("\(s.steps)", "Tool steps")
                kpi(String(format: "$%.2f", s.cost), "Cost")
            }

            section("Answers per day, last 14 days")
            Chart(s.perDay) { day in
                BarMark(x: .value("Day", day.id, unit: .day), y: .value("Answers", day.n))
                    .foregroundStyle(Theme.text)
                    .cornerRadius(3)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 2)) { _ in
                    AxisValueLabel(format: .dateTime.day())
                }
            }
            .frame(height: 160)
            .padding(14)
            .card()

            section("Code and Chat mode")
            let total = max(1, s.code + s.chat)
            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { g in
                    HStack(spacing: 2) {
                        Rectangle().fill(Theme.text).frame(width: g.size.width * CGFloat(s.code) / CGFloat(total))
                        Rectangle().fill(Theme.weak.opacity(0.5))
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 10)
                Text("Code \(s.code) (\(s.code * 100 / total)%)   Chat \(s.chat) (\(s.chat * 100 / total)%)")
                    .font(.caption)
                    .foregroundStyle(Theme.weak)
            }
            .padding(14)
            .card()

            if !s.models.isEmpty {
                section("Answers by model")
                bars(s.models)
            }
            if !s.tools.isEmpty {
                section("Most used tools")
                bars(s.tools)
            }
            Text("Counted from your last \(s.counted) chats on this server. The free models cost $0.")
                .font(.caption)
                .foregroundStyle(Theme.weak)
        }
        .padding(16)
    }

    private func kpi(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.title2.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(Theme.weak)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .card()
    }

    private func section(_ t: String) -> some View {
        Text(t).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).padding(.top, 4)
    }

    private func bars(_ list: [Count]) -> some View {
        let top = max(1, list.first?.n ?? 1)
        return VStack(spacing: 10) {
            ForEach(list) { item in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(item.id).font(.subheadline).foregroundStyle(Theme.text).lineLimit(1)
                        Spacer()
                        Text("\(item.n)").font(.subheadline.monospacedDigit()).foregroundStyle(Theme.weak)
                    }
                    GeometryReader { g in
                        Capsule().fill(Theme.raised2)
                            .overlay(alignment: .leading) {
                                Capsule().fill(Theme.text).frame(width: max(4, g.size.width * CGFloat(item.n) / CGFloat(top)))
                            }
                    }
                    .frame(height: 6)
                }
            }
        }
        .padding(14)
        .card()
    }

    private func short(_ n: Int) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1e6) : n >= 1000 ? String(format: "%.1fk", Double(n) / 1e3) : "\(n)"
    }

    private func duration(_ s: Double) -> String {
        s >= 60 ? "\(Int(s) / 60)m \(Int(s) % 60)s" : String(format: "%.0fs", s)
    }

    private func load() async {
        guard let api = store.server else { return }
        do {
            let list = Array(try await api.sessions().prefix(80))
            var results: [(ChatSession, [ChatMessage])] = []
            // Six at a time, so the server is not flooded.
            for start in stride(from: 0, to: list.count, by: 6) {
                let batch = list[start..<min(start + 6, list.count)]
                await withTaskGroup(of: (ChatSession, [ChatMessage])?.self) { group in
                    for s in batch {
                        group.addTask { (try? await api.messages(s.id)).map { (s, $0) } }
                    }
                    for await r in group { if let r { results.append(r) } }
                }
            }
            stats = compute(results, counted: list.count)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func compute(_ res: [(ChatSession, [ChatMessage])], counted: Int) -> Stats {
        var s = Stats()
        s.counted = counted
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var days = [Int](repeating: 0, count: 14)
        var models: [String: Int] = [:], tools: [String: Int] = [:]
        var rt = 0.0, rtn = 0
        for (session, msgs) in res {
            s.added += session.additions
            s.removed += session.deletions
            var n = 0
            for m in msgs where !m.isUser {
                n += 1
                s.answers += 1
                s.tokens += m.tokens
                s.cost += m.cost
                if let done = m.completed, m.created > 0 { rt += (done - m.created) / 1000; rtn += 1 }
                let d = cal.dateComponents([.day], from: cal.startOfDay(for: Date(timeIntervalSince1970: m.created / 1000)), to: today).day ?? 99
                if (0..<14).contains(d) { days[13 - d] += 1 }
                if m.agent == "chat" { s.chat += 1 } else { s.code += 1 }
                models[modelName(m), default: 0] += 1
                for p in m.parts where p.type == "tool" {
                    tools[p.tool ?? "tool", default: 0] += 1
                    s.steps += 1
                }
            }
            if n > 0 { s.chats += 1 }
        }
        s.avgSeconds = rtn > 0 ? rt / Double(rtn) : 0
        s.perDay = (0..<14).map { i in Day(id: cal.date(byAdding: .day, value: i - 13, to: today) ?? today, n: days[i]) }
        s.models = models.sorted { $0.value > $1.value }.map { Count(id: $0.key, n: $0.value) }
        s.tools = tools.sorted { $0.value > $1.value }.prefix(6).map { Count(id: $0.key, n: $0.value) }
        return s
    }

    private func modelName(_ m: ChatMessage) -> String {
        if let known = store.models.first(where: { $0.providerID == m.providerID && $0.modelID == m.modelID }) { return known.name }
        if m.providerID == "lc2" { return "Local Code 2" }
        if m.providerID == ModelCatalog.engineID { return "Local Code 3" }
        return m.modelID ?? "Unknown"
    }
}
