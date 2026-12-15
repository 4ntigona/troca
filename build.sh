#!/bin/sh
# Gera build/troca.app (traduções, ícone, assinatura) e roda o autoteste.
set -e
cd "$(dirname "$0")"

# Compila e extrai as strings localizáveis, como o Xcode faz (-emit-localized-strings).
STRINGS="$PWD/.build/strings"
mkdir -p "$STRINGS"  # não apagar: build incremental só regrava os arquivos recompilados
swift build -c release --arch arm64 \
    -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$STRINGS"
BIN=$(swift build -c release --arch arm64 --show-bin-path)
# Strings novas entram no catálogo; as que sumiram do código ficam marcadas como obsoletas.
xcrun xcstringstool sync Resources/Localizable.xcstrings --stringsdata "$STRINGS"/*.stringsdata

APP=build/troca.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/"
cp "$BIN/troca" "$APP/Contents/MacOS/troca"
xcrun xcstringstool compile Resources/Localizable.xcstrings --output-directory "$APP/Contents/Resources"
mkdir -p "$APP/Contents/Resources/en.lproj"  # inglês = idioma base (as próprias chaves)
# Ícone do Icon Composer (.icon): Assets.car com Liquid Glass (macOS 26+) e AppIcon.icns para versões anteriores.
xcrun actool Resources/AppIcon.icon --compile "$APP/Contents/Resources" --platform macosx \
    --minimum-deployment-target 14.0 --app-icon AppIcon \
    --output-partial-info-plist .build/icon-partial.plist >/dev/null

# Identidade estável mantém a permissão de Monitoramento de Entrada entre builds; ad-hoc perde a cada build.
IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')
codesign --force --sign "${IDENTITY:--}" "$APP"
"$APP/Contents/MacOS/troca" --selftest
echo "ok: $APP  (instale com: cp -R $APP /Applications/)"
