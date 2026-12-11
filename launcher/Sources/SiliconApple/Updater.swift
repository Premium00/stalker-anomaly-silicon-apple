import AppKit
import Foundation

/// Updates the launcher from the project's latest GitHub release.
///
/// There are no patches: the launcher always takes the newest full release (launcher and engine together),
/// so going from any older version to the newest one is a single step. The game, the mods and the
/// settings live in Application Support and are not touched.
///
/// The steps: download the release's .dmg, check it against its .sha256, copy the app out of it next to
/// the running one, then a small shell script waits for the launcher to quit, swaps the two folders and
/// opens the new version.
@MainActor
final class Updater: ObservableObject {
    struct Release: Equatable {
        let version: String
        let page: URL
        let dmg: URL
        let sha256: URL?
    }

    enum State: Equatable {
        case idle
        case available(Release)
        case working(String)
        case failed(String, Release?)
    }

    @Published var state: State = .idle
    @Published var progress: Double = 0

    static let repo = "Premium00/stalker-anomaly-silicon-apple"
    static let assetName = "stalker-anomaly-silicon-apple.dmg"
    static var releasesPage: URL { URL(string: "https://github.com/\(repo)/releases/latest")! }

    /// The running version: the app's CFBundleShortVersionString. A development build (no .app) has none and
    /// does not look for updates. SILICONAPPLE_VERSION overrides it, for testing.
    static var currentVersion: String? {
        if let v = ProcessInfo.processInfo.environment["SILICONAPPLE_VERSION"], !v.isEmpty { return v }
        guard Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        return Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    /// Looks at the latest release. Quiet on failure: no network must not get in the way of playing.
    func check() async {
        guard let current = Self.currentVersion,
              ProcessInfo.processInfo.environment["SILICONAPPLE_NO_UPDATE_CHECK"] == nil else { return }
        guard let release = try? await Self.latest(), Self.isNewer(release.version, than: current) else { return }
        state = .available(release)
    }

    static func latest() async throws -> Release {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw LauncherError.message("No release information.") }

        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        struct Info: Decodable { let tag_name: String; let html_url: URL; let assets: [Asset] }
        let info = try JSONDecoder().decode(Info.self, from: data)
        guard let dmg = info.assets.first(where: { $0.name == assetName }) else {
            throw LauncherError.message("The latest release has no \(assetName).")
        }
        let sha = info.assets.first { $0.name == assetName + ".sha256" }
        return Release(version: normalized(info.tag_name), page: info.html_url,
                       dmg: dmg.browser_download_url, sha256: sha?.browser_download_url)
    }

    static func normalized(_ tag: String) -> String {
        tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag
    }

    /// Numeric comparison of dotted versions: 0.10.0 is newer than 0.9.3.
    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = normalized(a).split(separator: ".").map { Int($0) ?? 0 }
        let y = normalized(b).split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    /// Where the running app sits, when it can be replaced there. Nil for a development build, an app
    /// run from the disk image or a quarantined copy (macOS runs those from a read-only place), or a
    /// folder without write access: then the user downloads the new version by hand.
    static var replaceableApp: URL? {
        let app = Bundle.main.bundleURL
        let fm = FileManager.default
        guard app.pathExtension == "app",
              !app.path.contains("/AppTranslocation/"),
              !app.path.hasPrefix("/Volumes/"),
              fm.isWritableFile(atPath: app.deletingLastPathComponent().path),
              fm.isWritableFile(atPath: app.path) else { return nil }
        return app
    }

    func install(_ release: Release, paths: Paths, log: @escaping (String) -> Void) {
        guard let app = Self.replaceableApp else {
            NSWorkspace.shared.open(release.page)
            state = .failed("This copy cannot update itself here. The release page is open: download the new version and replace the app.", release)
            return
        }
        progress = 0
        Task {
            do {
                try await perform(release, app: app, paths: paths, log: log)
            } catch {
                log("Update failed: \(error.localizedDescription)")
                state = .failed(error.localizedDescription, release)
            }
        }
    }

    private func perform(_ release: Release, app: URL, paths: Paths, log: @escaping (String) -> Void) async throws {
        let fm = FileManager.default
        let work = paths.root.appendingPathComponent("update", isDirectory: true)
        try? fm.removeItem(at: work)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)

        state = .working("Downloading version \(release.version)")
        log("Update: downloading \(release.dmg.absoluteString)")
        let dmg = work.appendingPathComponent(Self.assetName)
        try await download(release.dmg, to: dmg) { p in Task { @MainActor in self.progress = p * 0.8 } }

        state = .working("Checking the download")
        if let shaURL = release.sha256 {
            let (data, _) = try await URLSession.shared.data(from: shaURL)
            let expected = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
            let actual = try Hashing.digests(of: dmg).sha256
            guard expected.lowercased() == actual.lowercased() else {
                throw LauncherError.message("The downloaded update is damaged (checksum mismatch). Try again.")
            }
        }
        progress = 0.85

        state = .working("Unpacking")
        let mount = work.appendingPathComponent("mnt", isDirectory: true)
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        try Self.run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, dmg.path])
        // Next to the running app: the same volume, so the swap is a rename.
        let staged = app.deletingLastPathComponent().appendingPathComponent(".\(app.deletingPathExtension().lastPathComponent)-update.app")
        do {
            defer { _ = try? Self.run("/usr/bin/hdiutil", ["detach", "-force", mount.path]) }
            guard let source = try fm.contentsOfDirectory(at: mount, includingPropertiesForKeys: nil)
                .first(where: { $0.pathExtension == "app" }) else {
                throw LauncherError.message("The update image holds no app.")
            }
            try? fm.removeItem(at: staged)
            try Self.run("/usr/bin/ditto", [source.path, staged.path])
        }
        _ = try? Self.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", staged.path])
        try Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", staged.path])
        progress = 1

        state = .working("Restarting")
        log("Update: version \(release.version) ready, restarting")
        let script = work.appendingPathComponent("swap.sh")
        try """
        #!/bin/sh
        # Waits for the launcher to quit, puts the new version in its place and opens it.
        pid="$1"; app="$2"; new="$3"; work="$4"
        while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
        hdiutil detach -force "$work/mnt" >/dev/null 2>&1
        old="$app.old"
        rm -rf "$old"
        if mv "$app" "$old"; then
          if mv "$new" "$app"; then rm -rf "$old"; else mv "$old" "$app"; fi
        fi
        rm -rf "$work"
        open "$app"
        """.write(to: script, atomically: true, encoding: .utf8)
        let swap = Process()
        swap.executableURL = URL(fileURLWithPath: "/bin/sh")
        swap.arguments = [script.path, String(ProcessInfo.processInfo.processIdentifier), app.path, staged.path, work.path]
        swap.standardOutput = FileHandle.nullDevice
        swap.standardError = FileHandle.nullDevice
        try swap.run()
        NSApp.terminate(nil)
    }

    private func download(_ url: URL, to target: URL, progress: @escaping (Double) -> Void) async throws {
        let delegate = ProgressDelegate(progress: progress)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (tmp, response) = try await session.download(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw LauncherError.message("The update download failed (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)).")
        }
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: tmp, to: target)
    }

    private final class ProgressDelegate: NSObject, URLSessionDownloadDelegate {
        let progress: (Double) -> Void
        init(progress: @escaping (Double) -> Void) { self.progress = progress }
        func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            if totalBytesExpectedToWrite > 0 { progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)) }
        }
        func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        guard p.terminationStatus == 0 else {
            throw LauncherError.message("\(URL(fileURLWithPath: tool).lastPathComponent) failed: \(text.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return text
    }
}
