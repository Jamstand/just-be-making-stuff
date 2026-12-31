import AuthenticationServices
import SwiftUI

struct ConnectCard: View {
    var model: AppModel
    var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
            ConnectButtons(model: model)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.card, in: .rect(cornerRadius: 18))
    }

    private var title: String {
        switch problem {
        case "reconnect": "Connect Spotify again"
        case "not_allowed": "Spotify won't let you in yet"
        default: "Share what you're playing"
        }
    }

    private var detail: String {
        switch problem {
        case "reconnect": "Spotify signed you out, so your group can't see your songs."
        case "not_allowed": "Ask the person who runs Overheard to add your Spotify email, then connect again."
        default: "Everyone in your group will see the song you're playing, or the last one from the past day. You can pause or stop at any time."
        }
    }
}

struct ConnectButtons: View {
    var model: AppModel
    @Environment(\.webAuthenticationSession) private var web
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("Share from Spotify") {
                run {
                    await model.connectSpotify { url in
                        do {
                            return try await web.authenticate(using: url, callbackURLScheme: "overheard")
                        } catch ASWebAuthenticationSessionError.canceledLogin {
                            throw CancellationError()
                        }
                    }
                }
            }
            Button("Share from Apple Music") { run { await model.connectApple() } }
            Text("Apple Music only updates while Overheard is open.").font(.caption).foregroundStyle(.secondary)
        }
        .buttonStyle(.bordered)
        .disabled(busy)
    }

    private func run(_ work: @escaping () async -> Void) {
        busy = true
        Task { await work(); busy = false }
    }
}

struct SettingsView: View {
    var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmLeave = false

    var body: some View {
        NavigationStack {
            Form {
                if let me = model.me {
                    Section("Sharing") {
                        Toggle("Pause sharing", isOn: Binding(
                            get: { me.paused }, set: { on in Task { await model.setPaused(on) } }))
                        if let source = me.source {
                            LabeledContent("Sharing from", value: source.name)
                            Button("Disconnect \(source.name)") { Task { await model.disconnect() } }
                        } else {
                            ConnectButtons(model: model)
                        }
                    }
                }
                if let code = model.feed?.code {
                    Section("Invite code") {
                        Text(code).monospaced().textSelection(.enabled)
                        ShareLink("Share code", item: "Join my group on Overheard. The code is \(code).")
                    }
                }
                Section("Widgets") {
                    Text(SharedStore.widgetsCanRead
                        ? "Touch and hold your Home Screen or Lock Screen to add an Overheard widget. iOS decides how often it updates, so it can be several minutes behind."
                        : "Widgets can't show your group because of the way this app was installed. Everything else works.")
                        .font(.footnote)
                }
                Section {
                    Button("Leave group and delete my data", role: .destructive) { confirmLeave = true }
                }
            }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .confirmationDialog("Leave the group?", isPresented: $confirmLeave, titleVisibility: .visible) {
                Button("Leave and delete my data", role: .destructive) { Task { await model.leave(); if model.session == nil { dismiss() } } }
            } message: {
                Text("Your sign-in and last song are deleted from the server. You'll need the code to come back.")
            }
        }
    }
}
