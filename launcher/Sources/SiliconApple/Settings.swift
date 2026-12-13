import Foundation

/// The recommended game settings: the modpack author's own `user.ltx` (engine and graphics) and
/// `axr_options.ltx` (MCM: Screen Space Shaders, weapon mods...), shipped in the fixes folder.
struct RecommendedSettings {
    let paths: Paths
    let log: (String) -> Void
    private let fm = FileManager.default

    var appdata: URL { paths.engineSupport.appendingPathComponent("appdata", isDirectory: true) }

    /// First install: copies the files the player does not have yet.
    func installIfMissing(from fixes: URL) throws {
        try fm.createDirectory(at: appdata, withIntermediateDirectories: true)
        for name in ["user.ltx", "axr_options.ltx"] {
            let src = fixes.appendingPathComponent("settings/\(name)")
            let dst = appdata.appendingPathComponent(name)
            guard fm.fileExists(atPath: src.path), !fm.fileExists(atPath: dst.path) else { continue }
            try fm.copyItem(at: src, to: dst)
            log("Recommended settings: \(name)")
        }
    }

    /// The button: overwrites the settings with the recommended ones, keeping the player's key
    /// bindings and resolution. The old files are kept as `.bak-<time>`.
    func apply(from fixes: URL) throws {
        try fm.createDirectory(at: appdata, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970)
        for name in ["user.ltx", "axr_options.ltx"] {
            let src = fixes.appendingPathComponent("settings/\(name)")
            let dst = appdata.appendingPathComponent(name)
            guard fm.fileExists(atPath: src.path) else { continue }
            var text = try String(contentsOf: src, encoding: .utf8)
            if fm.fileExists(atPath: dst.path) {
                let old = (try? String(contentsOf: dst, encoding: .utf8)) ?? ""
                if name == "user.ltx" {
                    let keep = old.split(separator: "\n").filter { isPersonal($0) }
                    let rest = text.split(separator: "\n").filter { !isPersonal($0) }
                    text = (rest + keep).joined(separator: "\n") + "\n"
                }
                if text == old { continue }
                try fm.copyItem(at: dst, to: appdata.appendingPathComponent("\(name).bak-\(stamp)"))
            }
            try text.write(to: dst, atomically: true, encoding: .utf8)
            log("Recommended settings applied: \(name)")
        }
    }

    /// Settings the build is tested with, set again before every start whatever the player chose:
    /// `r2_exp_donttest_shad on`. Without a user.ltx the engine already starts with it (patches/engine/0009).
    static let forced: [(String, String)] = [("r2_exp_donttest_shad", "on")]

    static func enforce(paths: Paths) {
        let url = paths.engineSupport.appendingPathComponent("appdata/user.ltx")
        guard let old = try? String(contentsOf: url, encoding: .utf8) else { return }
        let newline = old.contains("\r\n") ? "\r\n" : "\n"
        var lines = old.components(separatedBy: newline)
        for (key, value) in forced {
            let line = "\(key) \(value)"
            if let i = lines.firstIndex(where: { $0.split(separator: " ").first.map(String.init) == key }) {
                lines[i] = line
            } else {
                let at = lines.last == "" ? lines.count - 1 : lines.count
                lines.insert(line, at: at)
            }
        }
        let text = lines.joined(separator: newline)
        if text != old { try? text.write(to: url, atomically: true, encoding: .utf8) }
    }

    /// Controls and screen mode stay the player's own.
    private func isPersonal(_ line: Substring) -> Bool {
        let key = line.split(separator: " ").first.map(String.init) ?? ""
        return key.hasPrefix("bind") || key == "unbindall" || key == "vid_mode" || key == "default_controls"
    }
}
