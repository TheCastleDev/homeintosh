import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 226, max: 250)
        } detail: {
            DetailView()
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 1000, minHeight: 660)
        .background(Hint.bg)
        .overlay(alignment: .bottom) {
            if let toast = store.toast {
                ToastView(toast: toast)
                    .padding(.bottom, 22)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .onTapGesture { store.dismissToast() }
            }
        }
        .animation(.easeOut(duration: 0.2), value: store.toast)
        .sheet(item: $store.selectedRecipe) { recipe in
            RecipeDetailView(recipe: recipe)
                .environmentObject(store)
        }
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        List(selection: Binding<SidebarItem?>(
            get: { store.view },
            set: { if let item = $0 { store.view = item } }
        )) {
            Section("Homeintosh") {
                ForEach(SidebarItem.allCases) { item in
                    Label {
                        HStack {
                            Text(item.title)
                            Spacer()
                            if item == .activity, !store.activeJobs.isEmpty {
                                Text("\(store.activeJobs.count)")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } icon: {
                        Image(systemName: item.symbol)
                    }
                    .tag(item)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Label(store.daemonOnline ? "Daemon activo" : "Daemon detenido", systemImage: store.daemonOnline ? "checkmark.circle.fill" : "pause.circle")
                    .foregroundStyle(store.daemonOnline ? .primary : .secondary)
                Label(catalogLabel, systemImage: "books.vertical")
                    .foregroundStyle(.secondary)
                if let status = store.status {
                    Text("Versión \(status.version)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(.bar)
        }
    }

    private var catalogLabel: String {
        store.status?.cloud.configured == true ? "Catálogo Homeintosh" : "Catálogo sin configurar"
    }

}

// MARK: - Detail router

struct DetailView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch store.view {
                case .discover: DiscoverView()
                case .installed: InstalledView()
                case .activity: ActivityView()
                case .connection: ConnectionView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle(store.view.title)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if store.starting {
                    ProgressView().controlSize(.small)
                } else if !store.daemonOnline {
                    Button("Iniciar daemon") { Task { await store.start() } }
                }
                Button {
                    store.refreshRepositories()
                } label: {
                    Label("Sincronizar", systemImage: "arrow.clockwise")
                }
                .help("Sincronizar recetas")
            }
        }
    }

}

// MARK: - Discover

struct DiscoverView: View {
    @EnvironmentObject private var store: Store
    private let columns = [GridItem(.adaptive(minimum: 290, maximum: 420), spacing: 12, alignment: .top)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                hero
                toolbar
                if store.visibleRecipes.isEmpty {
                    EmptyState(
                        title: store.recipes.isEmpty ? "El tap está vacío." : "Ninguna receta coincide.",
                        message: store.recipes.isEmpty
                            ? "Publica una receta desde la web pública y aparecerá aquí al sincronizar el catálogo."
                            : "Prueba con otro término o cambia el filtro.",
                        actionTitle: store.recipes.isEmpty ? "Ir a conexión" : nil,
                        action: store.recipes.isEmpty ? { store.view = .connection } : nil
                    )
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                        ForEach(store.visibleRecipes) { recipe in
                            RecipeCard(recipe: recipe)
                        }
                    }
                }
            }
            .padding(24)
        }
    }

    private var hero: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("El software de tu Intel Mac")
                    .font(.largeTitle.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("Descubre aplicaciones y herramientas, instálalas y sigue su progreso desde aquí.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 560, alignment: .leading)
                HStack(spacing: 16) {
                    Label("\(store.recipes.count) recetas", systemImage: "square.grid.2x2")
                    Label("\(store.installed.count) instaladas", systemImage: "shippingbox")
                    Label(store.daemonOnline ? "Conectado" : "Desconectado", systemImage: "circle.fill")
                        .foregroundStyle(store.daemonOnline ? .primary : .secondary)
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
            ConnectionSummaryCard(online: store.daemonOnline, version: store.status?.version)
                .frame(width: 230)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            TextField("Buscar aplicaciones", text: $store.search)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 420)
            Spacer()
            Picker("Tipo", selection: $store.filter) {
                ForEach(RecipeFilter.allCases) { filter in
                    Text(filter.rawValue).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 280)
        }
    }
}

struct ConnectionSummaryCard: View {
    let online: Bool
    let version: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Este Mac", systemImage: "desktopcomputer")
                .font(.headline)
            LabeledContent("Plataforma", value: "Mac Intel")
            LabeledContent("Daemon", value: online ? "Activo" : "Detenido")
            if let version { LabeledContent("Versión", value: version) }
        }
        .padding(14)
        .background(.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct RecipeCard: View {
    @EnvironmentObject private var store: Store
    let recipe: Recipe

    private var record: InstallRecord? { store.installedRecord(for: recipe.id) }
    private var job: Job? { store.activeJob(for: recipe.id) }
    private var busy: Bool { store.busyIDs.contains(recipe.id) || job != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 11) {
                HintIcon(recipe: recipe)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(recipe.name)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(Hint.text)
                            .lineLimit(1)
                        if record != nil {
                            Label("Instalado", systemImage: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(recipe.creator.isEmpty ? recipe.id : recipe.creator)
                        .font(Hint.monoSmall)
                        .foregroundStyle(Hint.muted2)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Text("v\(recipe.version)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Color(nsColor: .quaternaryLabelColor), in: Capsule())
            }

            Text(recipe.description.isEmpty ? "Sin descripción todavía." : recipe.description)
                .font(.system(size: 12.5))
                .foregroundStyle(Hint.muted)
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .topLeading)

            HStack(spacing: 4) {
                ForEach(recipe.tags.prefix(3), id: \.self) { tag in
                    TagChip(text: tag)
                }
                if recipe.tags.count > 3 {
                    Text("+\(recipe.tags.count - 3)")
                        .font(Hint.monoSmall)
                        .foregroundStyle(Hint.muted2)
                }
                Spacer()
            }
            .frame(height: 17)

            Divider()

            HStack(spacing: 5) {
                ForEach(recipe.variants, id: \.self) { VariantChip(variant: $0) }
                Spacer()
                actions
            }

            if let job {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressLine(value: job.progress, failed: job.isFailed)
                    Text(job.stage)
                        .font(Hint.monoSmall)
                        .foregroundStyle(job.isFailed ? Hint.red : Hint.muted2)
                        .lineLimit(1)
                }
                .padding(.top, 2)
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { store.selectedRecipe = recipe }
    }

    @ViewBuilder
    private var actions: some View {
        if busy {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small).scaleEffect(0.7)
                Text("trabajando")
                    .font(Hint.monoSmall)
                    .foregroundStyle(Hint.lime)
            }
        } else if let record {
            HStack(spacing: 6) {
                if recipe.version != record.version {
                    Button("Actualizar") { store.update(record) }
                        .buttonStyle(.borderedProminent)
                }
                Button("Quitar") { store.uninstall(record) }
                    .buttonStyle(.bordered).tint(.red)
            }
        } else {
            HStack(spacing: 6) {
                if recipe.bin != nil {
                    Button("Instalar") { store.install(recipe, variant: "bin") }
                        .buttonStyle(.borderedProminent)
                }
                if recipe.git != nil {
                    Button(recipe.bin != nil ? "git" : "Compilar") { store.install(recipe, variant: "git") }
                        .buttonStyle(.bordered)
                }
            }
        }
    }
}

// MARK: - Installed

struct InstalledView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .bottom) {
                    SectionTitle(
                        eyebrow: "cellar // \(store.status?.root ?? "~/.homeintosh")",
                        title: "\(store.installed.count) paquetes instalados",
                        subtitle: "Los enlaces viven en \(store.status?.bin ?? "~/.homeintosh/bin"). Quita un paquete sin afectar al catálogo."
                    )
                    Spacer()
                    Button {
                        store.refreshRepositories()
                    } label: {
                        Label("Sincronizar repos", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.bordered)
                }

                if store.installed.isEmpty {
                    EmptyState(
                        title: "Esta Mac está limpia.",
                        message: "Instala algo desde Descubrir y aparecerá aquí con su variante, versión y binarios enlazados.",
                        actionTitle: "Ver recetas",
                        action: { store.view = .discover }
                    )
                } else {
                    VStack(spacing: 8) {
                        ForEach(store.installed) { record in
                            InstalledRow(record: record)
                        }
                    }
                }
            }
            .padding(26)
        }
    }
}

struct InstalledRow: View {
    @EnvironmentObject private var store: Store
    let record: InstallRecord

    private var recipe: Recipe? { store.recipes.first { $0.id == record.id } }
    private var updateAvailable: Bool {
        guard let recipe else { return false }
        return !recipe.version.isEmpty && recipe.version != record.version
    }

    var body: some View {
        HStack(spacing: 13) {
            if let recipe {
                HintIcon(recipe: recipe, size: 38)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 9).fill(Hint.panel2)
                    RoundedRectangle(cornerRadius: 9).strokeBorder(Hint.line)
                    Image(systemName: "shippingbox").foregroundStyle(Hint.muted)
                }
                .frame(width: 38, height: 38)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(recipe?.name ?? record.id)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Hint.text)
                    if updateAvailable {
                        Text("UPDATE")
                            .font(.system(size: 8, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Hint.amber)
                    }
                }
                Text(record.path)
                    .font(Hint.monoSmall)
                    .foregroundStyle(Hint.muted2)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            VariantChip(variant: record.variant)
            Text("v\(record.version)")
                .font(Hint.monoSmall)
                .foregroundStyle(Hint.cream)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Hint.panel2)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Hint.line))
                .clipShape(RoundedRectangle(cornerRadius: 4))
            if updateAvailable {
                Button("Actualizar") { store.update(record) }
                    .buttonStyle(.borderedProminent)
            }
            Button("Quitar") { store.uninstall(record) }
                .buttonStyle(.bordered).tint(.red)
        }
        .padding(.horizontal, 15)
        .frame(height: 62)
        .background(RoundedRectangle(cornerRadius: 12).fill(Hint.panel))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Hint.line, lineWidth: 1))
    }
}

// MARK: - Activity

struct ActivityView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SectionTitle(
                    eyebrow: "Actividad local",
                    title: "Progreso en vivo",
                    subtitle: "El progreso se comparte con la página abierta en este Mac mediante el WebSocket local."
                )

                if store.jobs.isEmpty {
                    EmptyState(
                        title: "Sin actividad todavía.",
                        message: "Instala, actualiza o quita un paquete y verás la cola de trabajos con su progreso y log."
                    )
                } else {
                    VStack(spacing: 8) {
                        ForEach(store.jobs) { job in
                            JobRow(job: job)
                        }
                    }
                }
            }
            .padding(26)
        }
    }
}

struct JobRow: View {
    let job: Job
    @State private var expanded = false

    private var tint: Color {
        if job.isFailed { return Hint.red }
        if job.status == "done" { return Hint.limeDim }
        return Hint.lime
    }

    private var label: String {
        switch job.status {
        case "running": return "EN CURSO"
        case "queued": return "EN COLA"
        case "done": return job.action == "uninstall" ? "ELIMINADO" : "LISTO"
        default: return "ERROR"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text(job.recipe_name.isEmpty ? job.recipe_id : job.recipe_name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Hint.text)
                Text(job.action)
                    .font(Hint.monoSmall)
                    .foregroundStyle(Hint.muted2)
                if let variant = job.variant {
                    VariantChip(variant: variant)
                }
                Spacer()
                Text(RelativeTime.since(job.started_at))
                    .font(Hint.monoSmall)
                    .foregroundStyle(Hint.muted2)
                Text(label)
                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                    .tracking(0.6)
                    .foregroundStyle(tint)
            }
            ProgressLine(value: job.status == "queued" ? 0.02 : job.progress, failed: job.isFailed)
            HStack(spacing: 8) {
                Text(job.stage.isEmpty ? "…" : job.stage)
                    .font(Hint.monoSmall)
                    .foregroundStyle(Hint.muted)
                    .lineLimit(1)
                if job.progress > 0, job.isActive {
                    Text("\(Int(job.progress * 100))%")
                        .font(Hint.monoSmall)
                        .foregroundStyle(Hint.lime)
                }
                Spacer()
                if !job.log.isEmpty {
                    Button(expanded ? "Ocultar log" : "Ver log") {
                        withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() }
                    }
                    .buttonStyle(.plain)
                    .font(Hint.monoSmall)
                    .foregroundStyle(Hint.limeDim)
                }
            }
            if !job.message.isEmpty, job.status == "done" || job.isFailed {
                Text(job.message)
                    .font(Hint.monoSmall)
                    .foregroundStyle(job.isFailed ? Hint.red : Hint.muted2)
            }
            if expanded {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(job.log.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Hint.muted2)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(10)
                }
                .frame(maxHeight: 160)
                .background(Color.black.opacity(0.35))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Hint.line))
                .clipShape(RoundedRectangle(cornerRadius: 7))
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Hint.panel))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Hint.line, lineWidth: 1))
    }
}

// MARK: - Connection

struct ConnectionView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SectionTitle(
                    eyebrow: "Homeintosh",
                    title: "Este Mac y el catálogo",
                    subtitle: "La app administra este Mac. La página pública se conecta únicamente al daemon local por localhost; no comparte acceso con otros Macs."
                )
                daemonCard
                catalogCard
                reposCard
            }
            .padding(26)
        }
    }

    private var daemonCard: some View {
        Panel {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Text("Daemon local")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Hint.text)
                    Spacer()
                    HStack(spacing: 6) {
                        StatusDot(online: store.daemonOnline)
                        Text(store.daemonOnline ? "ONLINE" : "OFFLINE")
                            .font(Hint.monoSmall)
                            .foregroundStyle(store.daemonOnline ? Hint.lime : Hint.red)
                    }
                }
                if let status = store.status {
                    let rows: [(String, String)] = [
                        ("versión", status.version),
                        ("root", status.root),
                        ("bin", status.bin),
                        ("recetas", "\(status.recipes)"),
                        ("instalados", "\(status.installed)"),
                        ("uptime", RelativeTime.since(status.started_at)),
                    ]
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), alignment: .leading)], alignment: .leading, spacing: 10) {
                        ForEach(rows, id: \.0) { key, value in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(key.uppercased())
                                    .font(Hint.monoSmall)
                                    .tracking(0.8)
                                    .foregroundStyle(Hint.muted2)
                                Text(value)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Hint.cream)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                } else {
                    Text("El daemon aún no responde. Se arranca solo al abrir la app si el binario está disponible.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Hint.muted)
                }
            }
        }
    }

    private var catalogCard: some View {
        Panel {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Text("Catálogo público")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Hint.text)
                    Spacer()
                    Label("Solo recetas", systemImage: "checkmark.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    Image(systemName: "globe.americas.fill")
                        .foregroundStyle(Hint.lime)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(store.status?.cloud.url ?? "https://homeintosh.thecastledev.es")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Hint.text)
                        Text("La web no recibe una lista de Macs conectadas")
                            .font(.system(size: 11))
                            .foregroundStyle(Hint.muted)
                    }
                    Spacer()
                    Button("Sincronizar ahora") { store.refreshRepositories() }
                        .buttonStyle(.bordered)
                }
            }
        }
    }

    private var reposCard: some View {
        Panel {
            VStack(alignment: .leading, spacing: 13) {
                Text("Repositorios")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Hint.text)

                ForEach(store.config?.repos ?? []) { repo in
                    HStack(spacing: 10) {
                        Image(systemName: "externaldrive.connected.to.line.below")
                            .foregroundStyle(Hint.limeDim)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(repo.name)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Hint.text)
                            Text(repo.url)
                                .font(Hint.monoSmall)
                                .foregroundStyle(Hint.muted2)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Text(repo.kind.lowercased())
                            .font(Hint.monoSmall)
                            .foregroundStyle(Hint.muted)
                        Text("\(repo.recipe_count)")
                            .font(Hint.monoSmall)
                            .foregroundStyle(Hint.cream)
                        Button {
                            store.removeRepository(repo)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered).tint(.red)
                    }
                    .padding(.vertical, 4)
                }

                HStack(spacing: 10) {
                    field("Añadir repo", text: $store.repoURL, placeholder: "https://github.com/tu/tap o https://…/repo.json")
                    Button {
                        store.addRepository()
                    } label: {
                        Label("Añadir", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.addingRepo)
                }
            }
        }
    }

    private func field(_ label: String, text: Binding<String>, placeholder: String, secure: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Group {
                if secure {
                    SecureField(placeholder, text: text)
                } else {
                    TextField(placeholder, text: text)
                }
            }
            .textFieldStyle(.roundedBorder)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Detail sheet

struct RecipeDetailView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    let recipe: Recipe

    private var record: InstallRecord? { store.installedRecord(for: recipe.id) }
    private var job: Job? { store.activeJob(for: recipe.id) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    actions
                    metadata
                    Rectangle().fill(Hint.line).frame(height: 1)
                    markdown
                }
                .padding(26)
            }
            Rectangle().fill(Hint.line).frame(height: 1)
            HStack {
                Text("Actualizado \(RelativeTime.since(recipe.version.isEmpty ? 0 : UInt64(Date().timeIntervalSince1970)))")
                    .font(Hint.monoSmall)
                    .foregroundStyle(Hint.muted2)
                    .opacity(0)
                Spacer()
                Button("Cerrar") { dismiss() }
                    .buttonStyle(.bordered)
            }
            .padding(.horizontal, 22)
            .frame(height: 54)
        }
        .frame(width: 760, height: 660)
        .background(Hint.bg)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 15) {
            HintIcon(recipe: recipe, size: 62)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(recipe.name)
                        .font(.system(size: 27, weight: .semibold))
                        .foregroundStyle(Hint.text)
                    Text("v\(recipe.version)")
                        .font(Hint.mono)
                        .foregroundStyle(Hint.muted)
                }
                HStack(spacing: 7) {
                    if !recipe.creator.isEmpty {
                        Text(recipe.creator)
                            .foregroundStyle(Hint.muted)
                    }
                    Text("·").foregroundStyle(Hint.muted2)
                    Text(recipe.id)
                        .font(Hint.monoSmall)
                        .foregroundStyle(Hint.muted2)
                    if let homepage = recipe.homepage, let url = URL(string: homepage) {
                        Text("·").foregroundStyle(Hint.muted2)
                        Link("web ↗", destination: url)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Hint.lime)
                    }
                }
                .font(.system(size: 12))
            }
            Spacer()
            if let job {
                VStack(alignment: .trailing, spacing: 4) {
                    Text(job.status.uppercased())
                        .font(Hint.monoSmall)
                        .foregroundStyle(job.isFailed ? Hint.red : Hint.lime)
                    ProgressLine(value: job.progress, failed: job.isFailed)
                        .frame(width: 120)
                }
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if let record {
                if recipe.version != record.version {
                    Button {
                        store.update(record)
                    } label: {
                        Label("Actualizar a v\(recipe.version)", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button {
                    store.uninstall(record)
                } label: {
                    Label("Quitar", systemImage: "trash")
                }
                .buttonStyle(.bordered).tint(.red)
            } else {
                if recipe.bin != nil {
                    Button {
                        store.install(recipe, variant: "bin")
                    } label: {
                        Label("Instalar bin", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(.borderedProminent)
                }
                if recipe.git != nil {
                    Button {
                        store.install(recipe, variant: "git")
                    } label: {
                        Label("Compilar git", systemImage: "hammer")
                    }
                    .buttonStyle(.bordered)
                }
            }
            Spacer()
        }
    }

    private var metadata: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 12) {
            meta("versión", recipe.version)
            meta("licencia", recipe.license ?? "—")
            meta("tags", recipe.tags.isEmpty ? "—" : recipe.tags.joined(separator: ", "))
            meta("origen", recipe.source ?? "hub")
            if let bin = recipe.bin {
                meta("bin url", bin.url)
            }
            if let git = recipe.git {
                meta("git rev", git.rev ?? "HEAD")
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 11).fill(Hint.panel))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Hint.line))
    }

    private func meta(_ key: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(key.uppercased())
                .font(Hint.monoSmall)
                .tracking(0.8)
                .foregroundStyle(Hint.muted2)
            Text(value)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(Hint.cream)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    private var markdown: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !recipe.description.isEmpty {
                Text(recipe.description)
                    .font(.system(size: 14))
                    .foregroundStyle(Hint.muted)
            }
            if let attributed = try? AttributedString(
                markdown: recipe.readme,
                options: .init(interpretedSyntax: .full)
            ) {
                Text(attributed)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Hint.text)
                    .textSelection(.enabled)
                    .tint(Hint.lime)
            } else {
                Text(recipe.readme)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Hint.text)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Toast

struct ToastView: View {
    let toast: Store.Toast

    private var tint: Color {
        switch toast.kind {
        case .info: return Hint.cream
        case .success: return Hint.lime
        case .error: return Hint.red
        }
    }

    private var symbol: String {
        switch toast.kind {
        case .info: return "info.circle"
        case .success: return "checkmark.circle"
        case .error: return "exclamationmark.triangle"
        }
    }

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
            Text(toast.message)
                .font(.system(size: 12.5))
                .foregroundStyle(Hint.text)
                .lineLimit(2)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 11)
                .fill(Hint.panel2)
                .shadow(color: .black.opacity(0.4), radius: 16, y: 6)
        )
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(tint.opacity(0.35)))
        .frame(maxWidth: 520)
    }
}
