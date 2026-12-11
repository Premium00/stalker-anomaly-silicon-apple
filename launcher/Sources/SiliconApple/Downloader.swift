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

    // MARK: direct

    private func fetchDirect(_ url: URL, to target: URL, progress: @escaping (Double) -> Void) async throws -> URL {
        let delegate = ProgressDelegate(progress: progress)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (tmp, response) = try await session.download(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw LauncherError.message("Download of \(target.lastPathComponent) failed (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)).")
        }
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: tmp, to: target)
        return target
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

    // MARK: ModDB

    private func fetchModDB(_ url: URL, to target: URL, progress: @escaping (Double) -> Void) async throws -> URL {
        destination = target
        progressHandler = progress
        mirrorFollowed = false
        webViewVisible = true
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
        guard continuation != nil, !mirrorFollowed else { return }
        webView.evaluateJavaScript(findMirrorJS) { [weak self] result, _ in
            Task { @MainActor in
                guard let self, let href = result as? String, let url = URL(string: href) else { return }
                self.mirrorFollowed = true
                self.webView.load(URLRequest(url: url))
            }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if let http = navigationResponse.response as? HTTPURLResponse,
           let disposition = http.value(forHTTPHeaderField: "Content-Disposition"), disposition.lowercased().contains("attachment") {
            return .download
        }
        return navigationResponse.canShowMIMEType ? .allow : .download
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
        revealTask?.cancel()
        showSheet = false
        armTimeout(seconds: 6 * 3600)
        observation = download.progress.observe(\.fractionCompleted) { [weak self] p, _ in
            let value = p.fractionCompleted
            Task { @MainActor in self?.progressHandler?(value) }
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
        do {
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: partial, to: target)
            finish(.success(target))
        } catch {
            finish(.failure(error))
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        finish(.failure(error))
    }
}
