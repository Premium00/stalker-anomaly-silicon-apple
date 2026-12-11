import Foundation

/// Every folder the launcher reads or writes. All of it sits under one root, so removing
/// `~/Library/Application Support/stalker-anomaly-silicon-apple` removes the whole install.
struct Paths {
    let root: URL

    static let standard: Paths = {
        if let override = ProcessInfo.processInfo.environment["SILICONAPPLE_ROOT"], !override.isEmpty {
            return Paths(root: URL(fileURLWithPath: override, isDirectory: true))
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Paths(root: support.appendingPathComponent("stalker-anomaly-silicon-apple", isDirectory: true))
    }()

    var game: URL { root.appendingPathComponent("Anomaly", isDirectory: true) }
    var state: URL { root.appendingPathComponent("state", isDirectory: true) }
    var mods: URL { state.appendingPathComponent("Mods", isDirectory: true) }
    var modlist: URL { mods.appendingPathComponent("modlist.json") }
    var downloads: URL { root.appendingPathComponent("downloads", isDirectory: true) }
    var staging: URL { root.appendingPathComponent(".staging", isDirectory: true) }
    var logs: URL { root.appendingPathComponent("logs", isDirectory: true) }
    var installedPack: URL { root.appendingPathComponent("installed-modpack.json") }
    /// The engine's own settings folder under the state root (commandline.txt lives here).
    var engineSupport: URL { state.appendingPathComponent("Application Support/Anomaly", isDirectory: true) }

    func ensure() throws {
        for dir in [root, state, mods, downloads, staging, logs, engineSupport] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    /// Resources shipped inside the launcher bundle (`Contents/Resources`).
    static var bundleResources: URL { Bundle.main.resourceURL ?? Bundle.main.bundleURL }

    /// A file shipped with the launcher: `Contents/Resources/<name>` in the app, or SwiftPM's resource
    /// bundle next to the executable in a development build. (`Bundle.module` is not used: in an app
    /// it looks in the wrong place and stops the process when the bundle is not found.)
    static func resource(_ name: String) -> URL? {
        let fm = FileManager.default
        let exeDir = Bundle.main.executableURL?.deletingLastPathComponent()
        let candidates = [
            bundleResources.appendingPathComponent(name),
            exeDir?.appendingPathComponent("SiliconApple_SiliconApple.bundle/Resources/\(name)"),
            exeDir?.appendingPathComponent("SiliconApple_SiliconApple.bundle/Contents/Resources/Resources/\(name)"),
        ].compactMap { $0 }
        return candidates.first { fm.fileExists(atPath: $0.path) }
    }

    /// The engine app: inside our bundle in a release, or SILICONAPPLE_ENGINE for development.
    static var engineExecutable: URL? {
        let fm = FileManager.default
        if let env = ProcessInfo.processInfo.environment["SILICONAPPLE_ENGINE"], fm.isExecutableFile(atPath: env) {
            return URL(fileURLWithPath: env)
        }
        let inside = bundleResources.appendingPathComponent("anomaly.app/Contents/MacOS/anomaly")
        return fm.isExecutableFile(atPath: inside.path) ? inside : nil
    }

    /// 7-Zip: inside our bundle, else Homebrew's.
    static var sevenZip: URL? {
        let fm = FileManager.default
        for candidate in [bundleResources.appendingPathComponent("7zz").path, "/opt/homebrew/bin/7zz", "/usr/local/bin/7zz"]
        where fm.isExecutableFile(atPath: candidate) {
            return URL(fileURLWithPath: candidate)
        }
        return nil
    }
}
