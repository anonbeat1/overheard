#!/bin/bash
# Build + installa in ~/Applications/Overheard.app
set -euo pipefail
cd "$(dirname "$0")"
# Chiavi OAuth del progetto in .env.local (ignorato da git, mai nel repository pubblico). Vedi .env.local.example.
if [[ -f .env.local ]]; then set -a; source .env.local; set +a; fi
swift build -c release
APP=build/Overheard.app
T=Transcriber/.build/release
if [[ ! -f "$T/mlx.metallib" ]]; then
  for prev in "$APP/Contents/Resources/transcriber/mlx.metallib" "Transcriber/.build/out/Products/Release/mlx.metallib" "$HOME/.local/share/meeting-transcriber/mlx.metallib"; do
    [[ -f "$prev" ]] && mkdir -p "$T" && cp "$prev" "$T/mlx.metallib" && break
  done
fi
rm -rf "$APP" && mkdir -p "$APP/Contents/MacOS"
cp .build/release/Overheard "$APP/Contents/MacOS/"
# Aggiornamenti automatici (Sparkle)
mkdir -p "$APP/Contents/Frameworks" && cp -R .build/release/Sparkle.framework "$APP/Contents/Frameworks/"
cp Info.plist "$APP/Contents/"
mkdir -p "$APP/Contents/Library/LaunchAgents"
cp packaging/com.anonbeat.overheard.calls.plist "$APP/Contents/Library/LaunchAgents/"
# Credenziali OAuth del progetto, facoltative e mai nel repository: con queste "Collega Dropbox" e "Collega Google Drive"
# sono un clic. Senza, le Impostazioni chiedono le credenziali dell'utente. Vedi docs/cloud-sync.md.
for pair in "OverheardDropboxAppKey=${OVERHEARD_DROPBOX_APP_KEY:-}" "OverheardGoogleClientID=${OVERHEARD_GOOGLE_CLIENT_ID:-}" \
            "OverheardGoogleClientSecret=${OVERHEARD_GOOGLE_CLIENT_SECRET:-}" \
            "OverheardOneDriveClientID=${OVERHEARD_ONEDRIVE_CLIENT_ID:-}" \
            "OverheardReportEndpoint=${OVERHEARD_REPORT_ENDPOINT:-}"; do
  if [[ -n "${pair#*=}" ]]; then /usr/libexec/PlistBuddy -c "Add :${pair%%=*} string ${pair#*=}" "$APP/Contents/Info.plist"; fi
done
mkdir -p "$APP/Contents/Resources" && cp -R Resources/* "$APP/Contents/Resources/"
# Icona app da Resources/AppIcon.png (1024x1024), se presente
if [[ -f Resources/AppIcon.png ]]; then
  SET=build/AppIcon.iconset && rm -rf "$SET" && mkdir -p "$SET"
  for s in 16 32 128 256 512; do
    sips -z $s $s Resources/AppIcon.png --out "$SET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) Resources/AppIcon.png --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$SET" -o "$APP/Contents/Resources/AppIcon.icns"
fi
# Trascrizione sul Mac (Cohere): meeting-transcriber + mlx.metallib + risorse SwiftPM dentro l'app.
# I modelli (~2,5 GB) non sono inclusi: l'app li scarica quando si sceglie "Sul Mac" nelle Impostazioni.
T=Transcriber/.build/release
# Se il toolchain Metal di Xcode non c'è (capita dopo un aggiornamento: xcodebuild -downloadComponent MetalToolchain)
# riusa mlx.metallib già compilato insieme al nuovo binario meeting-transcriber.
if ! (cd Transcriber && swift build -c release --build-system native --disable-sandbox && { BUILD_DIR="$PWD/.build" .build/checkouts/speech-swift/scripts/build_mlx_metallib.sh release || [[ -f .build/release/mlx.metallib ]]; }); then
  [[ -f "$T/meeting-transcriber" && -f "$T/mlx.metallib" && -z "$(find Transcriber/Sources Transcriber/Package.swift -newer "$T/meeting-transcriber")" ]] \
    || { echo "Build del trascrittore fallita e nessun binario valido da riusare"; exit 1; }
  echo "ATTENZIONE: build del trascrittore fallita (toolchain Metal?), riuso quello già compilato"
fi
TR="$APP/Contents/Resources/transcriber" && mkdir -p "$TR"
cp "$T/meeting-transcriber" "$T/mlx.metallib" "$TR/" && cp -R "$T"/*.bundle "$TR/"
# back-deploy di Swift per macOS < 26 (rpath @loader_path)
cp "$(xcrun --find swift | sed 's|/bin/swift$||')/lib/swift-6.2/macosx/libswiftCompatibilitySpan.dylib" "$TR/" 2>/dev/null || true
# Con un certificato stabile i permessi (mic, registrazione schermo) e il Portachiavi sopravvivono ai rebuild; ad-hoc no.
# Va bene anche un certificato locale autofirmato "Overheard Local Signing" (non "trusted", quindi senza -v).
# Con "Developer ID Application" la firma è quella da notarizzare (hardened runtime + timestamp, vedi package.sh).
IDS=$(security find-identity -v -p codesigning)
ID=$(awk -F'"' '/Developer ID Application/{print $2; exit}' <<<"$IDS")
[[ -z "$ID" ]] && ID=$(awk -F'"' '/Apple Development/{print $2; exit}' <<<"$IDS")
[[ -z "$ID" ]] && security find-identity -p codesigning | grep -q '"Overheard Local Signing"' && ID="Overheard Local Signing"
# Developer ID: hardened runtime + timestamp, come vuole la notarizzazione. Con un certificato senza Team ID
# il runtime resta solo su Sparkle (la validazione delle librerie bloccherebbe il caricamento del framework).
RT="" TS="" ENT=""; [[ "$ID" == Developer\ ID* ]] && RT="--options=runtime" TS="--timestamp" ENT="--entitlements=Overheard.entitlements"
for f in "$TR"/libswiftCompatibilitySpan.dylib "$TR/meeting-transcriber"; do [[ -f "$f" ]] && codesign --force $RT $TS --sign "${ID:--}" "$f"; done
# Sparkle prima dell'app, dai componenti interni verso l'esterno
SP="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
for f in "$SP"/XPCServices/*.xpc "$SP/Autoupdate" "$SP/Updater.app" "$APP/Contents/Frameworks/Sparkle.framework"; do
  [[ -e "$f" ]] && codesign --force --options=runtime $TS --sign "${ID:--}" "$f"
done
if [[ -n "$ID" ]]; then
  codesign --force $RT $TS $ENT --sign "$ID" "$APP"
else
  # Ad-hoc: il requisito di default è il cdhash, che cambia a ogni build e invalida i permessi (registrazione schermo, mic).
  # Un requisito sul solo bundle id resta uguale tra le build.
  codesign --force --sign - -r='designated => identifier "com.anonbeat.overheard"' "$APP"
fi
# NO_INSTALL=1: solo build (es. release durante una registrazione: non sostituisce l'app in uso)
if [[ -n "${NO_INSTALL:-}" ]]; then echo "Build: $APP (firma: ${ID:-ad-hoc})"; exit 0; fi
mkdir -p ~/Applications && rm -rf ~/Applications/Overheard.app && cp -R "$APP" ~/Applications/
echo "Installata: ~/Applications/Overheard.app (firma: ${ID:-ad-hoc})"
