import SwiftUI
import LocalAuthentication

@MainActor
final class AppLock: ObservableObject {
    @Published var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: "lockEnabled") }
    }
    @Published var locked: Bool

    init() {
        let on = UserDefaults.standard.bool(forKey: "lockEnabled")
        enabled = on
        locked = on
    }

    var biometryName: String {
        let ctx = LAContext()
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch ctx.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        default: return "Passcode"
        }
    }

    func lockIfEnabled() { if enabled { locked = true } }

    /// Face ID / Touch ID, falling back to the device passcode.
    func unlock() async -> Bool {
        let ctx = LAContext()
        do {
            let ok = try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock Keepsake")
            if ok { locked = false }
            return ok
        } catch {
            return false
        }
    }

    /// Asks for authentication before turning the lock on, so you can't lock yourself out.
    func setEnabled(_ on: Bool) async {
        if on {
            let ctx = LAContext()
            if (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Turn on app lock")) == true {
                enabled = true
                locked = false
            }
        } else {
            enabled = false
            locked = false
        }
    }
}

struct LockView: View {
    @EnvironmentObject var lock: AppLock

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 20) {
                Image(systemName: "lock.fill").font(.system(size: 48)).foregroundStyle(.tint)
                Text("Keepsake is locked").font(.title2.bold())
                Button("Unlock with \(lock.biometryName)") { Task { await lock.unlock() } }
                    .buttonStyle(.borderedProminent)
            }
        }
        .task { await lock.unlock() }
    }
}
