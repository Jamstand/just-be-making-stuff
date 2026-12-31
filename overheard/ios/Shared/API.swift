import Foundation

struct APIError: LocalizedError, Decodable {
    var error: String
    var message: String
    var errorDescription: String? { message }

    static let offline = APIError(error: "offline", message: "Can't reach the server. Check your connection.")
}

struct API {
    var server: URL
    var token: String?

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    init(server: URL, token: String? = nil) {
        self.server = server
        self.token = token
    }

    init(_ session: Session) {
        self.init(server: session.server, token: session.token)
    }

    static var defaultServer: URL {
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["OVERHEARD_SERVER"], let url = URL(string: test) { return url }
        #endif
        let host = Bundle.main.object(forInfoDictionaryKey: "OverheardServer") as? String ?? ""
        return URL(string: "https://\(host)")!
    }

    func feed(watching: Bool) async throws -> Feed {
        try await send("GET", watching ? "v1/feed?watch=1" : "v1/feed")
    }

    struct Joined: Decodable { var token: String }
    func join(name: String, code: String?) async throws -> Joined {
        try await send("POST", "v1/join", code.map { ["name": name, "code": $0] } ?? ["name": name])
    }

    struct Link: Decodable { var url: URL }
    func startSpotify() async throws -> URL {
        let link: Link = try await send("POST", "v1/spotify/start", [String: String]())
        return link.url
    }

    struct Done: Decodable { var ok: Bool }
    func finishSpotify(code: String, state: String) async throws {
        let _: Done = try await send("POST", "v1/spotify/finish", ["code": code, "state": state])
    }

    func useApple() async throws {
        let _: Done = try await send("POST", "v1/apple", [String: String]())
    }

    struct AppleSong: Encodable, Equatable {
        var title = ""
        var artist = ""
        var artwork: URL?
        var url: URL?
        var duration = 0.0
        var position = 0.0
        var playing = false
    }
    func report(_ song: AppleSong) async throws {
        let _: Done = try await send("POST", "v1/apple/song", song)
    }

    func pause(_ paused: Bool) async throws {
        let _: Done = try await send("POST", "v1/pause", ["paused": paused])
    }

    func disconnect() async throws { let _: Done = try await send("DELETE", "v1/source") }
    func leave() async throws { let _: Done = try await send("DELETE", "v1/me") }

    static func image(_ url: URL?) async -> Data? {
        guard let url, let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    private func send<Out: Decodable>(_ method: String, _ path: String) async throws -> Out {
        try await send(method, path, nil as String?)
    }

    private func send<In: Encodable, Out: Decodable>(_ method: String, _ path: String, _ body: In?) async throws -> Out {
        guard let url = URL(string: path, relativeTo: server) else { throw APIError.offline }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization") }
        if let body { request.httpBody = try JSONEncoder().encode(body) }

        let data: Data, response: URLResponse
        do {
            (data, response) = try await Self.session.data(for: request)
        } catch {
            if (error as? URLError)?.code == .cancelled || error is CancellationError { throw CancellationError() }
            throw APIError.offline
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode, 200..<300 ~= status else {
            throw (try? JSONDecoder().decode(APIError.self, from: data))
                ?? APIError(error: "server", message: "The server isn't responding properly. Try again in a minute.")
        }
        return try JSONDecoder().decode(Out.self, from: data)
    }
}
