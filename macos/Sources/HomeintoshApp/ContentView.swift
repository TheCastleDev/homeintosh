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
        .preferredColorScheme(.dark)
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
        VStack(alignment: .leading, spacing: 0) {
            brand
                .padding(.horizontal, 18)
                .padding(.top, 20)
                .padding(.bottom, 24)

            VStack(spacing: 3) {
                ForEach(SidebarItem.allCases) { item in
                    Button {
                        store.view = item
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 13, weight: .medium))
                                .frame(width: 18)
                            Text(item.title)
                                .font(.system(size: 13, weight: .medium))
                            Spacer()
                            if item == .activity, !store.activeJobs.isEmpty {
                                Text("\(store.activeJobs.count)")
                                    .font(Hint.monoSmall)
                                    .foregroundStyle(Hint.bg)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Hint.lime)
                                    .clipShape(Capsule())
                            }
                        }
                        .foregroundStyle(store.view == item ? Hint.lime : Hint.muted)
                        .padding(.horizontal, 11)
                        .frame(height: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(store.view == item ? Hint.lime.opacity(0.09) : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(store.view == item ? Hint.lime.opacity(0.16) : .clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    StatusDot(online: store.daemonOnline)
                    Text(store.daemonOnline ? "daemon local" : "daemon parado")
                        .font(Hint.monoSmall)
                        .tracking(0.8)
                        .foregroundStyle(store.daemonOnline ? Hint.text : Hint.muted2)
                    Spacer()
                    if let status = store.status {
                        Text("v\(status.version)")
                            .font(Hint.monoSmall)
                            .foregroundStyle(Hint.muted2)
                    }
                }
                HStack(spacing: 8) {
                    StatusDot(online: store.status?.cloud.connected ?? false)
                    Text(hubLabel)
                        .font(Hint.monoSmall)
                        .tracking(0.6)
                        .foregroundStyle(Hint.muted2)
                        .lineLimit(1)
                }
            }
            .padding(12)
            .background(Hint.panel.opacity(0.7))
            .overlay(alignment: .top) { Rectangle().fill(Hint.line).frame(height: 1) }
        }
        .background(Hint.bgSoft)
    }

    private var hubLabel: String {
        guard let cloud = store.status?.cloud else { return "hub sin configurar" }
        if !cloud.configured { return "hub sin configurar" }
        return cloud.connected ? "hub conectado" : "hub reconectando"
    }

    private var brand: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Hint.lime.opacity(0.06))
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Hint.lime.opacity(0.5), lineWidth: 1)
                Image(systemName: "house")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Hint.lime)
            }
            .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 0) {
                Text("homeintosh")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Hint.text)
                Text("taps for intel macs")
                    .font(Hint.monoSmall)
                    .tracking(0.6)
                    .foregroundStyle(Hint.muted2)
            }
        }
    }
}

// MARK: - Detail router

struct DetailView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Hint.line).frame(height: 1)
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
        .background(Hint.bg)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(eyebrow)
                    .font(Hint.monoSmall)
                    .tracking(1.6)
                    .foregroundStyle(Hint.limeDim)
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Hint.text)
            }
            Spacer()
            if !store.activeJobs.isEmpty {
                Button {
                    store.view = .activity
                } label: {
                    HStack(spacing: 7) {
                        ProgressView().controlSize(.small).tint(Hint.lime)
                        Text("\(store.activeJobs.count) en curso")
                            .font(Hint.monoSmall)
                    }
                    .foregroundStyle(Hint.lime)
                }
                .buttonStyle(.plain)
            }
            if store.starting {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("arrancando daemon…")
                        .font(Hint.monoSmall)
                        .foregroundStyle(Hint.muted)
                }
            } else if !store.daemonOnline {
                Button {
                    Task { await store.start() }
                } label: {
                    Label("Reintentar daemon", systemImage: "arrow.clockwise")
                }
                .buttonStyle(GhostButtonStyle())
            }
            Button {
                store.refreshRepositories()
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 13))
            }
            .buttonStyle(GhostButtonStyle())
            .help("Sincronizar repositorios")
        }
        .padding(.horizontal, 26)
        .frame(height: 62)
        .background(Hint.bgSoft)
    }

    private var title: String {
        switch store.view {
        case .discover: return "Recetas del hub"
        case .installed: return "Instalado en esta Mac"
        case .activity: return "Trabajos y progreso"
        case .connection: return "Daemon, hub y repositorios"
        }
    }

    private var eyebrow: String {
        switch store.view {
        case .discover: return "homeintosh // discover"
        case .installed: return "~/.homeintosh/cellar"
        case .activity: return "jobs // live"
        case .connection: return "config // websocket"
        }
    }
}

// MARK: - Discover

struct DiscoverView: View {
    @EnvironmentObject private var store: Store
    @State private var hovered: String?

    private let columns = [GridItem(.adaptive(minimum: 305, maximum: 420), spacing: 14, alignment: .top)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                hero
                toolbar
                if store.visibleRecipes.isEmpty {
                    EmptyState(
                        title: store.recipes.isEmpty ? "El tap está vacío." : "Ninguna receta coincide.",
                        message: store.recipes.isEmpty
                            ? "Publica una receta desde el hub web y aparecerá aquí en la siguiente sincronización."
                            : "Prueba con otro término o cambia el filtro.",
                        actionTitle: store.recipes.isEmpty ? "Ir a conexión" : nil,
                        action: store.recipes.isEmpty ? { store.view = .connection } : nil
                    )
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                        ForEach(store.visibleRecipes) { recipe in
                            RecipeCard(recipe: recipe, hovered: hovered == recipe.id)
                                .onHover { inside in
                                    hovered = inside ? recipe.id : (hovered == recipe.id ? nil : hovered)
                                }
                        }
                    }
                }
            }
            .padding(26)
        }
    }

    private var hero: some View {
        HStack(alignment: .top, spacing: 26) {
            VStack(alignment: .leading, spacing: 12) {
                Text("El software de tu Intel Mac, sin ceremonia.")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Hint.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Recetas bin para bajar el binario y git para compilar desde la fuente. El hub manda, tu Mac ejecuta y aquí ves cada kilobyte.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(Hint.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 560, alignment: .leading)
                HStack(spacing: 26) {
                    stat("\(store.recipes.count)", "recetas")
                    stat("\(store.installed.count)", "instaladas")
                    stat(store.daemonOnline ? "online" : "offline", "daemon", tint: store.daemonOnline ? Hint.lime : Hint.red)
                }
                .padding(.top, 6)
            }
            Spacer(minLength: 0)
            TerminalCard()
                .frame(width: 300)
                .opacity(store.daemonOnline ? 1 : 0.5)
        }
        .padding(22)
        .background(
            HStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 18)
                    .fill(Hint.panel)
                Spacer()
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(Hint.line, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private func stat(_ value: String, _ label: String, tint: Color = Hint.cream) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 19, weight: .regular, design: .monospaced))
                .foregroundStyle(tint)
            Text(label.uppercased())
                .font(Hint.monoSmall)
                .tracking(1.1)
                .foregroundStyle(Hint.muted2)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(Hint.muted2)
                TextField("Buscar por nombre, tag o creador…", text: $store.search)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(Hint.text)
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(Hint.panel)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Hint.line, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .frame(maxWidth: 420)

            Spacer()

            HStack(spacing: 3) {
                ForEach(RecipeFilter.allCases) { filter in
                    Button {
                        store.filter = filter
                    } label: {
                        Text(filter.rawValue)
                            .font(Hint.monoSmall)
                            .tracking(0.5)
                            .foregroundStyle(store.filter == filter ? Hint.bg : Hint.muted)
                            .padding(.horizontal, 10)
                            .frame(height: 27)
                            .background(store.filter == filter ? Hint.lime : Color.clear)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Hint.panel)
            .overlay(Capsule().strokeBorder(Hint.line, lineWidth: 1))
            .clipShape(Capsule())
        }
    }
}

struct TerminalCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Circle().fill(Color(hex: 0x6B4A42)).frame(width: 7, height: 7)
                Circle().fill(Color(hex: 0x6C6240)).frame(width: 7, height: 7)
                Circle().fill(Color(hex: 0x46583C)).frame(width: 7, height: 7)
                Spacer()
                Text("homeintosh — zsh")
                    .font(Hint.monoSmall)
                    .foregroundStyle(Hint.muted2)
            }
            .padding(10)
            .background(Color.white.opacity(0.015))
            .overlay(alignment: .bottom) { Rectangle().fill(Hint.line).frame(height: 1) }

            VStack(alignment: .leading, spacing: 6) {
                line("$ homeintosh install ripgrep", tint: Hint.lime, prefix: true)
                line("→ resolviendo receta …", tint: Hint.muted2)
                line("→ descargando rg-14.1.1.tar.gz", tint: Hint.muted2)
                ProgressLine(value: 0.74)
                    .padding(.vertical, 4)
                line("✓ instalado en ~/.homeintosh/bin/rg", tint: Hint.lime)
                line("$ ▍", tint: Hint.lime, prefix: true)
            }
            .padding(14)
        }
        .background(
            LinearGradient(colors: [Color(hex: 0x0E120D), Color(hex: 0x0A0D09)], startPoint: .top, endPoint: .bottom)
        )
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Hint.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 13))
    }

    private func line(_ text: String, tint: Color, prefix: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(tint)
            .lineLimit(1)
    }
}

struct RecipeCard: View {
    @EnvironmentObject private var store: Store
    let recipe: Recipe
    var hovered: Bool = false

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
                            Text("INSTALADO")
                                .font(.system(size: 8, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Hint.lime)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Hint.lime.opacity(0.08))
                                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Hint.lime.opacity(0.3)))
                                .clipShape(RoundedRectangle(cornerRadius: 3))
                        }
                    }
                    Text(recipe.creator.isEmpty ? recipe.id : recipe.creator)
                        .font(Hint.monoSmall)
                        .foregroundStyle(Hint.muted2)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Text("v\(recipe.version)")
                    .font(Hint.monoSmall)
                    .foregroundStyle(Hint.muted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Hint.line))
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

            Rectangle().fill(Hint.line).frame(height: 1)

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
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(hovered ? Hint.panel2 : Hint.panel)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(hovered ? Hint.lime.opacity(0.32) : Hint.line, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { store.selectedRecipe = recipe }
        .animation(.easeOut(duration: 0.12), value: hovered)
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
                        .buttonStyle(PrimaryButtonStyle())
                }
                Button("Quitar") { store.uninstall(record) }
                    .buttonStyle(GhostButtonStyle(danger: true))
            }
        } else {
            HStack(spacing: 6) {
                if recipe.bin != nil {
                    Button("Instalar") { store.install(recipe, variant: "bin") }
                        .buttonStyle(PrimaryButtonStyle())
                }
                if recipe.git != nil {
                    Button(recipe.bin != nil ? "git" : "Compilar") { store.install(recipe, variant: "git") }
                        .buttonStyle(GhostButtonStyle())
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
                        subtitle: "Los enlaces viven en \(store.status?.bin ?? "~/.homeintosh/bin"). Quita un paquete sin miedo: el hub conserva la receta."
                    )
                    Spacer()
                    Button {
                        store.refreshRepositories()
                    } label: {
                        Label("Sincronizar repos", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(GhostButtonStyle())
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
                    .buttonStyle(PrimaryButtonStyle())
            }
            Button("Quitar") { store.uninstall(record) }
                .buttonStyle(GhostButtonStyle(danger: true))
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
                    eyebrow: "jobs // websocket + api local",
                    title: "Progreso en vivo",
                    subtitle: "Cada descarga, compilación y enlace se reporta aquí y también viaja al hub para que la web lo muestre al instante."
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
                    eyebrow: "config // daemon + cloud",
                    title: "Tu Mac y su hub",
                    subtitle: "El daemon diala hacia Cloudflare por WebSocket, así que funciona detrás de NAT sin abrir puertos. El token de agente autoriza esta Mac."
                )
                daemonCard
                hubCard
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

    private var hubCard: some View {
        Panel {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Text("Hub en la nube")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Hint.text)
                    Spacer()
                    if let cloud = store.status?.cloud, cloud.configured {
                        HStack(spacing: 6) {
                            StatusDot(online: cloud.connected)
                            Text(cloud.connected ? "CONECTADO" : "RECONECTANDO")
                                .font(Hint.monoSmall)
                                .foregroundStyle(cloud.connected ? Hint.lime : Hint.amber)
                        }
                    } else {
                        Text("SIN CONFIGURAR")
                            .font(Hint.monoSmall)
                            .foregroundStyle(Hint.muted2)
                    }
                }

                field("URL del hub", text: $store.hubURL, placeholder: "https://homeintosh.thecastledev.es")
                HStack(spacing: 10) {
                    field("Token de agente", text: $store.hubToken, placeholder: "AGENT_TOKEN", secure: true)
                    field("Nombre de esta Mac", text: $store.hubName, placeholder: "Mac de Alejandro")
                }

                HStack {
                    Button {
                        store.connectHub()
                    } label: {
                        if store.connecting {
                            HStack(spacing: 7) {
                                ProgressView().controlSize(.small).scaleEffect(0.7)
                                Text("Conectando…")
                            }
                        } else {
                            Label("Conectar y sincronizar", systemImage: "bolt.horizontal")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(store.connecting)

                    if let cloud = store.status?.cloud, cloud.configured, let url = cloud.url {
                        Text(url)
                            .font(Hint.monoSmall)
                            .foregroundStyle(Hint.muted2)
                            .lineLimit(1)
                    }
                    Spacer()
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
                        .buttonStyle(GhostButtonStyle(danger: true))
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
                    .buttonStyle(GhostButtonStyle())
                    .disabled(store.addingRepo)
                }
            }
        }
    }

    private func field(_ label: String, text: Binding<String>, placeholder: String, secure: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label.uppercased())
                .font(Hint.monoSmall)
                .tracking(0.8)
                .foregroundStyle(Hint.muted2)
            Group {
                if secure {
                    SecureField(placeholder, text: text)
                } else {
                    TextField(placeholder, text: text)
                }
            }
            .textFieldStyle(.plain)
            .font(.system(size: 12.5))
            .foregroundStyle(Hint.text)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Color.black.opacity(0.3))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Hint.line))
            .clipShape(RoundedRectangle(cornerRadius: 8))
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
                    .buttonStyle(GhostButtonStyle())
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
                    .buttonStyle(PrimaryButtonStyle())
                }
                Button {
                    store.uninstall(record)
                } label: {
                    Label("Quitar", systemImage: "trash")
                }
                .buttonStyle(GhostButtonStyle(danger: true))
            } else {
                if recipe.bin != nil {
                    Button {
                        store.install(recipe, variant: "bin")
                    } label: {
                        Label("Instalar bin", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
                if recipe.git != nil {
                    Button {
                        store.install(recipe, variant: "git")
                    } label: {
                        Label("Compilar git", systemImage: "hammer")
                    }
                    .buttonStyle(GhostButtonStyle())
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
