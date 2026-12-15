import SwiftUI

struct LoginView: View {
    @EnvironmentObject var store: Store
    @State private var server = ""
    @State private var email = ""
    @State private var password = ""
    @State private var confirm = ""
    @State private var invite = ""
    @State private var creating = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: "photo.stack.fill").font(.system(size: 44)).foregroundStyle(.tint)
                        Text("Keepsake").font(.largeTitle.bold())
                        Text("Your photos and videos, encrypted and stored in your own cloud. Reinstall anytime and sign in to get them back.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
                }
                .listRowBackground(Color.clear)

                Section("Server") {
                    TextField("https://keepsake.you.workers.dev", text: $server)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                }

                Section("Account") {
                    Picker("", selection: $creating) {
                        Text("Sign in").tag(false)
                        Text("Create account").tag(true)
                    }
                    .pickerStyle(.segmented)
                    TextField("Email", text: $email)
                        .keyboardType(.emailAddress).textContentType(.username)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Password", text: $password).textContentType(creating ? .newPassword : .password)
                    if creating {
                        SecureField("Confirm password", text: $confirm).textContentType(.newPassword)
                        SecureField("Invite code (from your server setup)", text: $invite)
                    }
                }

                if creating {
                    Section {
                        Label("Your password is also your encryption key. If you forget it, nobody can recover your photos, so write it down somewhere safe.", systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                }

                if let err = store.errorMessage {
                    Section { Text(err).foregroundStyle(.red) }
                }

                Section {
                    Button {
                        Task { await submit() }
                    } label: {
                        HStack {
                            Spacer()
                            if let s = store.status { ProgressView(); Text(s) } else { Text(creating ? "Create account" : "Sign in").bold() }
                            Spacer()
                        }
                    }
                    .disabled(store.status != nil || server.isEmpty || email.isEmpty || password.isEmpty)
                }
            }
            .onAppear {
                if server.isEmpty { server = store.savedServer }
                if email.isEmpty { email = store.savedEmail }
            }
        }
    }

    private func submit() async {
        if creating {
            guard password == confirm else { store.errorMessage = "Passwords don't match"; return }
            guard password.count >= 8 else { store.errorMessage = "Use at least 8 characters"; return }
            guard !invite.isEmpty else { store.errorMessage = "Enter the invite code"; return }
        }
        await store.signIn(server: server, email: email, password: password, invite: creating ? invite : nil)
        if store.signedIn { password = ""; confirm = "" }
    }
}
