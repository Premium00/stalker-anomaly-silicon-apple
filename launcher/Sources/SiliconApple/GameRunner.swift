import Foundation

/// Starts the engine on our game folder and state root, with the engine's own launcher skipped.
enum GameRunner {
    static func play(paths: Paths, modded: Bool, hud: Bool = false, extraArgs: [String] = []) throws -> Process {
        guard let engine = Paths.engineExecutable else {
            throw LauncherError.message("The game engine is missing from the app. Download stalker-anomaly-silicon-apple again.")
        }
        try paths.ensure()
        try writeCommandLine(paths: paths, modded: modded)
        RecommendedSettings.enforce(paths: paths)

        let process = Process()
        process.executableURL = engine
        process.arguments = ["--data-root", paths.game.path, "--no-launcher"] + (modded ? [] : ["--mods-off"]) + extraArgs
        var env = ProcessInfo.processInfo.environment
        env["ANOMALY_STATE_ROOT"] = paths.state.path
        if hud { env["MTL_HUD_ENABLED"] = "1" } else { env.removeValue(forKey: "MTL_HUD_ENABLED") }
        process.environment = env

        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let logURL = paths.logs.appendingPathComponent("game-\(stamp).log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            process.standardOutput = handle
            process.standardError = handle
        }
        try process.run()
        return process
    }

    /// `commandline.txt` of the engine's shell. Modded play uses the PC graphics menu (no device
    /// profile), because shader mods such as Screen Space Shaders need settings the profile locks.
    private static func writeCommandLine(paths: Paths, modded: Bool) throws {
        let url = paths.engineSupport.appendingPathComponent("commandline.txt")
        let marker = "# managed by stalker-anomaly-silicon-apple"
        var lines = ((try? String(contentsOf: url, encoding: .utf8)) ?? "")
            .components(separatedBy: .newlines)
        // Keep the user's own lines; replace ours.
        if let i = lines.firstIndex(of: marker) { lines = Array(lines[..<i]) }
        while lines.last?.isEmpty == true { lines.removeLast() }
        if modded { lines += [marker, "--graphics-profile none"] }
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
