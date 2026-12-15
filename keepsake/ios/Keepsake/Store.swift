import Foundation
import SwiftUI
import CryptoKit
import UIKit
import AVFoundation

enum VaultMode { case real, decoy }
enum UnlockResult { case real, decoy, wrong }

@MainActor
final class Store: ObservableObject {
    @Published var mode: VaultMode = .real
    @Published var showHidden = false
    @Published var intruderPhotos: Bool {
        didSet { UserDefaults.standard.set(intruderPhotos, forKey: "intruderPhotos") }
    }

    @Published var signedIn = false
    @Published var index = LibraryIndex()
    @Published var status: String?
    @Published var errorMessage: String?
    @Published var notice: String?
    private var backfilling = false

    private var api: API?
    private var key: SymmetricKey?
    private let thumbCache = NSCache<NSString, UIImage>()
    private let cacheDir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("blobs", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    static let maxUploadBytes = 95 * 1024 * 1024

    var savedServer: String { UserDefaults.standard.string(forKey: "server") ?? "" }
    var savedEmail: String { UserDefaults.standard.string(forKey: "email") ?? "" }

    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }()
    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

    init() {
        intruderPhotos = UserDefaults.standard.bool(forKey: "intruderPhotos")
        if let server = URL(string: savedServer),
           let token = Keychain.get("token").flatMap({ String(data: $0, encoding: .utf8) }),
           let master = Keychain.get("master") {
            api = API(base: server, token: token)
            key = SymmetricKey(data: master)
            signedIn = true
            Task { await refresh() }
        }
    }

    // MARK: - Account

    func signIn(server: String, email: String, password: String, invite: String?) async {
        errorMessage = nil
        var s = server.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.lowercased().hasPrefix("http") { s = "https://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        guard let base = URL(string: s) else { errorMessage = "Invalid server URL"; return }
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !email.isEmpty, !password.isEmpty else { errorMessage = "Enter email and password"; return }

        status = invite == nil ? "Signing in…" : "Creating account…"
        defer { status = nil }
        do {
            let derived = await Task.detached { KCrypto.derive(password: password, email: email) }.value
            let client = API(base: base, token: nil)
            let master: SymmetricKey
            let resp: AuthResponse
            if let invite {
                master = SymmetricKey(size: .bits256)
                let raw = master.withUnsafeBytes { Data($0) }
                let wrapped = try KCrypto.seal(raw, derived.kek).base64EncodedString()
                resp = try await client.auth("signup", ["email": email, "authKey": derived.authKey, "invite": invite, "wrappedKey": wrapped])
            } else {
                resp = try await client.auth("login", ["email": email, "authKey": derived.authKey])
                guard let wrapped = Data(base64Encoded: resp.wrappedKey) else { throw KError("Corrupt key from server") }
                master = SymmetricKey(data: try KCrypto.open(wrapped, derived.kek))
            }
            UserDefaults.standard.set(s, forKey: "server")
            UserDefaults.standard.set(email, forKey: "email")
            Keychain.set(Data(resp.token.utf8), for: "token")
            Keychain.set(master.withUnsafeBytes { Data($0) }, for: "master")
            Keychain.set(Data(Self.verifier(derived.authKey).utf8), for: "verifier")
            mode = .real
            api = API(base: base, token: resp.token)
            key = master
            index = LibraryIndex()
            signedIn = true
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signOut() {
        Keychain.delete("token")
        Keychain.delete("master")
        Keychain.delete("verifier")
        Keychain.delete("decoyVerifier")
        Keychain.delete("hiddenPin")
        mode = .real
        showHidden = false
        api = nil
        key = nil
        index = LibraryIndex()
        thumbCache.removeAllObjects()
        try? FileManager.default.removeItem(at: cacheDir)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        signedIn = false
    }

    // MARK: - Blob helpers

    private func putBlob(_ name: String, _ plain: Data) async throws {
        guard let api, let key else { throw KError("Not signed in") }
        let sealed = try KCrypto.seal(plain, key)
        try await api.put(name, sealed)
        try? sealed.write(to: cacheDir.appendingPathComponent(name))
    }

    private func getBlob(_ name: String, useCache: Bool = true) async throws -> Data? {
        guard let api, let key else { throw KError("Not signed in") }
        let local = cacheDir.appendingPathComponent(name)
        if useCache, let cached = try? Data(contentsOf: local) {
            return try KCrypto.open(cached, key)
        }
        guard let sealed = try await api.get(name) else { return nil }
        try? sealed.write(to: local)
        return try KCrypto.open(sealed, key)
    }

    // MARK: - Index

    func refresh() async {
        do {
            if let data = try await getBlob(indexName, useCache: false) {
                index = try Self.decoder.decode(LibraryIndex.self, from: data)
            } else {
                index = LibraryIndex()
            }
            Task { await backfillHashes() }
        } catch {
            errorMessage = "Couldn't load library: \(error.localizedDescription)"
            if error.localizedDescription.contains("sign in") || error.localizedDescription.contains("Bad token") {
                signOut()
            }
        }
    }

    private func saveIndex() async throws {
        try await putBlob(indexName, try Self.encoder.encode(index))
    }

    // MARK: - Vault lock

    /// The decoy vault keeps its own catalogue, so it never reveals the real one.
    private var indexName: String { mode == .decoy ? "index-d" : "index" }

    private static func verifier(_ authKey: String) -> String {
        SHA256.hash(data: Data(("keepsake-verify:" + authKey).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func derivedVerifier(_ password: String) async -> String {
        let email = savedEmail
        let auth = await Task.detached { KCrypto.derive(password: password, email: email).authKey }.value
        return Self.verifier(auth)
    }

    var hasDecoy: Bool { Keychain.get("decoyVerifier") != nil }
    var hasHiddenPin: Bool { Keychain.get("hiddenPin") != nil }

    /// Checked on the phone only: no network needed to unlock.
    func verify(password: String) async -> UnlockResult {
        let v = await derivedVerifier(password)
        if let real = Keychain.get("verifier").flatMap({ String(data: $0, encoding: .utf8) }), real == v { return .real }
        if let decoy = Keychain.get("decoyVerifier").flatMap({ String(data: $0, encoding: .utf8) }), decoy == v { return .decoy }
        if Keychain.get("verifier") == nil, let api {
            // Signed in with an older version: confirm with the server once and remember it.
            let email = savedEmail
            let auth = await Task.detached { KCrypto.derive(password: password, email: email).authKey }.value
            if (try? await API(base: api.base, token: nil).auth("login", ["email": email, "authKey": auth])) != nil {
                Keychain.set(Data(v.utf8), for: "verifier")
                return .real
            }
        }
        return .wrong
    }

    func unlocked(as newMode: VaultMode) async {
        let changed = newMode != mode
        mode = newMode
        if changed { index = LibraryIndex() }
        await refresh()
    }

    /// Forget anything decrypted in memory when the app goes to the background.
    func didLock() {
        showHidden = false
        thumbCache.removeAllObjects()
        let tmp = FileManager.default.temporaryDirectory
        if let files = try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) {
            for f in files { try? FileManager.default.removeItem(at: f) }
        }
    }

    /// Returns an error message, or nil on success.
    func setDecoyPassword(_ password: String) async -> String? {
        guard password.count >= 4 else { return "Use at least 4 characters" }
        let v = await derivedVerifier(password)
        if Keychain.get("verifier").flatMap({ String(data: $0, encoding: .utf8) }) == v {
            return "The decoy password must be different from your real password"
        }
        Keychain.set(Data(v.utf8), for: "decoyVerifier")
        objectWillChange.send()
        return nil
    }

    func removeDecoy() {
        Keychain.delete("decoyVerifier")
        objectWillChange.send()
    }

    private static func pinHash(_ pin: String) -> String {
        SHA256.hash(data: Data(("keepsake-hidden:" + pin).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func setHiddenPin(_ pin: String) {
        Keychain.set(Data(Self.pinHash(pin).utf8), for: "hiddenPin")
        objectWillChange.send()
    }

    func revealHidden(pin: String) -> Bool {
        guard mode == .real,
              let stored = Keychain.get("hiddenPin").flatMap({ String(data: $0, encoding: .utf8) }),
              stored == Self.pinHash(pin) else { return false }
        showHidden = true
        return true
    }

    var visibleAlbums: [Album] {
        index.albums.filter { showHidden || !$0.isHidden }
    }

    var visibleItems: [Item] {
        if showHidden { return index.items }
        let hiddenIDs = Set(index.albums.filter(\.isHidden).map(\.id))
        return index.items.filter { Set($0.albums).isDisjoint(with: hiddenIDs) }
    }

    func setHidden(_ album: Album, _ hidden: Bool) async {
        guard let i = index.albums.firstIndex(where: { $0.id == album.id }) else { return }
        index.albums[i].hidden = hidden
        await save()
    }

    /// Wrong password on the lock screen: quietly photograph whoever is holding the phone
    /// and file it in the real vault's "Intruders" album.
    func recordIntruder() {
        guard intruderPhotos else { return }
        Task {
            guard let photo = await IntruderCam.snap() else { return }
            do {
                let id = UUID().uuidString.lowercased()
                try await putBlob("m-\(id)", photo)
                if let thumb = Thumbnails.image(photo) { try await putBlob("t-\(id)", thumb) }
                // Always the real catalogue, whatever mode the app was last in.
                var real = LibraryIndex()
                if let data = try await getBlob("index", useCache: false) {
                    real = try Self.decoder.decode(LibraryIndex.self, from: data)
                }
                if !real.albums.contains(where: { $0.id == Album.intrudersID }) {
                    real.albums.append(Album(id: Album.intrudersID, name: "Intruders"))
                }
                real.items.insert(Item(id: id, kind: .photo, created: Date(), ext: "jpg", albums: [Album.intrudersID]), at: 0)
                try await putBlob("index", try Self.encoder.encode(real))
                if mode == .real { index = real }
            } catch {
                // Stay silent: an intruder shouldn't see anything happen.
            }
        }
    }

    // MARK: - Adding media

    @discardableResult
    func addPhoto(_ data: Data, ext: String, album: String?) async -> AddOutcome {
        await add(kind: .photo, ext: ext, album: album, data: { data }, thumb: { _ in Thumbnails.image(data) })
    }

    @discardableResult
    func addVideo(at url: URL, album: String?) async -> AddOutcome {
        defer { try? FileManager.default.removeItem(at: url) }
        return await add(kind: .video, ext: url.pathExtension.isEmpty ? "mov" : url.pathExtension.lowercased(), album: album,
                         data: { try Data(contentsOf: url) }, thumb: { _ in await Thumbnails.video(url) })
    }

    static func fingerprint(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func add(kind: MediaKind, ext: String, album: String?,
                     data loadData: () async throws -> Data,
                     thumb makeThumb: (Data) async -> Data?) async -> AddOutcome {
        let previous = status
        if previous == nil { status = "Encrypting & uploading…" }
        defer { if previous == nil { status = nil } }
        do {
            let data = try await loadData()
            let hash = Self.fingerprint(data)
            // Already in this vault? Don't upload a second copy.
            if let i = index.items.firstIndex(where: { $0.hash == hash }) {
                if let album, !index.items[i].albums.contains(album) {
                    index.items[i].albums.append(album)
                    try await saveIndex()
                    return .addedToAlbum
                }
                return .duplicate
            }
            if data.count > Self.maxUploadBytes {
                throw KError("This file is \(data.count / 1_048_576) MB. The limit is 95 MB per item.")
            }
            let thumb = await makeThumb(data)
            let id = UUID().uuidString.lowercased()
            try await putBlob("m-\(id)", data)
            if let thumb { try await putBlob("t-\(id)", thumb) }
            index.items.insert(Item(id: id, kind: kind, created: Date(), ext: ext, albums: album.map { [$0] } ?? [], hash: hash), at: 0)
            try await saveIndex()
            return .added
        } catch {
            errorMessage = error.localizedDescription
            return .failed
        }
    }

    /// Items added before duplicate detection existed have no fingerprint yet: work them out once.
    private func backfillHashes() async {
        guard !backfilling else { return }
        backfilling = true
        defer { backfilling = false }
        let modeAtStart = mode
        var found: [String: String] = [:]
        for item in index.items where item.hash == nil {
            guard mode == modeAtStart, let data = try? await getBlob("m-\(item.id)") else { continue }
            found[item.id] = Self.fingerprint(data)
        }
        guard !found.isEmpty, mode == modeAtStart else { return }
        for i in index.items.indices {
            if let h = found[index.items[i].id] { index.items[i].hash = h }
        }
        try? await saveIndex()
    }

    func showNotice(_ text: String) {
        notice = text
        Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if notice == text { notice = nil }
        }
    }

    // MARK: - Reading media

    func thumbnail(for item: Item) async -> UIImage? {
        if let img = thumbCache.object(forKey: item.id as NSString) { return img }
        guard let data = try? await getBlob("t-\(item.id)"), let img = UIImage(data: data) else { return nil }
        thumbCache.setObject(img, forKey: item.id as NSString)
        return img
    }

    func mediaData(for item: Item) async throws -> Data {
        guard let data = try await getBlob("m-\(item.id)") else { throw KError("This item is missing on the server") }
        return data
    }

    /// Decrypts to a temporary file (needed for video playback and sharing).
    func tempFile(for item: Item) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(item.id).\(item.ext)")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        try await mediaData(for: item).write(to: url, options: .completeFileProtection)
        return url
    }

    // MARK: - Editing

    func delete(_ item: Item) async {
        index.items.removeAll { $0.id == item.id }
        do {
            try await saveIndex()
            try? await api?.delete("m-\(item.id)")
            try? await api?.delete("t-\(item.id)")
            try? FileManager.default.removeItem(at: cacheDir.appendingPathComponent("m-\(item.id)"))
            try? FileManager.default.removeItem(at: cacheDir.appendingPathComponent("t-\(item.id)"))
        } catch { errorMessage = error.localizedDescription }
    }

    func createAlbum(_ name: String) async {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        index.albums.append(Album(id: UUID().uuidString.lowercased(), name: n))
        await save()
    }

    func renameAlbum(_ album: Album, to name: String) async {
        guard let i = index.albums.firstIndex(of: album) else { return }
        index.albums[i].name = name
        await save()
    }

    /// Deletes the album only; its photos stay in "All".
    func deleteAlbum(_ album: Album) async {
        index.albums.removeAll { $0.id == album.id }
        for i in index.items.indices { index.items[i].albums.removeAll { $0 == album.id } }
        await save()
    }

    func toggle(_ item: Item, in album: Album) async {
        guard let i = index.items.firstIndex(where: { $0.id == item.id }) else { return }
        if index.items[i].albums.contains(album.id) {
            index.items[i].albums.removeAll { $0 == album.id }
        } else {
            index.items[i].albums.append(album.id)
        }
        await save()
    }

    private func save() async {
        do { try await saveIndex() } catch { errorMessage = error.localizedDescription }
    }
}

enum Thumbnails {
    static let size = CGSize(width: 400, height: 400)

    static func image(_ data: Data) -> Data? {
        guard let img = UIImage(data: data) else { return nil }
        return (img.preparingThumbnail(of: fit(img.size)) ?? img).jpegData(compressionQuality: 0.75)
    }

    static func video(_ url: URL) async -> Data? {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = size
        guard let cg = try? await gen.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.75)
    }

    private static func fit(_ s: CGSize) -> CGSize {
        let scale = min(1, max(size.width / s.width, size.height / s.height))
        return CGSize(width: s.width * scale, height: s.height * scale)
    }
}
