import SwiftUI
import AppKit

@main
struct Main {
    static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--probe"), i + 1 < args.count {
            Probe.run(urls: Array(args[(i + 1)...]))
            return
        }
        if let i = args.firstIndex(of: "--render-icon"), i + 1 < args.count {
            MainActor.assumeIsolated {
                let renderer = ImageRenderer(content: IconView())
                renderer.scale = 1
                if let cg = renderer.cgImage {
                    let rep = NSBitmapImageRep(cgImage: cg)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[i + 1]))
                }
            }
            return
        }
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            Headless.snapshot(to: args[i + 1], expandMods: args.contains("--expand"), demoTransfer: args.contains("--demo-transfer"))
            return
        }
        if let i = args.firstIndex(of: "--fetch"), i + 2 < args.count {
            // Development: download ModDB start links into a folder (`--fetch <dir> <start-url>...`).
            Headless.fetch(dir: args[i + 1], urls: Array(args[(i + 2)...]))
            return
        }
        if let i = args.firstIndex(of: "--adopt"), i + 1 < args.count {
            // Test of "I have it already": clone a local Anomaly 1.5.3 folder into the install.
            MainActor.assumeIsolated {
                let paths = Paths.standard
                do {
                    try paths.ensure()
                    let src = URL(fileURLWithPath: args[i + 1])
                    let root = GameData.findRoot(in: src) ?? src
                    try Installer(paths: paths, log: { print($0) }).adoptGameFolder(root, move: false)
                    print("game: \(GameData.check(paths.game))")
                } catch { print("ERROR:", error.localizedDescription); exit(1) }
            }
            return
        }
        if let i = args.firstIndex(of: "--play-test"), i + 1 < args.count {
            // Test of the Play button: the same start, plus an engine script and a time limit (implies offscreen).
            MainActor.assumeIsolated {
                let paths = Paths.standard
                let modded = (try? Data(contentsOf: paths.installedPack)) != nil
                do {
                    let p = try GameRunner.play(paths: paths, modded: modded,
                                                extraArgs: ["--script", args[i + 1], "--exit-after", "420"])
                    print("engine started (modded: \(modded)), pid \(p.processIdentifier)")
                    p.waitUntilExit()
                    print("engine exited: \(p.terminationStatus)")
                    exit(p.terminationStatus)
                } catch { print("ERROR:", error.localizedDescription); exit(1) }
            }
            return
        }
        if let i = args.firstIndex(of: "--transfer-test"), i + 2 < args.count {
            // Development: download a URL into a folder with a pause, a resume, then a cancel (or to the end with --finish).
            Headless.transferTest(dir: args[i + 1], url: args[i + 2], finish: args.contains("--finish"))
            return
        }
        if let i = args.firstIndex(of: "--extract-cancel-test"), i + 2 < args.count {
            // Development: unpack an archive and cancel it after three seconds.
            let dest = URL(fileURLWithPath: args[i + 2])
            Task.detached {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                Archive.cancelCurrent()
            }
            let sem = DispatchSemaphore(value: 0)
            Task.detached {
                do {
                    try await Archive.extract(URL(fileURLWithPath: args[i + 1]), to: dest) { _ in }
                    print("finished (not cancelled)")
                } catch is CancellationError { print("CANCELLED") } catch { print("FAIL", error.localizedDescription) }
                sem.signal()
            }
            sem.wait()
            return
        }
        if let i = args.firstIndex(of: "--move-test"), i + 1 < args.count {
            // Development: move the install to another folder, as the Move button does.
            MainActor.assumeIsolated {
                let app = NSApplication.shared
                app.setActivationPolicy(.accessory)
                let model = AppModel()
                objc_setAssociatedObject(app, "model", model, .OBJC_ASSOCIATION_RETAIN)
                Task { @MainActor in
                    await model.start()
                    print("from:", model.paths.root.path)
                    model.moveInstall(to: URL(fileURLWithPath: args[i + 1], isDirectory: true))
                    while model.busy != .idle { try? await Task.sleep(nanoseconds: 200_000_000) }
                    print("to:", model.paths.root.path, "error:", model.errorText ?? "none")
                    exit(0)
                }
                app.run()
            }
            return
        }
        if args.contains("--self-update") {
            // Updates this app to the latest release without the window (also a test of the Update button).
            Headless.selfUpdate()
            return
        }
        if let i = args.firstIndex(of: "--install") {
            // Headless modpack install for testing: `--install id1,id2` (or `all`).
            let ids = i + 1 < args.count ? args[i + 1] : "all"
            Headless.install(ids: ids)
            return
        }
        SiliconAppleApp.main()
    }
}

@MainActor
enum Headless {
    nonisolated static func fetch(dir: String, urls: [String]) {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            let downloader = Downloader()
            let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 900, height: 600), styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            window.contentView = downloader.webView
            window.orderBack(nil)
            objc_setAssociatedObject(app, "dl", downloader, .OBJC_ASSOCIATION_RETAIN)
            Task { @MainActor in
                let folder = URL(fileURLWithPath: dir, isDirectory: true)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for u in urls {
                    let d = Manifest.Download(url: u, page: nil, file: "_", size: nil, md5: nil, sha256: nil)
                    do {
                        let f = try await downloader.fetch(d, into: folder) { _ in }
                        let dg = try Hashing.digests(of: f)
                        print("OK \(u) \(f.lastPathComponent) \(dg.size) \(dg.md5)")
                    } catch { print("FAIL \(u) \(error.localizedDescription)") }
                }
                exit(0)
            }
            app.run()
        }
    }

    /// Renders the launcher window to a PNG in a window placed off screen (for docs and checks).
    nonisolated static func transferTest(dir: String, url: String, finish: Bool) {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            let downloader = Downloader()
            let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 900, height: 600), styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            window.contentView = downloader.webView
            window.orderBack(nil)
            objc_setAssociatedObject(app, "dl", downloader, .OBJC_ASSOCIATION_RETAIN)
            @MainActor func show(_ label: String) {
                if let t = downloader.transfer { print(label, ProgressStep.describe(t)) } else { print(label, "no transfer") }
            }
            Task { @MainActor in
                let folder = URL(fileURLWithPath: dir, isDirectory: true)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let d = Manifest.Download(url: url, page: nil, file: "_", size: nil, md5: nil, sha256: nil)
                Task { @MainActor in
                    // wait for bytes, then pause, resume, cancel
                    while (downloader.transfer?.received ?? 0) == 0 { try? await Task.sleep(nanoseconds: 200_000_000) }
                    try? await Task.sleep(nanoseconds: finish ? 700_000_000 : 4_000_000_000); show("running:")
                    downloader.pause(); show("paused:")
                    let atPause = downloader.transfer?.received ?? 0
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    let stillAtPause = downloader.transfer?.received ?? 0
                    print("bytes while paused:", stillAtPause - atPause)
                    downloader.resume(); show("resumed:")
                    try? await Task.sleep(nanoseconds: 4_000_000_000); show("running:")
                    if !finish { downloader.cancel(); print("cancel sent") }
                }
                do {
                    let f = try await downloader.fetch(d, into: folder) { _ in }
                    let dg = try Hashing.digests(of: f)
                    print("DONE \(f.lastPathComponent) \(dg.size) \(dg.md5)")
                } catch is CancellationError {
                    let left = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
                    print("CANCELLED, files left: \(left)")
                } catch { print("FAIL \(error.localizedDescription)") }
                exit(0)
            }
            app.run()
        }
    }

    nonisolated static func snapshot(to path: String, expandMods: Bool, demoTransfer: Bool = false) {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            let model = AppModel()
            objc_setAssociatedObject(app, "model", model, .OBJC_ASSOCIATION_RETAIN)
            Task { @MainActor in
                await model.start()
                if demoTransfer {
                    model.busy = .working("Installing Anomaly 1.5.3")
                    model.progress = 0.21
                    model.step = "Downloading Anomaly-1.5.3-Full.2.7z from ModDB"
                    model.downloader.transfer = Downloader.Transfer(received: 4_160_000_000, total: 9_730_000_000, bytesPerSecond: 23_400_000)
                }
                let size = NSSize(width: 860, height: expandMods ? 1500 : 760)
                let host = NSHostingView(rootView: RootView(startExpanded: expandMods).environmentObject(model))
                host.frame = NSRect(origin: .zero, size: size)
                let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: size.width, height: size.height),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = host
                window.orderFrontRegardless()
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                host.layoutSubtreeIfNeeded()
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { exit(1) }
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                print("wrote \(path)")
                exit(0)
            }
            app.run()
        }
    }

    nonisolated static func selfUpdate() {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            let updater = Updater()
            objc_setAssociatedObject(app, "updater", updater, .OBJC_ASSOCIATION_RETAIN)
            Task { @MainActor in
                guard let current = Updater.currentVersion else { print("not a release build"); exit(2) }
                await updater.check()
                guard case .available(let release) = updater.state else { print("up to date (\(current))"); exit(0) }
                print("updating \(current) -> \(release.version)")
                updater.install(release, paths: Paths.standard, log: { print($0) })
                while true {
                    if case .failed(let message, _) = updater.state { print("ERROR:", message); exit(1) }
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
            }
            app.run()
        }
    }

    nonisolated static func install(ids: String) {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            let model = AppModel()
            objc_setAssociatedObject(app, "model", model, .OBJC_ASSOCIATION_RETAIN)
            Task { @MainActor in
                await model.start()
                guard let m = model.manifest else { print("no manifest"); exit(2) }
                if ids != "all" {
                    let set = Set(ids.split(separator: ",").map(String.init))
                    model.wanted = model.wanted.intersection(set)
                }
                print("installing: \(model.wanted.sorted().joined(separator: ", ")) of \(m.mods.count)")
                model.installModpack()
                var last = ""
                while model.busy != .idle {
                    if model.step != last { last = model.step; print(String(format: "%3.0f%% %@", model.progress * 100, last)) }
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
                model.logLines.forEach { print("log:", $0) }
                if let e = model.errorText { print("ERROR:", e); exit(1) }
                exit(0)
            }
            app.run()
        }
    }
}

struct SiliconAppleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("stalker-anomaly-silicon-apple", id: "main") {
            RootView()
                .environmentObject(model)
                .frame(minWidth: 760, minHeight: 620)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 860, height: 760)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Comes to the front also when started from a terminal (a bare binary, not the .app).
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
}
