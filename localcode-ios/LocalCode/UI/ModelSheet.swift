import SwiftUI

/// Model, mode and effort in one sheet, like the Claude app: the best models on top, the rest one tap away.
struct ModelSheet: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private enum Page: Hashable { case more, effort, accounts }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if store.models.isEmpty {
                        HStack { Spacer(); ProgressView(); Spacer() }.padding(.vertical, 30)
                    } else {
                        VStack(spacing: 0) {
                            let featured = ModelCatalog.featured(store.models, selected: store.selectedModel)
                            ForEach(Array(featured.enumerated()), id: \.element.id) { i, m in
                                if i > 0 { Divider().overlay(Theme.line).padding(.leading, 16) }
                                ModelRow(model: m, selected: m.key == store.selectedModel?.key) {
                                    store.selectedKey = m.key
                                    dismiss()
                                }
                            }
                        }
                        .card()
                    }

                    VStack(spacing: 0) {
                        if store.hasChatAgent {
                            HStack {
                                Text("Mode").foregroundStyle(Theme.text)
                                Spacer()
                                Picker("Mode", selection: Binding(get: { store.chatMode }, set: { store.chatMode = $0 })) {
                                    Text("Code").tag(false)
                                    Text("Chat").tag(true)
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 160)
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 52)
                            Divider().overlay(Theme.line).padding(.leading, 16)
                        }
                        if store.selectedModel?.hasEffort == true {
                            NavigationLink(value: Page.effort) {
                                SheetLinkRow(title: "Effort", value: Effort.named(store.effort).name)
                            }
                            Divider().overlay(Theme.line).padding(.leading, 16)
                        }
                        NavigationLink(value: Page.more) {
                            SheetLinkRow(title: "More models", value: nil)
                        }
                    }
                    .card()

                    if store.connectedProviders.isDisjoint(with: Accounts.all.map(\.id)) {
                        NavigationLink(value: Page.accounts) {
                            SheetLinkRow(title: "Use your ChatGPT or Claude account", value: nil)
                        }
                        .card()
                    }
                }
                .padding(16)
            }
            .background(Theme.bg)
            .navigationTitle("Model")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .more: MoreModelsView(onPick: { dismiss() })
                case .effort: EffortView()
                case .accounts: AccountsView()
                }
            }
        }
        .tint(Theme.accent)
    }
}

struct ModelRow: View {
    let model: ModelOption
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.name)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Theme.text)
                    Text(model.detail)
                        .font(.footnote)
                        .foregroundStyle(Theme.weak)
                }
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.text)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SheetLinkRow: View {
    let title: String
    let value: String?

    var body: some View {
        HStack {
            Text(title).foregroundStyle(Theme.text)
            Spacer()
            if let value { Text(value).foregroundStyle(Theme.weak) }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.weak)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

struct MoreModelsView: View {
    @Environment(ChatStore.self) private var store
    let onPick: () -> Void
    @State private var query = ""

    private var groups: [(String, [ModelOption])] {
        let featured = Set(ModelCatalog.featured(store.models, selected: nil).map(\.key))
        let q = query.lowercased()
        var order: [String] = []
        var byGroup: [String: [ModelOption]] = [:]
        for m in store.models where !featured.contains(m.key) || !q.isEmpty {
            if !q.isEmpty && !(m.name + " " + m.modelID + " " + m.group).lowercased().contains(q) { continue }
            if byGroup[m.group] == nil { order.append(m.group) }
            byGroup[m.group, default: []].append(m)
        }
        return order.map { ($0, byGroup[$0] ?? []) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.weak)
                    TextField("Search models", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(Theme.raised2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.bottom, 8)

                ForEach(groups, id: \.0) { name, list in
                    Text(name)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.weak)
                        .padding(.leading, 4)
                        .padding(.top, 6)
                    VStack(spacing: 0) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, m in
                            if i > 0 { Divider().overlay(Theme.line).padding(.leading, 16) }
                            ModelRow(model: m, selected: m.key == store.selectedModel?.key) {
                                store.selectedKey = m.key
                                onPick()
                            }
                        }
                    }
                    .card()
                }
                if groups.isEmpty {
                    Text(query.isEmpty ? "No other models" : "No models match")
                        .font(.subheadline)
                        .foregroundStyle(Theme.weak)
                        .padding(.top, 20)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(16)
        }
        .background(Theme.bg)
        .navigationTitle("More models")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct EffortView: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(Effort.all.enumerated()), id: \.element.id) { i, e in
                    if i > 0 { Divider().overlay(Theme.line).padding(.leading, 16) }
                    Button {
                        store.effort = e.id
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.name).font(.body.weight(.medium)).foregroundStyle(Theme.text)
                                Text(e.detail).font(.footnote).foregroundStyle(Theme.weak)
                            }
                            Spacer()
                            if e.id == store.effort {
                                Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .card()
            .padding(16)
        }
        .background(Theme.bg)
        .navigationTitle("Effort")
        .navigationBarTitleDisplayMode(.inline)
    }
}
