import AppKit
import WebKit

/// Development tool: `SiliconApple --probe <moddb page>...` opens each page in WebKit (ModDB refuses
/// plain HTTP clients) and prints what the manifest needs as JSON lines: the download link, file
/// name, size and MD5 as ModDB shows them.
@MainActor
final class Probe: NSObject, WKNavigationDelegate {
    private var queue: [URL]
    private let webView: WKWebView
    private let window: NSWindow
    private var current: URL?
    private var attempts = 0

    nonisolated static func run(urls: [String]) {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            let probe = Probe(urls: urls.compactMap(URL.init(string:)))
            objc_setAssociatedObject(app, "probe", probe, .OBJC_ASSOCIATION_RETAIN)
            probe.next()
            app.run()
        }
    }

    init(urls: [URL]) {
        queue = urls
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 900), configuration: {
            let c = WKWebViewConfiguration(); c.websiteDataStore = .default(); return c
        }())
        // A real (off-screen) window, so the page runs as in a browser.
        window = NSWindow(contentRect: NSRect(x: -3000, y: -3000, width: 1200, height: 900), styleMask: [.borderless],
                          backing: .buffered, defer: false)
        super.init()
        window.contentView = webView
        window.orderBack(nil)
        webView.navigationDelegate = self
    }

    private func next() {
        guard !queue.isEmpty else { NSApplication.shared.terminate(nil); return }
        current = queue.removeFirst()
        attempts = 0
        webView.load(URLRequest(url: current!))
    }

    private let extractJS = """
    (function(){
      function field(label){
        var hs = Array.from(document.querySelectorAll('h5'));
        for (var h of hs) { if (h.textContent.trim().toLowerCase() === label) {
          var s = h.nextElementSibling; return s ? s.textContent.trim().replace(/\\s+/g,' ') : null; } }
        return null;
      }
      var dl = document.querySelector('a[href*="/addons/start/"], a[href*="/downloads/start/"]');
      var seen = {}, links = [];
      document.querySelectorAll('.row h4 a[href*="/addons/"], .row h4 a[href*="/downloads/"]').forEach(function(a){
        if (!seen[a.href] && links.length < 12) { seen[a.href] = 1; links.push(a.textContent.trim() + ' | ' + a.href); }
      });
      return JSON.stringify({
        title: document.title,
        download: dl ? dl.href : null,
        filename: field('filename'),
        size: field('size'),
        md5: field('md5 hash'),
        added: field('added'),
        uploader: field('uploader'),
        links: links,
        challenge: !!document.querySelector('#challenge-form, .cf-turnstile, #cf-challenge-running')
      });
    })();
    """

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript(extractJS) { [weak self] result, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                let json = (result as? String) ?? "{\"error\":\"\(error?.localizedDescription ?? "no result")\"}"
                // A Cloudflare interstitial reloads by itself; give it a few tries.
                if json.contains("\"challenge\":true") && self.attempts < 6 {
                    self.attempts += 1
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.webView.reload() }
                    return
                }
                print("{\"page\":\"\(self.current?.absoluteString ?? "")\",\"result\":\(json)}")
                fflush(stdout)
                self.next()
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        print("{\"page\":\"\(current?.absoluteString ?? "")\",\"error\":\"\(error.localizedDescription)\"}")
        next()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        print("{\"page\":\"\(current?.absoluteString ?? "")\",\"error\":\"\(error.localizedDescription)\"}")
        next()
    }
}
