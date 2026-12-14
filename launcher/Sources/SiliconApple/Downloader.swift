import Foundation
import WebKit

/// Downloads a manifest file into the downloads folder.
///
/// - Direct links (GitHub) go through URLSession.
/// - ModDB answers scripted clients with 403 (Cloudflare), so ModDB goes through a WKWebView: it opens
///   the `start` page, follows the mirror link the page offers, and WebKit turns the file into a download.
///   The web view is shown in the launcher while it works, so a Cloudflare check can be passed by hand.
@MainActor
final class Downloader: NSObject, ObservableObject {
    @Published var webViewVisible = false
    /// The page is shown to the user: on request, or by itself when no download started after 20 s
    /// (usually a Cloudflare check that wants a click).
    @Published var showSheet = false
    private var revealTask: Task<Void, Never>?
    let webView: WKWebView

    /// The file being downloaded, for the progress panel: bytes, speed and whether it is paused.
    struct Transfer: Equatable {
        var received: Int64 = 0
        var total: Int64 = 0          // 0 when the server does not say
        var bytesPerSecond: Double = 0
        var paused = false
        /// Seconds left at the current speed, nil while unknown.
        var remaining: Double? {
            guard total > 0, bytesPerSecond > 1, !paused else { return nil }
            return Double(max(total - received, 0)) / bytesPerSecond
        }
    }
    @Published var transfer: Transfer?
    private var meter = RateMeter()
    private var direct: DirectJob?
    private var modDBDownload: WKDownload?
    private var modDBResumeData: Data?
    private var modDBStart: URL?
    private var pausing = false
    /// The page turned into a download already: ModDB pages also start one by themselves after a few seconds,
    /// and a second download would write the same file at the same time.
    private var downloadStarted = false

    private var continuation: CheckedContinuation<URL, Error>?
    private var destination: URL?
    private var progressHandler: ((Double) -> Void)?
    private var observation: NSKeyValueObservation?
    private var mirrorFollowed = false
    private var timeoutTask: Task<Void, Never>?

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default() // keep Cloudflare's clearance between runs
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 600), configuration: config)
        super.init()
        webView.navigationDelegate = self
    }

    /// Returns the downloaded file, already in `dir` under the manifest's file name.
    func fetch(_ d: Manifest.Download, into dir: URL, progress: @escaping (Double) -> Void) async throws -> URL {
        let target = dir.appendingPathComponent(d.file)
        if FileManager.default.fileExists(atPath: target.path) {
            if (try? Hashing.verify(target, against: d)) != nil { progress(1); return target }
            try? FileManager.default.removeItem(at: target)
        }
        // A copy the user downloaded by hand in their browser.
        if let manual = findInUserDownloads(d) {
            try FileManager.default.copyItem(at: manual, to: target)
            progress(1)
            return target
        }
        guard let url = URL(string: d.url) else { throw LauncherError.message("Bad URL: \(d.url)") }
        if d.isModDB {
            return try await fetchModDB(url, to: target, progress: progress)
        }
        return try await fetchDirect(url, to: target, progress: progress)
    }

    private func findInUserDownloads(_ d: Manifest.Download) -> URL? {
        if ProcessInfo.processInfo.environment["SILICONAPPLE_NO_USER_DOWNLOADS"] != nil { return nil }
        let fm = FileManager.default
        guard let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return nil }
        let candidate = downloads.appendingPathComponent(d.file)
        guard fm.fileExists(atPath: candidate.path), d.md5 != nil || d.sha256 != nil else { return nil }
        return (try? Hashing.verify(candidate, against: d)) != nil ? candidate : nil
    }

    // MARK: pause, resume, cancel

    /// Pause and Resume are offered for the whole download: a ModDB file the server cannot resume starts again.
    var canPause: Bool { transfer != nil && (direct != nil || modDBStart != nil) }

    func pause() {
        guard var t = transfer, !t.paused else { return }
        t.paused = true
        t.bytesPerSecond = 0
        transfer = t
        if let job = direct {
            job.pause()
        } else {
            pausing = true
            timeoutTask?.cancel()
            webView.stopLoading()
            if let download = modDBDownload {
                download.cancel { [weak self] data in
                    Task { @MainActor in if let data { self?.modDBResumeData = data } }
                }
                modDBDownload = nil
            }
        }
    }

    func resume() {
        guard var t = transfer, t.paused else { return }
        t.paused = false
        transfer = t
        meter = RateMeter()
        if let job = direct {
            job.resume()
        } else {
            pausing = false
            armTimeout(seconds: 6 * 3600)
            if let data = modDBResumeData {
                modDBResumeData = nil
                webView.resumeDownload(fromResumeData: data) { [weak self] download in
                    Task { @MainActor in self?.attach(download) }
                }
            } else if let start = modDBStart {
                // The server gave nothing to resume from: start the file again.
                mirrorFollowed = false
                downloadStarted = false
                webView.load(URLRequest(url: start))
            }
        }
    }

    /// Stops the download and deletes what came so far.
    func cancel() {
        if let job = direct {
            job.cancel()
            direct = nil
        }
        pausing = false
        modDBDownload?.cancel()
        modDBDownload = nil
        modDBResumeData = nil
        if let target = destination { try? FileManager.default.removeItem(at: target.appendingPathExtension("part")) }
        finish(.failure(CancellationError()))
        transfer = nil
    }

    private func report(_ received: Int64, _ total: Int64) {
        guard var t = transfer, !t.paused else { return }
        t.received = received
        t.total = total
        t.bytesPerSecond = meter.add(received)
        transfer = t
    }

    // MARK: direct

    private func fetchDirect(_ url: URL, to target: URL, progress: @escaping (Double) -> Void) async throws -> URL {
        transfer = Transfer()
        meter = RateMeter()
        defer { transfer = nil; direct = nil }
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
            let job = DirectJob(url: url, target: target, onProgress: { [weak self] received, total in
                Task { @MainActor in
                    self?.report(received, total)
                    if total > 0 { progress(Double(received) / Double(total)) }
                }
            }, onDone: { result in cont.resume(with: result) })
            direct = job
            job.start()
        }
    }

    /// One URLSession download that can stop with resume data and go on from it.
    private final class DirectJob: NSObject, URLSessionDownloadDelegate {
        private let url: URL
        private let target: URL
        private let onProgress: (Int64, Int64) -> Void
        private var onDone: ((Result<URL, Error>) -> Void)?
        private let queue = OperationQueue()
        private var session: URLSession!
        private var task: URLSessionDownloadTask?
        private var resumeData: Data?
        private var paused = false

        init(url: URL, target: URL, onProgress: @escaping (Int64, Int64) -> Void, onDone: @escaping (Result<URL, Error>) -> Void) {
            self.url = url
            self.target = target
            self.onProgress = onProgress
            self.onDone = onDone
            super.init()
            queue.maxConcurrentOperationCount = 1
            session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: queue)
        }

        func start() { queue.addOperation { self.begin() } }

        private func begin() {
            let t = resumeData.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: url)
            resumeData = nil
            task = t
            t.resume()
        }

        func pause() {
            queue.addOperation {
                guard !self.paused, let t = self.task else { return }
                self.paused = true
                t.cancel { data in self.queue.addOperation { self.resumeData = data } }
                self.task = nil
            }
        }

        func resume() {
            queue.addOperation {
                guard self.paused else { return }
                self.paused = false
                self.begin()
            }
        }

        func cancel() {
            queue.addOperation {
                self.task?.cancel()
                self.task = nil
                self.finish(.failure(CancellationError()))
                self.session.invalidateAndCancel()
            }
        }

        private func finish(_ result: Result<URL, Error>) {
            guard let done = onDone else { return }
            onDone = nil
            done(result)
        }

        func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            onProgress(totalBytesWritten, max(totalBytesExpectedToWrite, 0))
        }

        func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
            let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                finish(.failure(LauncherError.message("Download of \(target.lastPathComponent) failed (HTTP \(status)).")))
                return
            }
            do {
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.moveItem(at: location, to: target)
                finish(.success(target))
            } catch {
                finish(.failure(error))
            }
            s.finishTasksAndInvalidate()
        }

        func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            guard let error else { return }
            // A pause (or a cancel already reported) stops the task on purpose; resume data carries a pause on.
            if (error as NSError).code == NSURLErrorCancelled && (paused || onDone == nil) { return }
            finish(.failure(error))
        }
    }

    // MARK: ModDB

    private func fetchModDB(_ url: URL, to target: URL, progress: @escaping (Double) -> Void) async throws -> URL {
        destination = target
        progressHandler = progress
        mirrorFollowed = false
        webViewVisible = true
        modDBStart = url
        modDBResumeData = nil
        pausing = false
        downloadStarted = false
        transfer = Transfer()
        meter = RateMeter()
        revealTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard !Task.isCancelled else { return }
            self?.showSheet = true
        }
        defer {
            webViewVisible = false
            showSheet = false
            revealTask?.cancel()
            timeoutTask?.cancel()
            observation = nil
            transfer = nil
            modDBDownload = nil
            modDBResumeData = nil
            modDBStart = nil
        }
        return try await withCheckedThrowingContinuation { cont in
            continuation = cont
            webView.load(URLRequest(url: url))
            armTimeout(seconds: 120)
        }
    }

    /// Fails the download when nothing starts in time (a Cloudflare check left unsolved, a changed page).
    private func armTimeout(seconds: UInt64) {
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.finish(.failure(LauncherError.message("ModDB did not start the download. Open the page, download the file into ~/Downloads, and try again.")))
        }
    }

    private func finish(_ result: Result<URL, Error>) {
        guard let c = continuation else { return }
        continuation = nil
        webView.stopLoading()
        c.resume(with: result)
    }

    /// ModDB's start page holds the mirror link as `#downloadon`; some pages start the download by
    /// themselves after a few seconds, which also lands in `navigationResponse`.
    private let findMirrorJS = """
    (function(){
      var a = document.querySelector('#downloadon') || document.querySelector('a[href*="/downloads/mirror/"]') || document.querySelector('a[href*="/addons/mirror/"]');
      return a ? a.href : null;
    })();
    """
}

extension Downloader: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard continuation != nil, !mirrorFollowed, !downloadStarted else { return }
        webView.evaluateJavaScript(findMirrorJS) { [weak self] result, _ in
            Task { @MainActor in
                guard let self, let href = result as? String, let url = URL(string: href) else { return }
                self.mirrorFollowed = true
                self.webView.load(URLRequest(url: url))
            }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let isFile = !navigationResponse.canShowMIMEType ||
            ((navigationResponse.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().contains("attachment") ?? false)
        if isFile && (downloadStarted || pausing) { return .cancel } // one download per file
        if let http = navigationResponse.response as? HTTPURLResponse,
           let disposition = http.value(forHTTPHeaderField: "Content-Disposition"), disposition.lowercased().contains("attachment") {
            return .download
        }
        return navigationResponse.canShowMIMEType ? .allow : .download
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        guard !downloadStarted else { download.cancel(); return }
        downloadStarted = true
        revealTask?.cancel()
        showSheet = false
        armTimeout(seconds: 6 * 3600)
        attach(download)
    }

    /// A new or resumed ModDB download: follow its progress.
    fileprivate func attach(_ download: WKDownload) {
        download.delegate = self
        modDBDownload = download
        observation = download.progress.observe(\.fractionCompleted) { [weak self] p, _ in
            let value = p.fractionCompleted, done = p.completedUnitCount, total = p.totalUnitCount
            Task { @MainActor in
                self?.report(done, max(total, 0))
                self?.progressHandler?(value)
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        // Cancelled navigations happen when a page turns into a download; only real failures matter.
        if (error as NSError).code != NSURLErrorCancelled && (error as NSError).code != 102 { finish(.failure(error)) }
    }
}

extension Downloader: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        guard var target = destination else { return nil }
        // No file name in the manifest (the --fetch tool): keep the server's.
        if target.lastPathComponent == "_" {
            target = target.deletingLastPathComponent().appendingPathComponent(suggestedFilename)
            destination = target
        }
        let partial = target.appendingPathExtension("part")
        try? FileManager.default.removeItem(at: partial)
        return partial
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let target = destination else { return }
        let partial = target.appendingPathExtension("part")
        modDBDownload = nil
        do {
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: partial, to: target)
            finish(.success(target))
        } catch {
            finish(.failure(error))
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        if pausing {
            if let resumeData { modDBResumeData = resumeData }
            return
        }
        finish(.failure(error))
    }
}

/// Download speed, smoothed over the last few seconds.
struct RateMeter {
    private var samples: [(time: TimeInterval, bytes: Int64)] = []
    mutating func add(_ bytes: Int64) -> Double {
        let now = ProcessInfo.processInfo.systemUptime
        samples.append((now, bytes))
        samples.removeAll { now - $0.time > 5 }
        guard let first = samples.first, now - first.time > 0.5 else { return 0 }
        return Double(bytes - first.bytes) / (now - first.time)
    }
}
