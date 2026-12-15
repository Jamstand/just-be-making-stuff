import SwiftUI

/// Checks the Keepsake server for a newer build. iOS doesn't let a sideloaded app replace
/// itself, so this offers the new .ipa for FlareStore (or FlareStore's source handles it).
@MainActor
final class Updater: ObservableObject {
    struct Release: Decodable {
        let version: String
        let build: Int
        let url: String
        let notes: String?
    }

    @Published var available: Release?
    @Published var lastCheckFailed = false
    @Published var dismissedBuild = UserDefaults.standard.integer(forKey: "dismissedBuild")

    static var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }
    static var currentBuild: Int { Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0 }

    static func sourceURL(server: String) -> String { "\(server)/app/source.json" }

    func check(server: String) async {
        guard let url = URL(string: "\(server)/app/version.json") else { return }
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { lastCheckFailed = false; available = nil; return }
            let r = try JSONDecoder().decode(Release.self, from: data)
            available = r.build > Self.currentBuild ? r : nil
            lastCheckFailed = false
        } catch {
            lastCheckFailed = true
        }
    }

    func dismiss() {
        guard let a = available else { return }
        dismissedBuild = a.build
        UserDefaults.standard.set(a.build, forKey: "dismissedBuild")
    }
}

struct UpdateBanner: View {
    @EnvironmentObject var updater: Updater
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let a = updater.available, a.build != updater.dismissedBuild, let url = URL(string: a.url) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill").font(.title2).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Update \(a.version) available").font(.subheadline.bold())
                    if let n = a.notes, !n.isEmpty { Text(n).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                Button("Get") { openURL(url) }.buttonStyle(.borderedProminent).controlSize(.small)
                Button { updater.dismiss() } label: { Image(systemName: "xmark").font(.caption) }
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal)
        }
    }
}
