import AppKit

/// The recommended game settings: the modpack author's own `user.ltx` (engine and graphics) and
/// `axr_options.ltx` (MCM: Screen Space Shaders, weapon mods...), shipped in the fixes folder.
struct RecommendedSettings {
    let paths: Paths
    let log: (String) -> Void
    private let fm = FileManager.default

    var appdata: URL { paths.engineSupport.appendingPathComponent("appdata", isDirectory: true) }

    /// Marks an install that has had the recommended settings once; the player's own changes are left alone after it.
    private var marker: URL { appdata.appendingPathComponent(".recommended-settings") }

    /// The modpack's first install: the recommended settings once, whatever an earlier vanilla start left.
    func applyOnce(from fixes: URL) throws {
        guard !fm.fileExists(atPath: marker.path) else { return }
        try apply(from: fixes)
    }

    /// First install and the switch: overwrites the settings with the recommended ones and fits them to the screen,
    /// keeping the player's key bindings. The old files are kept as `.bak-<time>`.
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
        if let screen = ScreenFit.main() { fit(screen) }
        fm.createFile(atPath: marker.path, contents: nil)
    }

    /// The game window covers the screen it opens on, so `vid_mode` is that screen's pixels, and `r__render_scale`
    /// keeps the 3D scene near 1080p on a Retina or 4K screen (`ScreenFit`): such a screen would otherwise cost
    /// 3 to 4 times the GPU work of a 1080p one.
    func fit(_ screen: ScreenFit) {
        let values = [("vid_mode", screen.mode), ("r__render_scale", ScreenFit.format(screen.renderScale))]
        Self.set(values, in: appdata.appendingPathComponent("user.ltx"))
        log("Screen \(screen.mode): render scale \(values[1].1)")
    }

    /// Settings the build is tested with, set again before every start whatever the player chose:
    /// `r2_exp_donttest_shad on`. Without a user.ltx the engine already starts with it (patches/engine/0009).
    static let forced: [(String, String)] = [("r2_exp_donttest_shad", "on")]

    static func enforce(paths: Paths) {
        set(forced, in: paths.engineSupport.appendingPathComponent("appdata/user.ltx"))
    }

    /// Sets each `key value` line of a user.ltx, adding the missing ones; keeps CRLF if the file has it.
    private static func set(_ values: [(String, String)], in url: URL) {
        guard let old = try? String(contentsOf: url, encoding: .utf8) else { return }
        let newline = old.contains("\r\n") ? "\r\n" : "\n"
        var lines = old.components(separatedBy: newline)
        for (key, value) in values {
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

    /// Controls stay the player's own.
    private func isPersonal(_ line: Substring) -> Bool {
        let key = line.split(separator: " ").first.map(String.init) ?? ""
        return key.hasPrefix("bind") || key == "unbindall" || key == "default_controls"
    }
}

/// The screen the game opens on (macOS's main display, the one with the menu bar), in pixels.
struct ScreenFit: Equatable {
    let width: Int
    let height: Int

    /// The most pixels the 3D scene renders before MetalFX scales it up: about 1920x1200.
    static let targetPixels = 1920.0 * 1200.0

    var mode: String { "\(width)x\(height)" }

    /// 1.0 up to the target; above it the scale that brings the scene back to about the target, in steps of 0.05, at
    /// least 0.5 (the engine's lowest). A 3456x2234 MacBook screen gets 0.55, a 4K one 0.55, 2560x1440 0.8.
    var renderScale: Double {
        let pixels = Double(width * height)
        guard pixels > Self.targetPixels else { return 1.0 }
        let scale = (Self.targetPixels / pixels).squareRoot()
        return max(0.5, min(1.0, (scale * 20).rounded(.up) / 20))
    }

    static func main() -> ScreenFit? {
        guard let screen = NSScreen.screens.first else { return nil }
        let k = screen.backingScaleFactor
        return ScreenFit(width: Int((screen.frame.width * k).rounded()), height: Int((screen.frame.height * k).rounded()))
    }

    static func format(_ scale: Double) -> String { String(format: "%.2f", scale) }
}
