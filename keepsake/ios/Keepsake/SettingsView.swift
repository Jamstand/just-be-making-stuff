import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var lock: AppLock
    @Environment(\.dismiss) private var dismiss
    @State private var confirmSignOut = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Account") {
                    LabeledContent("Email", value: store.savedEmail)
                    LabeledContent("Server", value: store.savedServer)
                    LabeledContent("Items", value: "\(store.index.items.count)")
                }
                Section {
                    Toggle("Lock with \(lock.biometryName)", isOn: Binding(
                        get: { lock.enabled },
                        set: { on in Task { await lock.setEnabled(on) } }))
                } footer: {
                    Text("Asks for \(lock.biometryName) (or your passcode) whenever you open the app.")
                }
                Section {
                    Text("Everything is encrypted on this phone before upload. If you delete the app, reinstall it and sign in with the same server, email and password to get everything back.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Button("Sign out", role: .destructive) { confirmSignOut = true }
                }
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Sign out? Your photos stay safe in your cloud.", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) { dismiss(); store.signOut() }
            }
        }
    }
}
