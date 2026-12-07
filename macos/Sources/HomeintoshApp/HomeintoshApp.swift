import SwiftUI

@main
struct HomeintoshApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        WindowGroup("Homeintosh") {
            ContentView()
                .environmentObject(store)
                .task {
                    await store.start()
                }
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unifiedCompact)
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Homeintosh") {
                Button("Sincronizar repositorios") {
                    store.refreshRepositories()
                }
                .keyboardShortcut("r", modifiers: [.command])
                Button("Descubrir") { store.view = .discover }
                    .keyboardShortcut("1", modifiers: [.command])
                Button("Instalados") { store.view = .installed }
                    .keyboardShortcut("2", modifiers: [.command])
                Button("Actividad") { store.view = .activity }
                    .keyboardShortcut("3", modifiers: [.command])
                Button("Conexión") { store.view = .connection }
                    .keyboardShortcut("4", modifiers: [.command])
            }
        }
    }
}
