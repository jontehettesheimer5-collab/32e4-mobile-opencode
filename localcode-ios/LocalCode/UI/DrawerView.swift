import SwiftUI

/// The chat list: titles only, newest first, nothing else in the way.
struct DrawerView: View {
    @Environment(ChatStore.self) private var store
    let onSelect: (ChatSession) -> Void
    let onNewChat: () -> Void
    let onSettings: () -> Void
    @State private var query = ""
    @State private var pendingDelete: ChatSession?
    @State private var renaming: ChatSession?
    @State private var newTitle = ""

    private var shown: [ChatSession] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return store.sessions }
        return store.sessions.filter { $0.displayTitle.lowercased().contains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                FoldedL(size: 26)
                Text("Local Code")
                    .font(.system(size: 26, weight: .semibold, design: .serif))
                    .foregroundStyle(Theme.text)
            }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 12)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Theme.weak)
                TextField("Search chats", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(Theme.text)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.weak)
                    }
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(Theme.raised2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.bottom, 10)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if !shown.isEmpty {
                        Text("Recents")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Theme.weak)
                            .padding(.horizontal, 12)
                            .padding(.top, 8)
                            .padding(.bottom, 4)
                    }
                    ForEach(shown) { s in
                        row(s)
                    }
                    if shown.isEmpty {
                        Text(query.isEmpty ? "No chats yet" : "No chats match")
                            .font(.subheadline)
                            .foregroundStyle(Theme.weak)
                            .padding(12)
                    }
                }
                .padding(.horizontal, 8)
            }
            .refreshable { await store.loadSessions() }

            HStack {
                Button(action: onSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 19))
                        .foregroundStyle(Theme.muted)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Settings")
                Spacer()
                Button(action: onNewChat) {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                        Text("New chat")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .background(Theme.accent, in: Capsule())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(Theme.bg.ignoresSafeArea())
        .alert("Rename chat", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Title", text: $newTitle)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Save") {
                if let s = renaming { Task { await store.rename(s, to: newTitle) } }
                renaming = nil
            }
        }
        .confirmationDialog(
            "Delete this chat?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { s in
            Button("Delete", role: .destructive) { Task { await store.delete(s) } }
        } message: { s in
            Text(s.displayTitle)
        }
    }

    private func row(_ s: ChatSession) -> some View {
        let on = store.current?.id == s.id
        return Button { onSelect(s) } label: {
            HStack(spacing: 8) {
                Text(s.displayTitle)
                    .font(.body)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if store.busyIDs.contains(s.id) {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(on ? Theme.raised2 : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { newTitle = s.displayTitle; renaming = s } label: {
                Label("Rename", systemImage: "pencil")
            }
            Button(role: .destructive) { pendingDelete = s } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }
}
