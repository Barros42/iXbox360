#!/bin/zsh
# Tira de novo as capturas de tela de docs/ (README e site): preparar-disco, exploit, jogos, biblioteca, ftp e ftp-jogos.
# Usa o app de verdade, em português e no modo escuro, com discos de mentira (imagens de disco), pacotes de teste
# e o servidor FTP de mentira dos testes. Nenhum disco seu é tocado. Precisa de internet para as capas.
# A janela aparece na tela por uns minutos: não clique nela nem em outro app até terminar.
set -euo pipefail

ROOT="${0:A:h}"
APP="${ROOT:h}/iXbox360.app"
WORK="$ROOT/build/capturas"
CAPTURAS="$WORK/iXbox360 Capturas.app"
cd "$ROOT"

# o app de verdade, com o iso2god, o exploit e as traduções dentro
"$ROOT/build.sh"

# uma cópia dele com este programa no lugar do executável e outro identificador,
# para as preferências não se misturarem com as do app
rm -rf "$WORK"
mkdir -p "$WORK"
cp -cR "$APP" "$CAPTURAS"
rm -rf "$CAPTURAS/Contents/_CodeSignature" "$CAPTURAS/Contents/MacOS/"*
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier local.ixbox360.capturas" \
  -c "Set :CFBundleExecutable capturas" "$CAPTURAS/Contents/Info.plist"

echo "→ Compilando o programa das capturas…"
sources=( Sources/*.swift )
sources=( ${sources:#Sources/App.swift} )   # App.swift tem o @main do app
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 -parse-as-library \
  "${sources[@]}" make_screenshots.swift -o "$CAPTURAS/Contents/MacOS/capturas"
codesign --force --sign - "$CAPTURAS" 2>/dev/null

echo "→ Tirando as capturas (a janela vai aparecer na tela)…"
IXBOX360_DISK_IMAGES=1 CAPTURAS_SAIDA="$ROOT/docs" CAPTURAS_FTP_SERVER="$ROOT/Tests/ftp_server.py" \
  "$CAPTURAS/Contents/MacOS/capturas" -AppleLanguages '(pt-BR)'

rm -rf "$WORK"
# o macOS deixa o arquivo de preferências vazio para trás
rm -f "$HOME/Library/Preferences/local.ixbox360.capturas.plist"
