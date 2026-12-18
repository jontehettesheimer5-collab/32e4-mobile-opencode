import SwiftUI

struct LoginView: View {
    @Environment(ChatStore.self) private var store
    @State private var url = Connection.defaultURL
    @State private var user = Connection.defaultUser
    @State private var pass = ""
    @State private var showsAdvanced = false
    @State private var working = false
    @State private var waking = false
    @State private var error: String?
    @FocusState private var focus: Field?

    private enum Field { case url, user, pass }

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 14) {
                    PlanetMark(size: 76)
                    Text("Local Code")
                        .font(.system(size: 30, weight: .semibold, design: .serif))
                        .foregroundStyle(Theme.text)
                    Text("Sign in to your server to start chatting.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.weak)
                }
                .padding(.top, 64)

                VStack(spacing: 12) {
                    field("Password", text: $pass, secure: true)
                        .focused($focus, equals: .pass)
                        .submitLabel(.go)
                        .onSubmit(signIn)

                    if showsAdvanced {
                        field("Server address", text: $url)
                            .focused($focus, equals: .url)
                            .keyboardType(.URL)
                        field("Username", text: $user)
                            .focused($focus, equals: .user)
                    }

                    if let error {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(Theme.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if waking {
                        Text("Waking up the server, this can take a few seconds…")
                            .font(.footnote)
                            .foregroundStyle(Theme.weak)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    Button(action: signIn) {
                        HStack {
                            if working { ProgressView().tint(Theme.onAccent) }
                            Text(working ? "Signing in" : "Sign in")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(Theme.onAccent)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .disabled(working || pass.isEmpty)
                    .opacity(pass.isEmpty ? 0.5 : 1)

                    Button(showsAdvanced ? "Hide server settings" : "Server settings") {
                        withAnimation(.snappy) { showsAdvanced.toggle() }
                    }
                    .font(.footnote)
                    .foregroundStyle(Theme.weak)
                    .padding(.top, 4)
                }
                .frame(maxWidth: 420)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.bg.ignoresSafeArea())
        .onAppear { focus = .pass }
    }

    private func field(_ title: String, text: Binding<String>, secure: Bool = false) -> some View {
        Group {
            if secure {
                SecureField(title, text: text)
                    .textContentType(.password)
            } else {
                TextField(title, text: text)
            }
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .padding(.horizontal, 16)
        .frame(height: 50)
        .foregroundStyle(Theme.text)
        .card(radius: 14)
    }

    private func signIn() {
        guard !pass.isEmpty, !working else { return }
        working = true
        error = nil
        waking = false
        let c = Connection(url: url, user: user.isEmpty ? Connection.defaultUser : user, pass: pass)
        Task {
            let note = Task {
                try await Task.sleep(nanoseconds: 3_000_000_000)
                waking = true
            }
            defer {
                note.cancel()
                working = false
                waking = false
            }
            do {
                try await store.signIn(c)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
