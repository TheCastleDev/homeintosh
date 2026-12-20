import SwiftUI

private func versionsDiffer(_ latest: String, _ installed: String) -> Bool {
    let normalize: (String) -> String = { value in
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("v") || trimmed.hasPrefix("V") ? String(trimmed.dropFirst()) : trimmed
    }
    return normalize(latest) != normalize(installed)
}

struct ContentView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 220, ideal: 248, max: 285)
        } detail: {
            DetailView()
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 1060, minHeight: 720)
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
            Section {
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
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 12) {
                HomeintoshMark(size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Homeintosh")
                        .font(.headline)
                    Text("Software para tu Mac")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .background(.ultraThinMaterial)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.tint)
                        .frame(width: 34, height: 34)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Este Mac")
                            .font(.subheadline.weight(.semibold))
                        Text(store.daemonOnline ? "Daemon conectado" : "Daemon detenido")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Circle()
                        .fill(store.daemonOnline ? Color.green : Color.secondary.opacity(0.45))
                        .frame(width: 8, height: 8)
                }
                Label(catalogLabel, systemImage: "books.vertical")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(.ultraThinMaterial)
        }
    }

    private var catalogLabel: String {
        store.status?.cloud.configured == true ? "Catálogo Homeintosh" : "Catálogo sin configurar"
    }

}

struct DockerView: View {
    @EnvironmentObject private var store: Store

    private var ready: Bool { store.dockerStatus.map { $0.installed && $0.configured } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 7) {
                Text("ENTORNO LOCAL")
                    .font(Hint.monoSmall)
                    .tracking(1.2)
                    .foregroundStyle(Hint.lime)
                Text("Docker")
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                Text("Comprueba Docker Desktop en este Mac. Homeintosh solo consulta el daemon local.")
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 16) {
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(Color.blue)
                    .frame(width: 58, height: 58)
                    .background(Color.blue.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
                VStack(alignment: .leading, spacing: 5) {
                    Text(store.dockerStatus == nil ? "Estado de Docker sin comprobar" : ready ? "Docker está instalado y listo" : "Docker no está listo")
                        .font(.headline)
                    Text(store.dockerStatus == nil
                         ? "La comprobación se ejecuta en este equipo."
                         : ready ? "El daemon Docker local responde correctamente." : "Se abrirá la receta de Docker para instalarlo o configurarlo.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Comprobar Docker") { store.refreshDocker() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(22)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            Spacer()
        }
        .padding(30)
        .onAppear { store.refreshDocker() }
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
                case .docker: DockerView()
                case .installed: InstalledView()
                case .activity: ActivityView()
                case .connection: ConnectionView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle(store.view.title)
        .toolbarBackground(.ultraThinMaterial, for: .windowToolbar)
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
                    Label("Sincronizar", systemImage: "arrow.triangle.2.circlepath")
                }
                .help("Sincronizar recetas")
            }
            ToolbarItem(placement: .automatic) {
                Label("Mac Intel", systemImage: "desktopcomputer")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .help("La app solo administra este Mac")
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
            VStack(alignment: .leading, spacing: 24) {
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
            .padding(28)
        }
    }

    private var hero: some View {
        ZStack(alignment: .topTrailing) {
            Circle()
                .fill(Color.accentColor.opacity(0.12))
                .frame(width: 230, height: 230)
                .blur(radius: 28)
                .offset(x: 66, y: -106)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("HOMEINTOSH  ·  PARA MAC INTEL", systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                            .tracking(1.0)
                            .foregroundStyle(.tint)
                        Text("Tu próximo\nsoftware favorito.")
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .tracking(-0.7)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Descubre, instala y mantén tus herramientas en un solo lugar.")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 500, alignment: .leading)
                    }
                    Spacer(minLength: 0)
                    HomeintoshMark(size: 92)
                        .padding(.top, 16)
                }

                HStack(spacing: 10) {
                    HeroMetric(value: "\(store.recipes.count)", title: "Recetas", symbol: "square.grid.2x2")
                    HeroMetric(value: "\(store.installed.count)", title: "Instaladas", symbol: "checkmark.app")
                    HeroMetric(value: store.daemonOnline ? "Activo" : "Inactivo", title: "Este Mac", symbol: "desktopcomputer")
                }
            }
            .padding(26)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(.white.opacity(0.42), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.08), radius: 24, y: 10)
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
            .frame(width: 300)
        }
    }
}

struct HeroMetric: View {
    let value: String
    let title: String
    let symbol: String

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.tint)
                .frame(width: 32, height: 32)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: 170, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.36), lineWidth: 1)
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
    @State private var hovering = false
    let recipe: Recipe

    private var record: InstallRecord? { store.installedRecord(for: recipe.id) }
    private var job: Job? { store.activeJob(for: recipe.id) }
    private var busy: Bool { store.busyIDs.contains(recipe.id) || job != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 11) {
                HintIcon(recipe: recipe, size: 54)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(recipe.name)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if record != nil {
                            Label("Instalado", systemImage: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(recipe.creator.isEmpty ? recipe.id : recipe.creator)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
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
                .font(.callout)
                .foregroundStyle(.secondary)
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
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(hovering ? Color.accentColor.opacity(0.38) : .white.opacity(0.42), lineWidth: 1)
        }
        .shadow(color: .black.opacity(hovering ? 0.11 : 0.045), radius: hovering ? 18 : 10, y: hovering ? 8 : 4)
        .scaleEffect(hovering ? 1.012 : 1)
        .animation(.easeOut(duration: 0.16), value: hovering)
        .contentShape(Rectangle())
        .onTapGesture { store.selectedRecipe = recipe }
        .onHover { hovering = $0 }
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
                if versionsDiffer(recipe.version, record.version) {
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
                    Button("Instalar desde Git") { store.install(recipe, variant: "git") }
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
                        eyebrow: "TU COLECCIÓN",
                        title: "Aplicaciones instaladas",
                        subtitle: "Gestiona las versiones y los paquetes disponibles en este Mac."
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
        return !recipe.version.isEmpty && versionsDiffer(recipe.version, record.version)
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
                        Label("Actualización", systemImage: "arrow.down.circle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.orange)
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
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.38), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.045), radius: 10, y: 4)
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
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.32)))
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.38), lineWidth: 1))
        .shadow(color: .black.opacity(0.04), radius: 10, y: 4)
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
        .frame(width: 780, height: 680)
        .background(.regularMaterial)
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
                if versionsDiffer(recipe.version, record.version) {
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
                        Label("Instalar desde Git", systemImage: "shippingbox")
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
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.38), lineWidth: 1))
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
