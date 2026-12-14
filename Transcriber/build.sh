#!/bin/bash
# Compila meeting-transcriber e mlx.metallib (MLX lo cerca accanto all'eseguibile), installa in ~/.local/bin
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release --build-system native --disable-sandbox
if ! BUILD_DIR="$PWD/.build" .build/checkouts/speech-swift/scripts/build_mlx_metallib.sh release; then
  [[ -f .build/release/mlx.metallib ]] || cp .build/out/Products/Release/mlx.metallib .build/release/mlx.metallib 2>/dev/null \
    || { echo "mlx.metallib mancante (esegui: xcodebuild -downloadComponent MetalToolchain)"; exit 1; }
fi
DEST=~/.local/share/meeting-transcriber
mkdir -p "$DEST" ~/.local/bin
cp .build/release/meeting-transcriber .build/release/mlx.metallib "$DEST/"
cp -R .build/release/*.bundle "$DEST/" 2>/dev/null || true
ln -sf "$DEST/meeting-transcriber" ~/.local/bin/meeting-transcriber
echo "Installato: ~/.local/bin/meeting-transcriber"
