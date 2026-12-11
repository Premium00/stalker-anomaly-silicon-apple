import Foundation

/// `modpack/manifest.json`: the base game and the mods, lowest priority first. See docs/DESIGN.md.
struct Manifest: Codable, Equatable {
    struct Pack: Codable, Equatable {
        var name: String
        var version: String
    }

    struct Download: Codable, Equatable {
        /// ModDB `.../start/<id>` URL, or a direct https URL (GitHub release asset, raw file).
        var url: String
        /// The ModDB page, shown to the user and opened when the automatic download fails.
        var page: String?
        var file: String
        var size: Int64?
        var md5: String?
        var sha256: String?

        var isModDB: Bool { URL(string: url)?.host?.hasSuffix("moddb.com") ?? false }
    }

    struct Game: Codable, Equatable {
        var name: String
        var download: Download
        /// Folder inside the archive that holds `db/` (empty: the archive root).
        var root: String?
    }

    struct Mod: Codable, Equatable, Identifiable {
        var id: String
        var name: String
        var author: String?
        var version: String?
        var group: String?
        var description: String?
        var optional: Bool?
        /// Off unless the user switches it on.
        var defaultOff: Bool?
        var download: Download
        /// Archive folders that hold a `gamedata/` (or `db/`), applied in order. "" is the root.
        var install: [String]
        /// Paths below `gamedata/` that are left out (lower case, `/`).
        var exclude: [String]?
        /// Ids of mods this one needs. A mod whose requirement is not in the manifest is not offered.
        var requires: [String]?

        var isOptional: Bool { optional ?? false }
    }

    struct Fixes: Codable, Equatable {
        var id: String
        var name: String
        /// Folder in this repository, fetched next to the manifest (`<base>/<path>/...`).
        var path: String
        /// Files of the fixes folder, so the launcher can fetch them one by one from GitHub raw.
        var files: [String]
    }

    var schema: Int
    var modpack: Pack
    var game: Game
    var mods: [Mod]
    var fixes: Fixes?
}

enum ManifestSource {
    /// Where updates of the modpack definition come from. Changed when the repository is published.
    static let remote = URL(string: "https://raw.githubusercontent.com/Premium00/stalker-anomaly-silicon-apple/main/modpack/manifest.json")!

    static var bundled: URL? { Paths.resource("manifest.json") }

    /// The remote manifest when reachable and valid, else the one inside the app.
    /// `SILICONAPPLE_MANIFEST=<path>` uses a local file (development).
    static func load() async -> (Manifest, URL)? {
        let decoder = JSONDecoder()
        if let local = ProcessInfo.processInfo.environment["SILICONAPPLE_MANIFEST"] {
            let url = URL(fileURLWithPath: local)
            if let data = try? Data(contentsOf: url), let m = try? decoder.decode(Manifest.self, from: data) {
                return (m, url)
            }
        }
        var request = URLRequest(url: remote, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("SiliconApple", forHTTPHeaderField: "User-Agent")
        if let (data, response) = try? await URLSession.shared.data(for: request),
           (response as? HTTPURLResponse)?.statusCode == 200,
           let m = try? decoder.decode(Manifest.self, from: data), m.schema == 1 {
            return (m, remote)
        }
        if let url = bundled, let data = try? Data(contentsOf: url), let m = try? decoder.decode(Manifest.self, from: data) {
            return (m, url)
        }
        return nil
    }
}
