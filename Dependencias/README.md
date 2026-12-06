# Dependências

O que o `build.sh` coloca dentro do app. Cada uma fica numa pasta `<nome>_<versão>`; quando há mais de uma versão da mesma dependência, o `build.sh` usa a mais alta.

| Pasta | O que é | Vai para | De onde vem |
|---|---|---|---|
| `iso2god_1.8.0/iso2god` | O [iso2god-rs](https://github.com/iliazeus/iso2god-rs) 1.8.0, de iliazeus, para Mac com Apple Silicon (`iso2god-aarch64-macos`). Converte os ISOs para Games on Demand. Licença MIT, em `iso2god_1.8.0/LICENSE`. | `Contents/Helpers/iso2god` | [Releases do iso2god-rs](https://github.com/iliazeus/iso2god-rs/releases) |
| `bad_avatar_1.3/` | O pacote do exploit para o disco externo: [ABadAvatar](https://github.com/shutterbug2000/ABadAvatar), de shutterbug2000, baseado no [BadUpdate](https://github.com/grimdoomer/Xbox360BadUpdate), de Grimdoomer, com o [XeUnshackle](https://github.com/Byrom90/XeUnshackle), o Dash Launch, o [Aurora](https://phoenix.xboxunity.net/) e o Freestyle. | `Contents/Resources/Exploit`, e daí para a raiz do disco externo | Pacote da comunidade do Xbox 360 |
| `bad_avatar_hdd_1.01/` | O [ABadAvatarHDD](https://github.com/rain2591/badavatarHDD-rain2591), de rain2591: o ABadAvatar modificado para rodar do HD interno, com o Aurora, o Proto, o XeUnshackle, o Dash Launch e skins do Aurora. O `README.md` da pasta é o do pacote. | `Contents/Resources/BadAvatarHDD`, e daí para a raiz do HD do Xbox 360 | [Releases do ABadAvatarHDD](https://github.com/rain2591/badavatarHDD-rain2591/releases) |

Cada programa é de quem o fez e segue os termos do autor; o iXbox360 só os leva até o disco.

## O que não vai para o GitHub

Quando o exploit roda, o Xbox 360 grava no pendrive coisas de quem está usando: logs do Aurora e do Freestyle (com gamertag e IP), screenshots, os bancos do Freestyle, o cache do painel e o MAC do console (`OriginalMACAddress.bin`). O `.gitignore` deixa isso de fora. Se você copiar um pacote de um pendrive já usado, confira com `git status --ignored Dependencias` o que ficou de fora antes de subir.

## Atualizar uma dependência

Ponha a versão nova numa pasta nova, com o conteúdo do jeito que vai na raiz do disco, e rode o `./build.sh`. Por exemplo, para o iso2god:

```sh
mkdir -p Dependencias/iso2god_1.9.0
mv ~/Downloads/iso2god-aarch64-macos Dependencias/iso2god_1.9.0/iso2god
chmod +x Dependencias/iso2god_1.9.0/iso2god
Dependencias/iso2god_1.9.0/iso2god --version
```

Depois de testar, apague a pasta da versão antiga.
