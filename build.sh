#!/bin/sh
# Gera build/troca.app (assinatura ad-hoc) e roda o autoteste.
set -e
cd "$(dirname "$0")"
swift build -c release --arch arm64
BIN=$(swift build -c release --arch arm64 --show-bin-path)
APP=build/troca.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/"
cp "$BIN/troca" "$APP/Contents/MacOS/troca"
# Identidade estável mantém a permissão de Monitoramento de Entrada entre builds; ad-hoc perde a cada build.
IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')
codesign --force --sign "${IDENTITY:--}" "$APP"
"$APP/Contents/MacOS/troca" --selftest
echo "ok: $APP  (instale com: cp -R $APP /Applications/)"
