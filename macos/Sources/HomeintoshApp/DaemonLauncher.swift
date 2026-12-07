import Foundation

/// Starts `homeintosh serve` when the local daemon is not already running.
@MainActor
final class DaemonLauncher {
    private var process: Process?
    private(set) var lastError: String?

    var isRunning: Bool { process?.isRunning == true }

    func launchIfNeeded(port: Int) async {
        let client = DaemonClient(port: port)
        if await client.health() { return }
        if isRunning { return }
        guard let binary = locateBinary() else {
            lastError = "No encontré el binario homeintosh. Compila el workspace o colócalo en PATH."
            return
        }
        let process = Process()
        process.executableURL = binary
        process.arguments = ["serve", "--port", "\(port)"]
        var environment = ProcessInfo.processInfo.environment
        environment["HOMEINTOSH_PORT"] = "\(port)"
        process.environment = environment
        if let logURL = logFileURL() {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
            if let handle = try? FileHandle(forWritingTo: logURL) {
                process.standardOutput = handle
                process.standardError = handle
            }
        }
        do {
            try process.run()
            self.process = process
            lastError = nil
        } catch {
            lastError = "No pude arrancar el daemon: \(error.localizedDescription)"
        }
    }

    private func locateBinary() -> URL? {
        var candidates: [String] = []
        if let override = ProcessInfo.processInfo.environment["HOMEINTOSH_BIN"], !override.isEmpty {
            candidates.append(override)
        }
        if let resource = Bundle.main.resourceURL {
            candidates.append(resource.appendingPathComponent("homeintosh").path)
        }
        candidates.append(Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/homeintosh").path)
        if let home = ProcessInfo.processInfo.environment["HOME"] {
            candidates.append("\(home)/.homeintosh/bin/homeintosh")
        }
        candidates.append(contentsOf: ["/usr/local/bin/homeintosh", "/opt/homebrew/bin/homeintosh"])
        for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate) {
            return URL(fileURLWithPath: candidate)
        }
        // Last resort: ask the shell where it is.
        let which = Process()
        which.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        which.arguments = ["sh", "-c", "command -v homeintosh"]
        let pipe = Pipe()
        which.standardOutput = pipe
        do {
            try which.run()
            which.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let path = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !path.isEmpty, FileManager.default.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        } catch {
            return nil
        }
        return nil
    }

    private func logFileURL() -> URL? {
        let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent("Logs/Homeintosh", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("daemon.log")
    }
}
