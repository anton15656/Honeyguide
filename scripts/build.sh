#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."

APP="$HOME/Applications/Honeyguide.app"
SCHLUESSELBUND="$HOME/Library/Application Support/Honeyguide/signatur/signatur.keychain-db"
IDENTITAET="Honeyguide"
GEBAUT="$(date '+%d.%m.%Y, %H:%M')"

ersetzen() {
  cp "$1" "$2.neu"
  mv -f "$2.neu" "$2"
}

echo "1/4 Swift übersetzen …"
swift build -c release --product Honeyguide
PROGRAMM="$(swift build -c release --show-bin-path)/Honeyguide"

echo "2/4 App erneuern: $APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
ersetzen "$PROGRAMM" "$APP/Contents/MacOS/Honeyguide"
for f in "$APP/Contents/MacOS"/*(N.); do [[ "${f:t}" == Honeyguide ]] || rm -f "$f"; done
cp Resources/Info.plist "$APP/Contents/Info.plist.neu"
/usr/libexec/PlistBuddy -c "Add :HoneyguideGebaut string $GEBAUT" "$APP/Contents/Info.plist.neu"
mv -f "$APP/Contents/Info.plist.neu" "$APP/Contents/Info.plist"
RESSOURCEN=(systemprompt.md begleiten.md MenuBarIcon.png AppIcon.icns)
for f in $RESSOURCEN; do ersetzen "Resources/$f" "$APP/Contents/Resources/$f"; done
for f in "$APP/Contents/Resources"/*(N.); do (( ${RESSOURCEN[(Ie)${f:t}]} )) || rm -f "$f"; done
for sprache in en de; do
  mkdir -p "$APP/Contents/Resources/$sprache.lproj"
  ersetzen "Resources/$sprache.lproj/Localizable.strings" "$APP/Contents/Resources/$sprache.lproj/Localizable.strings"
done

echo "3/4 Signieren mit „$IDENTITAET“ …"
[[ -f "$SCHLUESSELBUND" ]] || scripts/create-certificate.sh
security unlock-keychain -p honeyguide "$SCHLUESSELBUND"
codesign --force --sign "$IDENTITAET" --keychain "$SCHLUESSELBUND" "$APP"
codesign --verify --strict "$APP"

echo "4/4 VS-Code-Brücke packen …"
mkdir -p build
VSIX="$PWD/build/honeyguide-bridge.vsix"
PAKET="$(mktemp -d)"
mkdir -p "$PAKET/extension"
cp integrations/vscode/package.json integrations/vscode/package.nls.json integrations/vscode/package.nls.de.json integrations/vscode/extension.js integrations/vscode/markierung.svg "$PAKET/extension/"
cp integrations/vscode/vsix/extension.vsixmanifest "integrations/vscode/vsix/[Content_Types].xml" "$PAKET/"
rm -f "$VSIX"
(cd "$PAKET" && zip -qrX "$VSIX" "[Content_Types].xml" extension.vsixmanifest extension)
rm -rf "$PAKET"

echo "Fertig: $APP, gebaut $GEBAUT"
if [[ "${1:-}" == "start" ]] || pgrep -qf "$APP/Contents/MacOS/"; then
  pkill -f "$APP/Contents/MacOS/" 2>/dev/null && sleep 0.5 || true
  open "$APP"
  echo "Honeyguide läuft, mit diesem Bau."
fi
