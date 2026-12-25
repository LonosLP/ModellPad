import SwiftUI
import WebKit

@main
struct BlockbenchApp: App {
    var body: some Scene {
        WindowGroup {
            BlockbenchView()
                .background(Color(red: 0x21 / 255, green: 0x25 / 255, blue: 0x2b / 255))
                .ignoresSafeArea(.container, edges: .bottom)
        }
    }
}

private struct BlockbenchView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> BlockbenchController { BlockbenchController() }
    func updateUIViewController(_ controller: BlockbenchController, context: Context) {}
}

private final class BlockbenchController: UIViewController, WKUIDelegate {
    private var host: BlockbenchHost?

    override func viewDidLoad() {
        super.viewDidLoad()
        do {
            let store = try SnapshotStore(versions: URL.documentsDirectory.appending(path: "Autospeicher"),
                                          recovery: URL.applicationSupportDirectory.appending(path: "Offene Modelle"))
            let script = try String(contentsOf: Bundle.main.url(forResource: "autosave", withExtension: "js")!, encoding: .utf8)
            // Only Tests/simulator.sh sets this, as a launch argument
            let testInterval = UserDefaults.standard.double(forKey: "snapshotInterval")
            start(BlockbenchHost(www: Bundle.main.url(forResource: "www", withExtension: nil)!, script: script, store: store,
                                 snapshotInterval: testInterval > 0 ? testInterval : 30))
        } catch {
            // Without working autosave the app must not pretend to be safe
            DispatchQueue.main.async { self.showMessage("Start fehlgeschlagen: \(error.localizedDescription)") }
        }
    }

    private func start(_ host: BlockbenchHost) {
        self.host = host
        let webView = host.webView
        webView.uiDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.bounces = false
        webView.frame = view.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(webView)

        host.onExternalLink = { UIApplication.shared.open($0) }
        host.onExport = { [weak self] in self?.offer($0) }
        NotificationCenter.default.addObserver(self, selector: #selector(saveBeforeLeaving),
                                               name: UIScene.willDeactivateNotification, object: nil)
        host.load()
    }

    @objc private func saveBeforeLeaving() {
        var task = UIBackgroundTaskIdentifier.invalid
        let end = {
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        task = UIApplication.shared.beginBackgroundTask(expirationHandler: end)
        host?.snapshotNow(completion: end)
    }

    private func offer(_ files: [URL]) {
        // UIKit ignores a second dialog while one is open, so wait for the first
        guard presentedViewController == nil else {
            return DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.offer(files) }
        }
        present(UIDocumentPickerViewController(forExporting: files, asCopy: true), animated: true)
    }

    private func showMessage(_ text: String) {
        let alert = UIAlertController(title: nil, message: text, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, url.scheme == "https" || url.scheme == "http" { UIApplication.shared.open(url) }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        present(alert, animated: true)
    }
}
