#!/bin/sh
# Gera build/troca.app (assinatura ad-hoc) e roda o autoteste.
set -e
cd "$(dirname "$0")"
APP=build/troca.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/"
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 troca.swift -o "$APP/Contents/MacOS/troca"
codesign --force --sign - "$APP"
"$APP/Contents/MacOS/troca" --selftest
echo "ok: $APP  (instale com: cp -R $APP /Applications/)"
