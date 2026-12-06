#!/bin/zsh
# Compila o iXbox360.app na pasta de cima.
# As dependências vêm no repositório, em Dependencias/<nome>_<versão>/ (veja Dependencias/README.md), e vão dentro do app:
#   iso2god_1.8.0/iso2god  (ISO2GOD_BIN)    → Contents/Helpers/iso2god              o iso2god-rs
#   bad_avatar_1.3/        (EXPLOIT_DIR)    → Contents/Resources/Exploit            o exploit ABadAvatar (disco externo)
#   bad_avatar_hdd_1.01/   (BADAVATAR_DIR)  → Contents/Resources/BadAvatarHDD       o ABadAvatarHDD (HD do Xbox 360)
# Com mais de uma versão da mesma dependência, vale a mais alta. As variáveis passam por cima.
# Os idiomas: o português está no código; inglês e espanhol vêm de Localization/ (en.json, es.json, InfoPlist.json).
set -euo pipefail

ROOT="${0:A:h}"
APP="${ROOT:h}/iXbox360.app"
OLD_APP="${ROOT:h}/ISO2GOD.app"
DEPS="$ROOT/Dependencias"
# (N) nada achado vira lista vazia, (nOn) ordena pela versão, da mais alta para a mais baixa.
# O [0-9] depois do _ impede que bad_avatar_* pegue também o bad_avatar_hdd_*.
bins=( "$DEPS"/iso2god_[0-9]*/iso2god(N.nOn) )
exploits=( "$DEPS"/bad_avatar_[0-9]*(N/nOn) )
badavatars=( "$DEPS"/bad_avatar_hdd_[0-9]*(N/nOn) )
BIN="${ISO2GOD_BIN:-${bins[1]:-$DEPS/iso2god_<versão>/iso2god}}"
EXPLOIT="${EXPLOIT_DIR:-${exploits[1]:-$DEPS/bad_avatar_<versão>}}"
BADAVATAR="${BADAVATAR_DIR:-${badavatars[1]:-$DEPS/bad_avatar_hdd_<versão>}}"
BUILD="$ROOT/build"
cd "$ROOT"

[[ -x "$BIN" ]] || { echo "iso2god não encontrado em $BIN"; exit 1 }
echo "→ iso2god de $BIN"

# versão: Info.plist; cada versão precisa de uma entrada no CHANGELOG.md
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
BUILD_NUMBER=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Info.plist)
grep -q "^## $VERSION " CHANGELOG.md || echo "  aviso: o CHANGELOG.md não tem a versão $VERSION"

rm -rf "$BUILD" "$APP"
mkdir -p "$BUILD" "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"

echo "→ Compilando o app…"
mkdir -p "$BUILD/strings"
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 -parse-as-library \
  -emit-localized-strings -emit-localized-strings-path "$BUILD/strings" \
  Sources/*.swift -o "$APP/Contents/MacOS/iXbox360"

echo "→ Gerando os idiomas…"
swiftc -O make_strings.swift -o "$BUILD/make_strings"
"$BUILD/make_strings" "$BUILD/strings" Localization "$APP/Contents/Resources" \
  --info-plist Info.plist --keys "$BUILD/strings-keys.json"

echo "→ Gerando o ícone…"
swiftc -O make_icon.swift -o "$BUILD/make_icon"
"$BUILD/make_icon" "$BUILD/icon_1024.png"
ICONSET="$BUILD/AppIcon.iconset"
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s "$BUILD/icon_1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$BUILD/icon_1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cp Info.plist "$APP/Contents/Info.plist"
cp "$BIN" "$APP/Contents/Helpers/iso2god"
chmod +x "$APP/Contents/Helpers/iso2god"

if [[ -d "$EXPLOIT" ]]; then
  echo "→ Embutindo o exploit de $EXPLOIT…"
  rsync -a --exclude '.DS_Store' --exclude '._*' --exclude '.Spotlight-V100' --exclude '.Trashes' --exclude '.fseventsd' \
    "$EXPLOIT/" "$APP/Contents/Resources/Exploit/"
else
  echo "  (sem exploit embutido: $EXPLOIT não existe; o app pede a pasta)"
fi

if [[ -d "$BADAVATAR" ]]; then
  echo "→ Embutindo o Bad Avatar HDD de $BADAVATAR…"
  rsync -a --exclude '.DS_Store' --exclude '._*' --exclude '.Spotlight-V100' --exclude '.Trashes' --exclude '.fseventsd' \
    "$BADAVATAR/" "$APP/Contents/Resources/BadAvatarHDD/"
else
  echo "  (sem Bad Avatar HDD embutido: $BADAVATAR não existe; o app pede a pasta)"
fi

echo "→ Assinando…"
xattr -cr "$APP"   # atributos estendidos (quarentena do download) impedem a assinatura
codesign --force --sign - "$APP/Contents/Helpers/iso2god"
codesign --force --sign - "$APP"

# o app antigo (antes de virar iXbox360)
if [[ -d "$OLD_APP" ]]; then rm -rf "$OLD_APP"; fi

echo "✓ Pronto: $APP (versão $VERSION, build $BUILD_NUMBER)"
