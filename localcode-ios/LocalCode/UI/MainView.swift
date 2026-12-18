import SwiftUI

/// The chat with a side drawer for the chat list, like the Claude app.
struct MainView: View {
    @Environment(ChatStore.self) private var store
    @State private var drawerOpen = false
    @State private var dragOffset: CGFloat = 0
    @State private var showsSettings = false

    var body: some View {
        GeometryReader { geo in
            let width = min(geo.size.width * 0.84, 360)
            let shift = drawerOpen ? width + min(dragOffset, 0) : max(dragOffset, 0)

            ZStack(alignment: .leading) {
                DrawerView(
                    onSelect: { s in store.open(s); close() },
                    onNewChat: { store.newChat(); close() },
                    onSettings: { showsSettings = true }
                )
                .frame(width: width)
                .offset(x: shift - width)

                ChatView(onMenu: { withAnimation(.snappy(duration: 0.28)) { drawerOpen = true } })
                    .frame(width: geo.size.width)
                    .overlay {
                        if shift > 0 {
                            Color.black.opacity(0.28 * Double(shift / width))
                                .ignoresSafeArea()
                                .onTapGesture { close() }
                        }
                    }
                    .offset(x: shift)
            }
            .gesture(
                DragGesture(minimumDistance: 18)
                    .onChanged { v in
                        guard abs(v.translation.width) > abs(v.translation.height) else { return }
                        if drawerOpen || v.startLocation.x < 40 {
                            dragOffset = min(max(v.translation.width, -width), width)
                        }
                    }
                    .onEnded { v in
                        let moved = v.predictedEndTranslation.width
                        withAnimation(.snappy(duration: 0.28)) {
                            if drawerOpen { drawerOpen = moved > -width / 3 } else if v.startLocation.x < 40 { drawerOpen = moved > width / 3 }
                            dragOffset = 0
                        }
                    }
            )
        }
        .background(Theme.bg.ignoresSafeArea())
        .sheet(isPresented: $showsSettings) { SettingsView() }
        .alert("Something went wrong", isPresented: Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "")
        }
    }

    private func close() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        withAnimation(.snappy(duration: 0.28)) { drawerOpen = false }
    }
}
