import WebKit
import UniformTypeIdentifiers

/// Runs the bundled Blockbench web app offline and connects it to the snapshot store.
final class BlockbenchHost: NSObject {
    static let scheme = "blockbench"
    let webView: WKWebView
    var onExport: ([URL]) -> Void = { _ in }
    var onExternalLink: (URL) -> Void = { _ in }

    private let store: SnapshotStore
    private let www: URL
    private let snapshotInterval: TimeInterval
    private var restoredAt = Date.distantPast
    private var crashedOnRestore = false

    init(www: URL, script: String, store: SnapshotStore, snapshotInterval: TimeInterval = 30,
         websiteData: WKWebsiteDataStore = .default()) {
        self.www = www.standardizedFileURL
        self.store = store
        self.snapshotInterval = snapshotInterval
        let config = WKWebViewConfiguration()
        config.websiteDataStore = websiteData
        // Without "Safari" in the user agent Blockbench's file saver falls back to popups
        config.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        config.userContentController.addUserScript(
            WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let schemeHandler = BundleFiles(www: self.www)
        config.setURLSchemeHandler(schemeHandler, forURLScheme: Self.scheme)
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "native")
        webView.navigationDelegate = self
    }

    func load() {
        webView.load(URLRequest(url: URL(string: "\(Self.scheme)://app/index.html")!))
    }

    func snapshotNow(completion: @escaping () -> Void) {
        webView.callAsyncJavaScript("await window.padSnapshot?.()", in: nil, in: .page) { _ in completion() }
    }
}

extension BlockbenchHost: WKScriptMessageHandlerWithReply {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, message.frameInfo.securityOrigin.protocol == Self.scheme,
              let body = message.body as? [String: Any], let op = body["op"] as? String else {
            return replyHandler(nil, "Ungültige Nachricht")
        }
        let uuid = (body["uuid"] as? String).flatMap(UUID.init(uuidString:))
        do {
            switch op {
            case "snapshot":
                guard let uuid, let name = body["name"] as? String, let data = body["data"] as? String else {
                    return replyHandler(nil, "Ungültige Sicherung")
                }
                replyHandler(try store.save(uuid: uuid, name: name, data: Data(data.utf8)), nil)
            case "release":
                guard let uuid else { return replyHandler(nil, "Ungültige Sicherung") }
                try store.release(uuid: uuid)
                replyHandler(true, nil)
            case "close":
                guard let uuid else { return replyHandler(nil, "Ungültige Sicherung") }
                try store.release(uuid: uuid, keeping: SnapshotStore.keptAfterClosing)
                replyHandler(true, nil)
            case "export":
                guard let files = body["files"] as? [[String: String]] else { return replyHandler(nil, "Ungültige Dateien") }
                onExport(try writeExports(files))
                replyHandler(true, nil)
            case "restore":
                let crashed = crashedOnRestore
                crashedOnRestore = false
                let models = try store.openModels()
                if crashed { for model in models { try store.release(uuid: model.uuid) } }
                restoredAt = crashed || models.isEmpty ? .distantPast : Date()
                replyHandler([
                    "projects": crashed ? [] : models.map {
                        ["uuid": $0.uuid.uuidString.lowercased(), "data": String(decoding: $0.data, as: UTF8.self)]
                    },
                    "crashedOnRestore": crashed,
                    "interval": snapshotInterval
                ] as [String: Any], nil)
            default:
                replyHandler(nil, "Unbekannte Nachricht")
            }
        } catch {
            replyHandler(nil, error.localizedDescription)
        }
    }
}

private func writeExports(_ files: [[String: String]]) throws -> [URL] {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return try files.map { file in
        guard let name = file["name"], let data = file["data"].flatMap({ Data(base64Encoded: $0) }) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let safeName = String(name.map { "/:".contains($0) ? "_" : $0 }) as NSString
        var url = folder.appendingPathComponent(safeName as String)
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) { // e.g. two textures called texture.png
            url = folder.appendingPathComponent("\(safeName.deletingPathExtension) \(number)").appendingPathExtension(safeName.pathExtension)
            number += 1
        }
        try data.write(to: url)
        return url
    }
}

extension BlockbenchHost: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = action.request.url, url.scheme == "https" || url.scheme == "http",
           action.targetFrame?.isMainFrame != false {
            onExternalLink(url)
            return decisionHandler(.cancel)
        }
        // Anything else in the main frame would replace Blockbench and the open models
        let leaves = action.targetFrame?.isMainFrame == true && action.request.url?.scheme != Self.scheme
        decisionHandler(leaves ? .cancel : .allow)
    }

    /// iPadOS ends the web process when memory runs low, which in Safari shows up as a sudden reload.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // Crashing again right after reopening means the model itself is the cause, so don't loop
        crashedOnRestore = Date().timeIntervalSince(restoredAt) < 20
        load()
    }
}

private final class BundleFiles: NSObject, WKURLSchemeHandler {
    let www: URL
    init(www: URL) { self.www = www }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let url = task.request.url!
        let file = www.appendingPathComponent(url.path).standardizedFileURL
        guard file.path.hasPrefix(www.path + "/"), let data = try? Data(contentsOf: file) else {
            task.didReceive(HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!)
            return task.didFinish()
        }
        let type = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                        headerFields: ["Content-Type": type, "Content-Length": "\(data.count)"])!)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
