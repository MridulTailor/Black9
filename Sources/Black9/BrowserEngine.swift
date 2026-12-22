import AppKit
import Foundation
import SwiftUI
import WebKit

/// Native, zero-dependency, non-persistent WKWebView browser sandbox for Black9.
/// - Isolated from user Chrome/Safari cookies, passwords, and Keychain via `.nonPersistent()`.
/// - Enforces per-navigation & per-redirect SSRF + scheme checks via `WKNavigationDelegate`.
/// - Exposes compact ref-based actions (`e1`, `e2`, ...) and visible-DOM snapshots instead of raw HTML.
@MainActor
final class BrowserEngine: NSObject, ObservableObject {
    static let shared = BrowserEngine()

    @Published var currentURL: String = ""
    @Published var pageTitle: String = ""
    @Published var isLoading: Bool = false
    @Published var lastError: String? = nil
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false

    let webView: WKWebView
    private var pendingNavigationContinuation: CheckedContinuation<Result<Void, Error>, Never>?

    private override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore.nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 1180, height: 820), configuration: config)
        wv.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        self.webView = wv
        super.init()
        wv.navigationDelegate = self
    }

    // MARK: - Pure Security Validators (Testable without UI)

    /// Allows only public http/https URLs; blocks file://, javascript:, data:, localhost, and private subnets.
    nonisolated static func validatePublicURL(_ rawURL: String) -> URL? {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return nil
        }
        if ToolEngine.isBlockedHostOrIP(host) {
            return nil
        }
        return url
    }

    /// Strict ref validation (`e1`..`e999`) so model arguments can never inject arbitrary selectors or JS.
    nonisolated static func isValidRef(_ rawRef: String) -> Bool {
        let trimmed = rawRef.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("e"), trimmed.count >= 2, trimmed.count <= 4 else { return false }
        let digits = trimmed.dropFirst()
        guard let first = digits.first, first != "0" else { return false }
        return digits.allSatisfy { $0.isASCII && $0.isNumber }
    }

    // MARK: - Public Agent & UI Actions

    func open(url rawURL: String) async -> String {
        let normalized = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let withScheme = (normalized.contains("://") ? normalized : "https://\(normalized)")
        guard let url = Self.validatePublicURL(withScheme) else {
            let msg = "Blocked: Only public http:// or https:// URLs are allowed (local/private hosts and file/script schemes are disabled)."
            lastError = msg
            return msg
        }

        lastError = nil
        let navResult = await navigateAndWait(url: url)
        switch navResult {
        case .success:
            // Give client-side JS frameworks (React/Vite/Cloudflare SPAs) brief hydration time
            try? await Task.sleep(nanoseconds: 650_000_000)
            syncStateFromWebView()
            return await takeSnapshot()
        case .failure(let error):
            syncStateFromWebView()
            let msg = "Browser navigation failed: \(error.localizedDescription)"
            lastError = msg
            return msg
        }
    }

    func takeSnapshot() async -> String {
        syncStateFromWebView()
        do {
            let result = try await webView.evaluateJavaScript(Self.snapshotScript)
            if let text = result as? String, !text.isEmpty {
                return text
            }
            return "<untrusted_webpage_data url=\"\(currentURL)\" title=\"\(pageTitle)\">\n(Page rendered no visible text or interactive controls.)\n</untrusted_webpage_data>"
        } catch {
            return "Browser snapshot error: \(error.localizedDescription)"
        }
    }

    func click(ref rawRef: String) async -> String {
        let ref = rawRef.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidRef(ref) else {
            return "Error: Invalid element ref '\(rawRef)'. Use an exact ref from browser_snapshot such as 'e1'."
        }

        let startURL = webView.url?.absoluteString ?? ""
        let js = """
        (() => {
            const el = document.querySelector('[data-b9-ref="\(ref)"]');
            if (!el) return 'ERR:Element \(ref) not found on page. Call browser_snapshot to refresh refs.';
            el.scrollIntoView({block: 'center', inline: 'center', behavior: 'instant'});
            if (typeof el.focus === 'function') el.focus();
            el.click();
            return 'OK';
        })();
        """

        do {
            let res = (try? await webView.evaluateJavaScript(js)) as? String ?? "ERR:Click returned empty result"
            if res.hasPrefix("ERR:") {
                return String(res.dropFirst(4))
            }
            try? await Task.sleep(nanoseconds: 700_000_000)
            // If click triggered navigation that is still loading, wait briefly for completion
            if webView.isLoading || (webView.url?.absoluteString ?? "") != startURL {
                await waitUntilIdle(maxSeconds: 8)
                try? await Task.sleep(nanoseconds: 450_000_000)
            }
            syncStateFromWebView()
            return await takeSnapshot()
        }
    }

    func type(ref rawRef: String, text: String, submit: Bool) async -> String {
        let ref = rawRef.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidRef(ref) else {
            return "Error: Invalid element ref '\(rawRef)'. Use an exact ref from browser_snapshot such as 'e2'."
        }

        guard let textJSONData = try? JSONSerialization.data(withJSONObject: [text], options: []),
              let textArrayJSON = String(data: textJSONData, encoding: .utf8) else {
            return "Error: Failed to encode input text."
        }

        let js = """
        (() => {
            const el = document.querySelector('[data-b9-ref="\(ref)"]');
            if (!el) return 'ERR:Element \(ref) not found on page. Call browser_snapshot to refresh refs.';
            const val = (\(textArrayJSON))[0];
            el.scrollIntoView({block: 'center', inline: 'center', behavior: 'instant'});
            el.focus();
            const proto = el.tagName === 'TEXTAREA'
                ? window.HTMLTextAreaElement.prototype
                : window.HTMLInputElement.prototype;
            const desc = proto ? Object.getOwnPropertyDescriptor(proto, 'value') : null;
            if (desc && typeof desc.set === 'function') {
                desc.set.call(el, val);
            } else if ('value' in el) {
                el.value = val;
            } else if (el.isContentEditable) {
                el.textContent = val;
            }
            el.dispatchEvent(new Event('input', { bubbles: true }));
            el.dispatchEvent(new Event('change', { bubbles: true }));
            if (\(submit ? "true" : "false")) {
                el.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true }));
                el.dispatchEvent(new KeyboardEvent('keyup', { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true }));
                if (el.form && typeof el.form.requestSubmit === 'function') {
                    el.form.requestSubmit();
                } else if (el.form && typeof el.form.submit === 'function') {
                    el.form.submit();
                }
            }
            return 'OK';
        })();
        """

        let res = (try? await webView.evaluateJavaScript(js)) as? String ?? "ERR:Typing failed"
        if res.hasPrefix("ERR:") {
            return String(res.dropFirst(4))
        }
        try? await Task.sleep(nanoseconds: submit ? 750_000_000 : 300_000_000)
        if webView.isLoading {
            await waitUntilIdle(maxSeconds: 8)
        }
        syncStateFromWebView()
        return await takeSnapshot()
    }

    func scroll(direction rawDirection: String) async -> String {
        let dir = rawDirection.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let js: String
        switch dir {
        case "up":
            js = "window.scrollBy(0, -Math.max(300, Math.floor(window.innerHeight * 0.8)));"
        case "top":
            js = "window.scrollTo(0, 0);"
        case "bottom":
            js = "window.scrollTo(0, document.body ? document.body.scrollHeight : 0);"
        default:
            js = "window.scrollBy(0, Math.max(300, Math.floor(window.innerHeight * 0.8)));"
        }
        _ = try? await webView.evaluateJavaScript(js)
        try? await Task.sleep(nanoseconds: 250_000_000)
        return await takeSnapshot()
    }

    func goBack() {
        webView.goBack()
    }

    func goForward() {
        webView.goForward()
    }

    func reload() {
        webView.reload()
    }

    func resetSession() {
        webView.stopLoading()
        webView.configuration.websiteDataStore.removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
            modifiedSince: .distantPast
        ) {}
        webView.loadHTMLString("", baseURL: nil)
        currentURL = ""
        pageTitle = ""
        lastError = nil
        canGoBack = false
        canGoForward = false
    }

    // MARK: - Navigation Wait Helpers

    private func navigateAndWait(url: URL) async -> Result<Void, Error> {
        if let prev = pendingNavigationContinuation {
            pendingNavigationContinuation = nil
            prev.resume(returning: .failure(CancellationError()))
        }

        isLoading = true
        let timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard let self else { return }
            if let cont = self.pendingNavigationContinuation {
                self.pendingNavigationContinuation = nil
                self.webView.stopLoading()
                cont.resume(returning: .failure(NSError(
                    domain: "Black9Browser",
                    code: -1001,
                    userInfo: [NSLocalizedDescriptionKey: "Timed out loading page after 15s"]
                )))
            }
        }

        let result: Result<Void, Error> = await withCheckedContinuation { cont in
            self.pendingNavigationContinuation = cont
            self.webView.load(URLRequest(url: url))
        }
        timeoutTask.cancel()
        isLoading = false
        return result
    }

    private func waitUntilIdle(maxSeconds: Double) async {
        let deadline = Date().addingTimeInterval(maxSeconds)
        while webView.isLoading && Date() < deadline {
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
    }

    private func syncStateFromWebView() {
        if let abs = webView.url?.absoluteString, abs != "about:blank" {
            currentURL = abs
        }
        pageTitle = webView.title ?? ""
        isLoading = webView.isLoading
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
    }

    // MARK: - Snapshot & Ref-Tagging Script

    private static let snapshotScript = """
    (() => {
        const isVisible = (el) => {
            if (!el) return false;
            const style = window.getComputedStyle(el);
            if (style.display === 'none' || style.visibility === 'hidden' || parseFloat(style.opacity || '1') === 0) {
                return false;
            }
            const rect = el.getBoundingClientRect();
            return rect.width > 1 && rect.height > 1;
        };

        document.querySelectorAll('[data-b9-ref]').forEach(n => n.removeAttribute('data-b9-ref'));

        const candidates = document.querySelectorAll(
            'a[href], button, input:not([type="hidden"]), select, textarea, [role="button"], [role="link"], [role="textbox"], [role="tab"], [contenteditable="true"]'
        );

        const refs = [];
        let counter = 0;
        for (const el of candidates) {
            if (!isVisible(el)) continue;
            counter += 1;
            if (counter > 80) break;
            const ref = 'e' + counter;
            el.setAttribute('data-b9-ref', ref);

            const tag = el.tagName.toLowerCase();
            const role = el.getAttribute('role');
            const kind = tag === 'input'
                ? 'input[' + (el.getAttribute('type') || 'text') + ']'
                : (role && tag !== 'button' && tag !== 'a' ? role : tag);

            const rawLabel = (
                el.getAttribute('aria-label') ||
                el.getAttribute('placeholder') ||
                el.innerText ||
                el.getAttribute('title') ||
                el.getAttribute('value') ||
                ''
            ).replace(/\\s+/g, ' ').trim().slice(0, 70);

            let extra = '';
            if ((tag === 'input' || tag === 'textarea' || tag === 'select') && el.value) {
                extra += ' value="' + String(el.value).slice(0, 40) + '"';
            }
            if (tag === 'a' && el.getAttribute('href')) {
                const href = el.getAttribute('href');
                if (!href.startsWith('data:') && !href.startsWith('javascript:')) {
                    extra += ' href="' + href.slice(0, 60) + '"';
                }
            }
            refs.push('[' + ref + '] ' + kind + (rawLabel ? ' "' + rawLabel + '"' : '') + extra);
        }

        let visibleText = '';
        if (document.body) {
            const clone = document.body.cloneNode(true);
            clone.querySelectorAll('script, style, noscript, iframe, svg, template, [hidden], [aria-hidden="true"]').forEach(n => n.remove());
            // Also drop invisible nodes matching live DOM where possible
            const rawLines = (clone.innerText || '').split(/\\n+/).map(l => l.replace(/\\s+/g, ' ').trim()).filter(Boolean);
            visibleText = rawLines.join('\\n').slice(0, 4200);
        }

        const safeUrl = String(location.href || '').replace(/"/g, '');
        const safeTitle = String(document.title || '').replace(/"/g, '').slice(0, 120);
        return '<untrusted_webpage_data url="' + safeUrl + '" title="' + safeTitle + '">\\n'
            + 'Interactive Elements (' + refs.length + '):\\n'
            + (refs.length ? refs.join('\\n') : '(none detected)')
            + '\\n\\nVisible Text:\\n'
            + (visibleText || '(empty)')
            + '\\n</untrusted_webpage_data>';
    })();
    """
}

// MARK: - WKNavigationDelegate (Per-Redirect SSRF & Download Block)

extension BrowserEngine: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        if url.absoluteString == "about:blank" {
            decisionHandler(.allow)
            return
        }
        if Self.validatePublicURL(url.absoluteString) == nil {
            self.lastError = "Blocked navigation to non-public or unsupported URL: \(url.absoluteString)"
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
    ) {
        if !navigationResponse.canShowMIMEType {
            self.lastError = "Blocked automatic file download (\(navigationResponse.response.mimeType ?? "unknown"))."
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        syncStateFromWebView()
        isLoading = false
        if let cont = pendingNavigationContinuation {
            pendingNavigationContinuation = nil
            cont.resume(returning: .success(()))
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        if let cont = pendingNavigationContinuation {
            pendingNavigationContinuation = nil
            cont.resume(returning: .failure(error))
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        if let cont = pendingNavigationContinuation {
            pendingNavigationContinuation = nil
            cont.resume(returning: .failure(error))
        }
    }
}

// MARK: - Live Browser SwiftUI Container

struct BrowserWebViewContainer: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> NSView {
        let host = NSView(frame: .zero)
        host.autoresizesSubviews = true
        webView.removeFromSuperview()
        webView.frame = host.bounds
        webView.autoresizingMask = [.width, .height]
        host.addSubview(webView)
        return host
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if webView.superview !== nsView {
            webView.removeFromSuperview()
            webView.frame = nsView.bounds
            webView.autoresizingMask = [.width, .height]
            nsView.addSubview(webView)
        }
    }
}
