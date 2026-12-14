import Foundation
import AppKit
import Combine

/// What the modpack install left behind: which archive each mod came from, to see updates.
struct InstalledPack: Codable {
    var version: String
    var mods: [String: String] // id -> archive file name
    /// Mods the user switched off. New mods of a later modpack version start switched on.
    var declined: [String]? = nil
}

@MainActor
final class AppModel: ObservableObject {
    enum Busy: Equatable { case idle, working(String) }

    @Published var manifest: Manifest?
    @Published var manifestSource: URL?
    @Published var gameState: GameData.State = .missing
    @Published var busy: Busy = .idle
    @Published var progress: Double = 0
    @Published var step = ""
    @Published var logLines: [String] = []
    @Published var errorText: String?
    @Published var installed: [String: Bool] = [:]   // id -> enabled
    @Published var wanted: Set<String> = []          // mods ticked for install
    @Published var useMods = true
    /// The recommended (tested) graphics and MCM settings: set on the modpack's first install, and again when the
    /// player switches this on. The player's own changes in between are left alone.
    @Published var recommendedSettings = UserDefaults.standard.object(forKey: "recommendedSettings") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(recommendedSettings, forKey: "recommendedSettings")
            if recommendedSettings && !oldValue { applyRecommendedSettings() }
        }
    }
    /// Start the game with Apple's Metal performance HUD (FPS and frame time in a corner).
    @Published var showFPS = UserDefaults.standard.bool(forKey: "showFPS") {
        didSet { UserDefaults.standard.set(showFPS, forKey: "showFPS") }
    }
    @Published var running = false
    @Published var freeBytes: Int64 = 0
    /// Where the game, the mods, the saves and the downloads live (the player can move it).
    @Published var paths = Paths.standard
    private var job: Task<Void, Never>?
    private var cancelRequested = false
    let downloader = Downloader()
    let updater = Updater()
    private var game: Process?
    private var forward: [AnyCancellable] = []

    init() {
        // Redraw when the downloader (its web view sheet) or the updater changes.
        forward = [
            downloader.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() },
            updater.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() },
        ]
    }

    func installUpdate(_ release: Updater.Release) {
        guard !running, busy == .idle else { return }
        updater.install(release, paths: paths, log: { [weak self] l in Task { @MainActor in self?.log(l) } })
    }

    var installer: Installer { Installer(paths: paths, log: { [weak self] l in Task { @MainActor in self?.log(l) } }) }
    var hasEngine: Bool { Paths.engineExecutable != nil }
    var gameReady: Bool { gameState == .ok }
    var installedPack: InstalledPack? {
        (try? Data(contentsOf: paths.installedPack)).flatMap { try? JSONDecoder().decode(InstalledPack.self, from: $0) }
    }
    var modpackInstalled: Bool { installedPack != nil }
    var modpackUpdate: Bool {
        guard let m = manifest, let pack = installedPack else { return false }
        return m.modpack.version != pack.version || m.mods.contains { wanted.contains($0.id) && pack.mods[$0.id] != $0.download.file }
    }

    func start() async {
        try? paths.ensure()
        refresh()
        Task { await updater.check() }
        if let (m, src) = await ManifestSource.load() {
            manifest = m
            manifestSource = src
            let pack = installedPack
            let declined = Set(pack?.declined ?? [])
            wanted = Set(m.mods.filter { mod in
                guard available(mod, in: m) else { return false }
                if pack?.mods[mod.id] != nil { return true }
                return !declined.contains(mod.id) && !(mod.defaultOff ?? false)
            }.map(\.id))
        } else {
            errorText = "The modpack definition could not be loaded."
        }
    }

    /// A mod can be installed when everything it requires is in the modpack.
    func available(_ mod: Manifest.Mod, in m: Manifest) -> Bool {
        (mod.requires ?? []).allSatisfy { id in m.mods.contains { $0.id == id } }
    }

    /// Ticks or unticks a mod. Unticking also unticks the mods that need it; ticking also ticks what it needs.
    /// Mods switched off only because a mod they need was switched off: they come back with it.
    private var droppedWith: [String: Set<String>] = [:]

    func toggle(_ mod: Manifest.Mod) {
        guard let m = manifest else { return }
        if wanted.contains(mod.id) {
            wanted.remove(mod.id)
            var dropped: Set<String> = []
            var queue = m.mods.filter { ($0.requires ?? []).contains(mod.id) }.map(\.id)
            while let id = queue.popLast() {
                guard wanted.remove(id) != nil else { continue }
                dropped.insert(id)
                queue += m.mods.filter { ($0.requires ?? []).contains(id) }.map(\.id)
            }
            if !dropped.isEmpty { droppedWith[mod.id] = dropped }
        } else {
            var queue = [mod.id] + Array(droppedWith.removeValue(forKey: mod.id) ?? [])
            while let id = queue.popLast() {
                guard wanted.insert(id).inserted else { continue }
                queue += m.mods.first { $0.id == id }?.requires ?? []
            }
        }
    }

    /// Names of the mods in the pack that need `mod`.
    func dependents(of mod: Manifest.Mod, in m: Manifest) -> [String] {
        m.mods.filter { ($0.requires ?? []).contains(mod.id) }.map(\.name)
    }

    func refresh() {
        gameState = GameData.check(paths.game)
        installed = installer.readModList()
        freeBytes = Self.freeSpace(at: paths.root)
    }

    /// Free space on the disk of `url`, or of its nearest folder that exists.
    static func freeSpace(at url: URL) -> Int64 {
        var dir = url
        while !FileManager.default.fileExists(atPath: dir.path), dir.pathComponents.count > 1 { dir.deleteLastPathComponent() }
        // "Important usage" is reported for the startup disk only; other drives give their plain free space.
        let values = try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return Int64(values?.volumeAvailableCapacity ?? 0)
    }

    func log(_ line: String) {
        logLines.append(line)
        if logLines.count > 500 { logLines.removeFirst(logLines.count - 500) }
        if let data = (line + "\n").data(using: .utf8) {
            let url = paths.logs.appendingPathComponent("launcher.log")
            if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(data); try? h.close() }
            else { try? data.write(to: url) }
        }
    }

    private func run(_ title: String, _ body: @escaping () async throws -> Void) {
        guard busy == .idle else { return }
        guard paths.available else {
            errorText = "The drive \(paths.volume?.lastPathComponent ?? "") with the game is not connected."
            return
        }
        busy = .working(title)
        errorText = nil
        progress = 0
        cancelRequested = false
        Archive.resetCancel()
        job = Task {
            do { try await body() } catch {
                if cancelRequested || error is CancellationError {
                    log("Cancelled: \(title)")
                } else {
                    errorText = error.localizedDescription
                    log("Error: \(error.localizedDescription)")
                }
            }
            busy = .idle
            step = ""
            job = nil
            refresh()
        }
    }

    /// The Cancel button: stops the download or the unpacking and leaves things as they were
    /// (mods installed so far stay, the next Install goes on from there).
    func cancelWork() {
        guard busy != .idle, !cancelRequested else { return }
        cancelRequested = true
        step = "Cancelling…"
        downloader.cancel()
        Archive.cancelCurrent()
        job?.cancel()
    }

    func pauseDownload() { downloader.pause() }
    func resumeDownload() { downloader.resume() }

    // MARK: game

    func downloadGame() {
        guard let m = manifest else { return }
        run("Installing \(m.game.name)") { [self] in
            step = "Downloading \(m.game.download.file) from ModDB"
            log(step)
            let archive = try await downloader.fetch(m.game.download, into: paths.downloads) { p in
                Task { @MainActor in self.progress = p * 0.5 }
            }
            step = "Checking the download"
            try Hashing.verify(archive, against: m.game.download)
            step = "Unpacking the game (about 17 GB)"
            try await installer.installGame(from: archive) { p in Task { @MainActor in self.progress = 0.5 + p * 0.5 } }
            try? FileManager.default.removeItem(at: archive)
            log("\(m.game.name) installed")
        }
    }

    /// The user already has Anomaly 1.5.3: an archive or an unpacked folder.
    func useExistingGame() {
        let panel = NSOpenPanel()
        panel.message = "Choose the Anomaly 1.5.3 folder, or the Anomaly-1.5.3-Full archive"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        run("Installing Anomaly 1.5.3") { [self] in
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            if isDir.boolValue {
                guard let root = GameData.findRoot(in: url) ?? (GameData.check(url) == .ok ? url : nil) else {
                    throw LauncherError.message("No Anomaly 1.5.3 game folder found there.")
                }
                step = "Copying the game files"
                try installer.adoptGameFolder(root, move: false)
            } else {
                step = "Unpacking \(url.lastPathComponent)"
                try await installer.installGame(from: url) { p in Task { @MainActor in self.progress = p } }
            }
            log("Anomaly 1.5.3 installed")
        }
    }

    // MARK: modpack

    func installModpack() {
        guard let m = manifest else { return }
        run("Installing the \(m.modpack.name) modpack") { [self] in
            let selected = m.mods.filter { wanted.contains($0.id) && available($0, in: m) }
            var pack = installedPack ?? InstalledPack(version: m.modpack.version, mods: [:])
            for (i, mod) in selected.enumerated() {
                try Task.checkCancellation()
                let base = Double(i) / Double(selected.count + 1)
                let span = 1.0 / Double(selected.count + 1)
                if pack.mods[mod.id] == mod.download.file && installer.isInstalled(mod.id) { continue }
                step = "\(i + 1)/\(selected.count): \(mod.name), downloading"
                log(step)
                let archive = try await downloader.fetch(mod.download, into: paths.downloads) { p in
                    Task { @MainActor in self.progress = base + span * 0.5 * p }
                }
                try Hashing.verify(archive, against: mod.download)
                step = "\(i + 1)/\(selected.count): \(mod.name), installing"
                try await installer.installMod(mod, archive: archive) { p in
                    Task { @MainActor in self.progress = base + span * (0.5 + 0.5 * p) }
                }
                try? FileManager.default.removeItem(at: archive)
                pack.mods[mod.id] = mod.download.file
                try installer.writeJSON(pack, to: paths.installedPack) // resume point
            }
            // Mods taken out of the selection or the manifest are switched off, not deleted.
            for id in pack.mods.keys where !selected.contains(where: { $0.id == id }) { pack.mods[id] = nil }

            if let fixes = m.fixes {
                step = "Applying Mac fixes"
                let source = try await fetchFixes(fixes)
                try FixesInstaller(paths: paths, log: { [weak self] l in Task { @MainActor in self?.log(l) } })
                    .install(fixes, from: source)
                if recommendedSettings {
                    try RecommendedSettings(paths: paths, log: { [weak self] l in Task { @MainActor in self?.log(l) } })
                        .applyOnce(from: source)
                }
            }
            var order = m.mods.map(\.id)
            var enabled = Set(selected.map(\.id))
            if let f = m.fixes { order.append(f.id); enabled.insert(f.id) }
            try installer.writeModList(order: order.filter { installer.isInstalled($0) }, enabled: enabled)
            pack.version = m.modpack.version
            pack.declined = m.mods.filter { available($0, in: m) && !wanted.contains($0.id) }.map(\.id)
            try installer.writeJSON(pack, to: paths.installedPack)
            progress = 1
            log("Modpack ready: \(selected.count) mods")
        }
    }

    /// The fixes folder: next to a local manifest, inside the app, or file by file from GitHub.
    private func fetchFixes(_ fixes: Manifest.Fixes) async throws -> URL {
        let fm = FileManager.default
        if let src = manifestSource, src.isFileURL {
            let repoRoot = src.deletingLastPathComponent().deletingLastPathComponent()
            let local = repoRoot.appendingPathComponent(fixes.path)
            if fm.fileExists(atPath: local.path) { return local }
            let bundled = Paths.bundleResources.appendingPathComponent("fixes")
            if fm.fileExists(atPath: bundled.path) { return bundled }
        }
        let dest = paths.downloads.appendingPathComponent("fixes")
        try? fm.removeItem(at: dest)
        let base = ManifestSource.remote.deletingLastPathComponent().deletingLastPathComponent()
        for file in fixes.files {
            let url = base.appendingPathComponent(fixes.path).appendingPathComponent(file)
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw LauncherError.message("Could not fetch fix \(file).") }
            let out = dest.appendingPathComponent(file)
            try fm.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: out)
        }
        return dest
    }

    // MARK: play

    func play() {
        start(modded: useMods && modpackInstalled)
    }

    private func applyRecommendedSettings() {
        guard modpackInstalled, let fixes = manifest?.fixes else { return }
        Task { @MainActor in
            do {
                let source = try await fetchFixes(fixes)
                try RecommendedSettings(paths: paths, log: { [weak self] l in Task { @MainActor in self?.log(l) } })
                    .apply(from: source)
            } catch {
                log("Recommended settings not applied: \(error.localizedDescription)")
            }
        }
    }

    private func start(modded: Bool) {
        do {
            let p = try GameRunner.play(paths: paths, modded: modded, hud: showFPS)
            game = p
            running = true
            log("Game started")
            p.terminationHandler = { [weak self] proc in
                Task { @MainActor in
                    self?.running = false
                    self?.log("Game exited (\(proc.terminationStatus))")
                }
            }
        } catch {
            errorText = error.localizedDescription
        }
    }

    func openFolder(_ url: URL) { NSWorkspace.shared.open(url) }

    // MARK: install location

    /// Asks for a folder and puts the install there (in a `stalker-anomaly-silicon-apple` folder inside it).
    /// What is installed already moves along: game, mods, saves, settings.
    func chooseLocation() {
        guard busy == .idle, !running else { return }
        let panel = NSOpenPanel()
        panel.message = "Choose where stalker-anomaly-silicon-apple keeps the game, the mods and the saves (about 30 GB)"
        panel.prompt = "Use This Folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let picked = panel.url else { return }
        let newRoot = picked.lastPathComponent == Paths.folderName ? picked : picked.appendingPathComponent(Paths.folderName, isDirectory: true)
        moveInstall(to: newRoot)
    }

    func moveInstall(to newRoot: URL) {
        let fm = FileManager.default
        let old = paths.root.standardizedFileURL
        let new = newRoot.standardizedFileURL
        guard old.path != new.path else { return }
        if new.path.hasPrefix(old.path + "/") {
            errorText = "The new place is inside the current install folder. Choose another one."
            return
        }
        let hasData = paths.available && ((try? fm.contentsOfDirectory(atPath: old.path))?.isEmpty == false)
        guard hasData else {
            adopt(location: new)
            return
        }
        if fm.fileExists(atPath: new.path), (try? fm.contentsOfDirectory(atPath: new.path))?.isEmpty == false {
            errorText = "\(new.path) is not empty. Choose an empty folder or a new one."
            return
        }
        let size = Self.folderSize(old)
        let sameDisk = (try? old.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
            == (try? new.deletingLastPathComponent().resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
        if !sameDisk, Self.freeSpace(at: new) < size + 1_000_000_000 {
            errorText = "Not enough free space there: the install needs \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))."
            return
        }
        run("Moving the install") { [self] in
            step = "Moving \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)) to \(new.path)"
            log(step)
            try await Task.detached {
                try fm.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
                do {
                    try fm.moveItem(at: old, to: new) // a rename on the same disk, copy and delete across disks
                } catch {
                    if fm.fileExists(atPath: old.path) { try? fm.removeItem(at: new) } // keep the original, drop a half copy
                    throw error
                }
            }.value
            adopt(location: new)
            log("Install moved to \(new.path)")
        }
    }

    private func adopt(location: URL) {
        if location.standardizedFileURL.path == Paths.defaultRoot.standardizedFileURL.path {
            UserDefaults.standard.removeObject(forKey: Paths.locationKey)
        } else {
            UserDefaults.standard.set(location.path, forKey: Paths.locationKey)
        }
        paths = Paths.standard
        try? paths.ensure()
        refresh()
    }

    static func folderSize(_ url: URL) -> Int64 {
        var total: Int64 = 0
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) {
            for case let f as URL in e {
                let v = try? f.resourceValues(forKeys: Set(keys))
                if v?.isRegularFile == true { total += Int64(v?.totalFileAllocatedSize ?? 0) }
            }
        }
        return total
    }
}
