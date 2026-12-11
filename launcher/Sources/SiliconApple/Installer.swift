import Foundation

/// Installs the base game and the modpack's mods in the engine's own mod format:
/// `<Mods>/<id>/mod.json`, `<Mods>/<id>/content/gamedata/...` and `<Mods>/modlist.json`
/// (the port's MOD-MANAGER.md). Nothing is written into the game folder except by the game itself.
struct Installer {
    let paths: Paths
    var log: (String) -> Void = { _ in }

    private var fm: FileManager { .default }

    // MARK: game

    /// Unpacks the Anomaly archive and moves its game folder to `paths.game`.
    func installGame(from archive: URL, progress: @escaping (Double) -> Void) async throws {
        let stage = paths.staging.appendingPathComponent("game-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: stage) }
        log("Unpacking \(archive.lastPathComponent)")
        try await Archive.extract(archive, to: stage, progress: progress)
        guard let root = GameData.findRoot(in: stage) else {
            throw LauncherError.message("\(archive.lastPathComponent) holds no Anomaly game folder (no db/configs).")
        }
        try adoptGameFolder(root, move: true)
    }

    /// Uses a folder the user already has. It is cloned (APFS copy-on-write where possible), never
    /// moved, so the user's own install is not touched.
    func adoptGameFolder(_ root: URL, move: Bool) throws {
        guard GameData.check(root) == .ok else {
            throw LauncherError.message("This is not a complete Anomaly 1.5.3 folder.")
        }
        if fm.fileExists(atPath: paths.game.path) {
            try fm.removeItem(at: paths.game)
        }
        try fm.createDirectory(at: paths.game, withIntermediateDirectories: true)
        // Only what the engine needs: db/ and the small files beside it. Windows binaries, MO2 and an
        // old gamedata/ are left behind.
        let keep = ["db", "fsgame.ltx", "default-44100.mhr", "default-48000.mhr", "changes151to152.txt", "changes152to153.txt"]
        for name in keep {
            let src = root.appendingPathComponent(name)
            guard fm.fileExists(atPath: src.path) else { continue }
            let dst = paths.game.appendingPathComponent(name)
            if move { try fm.moveItem(at: src, to: dst) } else { try fm.copyItem(at: src, to: dst) } // copyItem clones on APFS
        }
        // Mods belong in Mods/, not db/mods or db/addons of a reused install.
        for sub in ["db/mods", "db/addons"] {
            let dir = paths.game.appendingPathComponent(sub)
            if let items = try? fm.contentsOfDirectory(atPath: dir.path), !items.isEmpty {
                log("Note: \(sub) of this folder holds \(items.count) files; they load as part of the base game.")
            }
        }
    }

    // MARK: mods

    struct ModRecord: Codable {
        var schema = 1
        var id: String
        var name: String
        var version: String?
        var author: String?
        var description: String?
        var source: Source
        var installed_at: String
        var file_count: Int
        var size_bytes: Int64

        struct Source: Codable { var kind = "url"; var url: String?; var file_name: String?; var sha256: String? }
    }

    /// Installs one mod from its downloaded archive. Replaces an earlier install of the same id.
    func installMod(_ mod: Manifest.Mod, archive: URL, progress: @escaping (Double) -> Void) async throws {
        let stage = paths.staging.appendingPathComponent("\(mod.id)-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: stage) }
        let unpacked = stage.appendingPathComponent("archive")
        try await Archive.extract(archive, to: unpacked, progress: { progress($0 * 0.8) })

        let content = stage.appendingPathComponent("content")
        let gamedata = content.appendingPathComponent("gamedata")
        try fm.createDirectory(at: gamedata, withIntermediateDirectories: true)
        let excluded = Set((mod.exclude ?? []).map { $0.lowercased() })

        for folder in mod.install {
            let base = folder.isEmpty ? try autoRoot(unpacked, mod: mod) : try resolve(folder, in: unpacked)
            if let gd = child(base, named: "gamedata") {
                try merge(gd, into: gamedata, excluded: excluded, prefix: "")
            } else if let db = child(base, named: "db") {
                try merge(db, into: content.appendingPathComponent("db"), excluded: [], prefix: "")
            } else {
                // A folder that is itself the content of gamedata (scripts/, configs/, ...).
                try merge(base, into: gamedata, excluded: excluded, prefix: "")
            }
        }
        progress(0.9)

        let (count, bytes) = sizeOf(content)
        guard count > 0 else { throw LauncherError.message("\(mod.name): nothing to install from the chosen folders.") }

        let target = paths.mods.appendingPathComponent(mod.id)
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        try fm.moveItem(at: content, to: target.appendingPathComponent("content"))

        let digest = try? Hashing.digests(of: archive)
        let record = ModRecord(id: mod.id, name: mod.name, version: mod.version, author: mod.author,
                               description: mod.description,
                               source: .init(url: mod.download.page ?? mod.download.url, file_name: mod.download.file, sha256: digest?.sha256),
                               installed_at: ISO8601DateFormatter().string(from: Date()), file_count: count, size_bytes: bytes)
        try writeJSON(record, to: target.appendingPathComponent("mod.json"))
        log("Installed \(mod.name): \(count) files")
        progress(1)
    }

    /// For `install: [""]`: the archive root if it holds `gamedata`, else the one folder holding `gamedata` at the
    /// shallowest depth (archives often wrap everything in a top folder). Several candidates means the manifest
    /// must name the folder.
    private func autoRoot(_ root: URL, mod: Manifest.Mod) throws -> URL {
        var level = [root]
        for _ in 0..<4 {
            let hits = level.filter { child($0, named: "gamedata") != nil || child($0, named: "db") != nil }
            if hits.count == 1 { return hits[0] }
            if hits.count > 1 {
                let names = hits.map { $0.path.replacingOccurrences(of: root.path + "/", with: "") }
                throw LauncherError.message("\(mod.name): the archive has several gamedata folders (\(names.joined(separator: ", "))); the manifest must choose.")
            }
            level = level.flatMap { dir in
                ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { !$0.hasPrefix(".") && $0 != "__MACOSX" }
                    .map { dir.appendingPathComponent($0) }
                    .filter { var d: ObjCBool = false; return fm.fileExists(atPath: $0.path, isDirectory: &d) && d.boolValue }
            }
        }
        return root
    }

    /// Finds an archive folder by its manifest name, ignoring case and `\` vs `/`.
    private func resolve(_ folder: String, in root: URL) throws -> URL {
        var current = root
        for part in folder.replacingOccurrences(of: "\\", with: "/").split(separator: "/") {
            guard let next = child(current, named: String(part)) else {
                throw LauncherError.message("Folder \"\(folder)\" is not in the archive. The mod's layout has changed.")
            }
            current = next
        }
        return current
    }

    private func child(_ dir: URL, named name: String) -> URL? {
        let items = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        return items.first { $0.lowercased() == name.lowercased() }.map { dir.appendingPathComponent($0) }
    }

    /// Copies a tree over another: later files win, folder names are matched without regard to case
    /// (so `Textures/` from one folder and `textures/` from another end up together).
    private func merge(_ src: URL, into dst: URL, excluded: Set<String>, prefix: String) throws {
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
        for name in try fm.contentsOfDirectory(atPath: src.path) {
            if name.hasPrefix(".") || name == "__MACOSX" || name.lowercased() == "thumbs.db" { continue }
            let s = src.appendingPathComponent(name)
            let rel = prefix.isEmpty ? name.lowercased() : prefix + "/" + name.lowercased()
            var isDir: ObjCBool = false
            fm.fileExists(atPath: s.path, isDirectory: &isDir)
            let existing = child(dst, named: name)
            if isDir.boolValue {
                try merge(s, into: existing ?? dst.appendingPathComponent(name), excluded: excluded, prefix: rel)
            } else {
                if excluded.contains(rel) { continue }
                let lower = name.lowercased()
                if [".exe", ".dll", ".bat", ".cmd", ".ps1", ".vbs", ".msi"].contains(where: lower.hasSuffix) { continue }
                let d = existing ?? dst.appendingPathComponent(name)
                if fm.fileExists(atPath: d.path) { try fm.removeItem(at: d) }
                try fm.copyItem(at: s, to: d)
            }
        }
    }

    private func sizeOf(_ dir: URL) -> (Int, Int64) {
        var count = 0, bytes: Int64 = 0
        let e = fm.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        while let url = e?.nextObject() as? URL {
            guard let v = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), v.isRegularFile == true else { continue }
            count += 1
            bytes += Int64(v.fileSize ?? 0)
        }
        return (count, bytes)
    }

    // MARK: list

    struct ModList: Codable {
        struct Entry: Codable { var id: String; var enabled: Bool }
        var schema = 1
        var mods: [Entry]
    }

    /// Writes `modlist.json` in manifest order (lowest priority first), the fixes last.
    /// Mods the user added through the engine's own launcher keep their place after ours.
    func writeModList(order: [String], enabled: Set<String>) throws {
        var entries = order.map { ModList.Entry(id: $0, enabled: enabled.contains($0)) }
        if let data = try? Data(contentsOf: paths.modlist), let old = try? JSONDecoder().decode(ModList.self, from: data) {
            let ours = Set(order)
            entries += old.mods.filter { !ours.contains($0.id) && fm.fileExists(atPath: paths.mods.appendingPathComponent($0.id).path) }
        }
        try writeJSON(ModList(mods: entries), to: paths.modlist)
    }

    func readModList() -> [String: Bool] {
        guard let data = try? Data(contentsOf: paths.modlist), let list = try? JSONDecoder().decode(ModList.self, from: data) else { return [:] }
        return Dictionary(list.mods.map { ($0.id, $0.enabled) }, uniquingKeysWith: { a, _ in a })
    }

    func isInstalled(_ id: String) -> Bool {
        fm.fileExists(atPath: paths.mods.appendingPathComponent(id).appendingPathComponent("mod.json").path)
    }

    func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).tmp")
        try enc.encode(value).write(to: tmp)
        if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: tmp) } else { try fm.moveItem(at: tmp, to: url) }
    }
}
