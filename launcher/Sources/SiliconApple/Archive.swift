import Foundation
import CryptoKit

enum LauncherError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
}

/// Unpacking the formats ModDB mods come in: .7z and .zip with 7-Zip (`7zz`), .rar with macOS's own
/// `bsdtar` (libarchive), because the open-source 7zz build has no RAR codec.
enum Archive {
    /// The unpacker running now, so Cancel can stop it.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var running: Process?
    nonisolated(unsafe) private static var cancelled = false

    private static func track(_ p: Process?) { lock.lock(); running = p; lock.unlock() }

    /// Stops the unpacker; the extract call then throws CancellationError.
    static func cancelCurrent() {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
        if let p = running, p.isRunning { p.terminate() }
    }

    private static func takeCancelled() -> Bool { lock.lock(); defer { lock.unlock() }; let c = cancelled; cancelled = false; return c }
    static func resetCancel() { lock.lock(); cancelled = false; lock.unlock() }

    /// Unpacks `archive` into `dest` (created). `progress` gets 0...1 from 7-Zip's percentage output.
    static func extract(_ archive: URL, to dest: URL, progress: @escaping (Double) -> Void) async throws {
        if archive.pathExtension.lowercased() == "rar" {
            try await extractRAR(archive, to: dest)
            progress(1)
            return
        }
        guard let sevenZip = Paths.sevenZip else {
            throw LauncherError.message("7-Zip (7zz) is missing from the app.")
        }
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = sevenZip
        // -bsp1: progress to stdout, -bso0/-bse2: quiet except errors, -y: yes to all.
        process.arguments = ["x", archive.path, "-o" + dest.path, "-y", "-bsp1", "-bso0", "-bse2"]
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        out.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            // Lines look like " 42% 1234 - path"; take the last percentage.
            if let match = text.split(whereSeparator: { $0 == "\r" || $0 == "\n" || $0 == "\u{8}" })
                .compactMap({ line -> Double? in
                    let t = line.trimmingCharacters(in: .whitespaces)
                    guard let pct = t.split(separator: "%").first, let v = Double(pct) else { return nil }
                    return v / 100
                }).last {
                progress(match)
            }
        }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { p in
                out.fileHandleForReading.readabilityHandler = nil
                track(nil)
                if takeCancelled() {
                    cont.resume(throwing: CancellationError())
                } else if p.terminationStatus == 0 {
                    cont.resume()
                } else {
                    let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    cont.resume(throwing: LauncherError.message("7-Zip failed on \(archive.lastPathComponent): \(msg.prefix(400))"))
                }
            }
            do { try process.run(); track(process) } catch { cont.resume(throwing: error) }
        }
        progress(1)
    }

    private static func extractRAR(_ archive: URL, to dest: URL) async throws {
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
        process.arguments = ["-xf", archive.path, "-C", dest.path]
        let err = Pipe()
        process.standardError = err
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { p in
                track(nil)
                if takeCancelled() {
                    cont.resume(throwing: CancellationError())
                } else if p.terminationStatus == 0 {
                    cont.resume()
                } else {
                    let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    cont.resume(throwing: LauncherError.message("Unpacking failed on \(archive.lastPathComponent): \(msg.prefix(400))"))
                }
            }
            do { try process.run(); track(process) } catch { cont.resume(throwing: error) }
        }
    }
}

enum Hashing {
    struct Digests { var md5: String; var sha256: String; var size: Int64 }

    /// MD5 (what ModDB lists) and SHA-256 of a file, streamed.
    static func digests(of url: URL) throws -> Digests {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var md5 = Insecure.MD5()
        var sha = SHA256()
        var size: Int64 = 0
        while true {
            let chunk = try handle.read(upToCount: 8 << 20) ?? Data()
            if chunk.isEmpty { break }
            md5.update(data: chunk)
            sha.update(data: chunk)
            size += Int64(chunk.count)
        }
        func hex<D: Sequence>(_ d: D) -> String where D.Element == UInt8 { d.map { String(format: "%02x", $0) }.joined() }
        return Digests(md5: hex(md5.finalize()), sha256: hex(sha.finalize()), size: size)
    }

    /// Throws when the file does not match what the manifest expects.
    static func verify(_ url: URL, against d: Manifest.Download) throws {
        let got = try digests(of: url)
        if let size = d.size, size != got.size {
            throw LauncherError.message("\(d.file): size \(got.size), expected \(size). The author may have updated the file.")
        }
        if let md5 = d.md5, !md5.isEmpty, md5.lowercased() != got.md5 {
            throw LauncherError.message("\(d.file): MD5 does not match. The author may have updated the file.")
        }
        if let sha = d.sha256, !sha.isEmpty, sha.lowercased() != got.sha256 {
            throw LauncherError.message("\(d.file): SHA-256 does not match. The author may have updated the file.")
        }
    }
}
