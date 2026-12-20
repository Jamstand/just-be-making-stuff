import SwiftUI
import LocalAuthentication

/// The vault is always locked when the app opens or goes to the background.
@MainActor
final class AppLock: ObservableObject {
    @Published var locked = true
    @Published var faceIDEnabled: Bool {
        didSet { UserDefaults.standard.set(faceIDEnabled, forKey: "faceID") }
    }

    init() {
        faceIDEnabled = UserDefaults.standard.bool(forKey: "faceID")
    }

    var biometryName: String {
        let ctx = LAContext()
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch ctx.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        default: return "Biometrics"
        }
    }

    var biometricsAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    /// Biometrics only (no passcode fallback): typing goes through the vault password instead.
    func biometricUnlock() async -> Bool {
        guard faceIDEnabled else { return false }
        let ok = (try? await LAContext().evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Unlock Keepsake")) ?? false
        return ok
    }

    func setFaceID(_ on: Bool) async {
        if on {
            let ok = (try? await LAContext().evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Turn on \(biometryName)")) ?? false
            faceIDEnabled = ok
        } else {
            faceIDEnabled = false
        }
    }
}

struct LockView: View {
    @EnvironmentObject var lock: AppLock
    @EnvironmentObject var store: Store
    @State private var password = ""
    @State private var checking = false
    @State private var wrong = false
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 18) {
                Spacer()
                Image(systemName: "lock.fill").font(.system(size: 44)).foregroundStyle(.tint)
                Text("Keepsake").font(.title.bold())
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .focused($focused)
                    .submitLabel(.go)
                    .onSubmit { Task { await submit() } }
                    .padding(12)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 40)
                if wrong { Text("Wrong password").foregroundStyle(.red).font(.footnote) }
                Button {
                    Task { await submit() }
                } label: {
                    if checking { ProgressView() } else { Text("Unlock").bold().frame(maxWidth: 200) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(password.isEmpty || checking)
                if lock.faceIDEnabled {
                    Button {
                        Task { await biometric() }
                    } label: { Label("Use \(lock.biometryName)", systemImage: "faceid") }
                }
                Spacer(); Spacer()
            }
        }
        .task {
            if lock.faceIDEnabled { await biometric() } else { focused = true }
        }
    }

    private func biometric() async {
        if await lock.biometricUnlock() {
            await store.unlocked(as: .real)
            lock.locked = false
        } else {
            focused = true
        }
    }

    private func submit() async {
        checking = true
        defer { checking = false }
        let result = await store.verify(password: password)
        password = ""
        switch result {
        case .real, .decoy:
            wrong = false
            await store.unlocked(as: result == .real ? .real : .decoy)
            lock.locked = false
        case .wrong:
            wrong = true
            store.recordIntruder()
        }
    }
}

/// Covers the app in the app switcher so nobody sees your photos in the preview.
struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThickMaterial).ignoresSafeArea()
            Image(systemName: "lock.fill").font(.system(size: 44)).foregroundStyle(.secondary)
        }
    }
}
