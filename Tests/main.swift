// Runs the app core in a Mac web view and simulates the accidents that cost progress on the iPad.
import AppKit
import WebKit

let root = FileManager.default.temporaryDirectory.appendingPathComponent("ModellPadTest-\(UUID().uuidString)")
let app = URL(fileURLWithPath: CommandLine.arguments[1])
@MainActor let websiteData = WKWebsiteDataStore.nonPersistent()

func check(_ ok: Bool, _ what: String) {
    print(ok ? "OK     \(what)" : "FEHLER \(what)")
    if !ok { try? FileManager.default.removeItem(at: root); exit(1) }
}

@MainActor final class Session {
    let store: SnapshotStore
    let host: BlockbenchHost
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 820), styleMask: [.titled], backing: .buffered, defer: false)
    var exported: [URL] = []

    init(versionInterval: TimeInterval, snapshotInterval: TimeInterval) throws {
        store = try SnapshotStore(versions: root.appendingPathComponent("v"), recovery: root.appendingPathComponent("r"), versionInterval: versionInterval)
        host = BlockbenchHost(www: app.appendingPathComponent("www"),
                              script: try String(contentsOf: app.appendingPathComponent("autosave.js"), encoding: .utf8),
                              store: store, snapshotInterval: snapshotInterval, websiteData: websiteData)
        window.isReleasedWhenClosed = false
        window.contentView = host.webView
        window.orderFrontRegardless()
        host.onExport = { [unowned self] in exported += $0 }
        host.load()
    }
    @discardableResult func js(_ code: String) async throws -> Any? {
        try await host.webView.callAsyncJavaScript(code, arguments: [:], in: nil, contentWorld: .page)
    }
    func wait(_ what: String, seconds: Double = 25, _ condition: () async throws -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if (try? await condition()) == true { return }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        check(false, "Zeit abgelaufen: \(what)")
    }
    func ready() async { await wait("Start") { try await js("return !!window.padSnapshot") as? Bool == true } }
    func state() async throws -> String {
        try await js("""
            const out = [];
            for (const p of ModelProject.all.slice()) {
                p.select();
                await new Promise(r => setTimeout(r, 200));
                const t = Texture.all[0];
                out.push([p.name, Cube.all.length, Array.from(t.canvas.getContext('2d').getImageData(3, 3, 1, 1).data).join(',')].join('|'));
            }
            return out.sort().join(' ; ');
            """) as? String ?? "?"
    }
    func makeModel(_ name: String) async throws {
        try await js("""
            newProject(Formats.free);
            Project.name = '\(name)';
            new Cube({name: 'kopf', from: [0, 0, 0], to: [8, 8, 8]}).addTo().init();
            const c = document.createElement('canvas'); c.width = c.height = 16;
            const x = c.getContext('2d'); x.fillStyle = '#ff0000'; x.fillRect(0, 0, 16, 16);
            const t = new Texture({name: 'haut.png'}).fromDataURL(c.toDataURL()).add(false);
            await new Promise(r => setTimeout(r, 300));
            Cube.all[0].applyTexture(t, true);
            """)
    }
    func paint(_ color: String) async throws {
        try await js("Texture.all[0].edit(c => { const x = c.getContext('2d'); x.fillStyle = '\(color)'; x.fillRect(3, 3, 1, 1); }, {no_undo: true}); Project.saved = false; await new Promise(r => setTimeout(r, 200));")
    }
    func versions() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: store.versions.path)) ?? []).sorted() }
    /// WebKit reloads a killed page by itself, so also cut it off from the folders of the next session
    func close() {
        host.webView.navigationDelegate = nil
        host.webView.configuration.userContentController.removeAllScriptMessageHandlers()
        kill(host.webView.value(forKey: "_webProcessIdentifier") as! pid_t, SIGKILL)
        window.contentView = nil
        window.close()
    }
}

@MainActor func run() async throws {
    // 1: autosave on a timer
    let a = try Session(versionInterval: 3, snapshotInterval: 1)
    await a.ready()
    print("       Blockbench \(try await a.js("return Blockbench.version") ?? "?"), Web GL: \(try await a.js("return !!Preview.selected.renderer.getContext()") ?? "?")")
    try await a.makeModel("Drache")
    try await a.paint("#00ff00")
    await a.wait("erste Sicherung") { a.versions().count == 1 }
    check(a.versions()[0].hasPrefix("Drache "), "Sicherungsdatei entsteht von selbst: \(a.versions()[0])")
    try await a.paint("#0000ff")
    await a.wait("zweite Sicherung") { a.versions().count >= 2 }
    check(true, "nach Ablauf des Abstands entsteht eine weitere Version")

    // 2: switching tabs saves the tab being left
    try await a.paint("#112233")
    try await a.makeModel("Schwert")
    try await a.paint("#00ffff")
    try await a.js("await padSnapshot()")

    // 3: web process killed, as iPadOS does when memory runs low
    let before = try await a.state()
    check(before == "Drache|1|17,34,51,255 ; Schwert|1|0,255,255,255", "Ausgangslage: \(before)")
    try await a.js("await padSnapshot(); window.oldPage = true")
    kill(a.host.webView.value(forKey: "_webProcessIdentifier") as! pid_t, SIGKILL)
    await a.wait("Neuladen") { try await a.js("return !window.oldPage && !!window.padSnapshot") as? Bool == true }
    let afterCrash = try await a.state()
    check(afterCrash == before, "nach Absturz der Seite alles wieder da: \(afterCrash)")

    // 4: crashing right after reopening must not loop, and must not lose anything
    kill(a.host.webView.value(forKey: "_webProcessIdentifier") as! pid_t, SIGKILL)
    await a.wait("Neuladen ohne Modelle") { try await a.js("return !!window.padSnapshot && ModelProject.all.length == 0") as? Bool == true }
    check(Set(a.versions().map { $0.prefix(6) }) == ["Drache", "Schwer"], "Absturz-Schleife verhindert, Dateien bleiben erhalten")

    // 5: manual save and PNG export reach the native save dialog
    try await a.makeModel("Export: a/b")
    try await a.js("Codecs.project.export()")
    await a.wait("Projekt-Export") { a.exported.count == 1 }
    let model = try JSONSerialization.jsonObject(with: Data(contentsOf: a.exported[0])) as? [String: Any]
    check(a.exported[0].pathExtension == "bbmodel" && (model?["textures"] as? [[String: Any]])?.first?["source"] != nil, "Projekt speichern: \(a.exported[0].lastPathComponent) mit Textur")
    try await a.js("Texture.all[0].save(true)")
    await a.wait("PNG-Export") { a.exported.count == 2 }
    check(NSImage(contentsOf: a.exported[1])?.isValid == true, "Textur speichern: \(a.exported[1].lastPathComponent)")

    // 6: app restarted
    try await a.paint("#ff00ff")
    try await a.js("await padSnapshot()")
    a.close()
    let b = try Session(versionInterval: 3600, snapshotInterval: 1)
    await b.ready()
    let afterRestart = try await b.state()
    check(afterRestart == "Export: a/b|1|255,0,255,255", "nach App-Neustart wieder da: \(afterRestart)")
    let image = try await b.host.webView.takeSnapshot(configuration: nil)
    if CommandLine.arguments.count > 2, let tiff = image.tiffRepresentation {
        try NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    }

    // 7: several files at once, two of them with the same name
    try await b.js("""
        for (const name of ['b.png', 'b.png']) new Texture({name}).fromDataURL(Texture.all[0].getDataURL()).add(false);
        await new Promise(r => setTimeout(r, 300));
        Texture.all.forEach(t => t.save(true));
        """)
    await b.wait("Mehrfach-Export") { b.exported.count == 3 }
    check(Set(b.exported.map(\.lastPathComponent)) == ["haut.png", "b.png", "b 2.png"]
          && b.exported.allSatisfy { NSImage(contentsOf: $0)?.isValid == true }, "drei Texturen auf einmal kommen alle an")

    // 8: the user deletes the folder in Files while the app runs, then "discards" the model
    try await b.paint("#abcdef")
    try FileManager.default.removeItem(at: b.store.versions)
    try await b.js("await Project.close(true)")
    await b.wait("Schließen") { try b.store.openModels().isEmpty }
    check(b.versions().count == 1, "Verwerfen bei gelöschtem Ordner: letzter Stand liegt trotzdem als Datei da")
    let file = try String(contentsOf: b.store.versions.appendingPathComponent(b.versions()[0]), encoding: .utf8)
    _ = try await b.host.webView.callAsyncJavaScript("Codecs.project.load(JSON.parse(file), {path: 'x.bbmodel'}); await new Promise(r => setTimeout(r, 300))",
                                                     arguments: ["file": file], in: nil, contentWorld: .page)
    let reopened = try await b.state()
    check(reopened.hasSuffix("|171,205,239,255"), "diese Datei lässt sich öffnen und ist aktuell: \(reopened)")
    try await b.js("await Project.close(true)")

    // 9: write errors are shown instead of swallowed
    await b.wait("Schließen vor dem Schreibschutz") { try b.store.openModels().isEmpty }
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: b.store.recovery.path)
    try await b.makeModel("Voll")
    try await b.js("await padSnapshot()")
    let shown = try await b.js("return Dialog.open?.title") as? String
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: b.store.recovery.path)
    check(shown == "Automatisches Speichern fehlgeschlagen", "Fehler beim Sichern wird angezeigt")
    try await b.js("Dialog.open?.close(); await Project.close(true)")
    // The slot only appears while closing, so wait for the file first
    await b.wait("Aufräumen") { try b.versions().contains { $0.hasPrefix("Voll ") } && b.store.openModels().isEmpty }
    b.close()

    // 10: a damaged model at startup, first with a full iPad, then with free space again
    let slots = try SnapshotStore(versions: b.store.versions, recovery: b.store.recovery, versionInterval: 3600)
    let damaged = #"{"meta":{"format_version":"5.0","model_format":"free"},"name":"Kaputt","elements":[null],"outliner":[]}"#
    let damagedID = UUID()
    for content in [damaged, damaged + " "] { _ = try slots.save(uuid: damagedID, name: "Kaputt", data: Data(content.utf8)) }
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: slots.versions.path)
    let c = try Session(versionInterval: 3600, snapshotInterval: 1)
    await c.ready()
    let full = try await c.js("return Dialog.open?.title + ' [' + ModelProject.all.map(p => p.name) + ']'") as? String
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: slots.versions.path)
    check(full == "Sichern gerade nicht möglich []", "kaputtes Modell, iPad voll: Warnung, Autospeichern läuft, kein halbes Modell offen: \(full ?? "?")")
    check(try slots.openModels().map(\.data) == [Data((damaged + " ").utf8)], "der letzte Stand bleibt dabei unverändert")
    try await c.js("Dialog.open?.close()")
    try await c.makeModel("Danach")
    await c.wait("Autospeichern nach Fehlstart") { c.versions().contains { $0.hasPrefix("Danach ") } }
    try await c.js("await Project.close(true)")
    c.close()
    let d = try Session(versionInterval: 3600, snapshotInterval: 1)
    await d.ready()
    let free = try await d.js("return Dialog.open?.title + ' ' + ModelProject.all.length") as? String
    check(try free == "Nicht alles konnte wieder geöffnet werden 0" && d.store.openModels().isEmpty,
          "kaputtes Modell, wieder Platz: Meldung, Datei liegt im Autospeicher")
    d.close()

    // 11: store rules
    let store = try SnapshotStore(versions: root.appendingPathComponent("v2"), recovery: root.appendingPathComponent("r2"), versionInterval: 0)
    let id = UUID()
    for i in 1...15 { _ = try store.save(uuid: id, name: "../../x", data: Data("\(i)".utf8)) }
    let kept = try FileManager.default.contentsOfDirectory(at: store.versions, includingPropertiesForKeys: nil)
    check(Set(try kept.map { String(decoding: try Data(contentsOf: $0), as: UTF8.self) }) == Set((6...15).map(String.init)), "die 10 neuesten Versionen bleiben")
    try store.release(uuid: id, keeping: SnapshotStore.keptAfterClosing)
    let closed = try FileManager.default.contentsOfDirectory(at: store.versions, includingPropertiesForKeys: nil)
    check(Set(try closed.map { String(decoding: try Data(contentsOf: $0), as: UTF8.self) }) == ["13", "14", "15"], "nach dem Schließen bleiben die 3 neuesten")
}

NSApplication.shared.setActivationPolicy(.accessory)
Task { @MainActor in
    do { try await run() } catch { check(false, "\(error)") }
    try? FileManager.default.removeItem(at: root)
    print("Alle Tests bestanden")
    exit(0)
}
NSApplication.shared.run()
