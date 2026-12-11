import Foundation
import ImageIO
import CoreGraphics

/// The stalker-anomaly-silicon-apple fixes: the last mod in the load order, built from `modpack/fixes/`.
///
/// `modpack/fixes/fixes.json`:
/// ```json
/// { "patches":  [{ "mod": "beefs-nvgs", "file": "shaders/r3/x.ps", "diff": "patches/x.diff" }],
///   "convert":  [{ "mod": "bas", "file": "textures/wpn/wpn_crosshair_bino.dds", "to": "dds-bgra8" }] }
/// ```
/// Files under `modpack/fixes/gamedata/` are copied as they are. A patch takes the file from the
/// named mod's installed content, applies the unified diff and writes the result into the fixes
/// mod, so the original mod folder is never changed.
struct FixesSpec: Codable {
    struct Patch: Codable { var mod: String; var file: String; var diff: String }
    struct Convert: Codable { var mod: String; var file: String; var to: String }
    var patches: [Patch]?
    var convert: [Convert]?
}

struct FixesInstaller {
    let paths: Paths
    var log: (String) -> Void = { _ in }
    private var fm: FileManager { .default }

    /// `source` is a local folder holding `fixes.json`, `gamedata/` and `patches/`.
    func install(_ fixes: Manifest.Fixes, from source: URL) throws {
        let stage = paths.staging.appendingPathComponent("fixes-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: stage) }
        let gamedata = stage.appendingPathComponent("content/gamedata")
        try fm.createDirectory(at: gamedata, withIntermediateDirectories: true)

        let own = source.appendingPathComponent("gamedata")
        if fm.fileExists(atPath: own.path) {
            for name in try fm.contentsOfDirectory(atPath: own.path) where !name.hasPrefix(".") {
                try fm.copyItem(at: own.appendingPathComponent(name), to: gamedata.appendingPathComponent(name))
            }
        }

        var applied = 0, skipped: [String] = []
        let specURL = source.appendingPathComponent("fixes.json")
        if let data = try? Data(contentsOf: specURL) {
            let spec = try JSONDecoder().decode(FixesSpec.self, from: data)
            for p in spec.patches ?? [] {
                guard let original = installedFile(mod: p.mod, file: p.file) else { skipped.append("\(p.mod): \(p.file)"); continue }
                let out = gamedata.appendingPathComponent(p.file)
                try fm.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.removeItem(at: out)
                try fm.copyItem(at: original, to: out)
                try applyDiff(source.appendingPathComponent(p.diff), to: out)
                applied += 1
            }
            for c in spec.convert ?? [] {
                guard let original = installedFile(mod: c.mod, file: c.file) else { skipped.append("\(c.mod): \(c.file)"); continue }
                let out = gamedata.appendingPathComponent(c.file)
                try fm.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
                if DDS.isRealDDS(original) {
                    continue // the author fixed the file
                }
                try DDS.convertToBGRA8(original, to: out)
                applied += 1
            }
        }
        for s in skipped { log("Fix skipped (mod not installed): \(s)") }

        let target = paths.mods.appendingPathComponent(fixes.id)
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        try fm.moveItem(at: stage.appendingPathComponent("content"), to: target.appendingPathComponent("content"))
        let record = Installer.ModRecord(id: fixes.id, name: fixes.name, version: nil, author: "stalker-anomaly-silicon-apple",
                                         description: "Mac fixes applied on top of the modpack.",
                                         source: .init(kind: "file", url: nil, file_name: nil, sha256: nil),
                                         installed_at: ISO8601DateFormatter().string(from: Date()), file_count: 0, size_bytes: 0)
        try Installer(paths: paths).writeJSON(record, to: target.appendingPathComponent("mod.json"))
        log("Installed \(fixes.name): \(applied) patched files")
    }

    private func installedFile(mod: String, file: String) -> URL? {
        let base = paths.mods.appendingPathComponent(mod).appendingPathComponent("content/gamedata")
        var current = base
        for part in file.split(separator: "/") {
            let items = (try? fm.contentsOfDirectory(atPath: current.path)) ?? []
            guard let match = items.first(where: { $0.lowercased() == part.lowercased() }) else { return nil }
            current = current.appendingPathComponent(match)
        }
        return current
    }

    private func applyDiff(_ diff: URL, to file: URL) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/patch")
        p.arguments = ["--silent", "--forward", "--no-backup-if-mismatch", "-r", "-", file.path, diff.path]
        let err = Pipe()
        p.standardError = err
        p.standardOutput = err
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw LauncherError.message("Patch \(diff.lastPathComponent) does not apply to \(file.lastPathComponent): \(msg.prefix(300))")
        }
    }
}

/// Minimal DDS writer: one uncompressed BGRA8 mip level. Enough for UI textures that some mods ship
/// as PNG data under a .dds name (Windows' D3DX reads those, the port does not).
enum DDS {
    static func isRealDDS(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        return (try? h.read(upToCount: 4)) == Data("DDS ".utf8)
    }

    static func convertToBGRA8(_ src: URL, to dst: URL) throws {
        guard let source = CGImageSourceCreateWithURL(src as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw LauncherError.message("\(src.lastPathComponent) is neither DDS nor a readable image.")
        }
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue // BGRA in memory
        guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else {
            throw LauncherError.message("Cannot convert \(src.lastPathComponent).")
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        // Undo premultiplication so the texture keeps straight alpha, as the original PNG had.
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let a = Int(pixels[i + 3])
            if a > 0 && a < 255 {
                for c in 0..<3 { pixels[i + c] = UInt8(min(255, Int(pixels[i + c]) * 255 / a)) }
            }
        }
        var header = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { header.append(contentsOf: $0) } }
        header.append(contentsOf: Array("DDS ".utf8))
        u32(124)                         // dwSize
        u32(0x1 | 0x2 | 0x4 | 0x8 | 0x1000) // CAPS | HEIGHT | WIDTH | PITCH | PIXELFORMAT
        u32(UInt32(h)); u32(UInt32(w)); u32(UInt32(w * 4)) // height, width, pitch
        u32(0); u32(1)                   // depth, mip count
        for _ in 0..<11 { u32(0) }       // reserved
        u32(32); u32(0x1 | 0x40)         // pixel format size, ALPHAPIXELS | RGB
        u32(0); u32(32)                  // fourCC, bit count
        u32(0x00FF0000); u32(0x0000FF00); u32(0x000000FF); u32(0xFF000000) // R, G, B, A masks
        u32(0x1000); u32(0); u32(0); u32(0); u32(0) // caps (TEXTURE), caps2-4, reserved
        header.append(contentsOf: pixels)
        try header.write(to: dst)
    }
}
