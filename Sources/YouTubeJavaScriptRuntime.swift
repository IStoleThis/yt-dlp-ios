import Foundation
import WebKit

struct JavaScriptExecutionResult {
    let value: Any?
    let messages: [String]
}

/// Executes extractor-supplied JavaScript using the iOS system WebKit engine.
/// This is a runtime foundation; a yt-dlp EJS challenge adapter must supply
/// and configure the maintained solver program before YouTube can use it.
@MainActor
final class YouTubeJavaScriptRuntime: NSObject, WKScriptMessageHandler {
    private lazy var webView: WKWebView = {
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
        controller.add(self, name: "ytdlpLogger")
        configuration.userContentController = controller
        return WKWebView(frame: .zero, configuration: configuration)
    }()

    private var isPageReady = false
    private var readyContinuation: CheckedContinuation<Void, Error>?
    private var messages: [String] = []

    override init() {
        super.init()
        webView.navigationDelegate = self
    }

    /// Runs a trusted JavaScript program in a non-persistent WebKit context.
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
