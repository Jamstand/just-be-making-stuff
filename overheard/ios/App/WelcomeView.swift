import SwiftUI

struct WelcomeView: View {
    var model: AppModel
    @AppStorage("name") private var name = ""
    @State private var code = ""
    @State private var busy = false

    private var ready: Bool { !busy && !name.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Overheard").font(.largeTitle.bold())
                    Text("See what your friends are listening to, on Spotify or Apple Music.")
                        .font(.title3).foregroundStyle(.secondary)
                }
                .padding(.top, 48)

                field("Your name") {
                    TextField("Your name", text: $name).textContentType(.givenName).accessibilityIdentifier("name")
                }

                VStack(alignment: .leading, spacing: 12) {
                    field("Invite code from a friend") {
                        TextField("ABCD2345", text: $code)
                            .textInputAutocapitalization(.characters).autocorrectionDisabled()
                            .monospaced().accessibilityIdentifier("code")
                    }
                    Button { join(code: code) } label: { Text("Join group").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).disabled(!ready || code.count < 8)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("First one here?").font(.headline)
                    Button { join(code: nil) } label: { Text("Start a new group").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered).disabled(!ready)
                }
            }
            .controlSize(.large)
            .padding(24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.paper)
    }

    private func field(_ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline.weight(.semibold))
            content().padding(14).background(Color.card, in: .rect(cornerRadius: 12))
        }
    }

    private func join(code: String?) {
        busy = true
        Task {
            await model.join(name: name, code: code)
            busy = false
        }
    }
}
