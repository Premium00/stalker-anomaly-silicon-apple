import AppKit
import SwiftUI
import WebKit

// The launcher's look: black and white like the website. Graphite, a grid and scanlines,
// white as the only accent, sharp corners, monospaced labels. Nothing of the system's form style.
enum Theme {
    static let bg = Color(red: 0.067, green: 0.067, blue: 0.075)
    static let panel = Color(red: 0.106, green: 0.106, blue: 0.122)
    static let line = Color(red: 0.24, green: 0.24, blue: 0.267)
    static let text = Color(red: 0.95, green: 0.95, blue: 0.953)
    static let dim = Color(red: 0.56, green: 0.56, blue: 0.59)
    static let arc = Color(red: 0.93, green: 0.93, blue: 0.935)     // the accent: near white
    static let arcHot = Color(red: 0.78, green: 0.78, blue: 0.80)   // pressed
    static let ok = Color(red: 0.93, green: 0.93, blue: 0.935)
    static let warn = Color(red: 1.00, green: 0.42, blue: 0.30)
    static let switchOn = Color(red: 0.50, green: 0.50, blue: 0.53) // a switch's track: the knob is always white
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

// MARK: background

/// Grid, scanlines and a faint arc glow, drawn once.
struct ZoneBackground: View {
    var body: some View {
        ZStack {
            Theme.bg
            RadialGradient(colors: [Theme.arc.opacity(0.07), .clear], center: UnitPoint(x: 0.85, y: 0.0),
                           startRadius: 0, endRadius: 520)
            Canvas { ctx, size in
                let grid: CGFloat = 32
                var path = Path()
                stride(from: 0, through: size.width, by: grid).forEach { x in
                    path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height))
                }
                stride(from: 0, through: size.height, by: grid).forEach { y in
                    path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y))
                }
                ctx.stroke(path, with: .color(Theme.line.opacity(0.22)), lineWidth: 0.5)
                var scan = Path()
                stride(from: 0, through: size.height, by: 3).forEach { y in
                    scan.addRect(CGRect(x: 0, y: y, width: size.width, height: 1))
                }
                ctx.fill(scan, with: .color(.black.opacity(0.18)))
            }
        }
        .ignoresSafeArea()
    }
}

/// A jagged electric arc, used as the logo's underline.
struct ArcLine: Shape {
    var seed: UInt64 = 7
    func path(in rect: CGRect) -> Path {
        var rng = seed
        func rnd() -> CGFloat { rng = rng &* 6364136223846793005 &+ 1442695040888963407; return CGFloat((rng >> 33) % 1000) / 1000 }
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        let steps = 28
        for i in 1...steps {
            let x = rect.minX + rect.width * CGFloat(i) / CGFloat(steps)
            let y = rect.midY + (rnd() - 0.5) * rect.height
            p.addLine(to: CGPoint(x: x, y: i == steps ? rect.midY : y))
        }
        return p
    }
}

// MARK: building blocks

struct ZoneButtonStyle: ButtonStyle {
    var primary = true
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.mono(12, .bold))
            .kerning(1.5)
            .textCase(.uppercase)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .foregroundStyle(primary ? Theme.bg : Theme.arc)
            .background(primary ? (configuration.isPressed ? Theme.arcHot : Theme.arc) : Color.clear)
            .overlay(Rectangle().stroke(Theme.arc, lineWidth: 1))
            .shadow(color: primary && enabled ? Theme.arc.opacity(0.18) : .clear, radius: configuration.isPressed ? 2 : 8)
            .opacity(enabled ? 1 : 0.35)
            .contentShape(Rectangle())
    }
}

/// A numbered step: `// 01  STALKER ANOMALY`, with a status tag on the right and a blue edge when done.
struct Step<Content: View>: View {
    let number: Int
    let title: String
    var status: String? = nil
    var done = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(String(format: "// %02d", number)).font(Theme.mono(12, .bold)).foregroundStyle(Theme.arc)
                Text(title.uppercased()).font(Theme.mono(13, .bold)).kerning(2).foregroundStyle(Theme.text)
                Spacer()
                if let status {
                    Text(status.uppercased())
                        .font(Theme.mono(10, .bold)).kerning(1.5)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .foregroundStyle(done ? Theme.bg : Theme.dim)
                        .background(done ? Theme.ok : Color.clear)
                        .overlay(Rectangle().stroke(done ? Theme.ok : Theme.line, lineWidth: 1))
                }
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel.opacity(0.92))
        .overlay(alignment: .leading) { Rectangle().fill(done ? Theme.ok : Theme.line).frame(width: 2) }
        .overlay(Rectangle().stroke(Theme.line.opacity(0.7), lineWidth: 1))
    }
}

struct ZoneText: View {
    let text: String
    var color: Color = Theme.dim
    init(_ text: String, color: Color = Theme.dim) { self.text = text; self.color = color }
    var body: some View { Text(text).font(.system(size: 13)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true) }
}

/// A segmented bar, like a PDA's battery meter.
struct SegmentBar: View {
    let value: Double
    var segments = 40
    var body: some View {
        GeometryReader { geo in
            let gap: CGFloat = 2
            let w = (geo.size.width - gap * CGFloat(segments - 1)) / CGFloat(segments)
            HStack(spacing: gap) {
                ForEach(0..<segments, id: \.self) { i in
                    Rectangle()
                        .fill(Double(i) / Double(segments) < value ? Theme.arc : Theme.line.opacity(0.5))
                        .frame(width: max(w, 1))
                }
            }
        }
        .frame(height: 10)
    }
}

// MARK: screen

struct RootView: View {
    @EnvironmentObject var model: AppModel
    var startExpanded = false

    var body: some View {
        ZStack {
            ZoneBackground()
            VStack(spacing: 0) {
                Header()
                ScrollView {
                    VStack(spacing: 14) {
                        UpdateBanner()
                        if let error = model.errorText { ZoneAlert(text: error) }
                        if !model.hasEngine { ZoneAlert(text: "No game engine inside this build. Set SILICONAPPLE_ENGINE for development.") }
                        if !model.paths.available {
                            ZoneAlert(text: "The drive \"\(model.paths.volume?.lastPathComponent ?? "")\" with your game is not connected. Connect it and reopen the launcher, or choose another install folder below.")
                        }
                        GameStep()
                        ModpackStep(expanded: startExpanded, forceShow: startExpanded)
                        if case .working = model.busy { ProgressStep() }
                        LocationRow()
                        LogPanel()
                    }
                    .padding(.horizontal, 28).padding(.vertical, 18)
                }
                PlayBar()
            }
        }
        .preferredColorScheme(.dark)
        .tint(Theme.switchOn)
        .sheet(isPresented: Binding(
            get: { model.downloader.webViewVisible && model.downloader.showSheet },
            set: { if !$0 { model.downloader.showSheet = false } }
        )) { ModDBSheet(webView: model.downloader.webView) }
        .task { await model.start() }
    }
}

/// The project's symbol (Resources/logo.svg), tinted and glowing like the title.
struct LogoMark: View {
    private static let image: NSImage? = {
        guard let url = Paths.resource("logo.svg"), let img = NSImage(contentsOf: url) else { return nil }
        img.isTemplate = true
        return img
    }()

    var body: some View {
        if let img = Self.image {
            Image(nsImage: img)
                .resizable()
                .scaledToFit()
                .foregroundStyle(Theme.text)
                .shadow(color: Theme.arc.opacity(0.22), radius: 10)
        }
    }
}

struct Header: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        HStack(alignment: .bottom) {
            LogoMark()
                .frame(width: 84, height: 96)
                .padding(.trailing, 14)
            VStack(alignment: .leading, spacing: 6) {
                Text("STALKER-ANOMALY")
                    .font(Theme.mono(13, .bold))
                    .kerning(5)
                    .foregroundStyle(Theme.arc)
                Text("SILICON-APPLE")
                    .font(Theme.mono(30, .heavy))
                    .kerning(4)
                    .foregroundStyle(Theme.text)
                    .shadow(color: Theme.arc.opacity(0.22), radius: 10)
                ArcLine()
                    .stroke(Theme.arc, style: StrokeStyle(lineWidth: 1.2, lineJoin: .miter))
                    .frame(width: 290, height: 8)
                    .shadow(color: Theme.arc.opacity(0.35), radius: 4)
                Text("S.T.A.L.K.E.R. ANOMALY 1.5.3  ·  ARM64  ·  METAL")
                    .font(Theme.mono(11, .medium)).kerning(1.5).foregroundStyle(Theme.dim)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                if let v = Updater.currentVersion {
                    Text("V\(v)").font(Theme.mono(10, .bold)).kerning(1.5).foregroundStyle(Theme.arc)
                }
                if let m = model.manifest {
                    Text("PACK \(m.modpack.version)").font(Theme.mono(10, .bold)).kerning(1.5).foregroundStyle(Theme.arc)
                }
                Text("FREE \(ByteCountFormatter.string(fromByteCount: model.freeBytes, countStyle: .file))")
                    .font(Theme.mono(10)).kerning(1).foregroundStyle(Theme.dim)
            }
        }
        .padding(.horizontal, 28).padding(.top, 34).padding(.bottom, 10)
    }
}

/// "A new version is out": shown only when the latest GitHub release is newer than this launcher.
struct UpdateBanner: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        switch model.updater.state {
        case .idle:
            EmptyView()
        case .available(let release):
            frame {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("UPDATE AVAILABLE · V\(release.version)").font(Theme.mono(12, .bold)).kerning(1.5).foregroundStyle(Theme.arc)
                        ZoneText(model.running ? "Quit the game to update." : "The launcher and the engine. Your game, mods, saves and settings stay as they are.")
                    }
                    Spacer()
                    Link(destination: release.page) { Text("WHAT'S NEW ↗").font(Theme.mono(11, .bold)).foregroundStyle(Theme.dim) }
                    Button("Update") { model.installUpdate(release) }
                        .buttonStyle(ZoneButtonStyle())
                        .disabled(model.running || model.busy != .idle)
                }
            }
        case .working(let step):
            frame {
                VStack(alignment: .leading, spacing: 8) {
                    Text("UPDATING · \(step.uppercased())").font(Theme.mono(12, .bold)).kerning(1.5).foregroundStyle(Theme.arc)
                    SegmentBar(value: model.updater.progress)
                }
            }
        case .failed(let message, let release):
            frame {
                HStack(spacing: 12) {
                    ZoneText(message, color: Theme.warn)
                    Spacer()
                    Link(destination: release?.page ?? Updater.releasesPage) {
                        Text("DOWNLOAD BY HAND ↗").font(Theme.mono(11, .bold)).foregroundStyle(Theme.arc)
                    }
                    if let release, Updater.replaceableApp != nil {
                        Button("Retry") { model.installUpdate(release) }.buttonStyle(ZoneButtonStyle(primary: false))
                    }
                }
            }
        }
    }

    private func frame<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.arc.opacity(0.08))
            .overlay(Rectangle().stroke(Theme.arc.opacity(0.6), lineWidth: 1))
    }
}

struct GameStep: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Step(number: 1, title: "Stalker Anomaly", status: model.gameReady ? "verified" : "missing", done: model.gameReady) {
            switch model.gameState {
            case .ok:
                ZoneText("Anomaly 1.5.3 is installed. All 67 archives have been checked.", color: Theme.text)
            case .missing, .incomplete:
                if case .incomplete(let missing, let wrong) = model.gameState {
                    ZoneText("Incomplete: \(missing) files missing, \(wrong) with the wrong size.", color: Theme.warn)
                }
                ZoneText("stalker-anomaly-silicon-apple runs the game, and the game's own files come from the Anomaly team. They are free: about 9 GB to download and 17 GB on disk. If you already have Anomaly 1.5.3, point us to it and nothing is downloaded.")
                HStack(spacing: 10) {
                    Button("Download Anomaly") { model.downloadGame() }.buttonStyle(ZoneButtonStyle())
                    Button("I have it already") { model.useExistingGame() }.buttonStyle(ZoneButtonStyle(primary: false))
                    Spacer()
                    if let page = model.manifest?.game.download.page, let url = URL(string: page) {
                        Link(destination: url) { Text("MODDB ↗").font(Theme.mono(11, .bold)).foregroundStyle(Theme.dim) }
                    }
                }
                .disabled(model.busy != .idle)
            }
        }
    }
}

struct ModpackStep: View {
    @EnvironmentObject var model: AppModel
    @State var expanded = false
    var forceShow = false

    var body: some View {
        Step(number: 2, title: "Modpack", status: model.modpackInstalled ? "installed" : "optional", done: model.modpackInstalled) {
            if let m = model.manifest {
                ZoneText("\(m.mods.count) mods tested on Apple Silicon. Each one downloads from its author's page, and our Mac fixes go on top.")
                HStack(spacing: 18) {
                    Toggle(isOn: $model.useMods) { Text("PLAY WITH MODS").font(Theme.mono(11, .bold)).kerning(1) }
                        .toggleStyle(.switch).controlSize(.mini)
                        .disabled(!model.modpackInstalled)
                    Button { withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() } } label: {
                        Text("\(expanded ? "▾" : "▸") \(model.wanted.count)/\(m.mods.count) SELECTED")
                            .font(Theme.mono(11, .bold)).kerning(1).foregroundStyle(Theme.arc)
                    }
                    .buttonStyle(.plain)
                }
                if expanded { ModList(manifest: m) }
                HStack(spacing: 10) {
                    Button(model.modpackInstalled ? (model.modpackUpdate ? "Update modpack" : "Repair modpack") : "Install modpack") {
                        model.installModpack()
                    }
                    .buttonStyle(ZoneButtonStyle())
                    .disabled(model.busy != .idle || !(model.gameReady || forceShow))
                    if model.modpackInstalled {
                        Button("Mods folder") { model.openFolder(model.paths.mods) }.buttonStyle(ZoneButtonStyle(primary: false))
                    }
                }
                if model.modpackInstalled {
                    Toggle(isOn: $model.recommendedSettings) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("RECOMMENDED SETTINGS").font(Theme.mono(11, .bold)).kerning(1)
                            Text("Tested graphics and mod options, fitted to your screen. Set on install and when switched on; your own changes stay. Key bindings stay yours.")
                                .font(.system(size: 11)).foregroundStyle(Theme.dim)
                        }
                    }
                    .toggleStyle(.switch).tint(Theme.switchOn)
                }
                if !model.gameReady && !forceShow {
                    ZoneText("Install Stalker Anomaly first.")
                }
            } else {
                ZoneText("Loading the modpack definition…")
            }
        }
    }
}

struct ModList: View {
    @EnvironmentObject var model: AppModel
    let manifest: Manifest
    var groups: [(String, [Manifest.Mod])] {
        var order: [String] = []
        var map: [String: [Manifest.Mod]] = [:]
        for mod in manifest.mods {
            let g = mod.group ?? "Other"
            if map[g] == nil { order.append(g) }
            map[g, default: []].append(mod)
        }
        return order.map { ($0, map[$0]!) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top, spacing: 8) {
                Text("i").font(Theme.mono(11, .heavy)).foregroundStyle(Theme.bg)
                    .frame(width: 16, height: 16).background(Theme.arc)
                Text("The pack is tuned and tested as a whole. You can switch mods off, but some build on others: switching one off also switches off the mods that need it, and switching a mod on brings back what it needs. Fewer mods can still change how the rest behave.")
                    .font(.system(size: 11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
            .padding(.top, 6)
            ForEach(groups, id: \.0) { group, mods in
                Text("[ \(group.uppercased()) ]").font(Theme.mono(10, .bold)).kerning(2).foregroundStyle(Theme.dim)
                    .padding(.top, 10).padding(.bottom, 4)
                ForEach(mods) { mod in ModRow(mod: mod, manifest: manifest) }
            }
        }
    }
}

struct ModRow: View {
    @EnvironmentObject var model: AppModel
    let mod: Manifest.Mod
    let manifest: Manifest

    var body: some View {
        let available = model.available(mod, in: manifest)
        let on = model.wanted.contains(mod.id)
        let needs = (mod.requires ?? []).compactMap { id in manifest.mods.first { $0.id == id }?.name }
        let neededBy = model.dependents(of: mod, in: manifest)
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button { model.toggle(mod) } label: {
                Text(on ? "[■]" : "[ ]").font(Theme.mono(12, .bold)).foregroundStyle(on ? Theme.arc : Theme.dim)
            }
            .buttonStyle(.plain)
            .disabled(!available || model.busy != .idle)
            .help(available ? (mod.isOptional ? "Optional" : "Part of the tested setup") : "Waits for a mod that is not in the pack yet")
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(mod.name).font(.system(size: 13, weight: .medium)).foregroundStyle(available ? Theme.text : Theme.dim)
                    if let v = mod.version { Text("v\(v)").font(Theme.mono(10)).foregroundStyle(Theme.dim) }
                    if model.installed[mod.id] != nil { Text("●").font(.system(size: 8)).foregroundStyle(Theme.ok) }
                }
                if !available {
                    Text("needs \((mod.requires ?? []).joined(separator: ", "))").font(Theme.mono(10)).foregroundStyle(Theme.warn)
                } else if !needs.isEmpty {
                    Text("needs \(needs.joined(separator: ", "))").font(Theme.mono(10)).foregroundStyle(Theme.dim)
                }
                if !neededBy.isEmpty {
                    Text("needed by \(neededBy.joined(separator: ", "))").font(Theme.mono(10)).foregroundStyle(Theme.dim)
                }
                if let d = mod.description, !on {
                    Text(d).font(.system(size: 11)).foregroundStyle(Theme.dim).lineLimit(2)
                }
            }
            Spacer()
            if let a = mod.author { Text(a).font(Theme.mono(10)).foregroundStyle(Theme.dim) }
            if let page = mod.download.page, let url = URL(string: page) {
                Link(destination: url) { Text("↗").font(Theme.mono(12, .bold)).foregroundStyle(Theme.arc) }.help("Author's page")
            }
        }
        .padding(.vertical, 5)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line.opacity(0.35)).frame(height: 0.5) }
    }
}

struct ProgressStep: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Step(number: 0, title: "Working", status: String(format: "%.0f%%", model.progress * 100)) {
            SegmentBar(value: model.progress)
            Text(model.step).font(Theme.mono(11)).foregroundStyle(Theme.dim)
            if let t = model.downloader.transfer {
                Text(Self.describe(t))
                    .font(Theme.mono(11, .bold)).kerning(0.5)
                    .foregroundStyle(t.paused ? Theme.warn : Theme.arc)
            }
            HStack(spacing: 10) {
                if let t = model.downloader.transfer, model.downloader.canPause {
                    if t.paused {
                        Button("Resume") { model.resumeDownload() }.buttonStyle(ZoneButtonStyle())
                    } else {
                        Button("Pause") { model.pauseDownload() }.buttonStyle(ZoneButtonStyle(primary: false))
                    }
                }
                Button("Cancel") { model.cancelWork() }
                    .buttonStyle(ZoneButtonStyle(primary: false))
                    .help("Stop and delete what was downloaded for this file. Mods installed so far stay.")
                Spacer()
                if model.downloader.webViewVisible {
                    Button("Show ModDB") { model.downloader.showSheet = true }
                        .buttonStyle(ZoneButtonStyle(primary: false))
                        .help("Open it if ModDB asks you to confirm that you are human")
                }
            }
        }
    }

    /// "1.2 GB of 9.7 GB · 12.4 MB/s · about 11 min left"
    static func describe(_ t: Downloader.Transfer) -> String {
        let bytes = { (n: Int64) in ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
        var parts = [t.total > 0 ? "\(bytes(t.received)) of \(bytes(t.total))" : bytes(t.received)]
        if t.paused {
            parts.append("paused")
        } else if t.bytesPerSecond > 0 {
            parts.append("\(bytes(Int64(t.bytesPerSecond)))/s")
            if let left = t.remaining { parts.append("about \(duration(left)) left") }
        }
        return parts.joined(separator: "  ·  ")
    }

    static func duration(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        if s < 60 { return "\(max(s, 1)) s" }
        if s < 3600 { return "\((s + 30) / 60) min" }
        return "\(s / 3600) h \((s % 3600 + 30) / 60) min"
    }
}

/// Where everything is installed, with a button to move it (an external SSD, another folder).
struct LocationRow: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        HStack(spacing: 10) {
            Text("INSTALL FOLDER").font(Theme.mono(10, .bold)).kerning(1.5).foregroundStyle(Theme.dim)
            Text(model.paths.root.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                .font(Theme.mono(11)).foregroundStyle(model.paths.available ? Theme.text : Theme.warn)
                .lineLimit(1).truncationMode(.middle)
                .help(model.paths.root.path)
            Spacer()
            Button("Show") { model.openFolder(model.paths.root) }
                .buttonStyle(ZoneButtonStyle(primary: false))
                .disabled(!model.paths.available)
            Button(model.gameReady || model.modpackInstalled ? "Move" : "Change") { model.chooseLocation() }
                .buttonStyle(ZoneButtonStyle(primary: false))
                .disabled(model.busy != .idle || model.running)
                .help("Put the game, the mods and the saves somewhere else, for example on an external SSD. What is installed moves along.")
        }
    }
}

struct LogPanel: View {
    @EnvironmentObject var model: AppModel
    @State private var open = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { open.toggle() } label: {
                Text("\(open ? "▾" : "▸") LOG").font(Theme.mono(11, .bold)).kerning(1.5).foregroundStyle(Theme.dim)
            }
            .buttonStyle(.plain)
            if open {
                ScrollView {
                    Text(model.logLines.isEmpty ? "—" : model.logLines.map { "> " + $0 }.joined(separator: "\n"))
                        .font(Theme.mono(11)).foregroundStyle(Theme.arc.opacity(0.85))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(10)
                }
                .frame(height: 150)
                .background(Color.black.opacity(0.4))
                .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
                HStack(spacing: 10) {
                    Button("Logs") { model.openFolder(model.paths.logs) }.buttonStyle(ZoneButtonStyle(primary: false))
                    Button("Install folder") { model.openFolder(model.paths.root) }.buttonStyle(ZoneButtonStyle(primary: false))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ZoneAlert: View {
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("!").font(Theme.mono(14, .heavy)).foregroundStyle(Theme.bg)
                .frame(width: 22, height: 22).background(Theme.warn)
            Text(text).font(.system(size: 13)).foregroundStyle(Theme.text)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.warn.opacity(0.12))
        .overlay(Rectangle().stroke(Theme.warn.opacity(0.7), lineWidth: 1))
    }
}

struct PlayBar: View {
    @EnvironmentObject var model: AppModel
    var canPlay: Bool { model.gameReady && model.hasEngine && !model.running && model.busy == .idle }
    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.running ? "PLAYING" : (canPlay ? "READY" : "NOT READY"))
                    .font(Theme.mono(11, .bold)).kerning(2)
                    .foregroundStyle(model.running || canPlay ? Theme.arc : Theme.dim)
                Text(model.running ? "The game is running." :
                     !model.gameReady ? "Install Stalker Anomaly to play." :
                     (model.useMods && model.modpackInstalled ? "With the stalker-anomaly-silicon-apple modpack" : "Vanilla Anomaly"))
                    .font(.system(size: 12)).foregroundStyle(Theme.dim)
            }
            Spacer()
            Toggle(isOn: $model.showFPS) {
                Text("FPS COUNTER").font(Theme.mono(11, .bold)).kerning(1).foregroundStyle(Theme.dim)
            }
            .toggleStyle(.switch).controlSize(.mini).tint(Theme.switchOn)
            .help("Show Apple's Metal performance HUD in the game: frames per second and frame time.")
            Button(action: model.play) {
                Text("PLAY")
                    .font(Theme.mono(15, .heavy)).kerning(3)
                    .frame(width: 230, height: 44)
                    .foregroundStyle(canPlay ? Theme.bg : Theme.dim)
                    .background(canPlay ? Theme.arc : Theme.panel)
                    .overlay(Rectangle().stroke(canPlay ? Theme.arcHot : Theme.line, lineWidth: 1))
                    .shadow(color: canPlay ? Theme.arc.opacity(0.25) : .clear, radius: 14)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
            .disabled(!canPlay)
        }
        .padding(.horizontal, 28).padding(.vertical, 16)
        .background(Theme.bg.opacity(0.95))
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

struct ModDBSheet: View {
    @EnvironmentObject var model: AppModel
    let webView: WKWebView
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("MODDB").font(Theme.mono(12, .bold)).kerning(2).foregroundStyle(Theme.arc)
                Text("If ModDB asks you to confirm you are human, do it here. The download then starts by itself.")
                    .font(.system(size: 12)).foregroundStyle(Theme.dim)
                Spacer()
                Button("Hide") { model.downloader.showSheet = false }.buttonStyle(ZoneButtonStyle(primary: false))
            }
            .padding(12)
            .background(Theme.bg)
            WebViewHost(webView: webView)
        }
        .frame(minWidth: 900, minHeight: 600)
    }
}

struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

// MARK: icon

/// The launcher's app icon, rendered by `SiliconApple --render-icon <png>`: the apple symbol glowing on
/// graphite, on the macOS icon grid (824 pt body in a 1024 pt canvas).
struct IconView: View {
    var body: some View {
        let body = RoundedRectangle(cornerRadius: 185, style: .continuous)
        ZStack {
            body
                .fill(LinearGradient(colors: [Color(red: 0.14, green: 0.14, blue: 0.15), Theme.bg],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(RadialGradient(colors: [Theme.arc.opacity(0.06), .clear], center: .center,
                                        startRadius: 0, endRadius: 380).clipShape(body))
                .overlay(body.stroke(Theme.arc.opacity(0.35), lineWidth: 4))
                .frame(width: 824, height: 824)
                .shadow(color: .black.opacity(0.5), radius: 20, y: 10)
            LogoMark()
                .frame(width: 470, height: 540)
        }
        .frame(width: 1024, height: 1024)
    }
}
