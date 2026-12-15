import SwiftUI

@main
struct KeepsakeApp: App {
    @StateObject private var store = Store()
    @StateObject private var lock = AppLock()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ZStack {
                if store.signedIn {
                    LibraryView()
                } else {
                    LoginView()
                }
                if lock.enabled && lock.locked && store.signedIn {
                    LockView().transition(.opacity)
                }
            }
            .environmentObject(store)
            .environmentObject(lock)
            .onChange(of: scenePhase) { phase in
                if phase == .background { lock.lockIfEnabled() }
            }
        }
    }
}
