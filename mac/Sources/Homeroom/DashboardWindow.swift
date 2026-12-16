import AppKit
import HomeroomCore
import QuartzCore
import UniformTypeIdentifiers
import WebKit

protocol DashboardHost: AnyObject {
    func dashboardState() -> [String: Any]
    func setAutoJoin(_ enabled: Bool)
    func setStartup(_ enabled: Bool)
    func saveChat(mode: String, message: String, subject: String)
    func setMessageStyle(_ style: String)
    func shuffleSamples()
    func saveLink(_ subject: String, url: String, id: String?)
    func clearError()
    func installUpdate(_ url: String)
    func joinClass(_ subject: String)
    func practice(_ url: String)
    func requestQuit()
}

/// Serves the built dashboard from a stable `homeroom://local` origin so the
/// page's CSP `'self'` rules and module imports behave like a normal site.
final class DashboardSchemeHandler: NSObject, WKURLSchemeHandler {
    private let root: URL
    private let mimeTypes: [String: String] = [
        "html": "text/html",
        "js": "text/javascript",
        "mjs": "text/javascript",
        "css": "text/css",
        "json": "application/json",
        "woff2": "font/woff2",
        "woff": "font/woff",
        "png": "image/png",
        "svg": "image/svg+xml",
        "ico": "image/x-icon",
        "txt": "text/plain"
    ]

    init(root: URL) {
        self.root = root.standardizedFileURL
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            fail(urlSchemeTask, "Missing dashboard URL.")
            return
        }
        var path = url.path
        if path.isEmpty || path == "/" { path = "/desktop.html" }

        let relative = String(path.dropFirst())
        let file = root.appendingPathComponent(relative).standardizedFileURL
        guard file.path == root.path || file.path.hasPrefix(root.path + "/") else {
            fail(urlSchemeTask, "Dashboard path is outside the app bundle.")
            return
        }
        guard let data = try? Data(contentsOf: file) else {
            fail(urlSchemeTask, "Dashboard file is missing: \(file.lastPathComponent)")
            return
        }

        let type = file.pathExtension.lowercased()
        let mime = mimeTypes[type]
            ?? UTType(filenameExtension: type)?.preferredMIMEType
            ?? "application/octet-stream"
        let response = URLResponse(
            url: url,
            mimeType: mime,
            expectedContentLength: data.count,
            textEncodingName: mime.hasPrefix("text/") ? "utf-8" : nil
        )
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        // Responses are synchronous, so there is nothing to cancel.
    }

    private func fail(_ task: WKURLSchemeTask, _ message: String) {
        let error = NSError(
            domain: "Homeroom.Dashboard",
            code: 404,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
        task.didFailWithError(error)
    }
}

final class RoundedContentView: NSView {
    var onLayout: (() -> Void)?

    override func layout() {
        super.layout()
        onLayout?()
    }
}

final class WindowDragView: NSView {
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .openHand)
    }
}

final class BorderlessWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class DashboardWindowController: NSWindowController, WKScriptMessageHandler, WKUIDelegate, WKNavigationDelegate, NSWindowDelegate {
    private weak var host: DashboardHost?
    private let manual: Bool
    private let webView: WKWebView
    private let messageController: WKUserContentController
    private let schemeHandler: DashboardSchemeHandler?
    private let container = RoundedContentView()
    private var ready = false
    private var didLoad = false
    private var pendingSettings = false
    private var lastZoom: CGFloat = 0

    init(host: DashboardHost, manual: Bool) {
        self.host = host
        self.manual = manual

        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let width = max(760, min(1082, visible.width - 48))
        let height = max(600, min(721, visible.height - 40))

        let configuration = WKWebViewConfiguration()
        let messageController = WKUserContentController()
        configuration.userContentController = messageController
        self.messageController = messageController

        let handler: DashboardSchemeHandler?
        if let root = AppIdentity.dashboardRoot {
            handler = DashboardSchemeHandler(root: root)
            configuration.setURLSchemeHandler(handler!, forURLScheme: "homeroom")
        } else {
            handler = nil
        }
        self.schemeHandler = handler

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsMagnification = false
        webView.underPageBackgroundColor = NSColor(calibratedRed: 22 / 255, green: 20 / 255, blue: 18 / 255, alpha: 1)
        if #available(macOS 13.3, *) {
            webView.isInspectable = false
        }
        self.webView = webView

        let window = BorderlessWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.isMovableByWindowBackground = false
        window.level = .normal
        window.collectionBehavior = [.fullScreenNone, .moveToActiveSpace]
        window.title = AppIdentity.name

        super.init(window: window)

        messageController.add(self, name: "homeroom")
        window.delegate = self

        container.wantsLayer = true
        container.layer?.cornerRadius = 26
        container.layer?.masksToBounds = true
        container.layer?.backgroundColor = NSColor(
            calibratedRed: 22 / 255, green: 20 / 255, blue: 18 / 255, alpha: 1
        ).cgColor
        container.layer?.borderWidth = 1
        container.layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        container.onLayout = { [weak self] in self?.updateZoom() }
        window.contentView = container

        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        let dragView = WindowDragView()
        dragView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(dragView)
        NSLayoutConstraint.activate([
            dragView.topAnchor.constraint(equalTo: container.topAnchor, constant: 14),
            dragView.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            dragView.widthAnchor.constraint(equalToConstant: 300),
            dragView.heightAnchor.constraint(equalToConstant: 42)
        ])

        webView.navigationDelegate = self
        webView.uiDelegate = self
        installBridgeScripts()

        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func showWindow(_ sender: Any?) {
        loadDashboard()
        guard let window else { return }
        if window.isMiniaturized {
            window.deminiaturize(sender)
        }
        window.makeKeyAndOrderFront(sender)
        window.makeFirstResponder(webView)
        NSApp.activate(ignoringOtherApps: true)
    }

    func openSettings() {
        showWindow(nil)
        if ready {
            clickSettings()
        } else {
            pendingSettings = true
        }
    }

    private func clickSettings() {
        let script = """
        (function () {
          var attempts = 0;
          function open() {
            var button = document.querySelector('[aria-label="Settings"]');
            if (button && !button.disabled) {
              if (button.getAttribute("aria-expanded") !== "true") { button.click(); }
              return;
            }
            if (attempts++ < 40) { setTimeout(open, 100); }
          }
          open();
        })();
        """
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    func refreshState() {
        sendState()
    }

    private func installBridgeScripts() {
        let shim = """
        (function () {
          if (window.chrome && window.chrome.webview) { return; }
          var listeners = [];
          var bridge = {
            postMessage: function (message) {
              try { window.webkit.messageHandlers.homeroom.postMessage(message); } catch (error) {}
            },
            addEventListener: function (type, handler) {
              if (type !== "message" || typeof handler !== "function") { return; }
              if (listeners.indexOf(handler) < 0) { listeners.push(handler); }
            },
            removeEventListener: function (type, handler) {
              if (type !== "message") { return; }
              var index = listeners.indexOf(handler);
              if (index >= 0) { listeners.splice(index, 1); }
            },
            __dispatch: function (data) {
              var event = { data: data };
              listeners.slice().forEach(function (handler) {
                try { handler(event); } catch (error) { console.error(error); }
              });
            }
          };
          window.chrome = window.chrome || {};
          window.chrome.webview = bridge;
        })();
        """
        self.messageController.addUserScript(
            WKUserScript(source: shim, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        )
        if manual {
            self.messageController.addUserScript(
                WKUserScript(
                    source: "window.homeroomManual = true;",
                    injectionTime: .atDocumentStart,
                    forMainFrameOnly: true
                )
            )
        }
    }

    private func loadDashboard() {
        guard !didLoad else { return }
        didLoad = true
        guard schemeHandler != nil, let url = URL(string: "homeroom://local/desktop.html") else {
            showLoadError("The dashboard folder is missing from the app bundle.")
            return
        }
        webView.load(URLRequest(url: url))
    }

    private func updateZoom() {
        let bounds = webView.bounds
        guard bounds.width > 1, bounds.height > 1 else { return }
        let target = min(bounds.width / 1240, bounds.height / 940)
        guard abs(target - lastZoom) > 0.001 else { return }
        lastZoom = target
        webView.pageZoom = target
    }

    private func sendState() {
        guard ready, let host else { return }
        let state = host.dashboardState()
        guard JSONSerialization.isValidJSONObject(state),
              let data = try? JSONSerialization.data(withJSONObject: state),
              var json = String(data: data, encoding: .utf8) else {
            return
        }
        json = json
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        webView.evaluateJavaScript("window.chrome.webview.__dispatch(\(json));", completionHandler: nil)
    }

    private func showLoadError(_ message: String) {
        ready = false
        didLoad = false
        lastZoom = 0
        Log.warn(message)
        let html = """
        <!doctype html>
        <html>
          <head>
            <meta charset="utf-8">
            <style>
              html, body { height: 100%; margin: 0; }
              body {
                background: #161412;
                color: #f5f5f4;
                display: grid;
                place-items: center;
                font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
                text-align: center;
                padding: 48px;
              }
              h1 { font-size: 22px; margin: 0 0 10px; }
              p { color: #a8a29e; max-width: 440px; line-height: 1.5; }
            </style>
          </head>
          <body>
            <div>
              <h1>Homeroom couldn't load its dashboard.</h1>
              <p>Reinstall the app, or run its self-test from Terminal to check the bundle.</p>
            </div>
          </body>
        </html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "homeroom" else { return }
        guard let body = message.body as? [String: Any],
              let action = body["action"] as? String else {
            sendState()
            return
        }

        if CommandLine.arguments.contains("--verify-desktop") {
            if action == "verifyResult" {
                let result = body["value"] as? String ?? "No result"
                print("Dashboard verification: " + result)
                exit(result == "ok" ? 0 : 1)
            }
            sendState()
            return
        }

        switch action {
        case "minimizeWindow":
            // A borderless window cannot be miniaturized by AppKit, so hide it
            // instead. The automatic edition reopens from the menu bar and the
            // manual edition from its Dock icon.
            if manual {
                NSApp.hide(nil)
            } else {
                window?.orderOut(nil)
            }
        case "closeWindow":
            if manual {
                host?.requestQuit()
            } else {
                window?.orderOut(nil)
            }
        case "setAutoJoin":
            if let enabled = body["enabled"] as? Bool {
                host?.setAutoJoin(enabled)
            }
        case "setStartup":
            if let enabled = body["enabled"] as? Bool {
                host?.setStartup(enabled)
            }
        case "saveChat":
            host?.saveChat(
                mode: body["mode"] as? String ?? "",
                message: body["value"] as? String ?? "",
                subject: body["subject"] as? String ?? ""
            )
        case "setMessageStyle":
            host?.setMessageStyle(body["value"] as? String ?? "")
        case "shuffleSamples":
            host?.shuffleSamples()
        case "saveLink":
            host?.saveLink(body["subject"] as? String ?? "", url: body["value"] as? String ?? "", id: body["id"] as? String)
        case "clearError":
            host?.clearError()
        case "installUpdate":
            host?.installUpdate(body["value"] as? String ?? "")
        case "joinClass":
            if let subject = body["value"] as? String {
                host?.joinClass(subject)
            }
        case "practice":
            if let url = body["value"] as? String {
                host?.practice(url)
            }
        case "state":
            break
        default:
            break
        }

        sendState()
    }

    // MARK: - WKNavigationDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        if url.scheme == "homeroom" {
            decisionHandler(.allow)
            return
        }
        if url.scheme == "http" || url.scheme == "https" || url.scheme == "msteams" {
            NSWorkspace.shared.open(url)
        }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView.url?.scheme == "homeroom" else { return }
        ready = true
        updateZoom()
        sendState()
        if CommandLine.arguments.contains("--verify-desktop") { verifyDesktop() }
        if pendingSettings {
            pendingSettings = false
            clickSettings()
        }
    }

    private func verifyDesktop() {
        let links = (host?.dashboardState()["linkedSubjects"] as? [String])?.count ?? 0
        let script = """
        (async () => {
          const report = value => window.chrome.webview.postMessage({action: 'verifyResult', value});
          const until = async (test, label) => {
            for (let i = 0; i < 100; ++i) {
              if (test()) return;
              await new Promise(resolve => setTimeout(resolve, 75));
            }
            throw new Error(label);
          };
          const q = selector => document.querySelector(selector);
          const open = page => q('nav[aria-label="Pages"] button[aria-label="' + page + '"]').click();
          try {
            await until(() => q('[data-linked-subjects]') && q('main > header'), 'host state');
            await until(() => q('[data-linked-subjects]')?.dataset.linkedSubjects === '\(links)', 'meeting links');
            await until(() => Array.from(document.fonts).some(f => f.family === 'Inter' && f.status === 'loaded'), 'Inter');
            if (document.documentElement.scrollWidth > innerWidth + 1) throw new Error('sideways scroll');
            for (let day = 0; day < 5; ++day) {
              const before = q('main h1')?.textContent;
              q('main [aria-label="Next day"]').click();
              await until(() => q('main h1')?.textContent !== before &&
                q('main ul')?.getAttribute('aria-label') === q('main h1').textContent + ' classes', 'weekday');
            }
            open('Teams');
            await until(() => Array.from(document.querySelectorAll('main li')).filter(li => li.querySelector('button')).length === 10, 'Teams');
            open('Messages');
            await until(() => q('main [aria-label="Chat mode"]') && q('main [aria-label="Message style"]'), 'Messages');
            open('Settings');
            await until(() => document.querySelectorAll('main [aria-label="Theme"] [role=radio]').length === 10 &&
              document.body.innerText.includes('Start at login') && document.body.innerText.includes('Homeroom Orosa \(AppIdentity.version)'), 'Settings');
            open('Home');
            await until(() => q('main [aria-label="Next day"]'), 'Home');
            report('ok');
          } catch (error) { report(String(error.message || error)); }
        })()
        """
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Log.warn("Dashboard web content process terminated; reloading.")
        ready = false
        didLoad = false
        loadDashboard()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        Log.error("Dashboard navigation", error)
        showLoadError("The dashboard could not be loaded.")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        Log.error("Dashboard provisional navigation", error)
        showLoadError("The dashboard could not be loaded.")
    }

    // MARK: - WKUIDelegate

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url {
            NSWorkspace.shared.open(url)
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        decisionHandler(.grant)
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if manual { return true }
        sender.orderOut(nil)
        return false
    }
}
