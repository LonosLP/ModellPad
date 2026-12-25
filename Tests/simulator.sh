#!/bin/bash
# Usage: Tests/simulator.sh ModellPad.app screenshot.png
# Reopens a model on a simulated iPad, waits for autosave, then leaves the app and expects another save.
set -euo pipefail
APP=$1; SHOT=$2; ID=local.modellpad.k7x2
IPAD=$(xcrun simctl list devices available | grep -m1 iPad | grep -oE '[0-9A-F-]{36}')
trap 'xcrun simctl io "$IPAD" screenshot "$SHOT" || true' ERR
xcrun simctl bootstatus "$IPAD" -b
xcrun simctl install "$IPAD" "$APP"
DATA=$(xcrun simctl get_app_container "$IPAD" "$ID" data)
SLOT="$DATA/Library/Application Support/Offene Modelle/22222222-2222-4222-8222-222222222222"
mkdir -p "$SLOT"
cp "$(dirname "$0")/probe.bbmodel" "$SLOT/model.bbmodel"
touch -t 202001010000 "$SLOT/model.bbmodel"

saved() { stat -f %m "$SLOT/model.bbmodel"; }
wait_for_save() { # previous time, seconds, description
    for _ in $(seq "$2"); do
        if [ "$(saved)" != "$1" ]; then echo "OK     $3"; return; fi
        sleep 1
    done
    echo "FEHLER $3"; false
}
BEFORE=$(saved)
xcrun simctl launch "$IPAD" "$ID"
wait_for_save "$BEFORE" 120 "Modell wieder geöffnet und automatisch gesichert"
ls "$DATA/Documents/Autospeicher" | grep "^Probe .*bbmodel"
xcrun simctl io "$IPAD" screenshot "$SHOT"

# With the timer practically off, a save can only come from leaving the app
xcrun simctl terminate "$IPAD" "$ID"
BEFORE=$(saved)
xcrun simctl launch "$IPAD" "$ID" -snapshotInterval 3600
sleep 90
[ "$(saved)" = "$BEFORE" ] || { echo "FEHLER Takt war nicht abgeschaltet"; false; }
xcrun simctl launch "$IPAD" com.apple.Preferences > /dev/null
wait_for_save "$BEFORE" 30 "beim Verlassen der App gesichert"
