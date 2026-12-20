import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var lock: AppLock
    @Environment(\.dismiss) private var dismiss
    @State private var confirmSignOut = false
    @State private var showDecoy = false
    @State private var showPin = false
    @State private var checking = false
    @State private var upToDate = false
    @State private var copied = false
    @EnvironmentObject var updater: Updater
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            Form {
                Section("Account") {
                    LabeledContent("Email", value: store.savedEmail)
                    LabeledContent("Items", value: "\(store.index.items.count)")
                }

                if lock.biometricsAvailable {
                    Section {
                        Toggle("Unlock with \(lock.biometryName)", isOn: Binding(
                            get: { lock.faceIDEnabled },
                            set: { on in Task { await lock.setFaceID(on) } }))
                    } footer: {
                        Text("Keepsake locks the moment you leave it. \(lock.biometryName) always opens the real vault.")
                    }
                }

                // Vault settings are never shown inside the decoy vault.
                if store.mode == .real {
                    Section {
                        Button(store.hasDecoy ? "Change decoy password" : "Set decoy password") { showDecoy = true }
                        if store.hasDecoy {
                            Button("Remove decoy password", role: .destructive) { store.removeDecoy() }
                        }
                    } header: { Text("Decoy vault") } footer: {
                        Text("Typing the decoy password on the lock screen opens a separate, harmless vault. Add some ordinary photos to it so it looks real.")
                    }

                    Section {
                        Button(store.hasHiddenPin ? "Change hidden-albums PIN" : "Set hidden-albums PIN") { showPin = true }
                    } header: { Text("Hidden albums") } footer: {
                        Text("Hide an album from its ⋯ menu. To show hidden albums, long-press the “Albums” heading for a second and enter the PIN. They hide again when the app locks.")
                    }

                    Section {
                        Toggle("Photograph wrong guesses", isOn: Binding(
                            get: { store.intruderPhotos },
                            set: { on in
                                Task {
                                    if on { store.intruderPhotos = await IntruderCam.requestAccess() } else { store.intruderPhotos = false }
                                }
                            }))
                    } header: { Text("Intruder photos") } footer: {
                        Text("A wrong password on the lock screen silently takes a front-camera photo and saves it to the “Intruders” album. iOS still shows its green camera dot.")
                    }
                }

                Section {
                    LabeledContent("Version", value: "\(Updater.currentVersion) (\(Updater.currentBuild))")
                    if let a = updater.available {
                        Button("Download update \(a.version)") { if let u = URL(string: a.url) { openURL(u) } }
                    } else {
                        Button(checking ? "Checking…" : "Check for updates") {
                            checking = true
                            Task { await updater.check(server: store.savedServer); checking = false
                                if updater.available == nil && !updater.lastCheckFailed { upToDate = true } }
                        }
                        if upToDate { Text("You're up to date").foregroundStyle(.secondary) }
                    }
                    Button("Copy FlareStore source URL") {
                        UIPasteboard.general.string = Updater.sourceURL(server: store.savedServer)
                        copied = true
                    }
                    if copied { Text("Copied. In FlareStore, add it as a source/repo.").font(.footnote).foregroundStyle(.secondary) }
                } header: { Text("Updates") }

                Section {
                    Text("Everything is encrypted on this phone before upload. If you delete the app, reinstall it and sign in to get everything back.")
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
            .sheet(isPresented: $showDecoy) { DecoySheet() }
            .sheet(isPresented: $showPin) { PinSheet() }
        }
    }
}

private struct DecoySheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var pw = ""
    @State private var confirm = ""
    @State private var error: String?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                SecureField("Decoy password", text: $pw)
                SecureField("Confirm", text: $confirm)
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Decoy password")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard pw == confirm else { error = "Passwords don't match"; return }
                        saving = true
                        Task {
                            error = await store.setDecoyPassword(pw)
                            saving = false
                            if error == nil { dismiss() }
                        }
                    }
                    .disabled(pw.isEmpty || saving)
                }
            }
        }
    }
}

private struct PinSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""
    @State private var confirm = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                SecureField("PIN (4+ digits)", text: $pin).keyboardType(.numberPad)
                SecureField("Confirm PIN", text: $confirm).keyboardType(.numberPad)
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Hidden-albums PIN")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard pin.count >= 4 else { error = "Use at least 4 digits"; return }
                        guard pin == confirm else { error = "PINs don't match"; return }
                        store.setHiddenPin(pin)
                        dismiss()
                    }
                }
            }
        }
    }
}
