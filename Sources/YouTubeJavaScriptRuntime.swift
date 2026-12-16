import Foundation
import WebKit

struct JavaScriptExecutionResult {
    let value: Any?
    let messages: [String]
}

/// Runs extractor-supplied JavaScript in Apple's WebKit engine.
///
/// This is the iOS-native execution layer for the upcoming yt-dlp EJS
/// challenge-provider adapter. It does not itself discover or solve
/// YouTube challenges; the adapter must supply the maintained solver script.
@MainActor
final class YouTubeJavaScriptRuntime: NSObject, WKScriptMessageHandler {
    private let webView: WKWebView
    private var isPageReady = false
    private var readyContinuation: CheckedContinuation<Void, Error>?
    private var messages: [String] = []

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()

        let controller = WKUserContentController()
        let loggingScript = """
        (() => {
          const send = (level, args) => {
            try {
              window.webkit.messageHandlers.ytdlpLogger.postMessage({
                level,
                values: Array.from(args, value => {
                  try { return typeof value === 'string' ? value : JSON.stringify(value); }
                  catch (_) { return String(value); }
                })
              });
            } catch (_) {}
          };
          for (const level of ['log', 'info', 'warn', 'error']) {
            const original = console[level].bind(console);
            console[level] = (...args) => {
              send(level, args);
              original(...args);
            };
          }
        })();
        """
        controller.addUserScript(WKUserScript(
            source: loggingScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        super.init()
        controller.add(self, name: "ytdlpLogger")

        let finalConfiguration = WKWebViewConfiguration()
        finalConfiguration.websiteDataStore = .nonPersistent()
        finalConfiguration.userContentController = controller
        webView = WKWebView(frame: .zero, configuration: finalConfiguration)
        superInitWebView()
    }

    /// Execute a JavaScript program in an isolated, non-persistent WebKit view.
    /// The caller is responsible for supplying a trusted, bounded solver script.
    func execute(_ source: String) async throws -> JavaScriptExecutionResult {
        try await preparePageIfNeeded()
        messages.removeAll(keepingCapacity: true)

        let value = try await webView.evaluateJavaScript(source)
        return JavaScriptExecutionResult(value: value, messages: messages)
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard message.name == "ytdlpLogger",
              let payload = message.body as? [String: Any] else { return }
        let level = payload["level"] as? String ?? "log"
        let values = payload["values"] as? [String] ?? []
        messages.append("[\(level)] " + values.joined(separator: " "))
    }

    private func preparePageIfNeeded() async throws {
        guard !isPageReady else { return }
        try await withCheckedThrowingContinuation { continuation in
            readyContinuation = continuation
            webView.loadHTMLString(
                "<!doctype html><html><head><meta charset='utf-8'></head><body></body></html>",
                baseURL: URL(string: "https://localhost/")
            )
        }
    }

    // The initial document is local and has no network access or persisted cookies.
    private func superInitWebView() {
        webView.navigationDelegate = self
    }
}

extension YouTubeJavaScriptRuntime: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !isPageReady else { return }
        isPageReady = true
        readyContinuation?.resume()
        readyContinuation = nil
    }

    func webView(
        _ webView: WKWebView,
        didFail navigation: WKNavigation!,
        withError error: Error
    ) {
        readyContinuation?.resume(throwing: error)
        readyContinuation = nil
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        readyContinuation?.resume(throwing: error)
        readyContinuation = nil
    }
}
