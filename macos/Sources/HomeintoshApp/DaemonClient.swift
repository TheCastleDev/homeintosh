import Foundation

struct DaemonClient {
    let baseURL: URL

    init(port: Int = DaemonClient.configuredPort) {
        self.baseURL = URL(string: "http://127.0.0.1:\(port)")!
    }

    static var configuredPort: Int {
        if let raw = ProcessInfo.processInfo.environment["HOMEINTOSH_PORT"], let port = Int(raw) {
            return port
        }
        return 7788
    }

    func health() async -> Bool {
        guard let value: [String: Bool] = try? await get("/api/health") else { return false }
        return value["ok"] ?? false
    }

    func status() async throws -> DaemonStatus {
        try await get("/api/status")
    }

    func recipes() async throws -> [Recipe] {
        let response: RecipesResponse = try await get("/api/recipes")
        return response.recipes
    }

    func installed() async throws -> InstalledResponse {
        try await get("/api/installed")
    }

    func jobs() async throws -> [Job] {
        let response: JobsResponse = try await get("/api/jobs")
        return response.jobs
    }

    func dockerStatus() async throws -> DockerStatus {
        try await get("/api/docker")
    }

    func config() async throws -> AppConfig {
        try await get("/api/config")
    }

    func install(id: String, variant: String?) async throws -> Job {
        try await post("/api/install", body: InstallBody(id: id, variant: variant, recipe: nil))
    }

    func update(id: String, variant: String?) async throws -> Job {
        try await post("/api/update", body: InstallBody(id: id, variant: variant, recipe: nil))
    }

    func uninstall(id: String, name: String? = nil) async throws -> Job {
        try await post("/api/uninstall", body: UninstallBody(id: id, name: name))
    }

    func refresh() async throws -> Job {
        try await post("/api/refresh", body: EmptyBody())
    }

    func addRepo(name: String?, url: String) async throws -> RepoConfig {
        try await post("/api/repos", body: RepoBody(name: name, url: url))
    }

    func removeRepo(name: String) async throws {
        let _: [String: Bool] = try await send("/api/repos/\(name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name)", method: "DELETE", body: Optional<EmptyBody>.none)
    }

    func connect(url: String, token: String, name: String?) async throws -> ConnectResponse {
        try await post("/api/connect", body: ConnectBody(url: url, token: token, name: name))
    }

    // MARK: - Transport

    private func get<T: Decodable>(_ path: String) async throws -> T {
        try await send(path, method: "GET", body: Optional<EmptyBody>.none)
    }

    private func post<T: Decodable, B: Encodable>(_ path: String, body: B) async throws -> T {
        try await send(path, method: "POST", body: body)
    }

    private func send<T: Decodable, B: Encodable>(_ path: String, method: String, body: B?) async throws -> T {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = 30
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ClientError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            if let error = try? JSONDecoder().decode(ErrorResponse.self, from: data) {
                throw ClientError.server(error.error)
            }
            throw ClientError.status(http.statusCode)
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw ClientError.decoding(String(describing: error))
        }
    }
}

private struct EmptyBody: Encodable {}
private struct InstallBody: Encodable {
    let id: String
    let variant: String?
    let recipe: String?
}
private struct UninstallBody: Encodable {
    let id: String
    let name: String?
}
private struct RepoBody: Encodable {
    let name: String?
    let url: String
}
private struct ConnectBody: Encodable {
    let url: String
    let token: String
    let name: String?
}

enum ClientError: LocalizedError {
    case invalidResponse
    case status(Int)
    case server(String)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Respuesta inválida del daemon."
        case .status(let code):
            return "El daemon respondió \(code)."
        case .server(let message):
            return message
        case .decoding(let detail):
            return "No se pudo leer la respuesta: \(detail)"
        }
    }
}
