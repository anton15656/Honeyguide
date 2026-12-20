#!/bin/zsh
set -euo pipefail

ORDNER="$HOME/Library/Application Support/Honeyguide/signatur"
SCHLUESSELBUND="$ORDNER/signatur.keychain-db"
PASSWORT="honeyguide"
NAME="Honeyguide"

if [[ -f "$SCHLUESSELBUND" ]]; then
  echo "Das Zertifikat gibt es schon: $SCHLUESSELBUND"
  exit 0
fi
mkdir -p "$ORDNER"
chmod 700 "$ORDNER"
ARBEIT="$(mktemp -d)"
trap 'rm -rf "$ARBEIT"' EXIT

cat > "$ARBEIT/einstellungen.cnf" <<EOF
[ req ]
distinguished_name = name
x509_extensions = erweiterungen
prompt = no
[ name ]
CN = $NAME
[ erweiterungen ]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$ARBEIT/einstellungen.cnf" \
  -keyout "$ARBEIT/schluessel.pem" -out "$ARBEIT/zertifikat.pem" 2>/dev/null
openssl pkcs12 -export -name "$NAME" -inkey "$ARBEIT/schluessel.pem" -in "$ARBEIT/zertifikat.pem" \
  -out "$ARBEIT/identitaet.p12" -passout "pass:$PASSWORT"

LISTE=("${(@f)$(security list-keychains -d user | sed -e 's/^[[:space:]]*"//' -e 's/"$//')}")
security create-keychain -p "$PASSWORT" "$SCHLUESSELBUND"
security list-keychains -d user -s "${LISTE[@]}"
security set-keychain-settings "$SCHLUESSELBUND"
security unlock-keychain -p "$PASSWORT" "$SCHLUESSELBUND"

security import "$ARBEIT/identitaet.p12" -k "$SCHLUESSELBUND" -P "$PASSWORT" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PASSWORT" "$SCHLUESSELBUND" >/dev/null

echo "Zertifikat „$NAME“ angelegt in: $SCHLUESSELBUND"
