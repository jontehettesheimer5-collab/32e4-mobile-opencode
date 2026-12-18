import SwiftUI

@main
struct LocalCodeApp: App {
    @State private var store = ChatStore()
    @AppStorage("lc.appearance") private var appearance = Appearance.system.rawValue
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                if store.connection == nil {
                    LoginView()
                } else {
                    MainView()
                }
            }
            .environment(store)
            .tint(Theme.accent)
            .preferredColorScheme(Appearance(rawValue: appearance)?.scheme)
            .task { await store.start() }
            .onChange(of: scenePhase) { _, phase in
                // Live events only run while the app is in front; coming back catches up.
                switch phase {
                case .active: if !store.isLive { Task { await store.start() } }
                case .background: store.stop()
                default: break
                }
            }
        }
    }
}
