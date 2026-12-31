import Foundation
import Security

struct Session: Codable, Equatable {
    var server: URL
    var token: String
}

/// Keeps the sign-in where both the app and its widgets can read it.
///
/// Sideloading tools re-sign the app and may rename or drop its App Group, so the
/// group's real name is read from the installed profile. If there is no App Group,
/// a shared keychain group is tried. If neither exists, the app still works and
/// Settings explains that widgets can't.
enum SharedStore {
    private static let profile: [String: Any] = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any]
        else { return [:] }
        return plist["Entitlements"] as? [String: Any] ?? [:]
    }()

    private static let container: URL? = {
        let signed = profile["com.apple.security.application-groups"] as? [String] ?? []
        let renamed = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        let candidates = (signed + renamed).sorted {
            ($0.contains("overheard") ? 0 : 1, $0) < ($1.contains("overheard") ? 0 : 1, $1)
        } + ["group.com.jamstand.overheard"]
        return candidates.lazy.compactMap {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
        }.first
    }()

    private static let keychainGroup: String? = {
        let groups = profile["keychain-access-groups"] as? [String] ?? []
        return groups.first { $0.hasSuffix(".*") }.map { $0.dropLast() + "overheard.shared" }
    }()

    static var widgetsCanRead: Bool { container != nil || keychainGroup != nil }

    private static var file: URL {
        (container ?? .applicationSupportDirectory).appending(path: "session.json")
    }

    static func load() -> Session? {
        let data = (try? Data(contentsOf: file)) ?? readKeychain()
        return data.flatMap { try? JSONDecoder().decode(Session.self, from: $0) }
    }

    static func save(_ session: Session) throws {
        let data = try JSONEncoder().encode(session)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        writeKeychain(data)
    }

    static func clear() {
        try? FileManager.default.removeItem(at: file)
        if let query = keychainQuery { SecItemDelete(query as CFDictionary) }
    }

    // MARK: Cover for the Live Activity, which can't download images itself

    static func saveCover(_ data: Data, for artwork: URL) {
        guard let folder = container?.appending(path: "covers") else { return }
        try? FileManager.default.removeItem(at: folder) // only the current one is needed
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appending(path: coverName(artwork)))
    }

    static func cover(for artwork: URL?) -> Data? {
        guard let artwork, let container else { return nil }
        return try? Data(contentsOf: container.appending(path: "covers").appending(path: coverName(artwork)))
    }

    private static func coverName(_ url: URL) -> String {
        String(url.absoluteString.filter { $0.isLetter || $0.isNumber }.suffix(120))
    }

    // MARK: Keychain

    private static var keychainQuery: [String: Any]? {
        keychainGroup.map {
            [kSecClass as String: kSecClassGenericPassword,
             kSecAttrService as String: "overheard",
             kSecAttrAccessGroup as String: $0]
        }
    }

    private static func readKeychain() -> Data? {
        guard var query = keychainQuery else { return nil }
        query[kSecReturnData as String] = true
        var out: AnyObject?
        return SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    private static func writeKeychain(_ data: Data) {
        guard var query = keychainQuery else { return }
        SecItemDelete(query as CFDictionary)
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(query as CFDictionary, nil)
    }
}
