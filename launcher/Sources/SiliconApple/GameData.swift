import Foundation

/// Checks an Anomaly 1.5.3 folder against the exact sizes of its 67 required archives
/// (the same list the engine's shell uses, GameDataManifest.inc).
enum GameData {
    struct Entry: Codable { var path: String; var size: Int64; var required: Bool }
    struct File: Codable { var game: String; var files: [Entry] }

    enum State: Equatable {
        case ok
        case missing
        case incomplete(missing: Int, wrongSize: Int)
    }

    static let entries: [Entry] = {
        guard let url = Paths.resource("anomaly-153-files.json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return file.files
    }()

    static var requiredBytes: Int64 { entries.filter(\.required).reduce(0) { $0 + $1.size } }

    static func check(_ root: URL) -> State {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.appendingPathComponent("db").path) else { return .missing }
        var missing = 0, wrong = 0
        for e in entries where e.required {
            let p = root.appendingPathComponent(e.path).path
            guard let attrs = try? fm.attributesOfItem(atPath: p), let size = attrs[.size] as? NSNumber else {
                missing += 1; continue
            }
            if size.int64Value != e.size { wrong += 1 }
        }
        return (missing == 0 && wrong == 0) ? .ok : .incomplete(missing: missing, wrongSize: wrong)
    }

    /// Finds the folder holding `db/` inside an unpacked archive (at most three levels down).
    static func findRoot(in dir: URL) -> URL? {
        let fm = FileManager.default
        var level = [dir]
        for _ in 0..<4 {
            var next: [URL] = []
            for d in level {
                if fm.fileExists(atPath: d.appendingPathComponent("db/configs").path) { return d }
                let children = (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
                next += children.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            }
            level = next
        }
        return nil
    }
}
