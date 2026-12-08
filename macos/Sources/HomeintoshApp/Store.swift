import Foundation
import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case discover
    case docker
    case installed
    case activity
    case connection

    var id: String { rawValue }

    var title: String {
        switch self {
        case .discover: return "Descubrir"
        case .docker: return "Docker"
        case .installed: return "Instalados"
        case .activity: return "Actividad"
        case .connection: return "Conexión"
        }
    }

    var symbol: String {
        switch self {
        case .discover: return "square.grid.2x2"
        case .docker: return "shippingbox"
        case .installed: return "shippingbox"
        case .activity: return "waveform.path.ecg"
        case .connection: return "dot.radiowaves.left.and.right"
        }
    }
}

enum RecipeFilter: String, CaseIterable, Identifiable, Hashable {
    case all = "Todo"
    case bin = "Bin"
    case git = "Git"
    case installed = "Instalado"

    var id: String { rawValue }
}

@MainActor
final class Store: ObservableObject {
    let client = DaemonClient()
    private let launcher = DaemonLauncher()
    private var pollTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?

    @Published var view: SidebarItem = .discover
    @Published var status: DaemonStatus?
    @Published var recipes: [Recipe] = []
    @Published var installed: [InstallRecord] = []
    @Published var jobs: [Job] = []
    @Published var dockerStatus: DockerStatus?
    @Published var config: AppConfig?

    @Published var starting = true
    @Published var daemonOnline = false
    @Published var lastUpdated: Date?
    @Published var toast: Toast?
    @Published var selectedRecipe: Recipe?
    @Published var search = ""
    @Published var filter: RecipeFilter = .all
    @Published var busyIDs: Set<String> = []

    // Connection form
    @Published var hubURL = ""
    @Published var hubToken = ""
    @Published var hubName = ""
    @Published var connecting = false

    // Repository form
    @Published var repoURL = ""
    @Published var addingRepo = false

    struct Toast: Identifiable, Equatable {
        enum Kind { case info, success, error }
        let id = UUID()
        let message: String
        let kind: Kind
    }

    // MARK: - Lifecycle

    func start() async {
        let port = DaemonClient.configuredPort
        starting = true
        daemonOnline = await client.health()
        if !daemonOnline {
            await launcher.launchIfNeeded(port: port)
            for _ in 0..<40 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if await client.health() {
                    daemonOnline = true
                    break
                }
            }
        } else {
            daemonOnline = true
        }
        starting = false
        if daemonOnline {
            await refresh()
        } else if let error = launcher.lastError {
            show(error, kind: .error)
        } else {
            show("El daemon no está respondiendo en el puerto \(port).", kind: .error)
        }
        beginPolling()
    }

    private func beginPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self else { return }
                await self.refresh(silent: true)
            }
        }
    }

    func refresh(silent: Bool = false) async {
        if starting && silent { return }
        do {
            async let statusTask = client.status()
            async let recipesTask = client.recipes()
            async let installedTask = client.installed()
            async let jobsTask = client.jobs()
            async let configTask = client.config()

            let status = try await statusTask
            let recipes = try await recipesTask
            let installed = try await installedTask
            let jobs = try await jobsTask
            let config = try? await configTask

            self.status = status
            self.recipes = recipes.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            self.installed = installed.installed.sorted { $0.id < $1.id }
            self.jobs = jobs
            clearStaleBusy()
            if let config { self.config = config }
            applyConfigToForm(config)
            daemonOnline = true
            lastUpdated = Date()
        } catch {
            if !silent {
                show(error.localizedDescription, kind: .error)
            }
            daemonOnline = false
        }
    }

    private func applyConfigToForm(_ config: AppConfig?) {
        guard let config, let cloud = config.cloud else { return }
        if hubURL.isEmpty { hubURL = cloud.url }
        if hubToken.isEmpty { hubToken = cloud.token }
        if hubName.isEmpty { hubName = cloud.agent_name ?? "" }
    }

    private func clearStaleBusy() {
        let active = Set(jobs.filter(\.isActive).map(\.recipe_id))
        busyIDs.formIntersection(active)
    }

    // MARK: - Commands

    func install(_ recipe: Recipe, variant: String) {
        busyIDs.insert(recipe.id)
        Task {
            do {
                let job = try await client.install(id: recipe.id, variant: variant)
                merge(job)
                show("Instalando \(recipe.name) (\(variant))", kind: .info)
            } catch {
                busyIDs.remove(recipe.id)
                show(error.localizedDescription, kind: .error)
            }
        }
    }

    func update(_ record: InstallRecord) {
        busyIDs.insert(record.id)
        Task {
            do {
                let job = try await client.update(id: record.id, variant: record.variant)
                merge(job)
                show("Actualizando \(record.id)", kind: .info)
            } catch {
                busyIDs.remove(record.id)
                show(error.localizedDescription, kind: .error)
            }
        }
    }

    func uninstall(_ record: InstallRecord) {
        busyIDs.insert(record.id)
        Task {
            do {
                let job = try await client.uninstall(id: record.id, name: record.id)
                merge(job)
                show("Quitando \(record.id)", kind: .info)
            } catch {
                busyIDs.remove(record.id)
                show(error.localizedDescription, kind: .error)
            }
        }
    }

    func refreshRepositories() {
        Task {
            do {
                let job = try await client.refresh()
                merge(job)
                show("Sincronizando repositorios…", kind: .info)
            } catch {
                show(error.localizedDescription, kind: .error)
            }
        }
    }

    func refreshDocker() {
        guard daemonOnline else {
            show("Inicia el daemon local para comprobar Docker.", kind: .info)
            return
        }
        Task {
            do {
                let status = try await client.dockerStatus()
                dockerStatus = status
                if !(status.installed && status.configured) {
                    let recipe = recipes.first(where: { $0.id == "docker" || $0.name.localizedCaseInsensitiveCompare("Docker Desktop") == .orderedSame })
                        ?? recipes.first(where: { $0.id.localizedCaseInsensitiveContains("docker") || $0.name.localizedCaseInsensitiveContains("docker") })
                    if let recipe {
                        selectedRecipe = recipe
                    } else {
                        show("No hay una receta de Docker en el catálogo todavía.", kind: .info)
                    }
                }
            } catch {
                show(error.localizedDescription, kind: .error)
            }
        }
    }

    func connectHub() {
        let url = hubURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = hubToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty, !token.isEmpty else {
            show("Faltan la URL o el token de agente.", kind: .error)
            return
        }
        connecting = true
        Task {
            defer { connecting = false }
            do {
                _ = try await client.connect(
                    url: url,
                    token: token,
                    name: hubName.isEmpty ? nil : hubName
                )
                await refresh()
                show("Conectado al hub. El daemon se reconectará solo.", kind: .success)
            } catch {
                show(error.localizedDescription, kind: .error)
            }
        }
    }

    func addRepository() {
        let url = repoURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return }
        addingRepo = true
        Task {
            defer { addingRepo = false }
            do {
                _ = try await client.addRepo(name: nil, url: url)
                repoURL = ""
                await refresh()
                show("Repositorio añadido.", kind: .success)
            } catch {
                show(error.localizedDescription, kind: .error)
            }
        }
    }

    func removeRepository(_ repo: RepoConfig) {
        Task {
            do {
                try await client.removeRepo(name: repo.name)
                await refresh()
                show("Repositorio \(repo.name) eliminado.", kind: .success)
            } catch {
                show(error.localizedDescription, kind: .error)
            }
        }
    }

    // MARK: - Derived state

    func installedRecord(for id: String) -> InstallRecord? {
        installed.first { $0.id == id }
    }

    func activeJob(for id: String) -> Job? {
        jobs.first { $0.recipe_id == id && $0.isActive }
    }

    func latestJob(for id: String) -> Job? {
        jobs.first { $0.recipe_id == id }
    }

    var activeJobs: [Job] {
        jobs.filter(\.isActive)
    }

    var visibleRecipes: [Recipe] {
        let installedIDs = Set(installed.map(\.id))
        let needle = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return recipes
            .filter { recipe in
                switch filter {
                case .all: break
                case .bin: if recipe.bin == nil { return false }
                case .git: if recipe.git == nil { return false }
                case .installed: if !installedIDs.contains(recipe.id) { return false }
                }
                guard !needle.isEmpty else { return true }
                let haystack = [
                    recipe.id,
                    recipe.name,
                    recipe.description,
                    recipe.creator,
                    recipe.tags.joined(separator: " "),
                ].joined(separator: " ").lowercased()
                return haystack.contains(needle)
            }
            .sorted { lhs, rhs in
                let lhsInstalled = installedIDs.contains(lhs.id) ? 0 : 1
                let rhsInstalled = installedIDs.contains(rhs.id) ? 0 : 1
                if lhsInstalled != rhsInstalled { return lhsInstalled < rhsInstalled }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }

    // MARK: - Toasts

    func show(_ message: String, kind: Toast.Kind = .info) {
        let toast = Toast(message: message, kind: kind)
        self.toast = toast
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_800_000_000)
            guard !Task.isCancelled, self?.toast?.id == toast.id else { return }
            self?.toast = nil
        }
    }

    func dismissToast() {
        toast = nil
    }

    private func merge(_ job: Job) {
        if let index = jobs.firstIndex(where: { $0.id == job.id }) {
            jobs[index] = job
        } else {
            jobs.insert(job, at: 0)
        }
        if !job.isActive {
            busyIDs.remove(job.recipe_id)
            Task { await refresh(silent: true) }
        }
    }
}
