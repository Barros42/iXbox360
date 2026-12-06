#!/bin/zsh
# Monta uma versão para baixar no GitHub (aba Releases):
#   build/release/iXbox360-<versão>.zip   o app compilado pelo build.sh, compactado
#   build/release/notas-<versão>.md       a entrada da versão no CHANGELOG.md e como instalar
# Com --publicar, também cria o release v<versão> no GitHub com o .zip. Para isso, o gh precisa estar logado
# numa conta que pode publicar no repositório e os commits precisam estar no GitHub (git push).
# O workflow .github/workflows/release.yml usa este mesmo script quando recebe uma tag v<versão>.
set -euo pipefail

ROOT="${0:A:h}"
APP="${ROOT:h}/iXbox360.app"
OUT="$ROOT/build/release"
PUBLICAR=0
for arg in "$@"; do
  case "$arg" in
    --publicar) PUBLICAR=1 ;;
    *) echo "uso: ./release.sh [--publicar]"; exit 2 ;;
  esac
done
cd "$ROOT"

VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
TAG="v$VERSION"
grep -q "^## $VERSION " CHANGELOG.md || { echo "O CHANGELOG.md não tem a versão $VERSION: escreva a entrada dela antes."; exit 1 }

if (( PUBLICAR )) && [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
  echo "Há mudanças sem commit: o release tem que sair de um commit. Faça o commit antes."
  exit 1
fi

"$ROOT/build.sh"

echo "→ Conferindo a assinatura…"
codesign --verify --deep --strict "$APP"

mkdir -p "$OUT"
ZIP="$OUT/iXbox360-$VERSION.zip"
NOTES="$OUT/notas-$VERSION.md"
echo "→ Compactando…"
rm -f "$ZIP"
# o ditto guarda o app como o Finder guardaria; os atributos estendidos ficam de fora
ditto -c -k --keepParent --norsrc --noextattr --noqtn --noacl "$APP" "$ZIP"

# o app que sai do .zip tem que abrir com a assinatura intacta
CHECK="$OUT/conferir"
rm -rf "$CHECK"
mkdir -p "$CHECK"
ditto -x -k "$ZIP" "$CHECK"
codesign --verify --deep --strict "$CHECK/iXbox360.app"
rm -rf "$CHECK"
SHA=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)

echo "→ Escrevendo as notas…"
{
  # a entrada da versão no CHANGELOG.md, sem o título (o release já tem o número)
  # (as linhas vazias do começo e do fim ficam de fora)
  awk -v v="$VERSION" '
    /^## / { dentro = (index($0, "## " v " ") == 1); next }
    !dentro { next }
    $0 == "" { if (comecou) vazias++; next }
    { while (vazias > 0) { print ""; vazias-- } print; comecou = 1 }
  ' CHANGELOG.md
  cat <<EOF

---

### Como instalar

Precisa de um Mac com Apple Silicon (M1 ou mais novo) e macOS 14 Sonoma ou mais novo.

1. Baixe o **iXbox360-$VERSION.zip**, logo abaixo, em *Assets*. Ao abrir o .zip, sai o **iXbox360.app**.
2. Arraste o app para a pasta **Aplicativos**.
3. Abra o app. Na primeira vez, o macOS não abre e avisa que não consegue verificar o app: ele não é assinado com um certificado da Apple. Vá em **Ajustes do Sistema › Privacidade e Segurança**, desça até o fim e clique em **Abrir Mesmo Assim**, ao lado do aviso sobre o iXbox360.

Ou, pelo Terminal: \`xattr -dr com.apple.quarantine /Applications/iXbox360.app\`

O iso2god, o exploit e o Bad Avatar HDD já vêm dentro do app.

### Install (English)

A Mac with Apple silicon and macOS 14 or later. Unzip, move **iXbox360.app** to **Applications** and open it. The app isn't signed with an Apple certificate, so macOS blocks it the first time: go to **System Settings › Privacy & Security** and click **Open Anyway**. The app follows the macOS language (Portuguese, English or Spanish).

### Instalar (español)

Un Mac con Apple Silicon y macOS 14 o posterior. Descomprime, mueve **iXbox360.app** a **Aplicaciones** y ábrelo. La app no está firmada con un certificado de Apple, así que macOS la bloquea la primera vez: ve a **Ajustes del Sistema › Privacidad y seguridad** y pulsa **Abrir igualmente**.

---

SHA-256 do .zip: \`$SHA\`
EOF
} > "$NOTES"

TAMANHO=$(du -h "$ZIP" | cut -f1 | tr -d ' ')
echo "✓ $ZIP ($TAMANHO)"
echo "✓ $NOTES"

if (( ! PUBLICAR )); then
  echo
  echo "Para publicar: ./release.sh --publicar"
  echo "Ou no site: Releases › Draft a new release, tag $TAG, com o .zip e o texto das notas."
  exit 0
fi

echo "→ Publicando o release $TAG…"
if gh release view "$TAG" >/dev/null 2>&1; then
  if gh release view "$TAG" --json assets -q '.assets[].name' | grep -qxF "${ZIP:t}"; then
    echo "O release $TAG já tem o ${ZIP:t}: nada a fazer."
  else
    gh release upload "$TAG" "$ZIP"
  fi
else
  # sem a tag no GitHub, ela é criada no commit atual, que tem que estar lá
  if [[ -z "$(git ls-remote --tags origin "refs/tags/$TAG")" ]]; then
    git fetch -q origin
    if [[ -z "$(git branch -r --contains HEAD)" ]]; then
      echo "O commit atual ainda não está no GitHub: mande antes (git push)."
      exit 1
    fi
  fi
  gh release create "$TAG" "$ZIP" --title "iXbox360 $VERSION" --notes-file "$NOTES" --target "$(git rev-parse HEAD)"
fi
echo "✓ $(gh release view "$TAG" --json url -q .url)"
