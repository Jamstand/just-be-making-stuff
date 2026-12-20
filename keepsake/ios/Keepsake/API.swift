import Foundation

struct AuthResponse: Decodable {
    let token: String
    let wrappedKey: String
}

private struct ErrorBody: Decodable { let error: String }

struct API {
    let base: URL
    var token: String?

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 120
        c.timeoutIntervalForResource = 600
        return URLSession(configuration: c)
    }()

    private func request(_ path: String, method: String) -> URLRequest {
        var r = URLRequest(url: base.appendingPathComponent(path))
        r.httpMethod = method
        if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return r
    }

    private func check(_ data: Data, _ resp: URLResponse) throws {
        guard let http = resp as? HTTPURLResponse else { throw KError("No response from server") }
        guard (200..<300).contains(http.statusCode) else {
            let msg = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error ?? "Server error \(http.statusCode)"
            throw KError(msg)
        }
    }

    func auth(_ path: String, _ body: [String: String]) async throws -> AuthResponse {
        var r = request(path, method: "POST")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONEncoder().encode(body)
        let (data, resp) = try await Self.session.data(for: r)
        try check(data, resp)
        return try JSONDecoder().decode(AuthResponse.self, from: data)
    }

    func put(_ name: String, _ body: Data) async throws {
        var r = request("o/\(name)", method: "PUT")
        r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (data, resp) = try await Self.session.upload(for: r, from: body)
        try check(data, resp)
    }

    /// Returns nil when the object doesn't exist.
    func get(_ name: String) async throws -> Data? {
        let (data, resp) = try await Self.session.data(for: request("o/\(name)", method: "GET"))
        if (resp as? HTTPURLResponse)?.statusCode == 404 { return nil }
        try check(data, resp)
        return data
    }

    func delete(_ name: String) async throws {
        let (data, resp) = try await Self.session.data(for: request("o/\(name)", method: "DELETE"))
        try check(data, resp)
    }
}
