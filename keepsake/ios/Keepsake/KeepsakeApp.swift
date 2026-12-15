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
                    if lock.locked {
                        LockView()
                    } else {
                        LibraryView()
                    }
                } else {
                    LoginView()
                }
                if scenePhase != .active {
                    PrivacyCover()
                }
            }
            .environmentObject(store)
            .environmentObject(lock)
            .onChange(of: scenePhase) { phase in
                if phase == .background {
                    lock.locked = true
                    store.didLock()
                }
            }
            .onChange(of: store.signedIn) { signedIn in
                // Freshly signed in with the password: open straight away.
                if signedIn { lock.locked = false }
            }
        }
    }
}
