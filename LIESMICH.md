# ModellPad

iPad-App (ab iPadOS 17), die das originale [Blockbench](https://www.blockbench.net) 5.2.4 enthält und Modelle automatisch in echte Dateien speichert.

**Inoffizielles Projekt**, nicht mit Blockbench verbunden und nicht von dessen Entwicklern unterstützt. Blockbench ist von Jannis Petersen und Mitwirkenden.
Lizenz: GPL-3.0, siehe `LICENSE`.

## Aufs iPad bringen
1. Auf dem Mac Platz schaffen und Xcode aus dem App Store installieren. Beim ersten Start die iOS-Unterstützung mit installieren.
2. `ModellPad.xcodeproj` öffnen.
3. Xcode > Settings > Accounts: mit der Apple-ID anmelden.
4. Links das Projekt anklicken > Signing & Capabilities > bei „Team“ die Apple-ID wählen. Meldet Xcode, dass die Bundle-ID vergeben ist, hinten etwas anhängen.
5. iPad per Kabel anschließen, „Vertrauen“ tippen, auf dem iPad Einstellungen > Datenschutz & Sicherheit > Entwicklermodus einschalten.
6. In Xcode oben das iPad auswählen und auf Play drücken.
7. Beim ersten Start auf dem iPad: Einstellungen > Allgemein > VPN & Geräteverwaltung > der Apple-ID vertrauen.

Mit kostenloser Apple-ID startet die App nach 7 Tagen nicht mehr. Dann Schritt 6 wiederholen.
**Die App dabei nie vom iPad löschen**, sonst sind auch die Sicherungen weg.

## So wird gespeichert
- Alle 30 Sekunden, beim Tab-Wechsel und beim Verlassen der App: Zwischenstand. Lädt die App neu, öffnen sich die Modelle wieder.
- Alle 5 Minuten: eigene Datei in Dateien > Auf meinem iPad > ModellPad > Autospeicher. Solange ein Modell offen ist, bleiben die 10 neuesten.
- Beim Schließen, auch bei „Verwerfen“: letzter Stand als Datei im selben Ordner. Danach bleiben die 3 neuesten.
- Jedes erneute Öffnen eines Modells beginnt eine neue Reihe. Alte Dateien darf man in „Dateien“ jederzeit löschen.
- „Projekt speichern“ fragt wie gewohnt nach dem Ort. Fertige Modelle am besten in iCloud Drive ablegen.

Eine Sicherung öffnen: in der App Datei > Modell öffnen.

## Testen
`Tests/run.sh` (braucht nur die Command Line Tools, öffnet kurz ein Fenster)

## IPA bauen (ohne Xcode auf dem Mac)
Auf GitHub unter Actions > „IPA bauen“ > Run workflow. Danach unten beim Lauf `ModellPad-ipa` herunterladen.
Die IPA ist nicht signiert, das macht AltStore oder Sideloadly beim Installieren. Immer dasselbe Programm und dieselbe Apple-ID nehmen.

## Blockbench aktualisieren
Quelle: https://github.com/JannisX11/blockbench, Tag v5.2.4, unverändert, Lizenz GPL-3.0 (`App/www/LICENSE.MD`).
Im gewünschten Tag `npm ci --ignore-scripts && npm run build-web` ausführen, dann `index.html`, `manifest.webmanifest`, `*.png`,
`dist/bundle.js`, `content/news.json`, `lib`, `css`, `assets` und `font` nach `App/www` kopieren und `Tests/run.sh` laufen lassen.
