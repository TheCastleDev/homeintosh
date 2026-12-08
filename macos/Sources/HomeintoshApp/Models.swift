import Foundation

// MARK: - Local API models

struct DaemonStatus: Codable {
    let ok: Bool
    let version: String
    let root: String
    let started_at: UInt64
    let recipes: Int
    let installed: Int
    let cloud: CloudStatus
    let bin: String
}

struct CloudStatus: Codable {
    let configured: Bool
    let connected: Bool
    let url: String?
    let name: String?
}

struct ConfigCloud: Codable {
    let url: String
    let token: String
    let agent_name: String?
}

struct RepoConfig: Codable, Identifiable {
    var id: String { name }
    let name: String
    let url: String
    let kind: String
    let last_sync: UInt64?
    let recipe_count: Int
}

struct AppConfig: Codable {
    let repos: [RepoConfig]
    let cloud: ConfigCloud?
}

struct BinVariant: Codable, Hashable {
    let url: String
}

struct GitVariant: Codable, Hashable {
    let url: String
    let rev: String?
    let commands: [String]
}

struct AppVariant: Codable, Hashable {
    let url: String
}

struct Recipe: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let version: String
    let creator: String
    let description: String
    let homepage: String?
    let license: String?
    let tags: [String]
    let icon: String?
    let bin: BinVariant?
    let git: GitVariant?
    let app: AppVariant?
    let readme: String
    let source: String?
    let raw: String
}

struct InstallRecord: Codable, Identifiable, Hashable {
    let id: String
    let version: String
    let variant: String
    let path: String
    let binaries: [String]
    let installed_at: UInt64
    let recipe: String?
}

struct Job: Codable, Identifiable, Hashable {
    let id: String
    let recipe_id: String
    let recipe_name: String
    let action: String
    let variant: String?
    let status: String
    let progress: Double
    let stage: String
    let message: String
    let log: [String]
    let started_at: UInt64
    let finished_at: UInt64?

    var isActive: Bool { status == "running" || status == "queued" }
    var isFailed: Bool { status == "failed" }
}

// MARK: - Response envelopes

struct RecipesResponse: Codable {
    let recipes: [Recipe]
}

struct InstalledResponse: Codable {
    let installed: [InstallRecord]
    let active: [Job]
    let bin: String
}

struct JobsResponse: Codable {
    let jobs: [Job]
}

struct DockerStatus: Codable {
    let installed: Bool
    let configured: Bool
}

struct ReposResponse: Codable {
    let repos: [RepoConfig]
}

struct ConnectResponse: Codable {
    let ok: Bool
    let cloud: CloudStatus?
}

struct ErrorResponse: Codable {
    let error: String
}

// MARK: - Helpers

enum ByteCount {
    static func format(_ value: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(value))
    }
}

enum RelativeTime {
    static func since(_ timestamp: UInt64) -> String {
        guard timestamp > 0 else { return "—" }
        let seconds = max(0, Int(Date().timeIntervalSince1970) - Int(timestamp))
        if seconds < 60 { return "hace \(seconds)s" }
        if seconds < 3600 { return "hace \(seconds / 60) min" }
        if seconds < 86400 { return "hace \(seconds / 3600) h" }
        return "hace \(seconds / 86400) d"
    }
}
