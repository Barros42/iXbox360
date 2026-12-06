# iXbox360

**Português** · [English](README.en.md) · [Español](README.es.md)

App para Mac que prepara um disco externo para o Xbox 360 desbloqueado. Ele formata o disco em FAT32, instala o exploit e coloca cada jogo no lugar certo. O ISO é só um dos formatos aceitos. Com o Xbox 360 ligado, também manda jogos e arquivos pela rede, pelo FTP do Aurora, mostra os jogos que já estão instalados e completa as capas e as descrições que faltam no Aurora.

*In English: a macOS app (UI in Brazilian Portuguese, English and Spanish) that prepares an external drive for a modded Xbox 360. It formats the drive as FAT32/MBR, copies the exploit files, converts ISOs to Games on Demand with iso2god-rs, places GOD/XBLA/DLC/Title Update packages in the right folders, and works with the console over Aurora's FTP: browse files, list the installed games with covers, send games over the network, install ABadAvatarHDD onto the console's hard drive, and fill in missing covers, screenshots and descriptions in Aurora.*

![Aba Jogos: cada item mostra para onde foi no disco](docs/jogos.png)

## O que ele faz

O app tem cinco abas, na barra lateral à esquerda. As três primeiras são os passos para preparar o disco, nessa ordem. A quarta, **Biblioteca**, mostra os jogos que já estão no disco. A quinta, **FTP**, funciona com o Xbox 360 ligado.

### 1. Preparar disco

- Mostra os discos externos conectados e diz se cada um já está pronto para o Xbox 360.
- Formata em **FAT32 com tabela de partições MBR**, o único formato que o Xbox 360 lê. O MBR vai até 2 TB.
- Antes de apagar, confere de novo se é o mesmo disco que você escolheu (nome e tamanho), para não formatar o disco errado se você trocar os discos de lugar.
- Avisa quando o disco tem FAT32 com tabela GPT: o Mac aceita, mas o Xbox 360 não lê.
- Depois de formatar, pode criar a pasta `Games` e já instalar o exploit.

![Aba Preparar disco](docs/preparar-disco.png)

### 2. Exploit

- Copia o pacote do exploit para a raiz do disco. O app reconhece BadUpdate, XeUnshackle, Aurora, Freestyle e Dash Launch.
- Só copia o que falta ou mudou. Se a cópia for interrompida, **Completar instalação** continua de onde parou.
- Nunca sobrescreve o que é seu: a lista de jogos e as configurações do Aurora (`Data/`, arquivos `.db`) e os perfis em `Content/`.
- **Cadastra a pasta dos jogos no Aurora** sozinho. O Aurora liga cada caminho de busca a um número do disco que só o Xbox 360 calcula, então o app deixa um script Lua em `Aurora/User/Scripts/Content/Filters/iXbox360.lua`. Na primeira vez que o Aurora abre, o script cadastra a pasta `Games` em *Settings › Content › Scan Paths* e reinicia o Aurora uma vez. Dá para desligar nas opções da aba Jogos ("Cadastrar a pasta dos jogos no Aurora"); desligado, o script sai do disco.
- O pacote pode vir embutido no app (veja [Como compilar](#como-compilar)) ou você pode escolher uma pasta qualquer com **Usar outra pasta…**.

![Aba Exploit](docs/exploit.png)

### 3. Jogos

Arraste para a janela o que quiser mandar para o disco. O app descobre sozinho o que é cada coisa:

| O que você arrasta | O que o app faz | Onde fica no disco |
|---|---|---|
| ISO de Xbox 360 | Converte para Games on Demand com o [iso2god-rs](https://github.com/iliazeus/iso2god-rs) | `Games/<Nome>/<TitleID>/00007000/` |
| ISO de disco de instalação (GTA V disco 1) | Não converte: copia os pacotes de dentro do ISO | `Content/<perfil>/<TitleID>/00000002/` |
| `.zip`, `.7z`, `.rar`, `.tar.*` | Abre com o `tar` do próprio macOS, sem instalar nada, e trata o que estiver dentro | depende do conteúdo |
| Pacote GOD, XBLA, demo ou indie | Copia | `Games/<Nome>/<TitleID>/<tipo>/` |
| DLC, Title Update, save, tema | Copia | `Content/<perfil>/<TitleID>/<tipo>/` |
| Pasta de jogo extraído (com `default.xex`) | Copia | `Games/<Nome>/` |
| Uma pasta qualquer | Procura jogos dentro dela | — |

E ainda:

- **Jogos de vários discos:** junta todos os discos do jogo na mesma pasta, que é como o Xbox 360 troca de disco, e avisa se falta algum.
- **Discos de instalação:** alguns jogos vêm com um disco só de dados para instalar no HD, como o disco 1 do GTA V. Esse disco não vira GOD. O app copia os pacotes de dentro dele direto do ISO para `Content/0000000000000000/<TitleID>/00000002/`, onde o jogo procura, e converte o disco de jogar normalmente.
- **Converter direto no disco**, sem ocupar espaço no Mac.
- **Dois jogos de cada vez:** enquanto um vai para o disco externo (ou para o Xbox 360), o próximo já é extraído e convertido no Mac. A parte lenta é gravar no disco externo, então mais jogos ao mesmo tempo não adiantariam.
- **Capa e informações do jogo** pela internet, se você ligar a opção: catálogo da Xbox Live, Xbox Unity e Wikidata.
- **Preparar no Aurora:** grava capas, fundos e descrições no banco do Aurora que está no disco, e faz um backup dele antes. Só funciona para jogos que o Aurora já escaneou no Xbox 360.
- **Cópia conferida:** confere o tamanho de cada arquivo copiado, apaga os arquivos `._` e `.DS_Store` que o macOS espalha (o Xbox 360 não gosta deles) e ejeta o disco no fim, se você quiser.
- **Cancelar com segurança:** se você cancelar ou der erro, apaga o que ficou pela metade.
- **Mandar pela rede, sem disco externo:** em **Mandar para**, escolha **Xbox 360 pela rede** e conecte na aba FTP. Os jogos vão para a pasta dos jogos no console (padrão `/Hdd1/Put_Games_Here`) com a mesma organização do disco: `<pasta dos jogos>/<Nome>/<TitleID>/…`. DLC e Title Updates vão para `Content/<perfil>/<TitleID>/` no mesmo disco do Xbox 360. ISOs são convertidos no Mac antes e, se você quiser, apagados do Mac depois de mandados. Mandando de novo, o envio continua de onde parou. Os jogos aparecem no Aurora depois que ele escanear a pasta de novo; se ela não estiver em *Settings › Content › Scan Paths*, cadastre-a lá (a pasta `Put_Games_Here` dos HDs prontos normalmente já está).

### Biblioteca

Os jogos que já estão no disco externo selecionado, com capa, informações e descrição. Fica em **No disco externo**, na barra lateral (⌘5).

![Aba Biblioteca](docs/biblioteca.png)

- **O disco inteiro:** procura jogos GOD, XBLA, demos e pastas com `default.xex` em todo o disco, até 5 pastas para dentro: a pasta dos jogos, `Content` e as pastas que você criou. O que vem com o exploit (Aurora, Freestyle, BadUpdate) fica de fora, e DLC e Title Updates não entram na lista.
- **Cada jogo** mostra a capa, o formato, o Title ID, o ano, a desenvolvedora, o gênero, o começo da descrição, o tamanho e a pasta onde está. Clicando, abre a ficha com a descrição inteira e as screenshots. Também dá para ver só as capas e filtrar por nome ou Title ID.
- **Disco faltando:** um jogo de mais de um disco sem algum deles aparece com o aviso “Falta o disco 2”.
- **Sempre em dia:** a lista é lida de novo depois de copiar jogos, formatar ou trocar de disco. As capas vêm do mesmo cache da aba Jogos.

### FTP

Com o Xbox 360 ligado e o Aurora (ou Freestyle) aberto, na mesma rede do Mac:

- **Conectar:** procura o Xbox 360 na rede ou recebe o IP que o Aurora mostra quando você aperta **Back** no controle.
- **Login:** usa o usuário e a senha de fábrica (`xboxftp`/`xboxftp` no Aurora, `xbox`/`xbox` no Freestyle) se os que você digitou não servirem.
- **Navegar e organizar:** passa pelos discos do Xbox 360 (`Hdd1`, `Usb0`…), cria pastas, renomeia e apaga.
- **Mandar e baixar:** arquivos e pastas inteiras, inclusive arrastando do Finder.
- **Continuar de onde parou:** ao mandar de novo, os arquivos grandes que já chegaram não são repetidos, e no fim o app confere o tamanho de cada um.
- **Avisar antes:** recusa o que o Xbox 360 não aceitaria, como arquivos de 4 GB ou mais e nomes com mais de 42 letras no HD interno.

![Aba FTP, Arquivos](docs/ftp.png)

No modo **Jogos**, o app mostra os jogos instalados numa pasta do Xbox 360, com capa e informações:

- Os jogos são procurados sozinhos assim que o app conecta no Xbox 360, enquanto você usa o modo Arquivos. O botão **Jogos** mostra quantos achou. **Escanear** procura de novo.
- A pasta padrão é `/Hdd1/Put_Games_Here`. Dá para digitar outra (também do jeito do Xbox 360, `Hdd1:\Jogos`), escolher uma comum no menu **Escolher** ou clicar com o botão direito numa pasta em Arquivos e usar **Ver os jogos desta pasta**.
- Acha jogos GOD, XBLA, demos e pastas com `default.xex`, até 5 pastas para dentro.
- Lê só o começo de cada jogo (nome, Title ID, ícone); nada é baixado.
- A capa e as informações vêm da internet pelo Title ID, como na aba Jogos. Sem internet, aparece o ícone que vem dentro do pacote.
- Clique num jogo para ver a ficha: lançamento, desenvolvedora, formato, Title ID, discos, tamanho e onde está no Xbox 360.
- **Mandar jogos:** o botão **Mandar jogos para o Xbox 360…**, ou arrastar os jogos para a lista, leva tudo para a fila da aba Jogos com o destino **Xbox 360 pela rede**. Quando o envio acaba, a lista procura de novo e os jogos novos aparecem.
- **Jogos de vários discos:** o disco que você manda vai para a mesma pasta onde os outros discos do jogo já estão no Xbox 360. Assim o console troca de disco sozinho.
- **Baixar para o Mac:** clique com o botão direito num jogo (ou abra a ficha) e use **Baixar para o Mac…**. O jogo vem com a mesma organização de pastas, pronto para ir para um disco externo depois.
- **Desinstalar:** no mesmo menu, ou na ficha, **Desinstalar…** apaga o jogo do Xbox 360 depois de perguntar. Saem todos os discos, as pastas `.data` e as pastas que ficarem vazias. A pasta dos jogos fica, e também ficam DLC, Title Updates e saves, que estão em `Content`. Se o jogo continuar na lista do Aurora, escaneie a pasta de novo.

![Aba FTP, Jogos](docs/ftp-jogos.png)

Com o Xbox 360 conectado, o botão **Instalar Bad Avatar HDD…** copia a pasta Bad Avatar HDD, que vem dentro do app, para a raiz do HD do Xbox 360:

- **Escolher o disco:** o padrão é o `Hdd1`, mas dá para escolher outro disco que o Xbox 360 mostre (USB, memory unit). O pacote é feito para o HD interno, então o app avisa se você escolher outro.
- **Pasta dos jogos:** cria a pasta `Put_Games_Here` na raiz do disco, se ela ainda não existir.
- **Conferir antes:** mostra se o pacote não está instalado, está instalado em parte ou está completo, e manda só o que falta ou mudou.
- **Não sobrescrever o que é seu:** os dados do Aurora (pastas `Data` e bancos `.db`) e os perfis em `Content` ficam como estão.
- **Continuar de onde parou:** se a instalação parar no meio, instalar de novo termina o serviço.

O botão **Capas no Aurora…** coloca nos jogos do Aurora o que estiver faltando, direto no Xbox 360, pela rede:

- **O que entra:** capa (a caixa inteira: frente, lombada e verso), fundo, ícone e banner, screenshots (até 20) e descrição, desenvolvedora, publisher e data de lançamento. Dá para desmarcar o que você não quiser e escolher os jogos.
- **De onde vem:** da internet, pelo Title ID: catálogo da Xbox Live e Xbox Unity, como na aba Jogos.
- **Para onde vai:** o app lê a lista de jogos do Aurora que está aberto (o FTP do Aurora mostra a pasta dele como `/Game`). As imagens vão para `/Game/Data/GameData/<TitleID>_<Id>/`, no formato do Aurora.
- **Descrições:** ficam no banco do Aurora (`Content.db`). O app baixa o banco, guarda uma cópia em `~/Library/Application Support/iXbox360/Backups`, preenche só os campos vazios, manda de volta e confere. Se o banco não chegar igual, o original volta para o Xbox 360. Se o Aurora estiver gravando no banco naquela hora, o app não mexe nele.
- **Depois:** reinicie o Aurora para ver as capas e as descrições novas.
- Só aparecem os jogos que o Aurora já escaneou. Um jogo que acabou de chegar entra na lista depois que o Aurora escaneia a pasta dele.

### Idiomas

O app está em português do Brasil, inglês (EUA) e espanhol (Espanha). Por padrão, segue o idioma do macOS e, se o macOS estiver em outro idioma, abre em inglês. Para trocar: **iXbox360 › Ajustes…** (⌘,) › **Idioma** e **Reabrir agora**.

## Baixar

O app pronto fica nos [Releases](https://github.com/Barros42/iXbox360/releases/latest), com o iso2god, o exploit e o Bad Avatar HDD dentro dele:

1. Em **Assets**, baixe o `iXbox360-<versão>.zip` e abra. Sai o **iXbox360.app**.
2. Arraste o app para a pasta **Aplicativos**.
3. Abra o app. Na primeira vez, o macOS não abre e avisa que não consegue verificar o app, porque ele não é assinado com um certificado da Apple. Vá em **Ajustes do Sistema › Privacidade e Segurança**, desça até o fim e clique em **Abrir Mesmo Assim**. Ou, pelo Terminal: `xattr -dr com.apple.quarantine /Applications/iXbox360.app`.

Para compilar você mesmo, veja [Como compilar](#como-compilar).

## Requisitos

- Mac com Apple Silicon (M1 ou mais novo) e **macOS 14 Sonoma** ou mais novo.
- **Ferramentas de linha de comando do Xcode**, para compilar: `xcode-select --install`.

O iso2god, que converte os ISOs, o pacote do exploit e o Bad Avatar HDD já vêm no repositório, na pasta `Dependencias/`.

## Como compilar

1. Baixe este repositório (botão **Code › Download ZIP**, ou `git clone`). As dependências vêm junto, na pasta `Dependencias/`, cada uma numa pasta `<nome>_<versão>`:

   ```
   iXbox360/                      ← este repositório
   ├── Dependencias/
   │   ├── iso2god_1.8.0/
   │   │   └── iso2god            ← o binário do iso2god-rs (obrigatório)
   │   ├── bad_avatar_1.3/        ← o exploit ABadAvatar: vai na raiz do disco externo (opcional)
   │   └── bad_avatar_hdd_1.01/   ← o ABadAvatarHDD: vai na raiz do HD do Xbox 360 (opcional)
   ├── Sources/
   └── build.sh
   ```

   O que é cada uma, de onde vem e a licença estão em [Dependencias/README.md](Dependencias/README.md).

2. Compile:

   ```sh
   ./build.sh
   ```

   O app sai na pasta de cima do repositório (`../iXbox360.app`), com o iso2god, o exploit e o Bad Avatar HDD dentro. As traduções de `Localization/` também entram no app.

Para usar dependências que estão em outro lugar, o `build.sh` aceita estas variáveis:

| Variável | Para que serve | Padrão |
|---|---|---|
| `ISO2GOD_BIN` | O binário do iso2god | `Dependencias/iso2god_<versão>/iso2god` |
| `EXPLOIT_DIR` | A pasta do exploit. Se não existir, o app pede a pasta na aba Exploit | `Dependencias/bad_avatar_<versão>` |
| `BADAVATAR_DIR` | A pasta do Bad Avatar HDD. Se não existir, o app pede a pasta na hora de instalar | `Dependencias/bad_avatar_hdd_<versão>` |

Exemplo:

```sh
ISO2GOD_BIN=~/bin/iso2god EXPLOIT_DIR=~/Downloads/Exploit ./build.sh
```

### Atualizar as dependências

O número no fim do nome da pasta é a versão do pacote. Para atualizar uma dependência, ponha a versão nova numa pasta nova (por exemplo, `iso2god_1.9.0/`). Quando há mais de uma versão, o `build.sh` usa a mais alta.

- **iso2god:** baixe o `iso2god-aarch64-macos` na [página de releases do iso2god-rs](https://github.com/iliazeus/iso2god-rs/releases) e coloque em `Dependencias/iso2god_<versão>/` com o nome `iso2god`. Para ver a versão, use `iso2god --version`:

  ```sh
  mkdir -p Dependencias/iso2god_1.9.0
  mv ~/Downloads/iso2god-aarch64-macos Dependencias/iso2god_1.9.0/iso2god
  chmod +x Dependencias/iso2god_1.9.0/iso2god
  ```

- **Exploit (`bad_avatar_<versão>`)** e **Bad Avatar HDD (`bad_avatar_hdd_<versão>`):** o conteúdo de cada pacote, do jeito que ele vai na raiz do disco.

### Depois de compilar

- **Coloque o app em Aplicativos.** Na Mesa, em Documentos ou em Downloads, o macOS pede permissão até para o app ler o que vem dentro dele. Como o app é assinado só localmente, essa permissão é pedida de novo a cada compilação. Se ela for negada, o app mostra um aviso com um botão para os Ajustes.
- Para formatar, o macOS pode pedir a senha de administrador.
- Na aba FTP, o macOS pergunta se o app pode acessar a rede local. Precisa permitir.

### Publicar uma versão

1. Suba a versão no `Info.plist` (`CFBundleShortVersionString` e `CFBundleVersion`) e escreva a entrada dela no `CHANGELOG.md`: ela vira o texto do release.
2. Faça o commit e mande para o GitHub.
3. Mande a tag da versão:

   ```sh
   git tag v2.8.0
   git push origin v2.8.0
   ```

   O workflow **Release** (`.github/workflows/release.yml`) roda os testes num Mac do GitHub, compila o app com o `release.sh` e publica o release com o `iXbox360-<versão>.zip` e as notas. Acompanhe na aba **Actions**.

Sem o GitHub Actions, `./release.sh` monta o `.zip` e as notas em `build/release/`, e `./release.sh --publicar` também cria o release. Para isso, o [gh](https://cli.github.com) precisa estar logado numa conta com permissão no repositório.

## Como usar

O passo a passo abaixo também está dentro do app: botão **Manual**, embaixo na barra lateral, ou **Ajuda › Manual do iXbox360** (⌘?).

### Manual: do disco externo ao Bad Avatar HDD

No fim, o Xbox 360 abre o Aurora direto do HD, sem disco externo. Siga na ordem:

1. **Formatar o disco externo.** Ligue o disco externo no Mac. Na aba **Preparar disco**, escolha o disco e clique em **Apagar e formatar…**. Ele fica em FAT32, o formato que o Xbox 360 lê. Tudo o que está no disco é apagado.
2. **Instalar o exploit.** Na aba **Exploit**, clique em **Instalar exploit**. Se você marcou **Instalar o exploit** ao formatar, isso já foi feito. No fim, ejete o disco.
3. **Ligar o Xbox 360, abrir o Aurora e ativar o FTP.** Ligue o disco externo no Xbox 360 e ligue o console. O exploit roda e abre o Aurora; se ele pedir algum passo, siga as instruções dele. No Aurora, confira se o servidor FTP está ligado e aperte **Back** no controle para ver o IP do Xbox 360. Com o Mac na mesma rede, conecte na aba **FTP**.
4. **Instalar o Bad Avatar HDD.** Na aba **FTP**, clique em **Instalar Bad Avatar HDD…**, deixe o disco **Hdd1** e clique em **Instalar**. O app copia o Bad Avatar HDD para a raiz do HD do Xbox 360 e cria a pasta `Put_Games_Here`, onde vão os jogos.
5. **Tirar o disco externo.** Quando a instalação terminar, tire o disco externo do Xbox 360. Daqui para frente, o exploit roda do HD.
6. **Reiniciar o Xbox 360.** Desligue o Xbox 360 e ligue de novo, sem o disco externo.
7. **Testar.** O Bad Avatar HDD roda sozinho e abre o Aurora. Se abriu, está pronto. Se não abriu, ligue o disco externo de novo, rode o exploit e abra **Instalar Bad Avatar HDD…** na aba **FTP**: a janela mostra se falta alguma coisa.

Depois, os jogos:

- No Aurora, cadastre a pasta dos jogos: em **Settings › Content › Scan Paths**, adicione `Hdd1:\Put_Games_Here`.
- Mande os jogos pela aba **Jogos**, com **Mandar para: Xbox 360 pela rede**. Eles vão para `/Hdd1/Put_Games_Here`.
- Na aba **FTP**, no modo **Jogos**, veja os jogos instalados, baixe para o Mac ou desinstale.

**Jogos no disco externo.** Se você puser os jogos no disco externo (aba **Jogos**, **Mandar para: Disco externo**), o Aurora do HD não acha eles sozinho. Faça **uma** destas duas coisas:

1. **Passar os jogos para o HD interno:** copie as pastas de dentro de `Games`, no disco externo, para `Hdd1:\Put_Games_Here`, pelo gerenciador de arquivos do Aurora. Da próxima vez, mandar pela rede já põe os jogos direto no HD.
2. **Ou apontar o Aurora para o disco externo:** em **Settings › Content › Scan Paths**, adicione `Usb0:\Games`. Aí o disco externo tem que ficar ligado no Xbox 360 para jogar.

### Jogar pelo disco externo

Para deixar os jogos no disco externo, sem instalar nada no HD do Xbox 360 (se você já instalou o Bad Avatar HDD, veja **Jogos no disco externo**, acima):

1. Faça os passos 1 e 2 do manual.
2. **Jogos:** arraste os jogos para a janela e clique em **Converter** (ou **Copiar para o disco**, quando não há ISO na lista).
3. Ejete o disco, ligue no Xbox 360 e rode o exploit seguindo as instruções dele. Na primeira vez, o Aurora cadastra a pasta `Games` sozinho e reinicia uma vez; depois disso, os jogos aparecem quando ele termina de escanear.

Como o disco fica no fim:

```
XBOX360/                       ← FAT32, MBR
├── (arquivos do exploit: launch.ini, BadUpdatePayload/, _Tools/Aurora/…)
├── Games/
│   ├── Halo 3/
│   │   └── 4D5307E6/00007000/      ← os dois discos, lado a lado
│   └── Castle Crashers/
│       └── 58410A0E/000D0000/
└── Content/
    └── 0000000000000000/
        └── 4D530910/
            ├── 00000002/          ← DLC
            └── 000B0000/          ← Title Update
```

## Testes

Os testes rodam sem o Xcode. Com `-` no lugar do ISO, eles criam um ISO mínimo sozinhos:

```sh
swiftc -swift-version 5 Sources/Core.swift Sources/Metadata.swift Sources/Language.swift Sources/Aurora.swift Sources/AuroraFTP.swift \
  Sources/AuroraScript.swift Sources/Content.swift Sources/Exploit.swift Sources/DiskPrep.swift Sources/FTP.swift Sources/FTPLibrary.swift \
  Sources/FTPInstall.swift Sources/InstallDisc.swift Sources/DiskLibrary.swift Tests/*.swift -o /tmp/ixbox360-testes
/tmp/ixbox360-testes "$PWD/Dependencias/iso2god_1.8.0/iso2god" - "$(mktemp -d)" --sem-internet
```

- A pasta temporária tem que ser nova e vazia.
- Os testes formatam uma imagem de disco de verdade, criada só para isso (nenhum disco seu é tocado). Use `--sem-imagem-de-disco` para pular essa parte.
- Os testes de FTP sobem um servidor FTP local em Python (`Tests/ftp_server.py`) que imita o do Aurora. Use `--sem-ftp` para pular.
- Sem `--sem-internet`, os testes também buscam capas na internet.

## Código

| Arquivo | O que tem |
|---|---|
| `Sources/App.swift`, `AppModel*.swift` | Estado do app e o que cada botão faz |
| `Sources/Views.swift`, `DiskViews.swift`, `LibraryViews.swift`, `FTPViews.swift`, `BadAvatarViews.swift` | Telas (SwiftUI) |
| `Sources/ManualView.swift` | O manual (o passo a passo deste README, dentro do app) |
| `Sources/Language.swift`, `SettingsView.swift` | Idioma do app e a janela de Ajustes (⌘,) |
| `Localization/` | Traduções: `en.json` e `es.json` (texto em português → tradução) e `InfoPlist.json` (pedidos de permissão) |
| `Sources/AuroraScript.swift` | O script Lua que cadastra a pasta dos jogos no Aurora |
| `Sources/Core.swift` | iso2god, cópia conferida, compactados, leitura de ISO e XEX |
| `Sources/DiskPrep.swift` | Listar e formatar discos (`diskutil`) |
| `Sources/Exploit.swift` | Pacote do exploit: o que falta, o que mudou, o que não pode ser sobrescrito |
| `Sources/Content.swift` | Pacotes do Xbox 360 (GOD, XBLA, DLC, TU) e busca de jogos em pastas |
| `Sources/Aurora.swift` | Capas e banco de dados do Aurora |
| `Sources/AuroraFTP.swift` | Capas e descrições no Aurora do Xbox 360, pela rede |
| `Sources/Metadata.swift` | Capa e informações pela internet |
| `Sources/FTP.swift` | Cliente FTP e busca do Xbox 360 na rede |
| `Sources/DiskLibrary.swift` | Busca dos jogos que já estão no disco externo (aba Biblioteca) |
| `Sources/FTPLibrary.swift` | Busca dos jogos instalados no Xbox 360 pelo FTP e caminhos para mandar jogos |
| `Sources/FTPInstall.swift` | Instalação de um pacote (o Bad Avatar HDD) na raiz de um disco do Xbox 360 pelo FTP |
| `Tests/` | Testes e o servidor FTP de mentira |
| `CHANGELOG.md` | O que mudou em cada versão (a versão fica no `Info.plist`) |
| `Dependencias/` | iso2god, exploit e Bad Avatar HDD, que o `build.sh` põe dentro do app ([o que é cada um](Dependencias/README.md)) |
| `release.sh` | Monta o `.zip` e as notas de uma versão e publica o release (`./release.sh --publicar`) |
| `.github/workflows/release.yml` | Publica o release quando chega uma tag `v<versão>` |
| `screenshots.sh`, `make_screenshots.swift` | As capturas de tela de `docs/`, tiradas do app de verdade com discos, jogos e Xbox 360 de mentira (`./screenshots.sh`) |
| `build.sh`, `make_icon.swift`, `make_strings.swift`, `Info.plist` | Montagem do `.app` (o `make_strings` gera os `.lproj`) |

O projeto não usa Xcode nem pacotes externos: só o `swiftc` e o que já vem no macOS.

## Agradecimentos

Obrigado a quem fez os projetos de que o iXbox360 depende:

- **[iso2god-rs](https://github.com/iliazeus/iso2god-rs)**, de iliazeus (licença MIT): converte os ISOs para Games on Demand. O app leva o iso2god dentro dele.
- **[ABadAvatar](https://github.com/shutterbug2000/ABadAvatar)**, de shutterbug2000: o exploit em que se baseia o Bad Avatar HDD que a aba FTP instala.
- **[ABadAvatarHDD](https://github.com/rain2591/badavatarHDD-rain2591)**, de rain2591: o Bad Avatar HDD que a aba FTP instala no HD do Xbox 360.
- **[BadUpdate](https://github.com/grimdoomer/Xbox360BadUpdate)**, de Grimdoomer, e **[XeUnshackle](https://github.com/Byrom90/XeUnshackle)**, de Byrom90: a base do exploit.
- **[Aurora](https://phoenix.xboxunity.net/)**, da equipe Phoenix, o **Freestyle** e o **Dash Launch**, que vêm nos pacotes do exploit.

## Créditos

- [AuroraAssetEditor](https://github.com/XboxUnity/AuroraAssetEditor): referência do formato das capas do Aurora.
- [ConsoleMods Wiki](https://consolemods.org/wiki/Xbox_360:Aurora): informações sobre o FTP do Aurora e do Freestyle.
- Capas e informações: catálogo da Xbox Live, Xbox Unity e Wikidata.

## Aviso

Este projeto não tem ligação com a Microsoft nem com as equipes do Aurora, do Freestyle, do BadUpdate ou do XeUnshackle. Xbox e Xbox 360 são marcas da Microsoft. O repositório não inclui jogos: use com jogos que você tem. Os programas em `Dependencias/` são de seus autores e seguem os termos deles. Formatar apaga tudo o que está no disco. Use por sua conta e risco; o software vem sem garantia.
