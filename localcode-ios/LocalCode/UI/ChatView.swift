import SwiftUI

struct ChatView: View {
    @Environment(ChatStore.self) private var store
    let onMenu: () -> Void
    @State private var showsModels = false

    private var title: String { store.current?.displayTitle ?? "" }

    var body: some View {
        VStack(spacing: 0) {
            header
            if store.current == nil && store.pendingText == nil {
                EmptyChat()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { hideKeyboard() }
            } else {
                messageList
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Composer(onModels: { showsModels = true })
        }
        .background(Theme.bg.ignoresSafeArea())
        .sheet(isPresented: $showsModels) {
            ModelSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Theme.bg)
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Button(action: onMenu) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Chats")
            Spacer()
            Text(title)
                .font(.headline)
                .lineLimit(1)
                .foregroundStyle(Theme.text)
            Spacer()
            Button { store.newChat() } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 18, weight: .medium))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("New chat")
            .opacity(store.current == nil ? 0.35 : 1)
            .disabled(store.current == nil)
        }
        .foregroundStyle(Theme.text)
        .padding(.horizontal, 6)
        .frame(height: 50)
    }

    /// Changes whenever new content arrives, so the list can follow along.
    private var followToken: Int {
        var h = Hasher()
        h.combine(store.messages.count)
        if let last = store.messages.last {
            h.combine(last.parts.count)
            for p in last.parts {
                h.combine(p.text?.count ?? 0)
                h.combine(p.state?.status)
            }
        }
        h.combine(store.pendingText)
        h.combine(store.permissions.count)
        h.combine(store.isBusy)
        return h.finalize()
    }

    private var working: Bool { store.isBusy || store.pendingText != nil }

    /// What the live line says: the step running right now, or nil for the rotating thinking words.
    private var liveStatus: String? {
        guard let last = store.messages.last, !last.isUser else { return nil }
        if let tool = last.parts.last(where: { $0.type == "tool" && ["running", "pending"].contains($0.state?.status ?? "") }) {
            return ToolRow.label(tool, running: true)
        }
        switch last.parts.last?.type {
        case "text": return "Writing…"
        case "reasoning": return nil
        default: return nil
        }
    }

    /// When the current turn started, for the timer next to the status.
    private var turnStart: Date {
        if let sent = store.sentAt { return sent }
        if let u = store.messages.last(where: \.isUser), u.created > 0 { return Date(timeIntervalSince1970: u.created / 1000) }
        return .now
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    if store.loadingChat && store.messages.isEmpty {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                    }
                    ForEach(store.messages) { m in
                        if m.isUser {
                            UserBubble(
                                text: m.parts.filter { $0.type == "text" && !$0.synthetic }.compactMap(\.text).joined(separator: "\n"),
                                images: m.parts.filter { $0.type == "file" && ($0.mime ?? "").hasPrefix("image/") }.compactMap(\.url)
                            )
                        } else {
                            AssistantMessage(message: m)
                        }
                    }
                    if let p = store.pendingText, !p.isEmpty {
                        UserBubble(text: p)
                    }
                    if working {
                        StatusRow(status: liveStatus, since: turnStart)
                    } else if store.messages.last.map({ !$0.isUser }) == true {
                        // A finished reply ends with the mark, like the Claude app.
                        FoldedL(size: 24)
                            .padding(.top, -8)
                    }
                    ForEach(store.permissions) { req in
                        PermissionCard(request: req) { allow in
                            Task { await store.answer(req, allow: allow) }
                        }
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 16)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await store.refresh() }
            .onChange(of: followToken) { _, _ in
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            .onChange(of: store.current?.id) { _, _ in
                Task {
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
        }
    }
}

struct EmptyChat: View {
    @Environment(ChatStore.self) private var store

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        switch h {
        case 5..<12: return "Good morning"
        case 12..<18: return "Good afternoon"
        default: return "Good evening"
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            FoldedL(size: 64)
            Text(greeting)
                .font(.system(size: 30, weight: .regular, design: .serif))
                .foregroundStyle(Theme.text)
            Text(store.chatMode ? "Ask anything." : "What should we build today?")
                .font(.body)
                .foregroundStyle(Theme.weak)
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 24)
    }
}

func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}
