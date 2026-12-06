# Versões

O número da versão aparece ao lado do nome do app, na primeira linha do log e em **iXbox360 › Sobre o iXbox360**.

- O primeiro número muda quando o app muda de cara.
- O do meio muda quando entra coisa nova.
- O último muda quando só há correções.

## 2.9.0 — 6 de dezembro de 2026

**Novidades**

- **Biblioteca:** uma aba nova, em **No disco externo** na barra lateral (⌘5), mostra os jogos que já estão no disco externo selecionado, com capa, informações e descrição.
  - Cada jogo aparece com a capa, o formato (GOD, XBLA, extraído), o Title ID, o ano, a desenvolvedora, o gênero, o começo da descrição, o tamanho e a pasta onde está. Clicando, abre a ficha com a descrição inteira e as screenshots.
  - Também dá para ver só as capas e filtrar por nome ou Title ID.
  - O app procura no disco inteiro, até 5 pastas para dentro: a pasta dos jogos, `Content` e as pastas que você criou. O que vem com o exploit (Aurora, Freestyle, BadUpdate) fica de fora, e DLC e Title Updates não entram na lista.
  - Um jogo de mais de um disco sem algum deles aparece com o aviso “Falta o disco 2”.
  - A lista é lida de novo depois de copiar jogos, formatar ou trocar de disco. As capas e as informações vêm do mesmo cache da aba Jogos, então os jogos que já passaram pela fila aparecem na hora.
  - Jogos arrastados para a Biblioteca vão para a fila da aba Jogos.
- Os atalhos ⌘1 a ⌘4 continuam os mesmos; a Biblioteca é o ⌘5.

**Por dentro**

- A Biblioteca usa a mesma busca da aba FTP › Jogos, lendo as pastas do disco (`Sources/DiskLibrary.swift`), com testes novos em `Tests/DiskLibraryTests.swift`. O comando dos testes ganhou o `Sources/DiskLibrary.swift`.

## 2.8.0 — 6 de dezembro de 2026

**Novidades**

- **Capas no Aurora pela rede:** na aba **FTP**, com o Xbox 360 conectado, o botão **Capas no Aurora…** completa os jogos que estão sem capa no Aurora, direto no console, sem tirar o disco.
  - A janela mostra os jogos da lista do Aurora e o que cada um já tem: capa, fundo, ícone e banner, screenshots e descrição. Dá para escolher o que colocar e desmarcar jogos.
  - As imagens vêm da internet pelo Title ID (catálogo da Xbox Live e Xbox Unity) e vão para a pasta do Aurora no Xbox 360, no formato dele. A capa é a caixa inteira (frente, lombada e verso).
  - Também entram a descrição, a desenvolvedora, a publisher e a data de lançamento, só onde estão vazias. Antes de mexer no banco do Aurora, o app guarda uma cópia dele no Mac (em `~/Library/Application Support/iXbox360/Backups`). Depois de mandar, confere o banco; se não chegou igual, põe o original de volta.
  - O progresso aparece embaixo da janela, como nos envios, e dá para cancelar.
  - No fim, reinicie o Aurora para ver as capas e as descrições novas.
- **Mais screenshots:** cada jogo recebe até 20 screenshots (antes eram 8), também no **Preparar no Aurora** do disco externo.
- **App pronto para baixar:** cada versão sai nos [Releases do GitHub](https://github.com/Barros42/iXbox360/releases/latest) como `iXbox360-<versão>.zip`, com o iso2god, o exploit e o Bad Avatar HDD dentro. Como abrir o app na primeira vez está nas notas da versão e no README.
  - O macOS marca tudo o que vem da internet, e com essa marca ele seguraria o iso2god que vem dentro do app. Ao abrir, o app tira a marca do próprio iso2god.

**Mudanças**

- Com a janela estreita, o botão **Desconectar** da aba FTP mostra só o ícone, para os outros botões caberem inteiros.
- O iso2god, o exploit e o Bad Avatar HDD agora vêm no repositório, em `Dependencias/`: é só clonar e rodar o `./build.sh`. A origem e a licença de cada um estão em `Dependencias/README.md`.
- O projeto tem um site: [barros42.github.io/iXbox360](https://barros42.github.io/iXbox360/).
- O `release.sh` monta o `.zip` e as notas de uma versão. Com uma tag `v<versão>`, o workflow **Release** do GitHub Actions roda os testes, compila o app e publica o release sozinho.
- As capturas de tela do README e do site são tiradas pelo `screenshots.sh`, com o app de verdade.

## 2.7.0 — 5 de dezembro de 2026

**Novidades**

- **Menu na lateral:** as abas saíram do alto da janela e foram para uma barra lateral à esquerda.
  - Os três passos (**Preparar disco**, **Exploit**, **Jogos**) ficam juntos, numerados, com ✓ quando estão prontos. O **FTP** fica embaixo, em **Pela rede**.
  - A contagem de jogos na fila, o ponto verde do FTP conectado e o indicador de tarefa rodando continuam aparecendo ao lado de cada aba.
  - Os atalhos ⌘1 a ⌘4 continuam os mesmos.
  - Embaixo da barra ficam o **Manual** e os **Ajustes** (onde se escolhe o idioma).
- No alto do conteúdo aparecem o nome da aba aberta, uma linha dizendo o que ela faz e, à direita, o disco externo.
- A janela ficou um pouco mais larga para caber a barra lateral.

**Mudanças**

- Espanhol: "El ISO se extrae…" (estava "La ISO").
- O README agora também existe em inglês (`README.en.md`) e em espanhol (`README.es.md`).

## 2.6.0 — 5 de dezembro de 2026

**Novidades**

- **Fila mais rápida:** enquanto um jogo é copiado para o disco externo (ou mandado para o Xbox 360), o próximo já é extraído e convertido no Mac. Com vários jogos na fila, o tempo total fica perto do tempo de gravar tudo no disco externo, que é a parte lenta.
  - Com **Converter direto no disco**, o próximo compactado (.zip, .7z, .rar) é extraído enquanto o atual é convertido no disco.
  - São dois jogos de cada vez, um em cada etapa. Mais que isso só disputaria o mesmo disco externo e deixaria a gravação mais lenta.
  - Os discos de um mesmo jogo continuam indo um depois do outro.
  - A linha de baixo da janela mostra os dois jogos e o que cada um está fazendo.

## 2.5.1 — 5 de dezembro de 2026

**Correções**

- **Discos de instalação (GTA V disco 1):** antes davam o erro “no executable found in this image”. Agora o app reconhece o disco de instalação e não o converte para GOD.
  - Os dados do disco são pacotes que o console instala no HD. O app copia esses pacotes direto do ISO para `Content/0000000000000000/<TitleID>/00000002/` no disco externo, que é onde o jogo procura. Pela rede, vão para a mesma pasta no Xbox 360.
  - O disco de jogar (GTA V disco 2) continua sendo convertido para GOD, como antes.
  - Na fila, o disco aparece com a nota “Disco de instalação”. Quando ele vem num compactado, o app só sabe que é de instalação depois de extrair o ISO.
- Discos com um arquivo vazio na raiz agora são lidos: Title ID, nome e “disco N de M”. O iso2god parava de ler a raiz nesse arquivo e não achava o jogo.
- O erro “no executable found” do iso2god agora aparece em português.

## 2.5.0 — 5 de dezembro de 2026

**Novidades**

- **Idiomas:** o app agora está em português do Brasil, inglês (EUA) e espanhol (Espanha).
  - Por padrão, segue o idioma do macOS. Para escolher outro: **iXbox360 › Ajustes…** (⌘,) › **Idioma**, depois **Reabrir agora**.
  - Com o macOS em um idioma que não seja um desses três, o app abre em inglês.
  - Nome, descrição, gêneros e data dos jogos vêm do catálogo da Xbox Live no idioma do app. Quando o idioma muda, essas informações são buscadas de novo.
  - Os pedidos de permissão do macOS (rede local, disco externo, pastas) também foram traduzidos.

**Mudanças**

- Algumas mensagens tinham erro de concordância, como "faltam 1 arquivo" e "1 avaliações". Agora dizem "falta 1 arquivo", "1 avaliação" e "Aurora: o jogo já tem tudo".

**Por dentro**

- Os textos em português continuam no código e servem de chave para as traduções.
- O `build.sh` extrai esses textos com `swiftc -emit-localized-strings`. Depois, o `make_strings.swift` monta as pastas `pt-BR.lproj`, `en.lproj` e `es.lproj` a partir de `Localization/en.json`, `es.json` e `InfoPlist.json`.
- O build avisa quando um texto está sem tradução e para quando um `%@` ou `%lld` da tradução não bate com o original.
- O comando dos testes ganhou o `Sources/Language.swift`.

## 2.4.1 — 4 de dezembro de 2026

**Mudanças**

- O manual e o README explicam o que fazer com jogos que foram pelo disco externo, quando o Aurora roda do HD. Há duas opções: passar os jogos para o HD interno (`Hdd1:\Put_Games_Here`) ou apontar o Aurora para o disco externo (`Usb0:\Games`, em *Scan Paths*).

## 2.4.0 — 4 de dezembro de 2026

**Novidades**

- **Manual dentro do app:** botão **Manual** no alto da janela ou **Ajuda › Manual do iXbox360** (⌘?). O passo a passo vai de formatar o disco externo até o Xbox 360 abrir o Aurora direto do HD. Os passos que o app consegue conferir ganham ✓, e cada passo tem um botão que leva à aba certa. O README tem o mesmo passo a passo.
- **Pasta dos jogos:** instalar o Bad Avatar HDD também cria a pasta `Put_Games_Here` na raiz do disco, se ela ainda não existir.

## 2.3.0 — 4 de dezembro de 2026

**Novidades**

- **Instalar Bad Avatar HDD:** com o Xbox 360 conectado na aba FTP, o botão **Instalar Bad Avatar HDD…** copia a pasta Bad Avatar HDD (que vem dentro do app) para a raiz do HD do Xbox 360.
  - O disco padrão é o `Hdd1`, mas dá para escolher outro. O app avisa que o pacote é feito para o HD interno.
  - Antes de mandar, o app confere o que já está lá e manda só o que falta ou mudou.
  - Os dados do Aurora e os perfis não são sobrescritos.

**Correções**

- Mandar pela rede para uma pasta que já existe no Xbox 360 com outras maiúsculas (`aurora` em vez de `Aurora`) dava erro. Agora usa a pasta que já está lá.

**Mudanças**

- O iso2god, o exploit e o Bad Avatar HDD ficam em `Dependencias/`, dentro da pasta do projeto, e o `build.sh` busca tudo lá.
- O README agradece ao iso2god-rs e ao ABadAvatar.

## 2.2.0 — 4 de dezembro de 2026

**Novidades**

- **Desinstalar jogos do Xbox 360:** na aba FTP › Jogos, clique com o botão direito num jogo (ou abra a ficha) e use **Desinstalar…**. O app pergunta antes. Depois apaga o jogo (todos os discos, com as pastas `.data`) e as pastas que ficaram vazias, sem apagar a pasta dos jogos. DLC, Title Updates e saves ficam.
- Se a desinstalação for interrompida, desinstalar de novo termina o serviço, pulando o que já tinha saído.

## 2.1.0 — 4 de dezembro de 2026

**Novidades**

- **Mandar jogos pela rede:** na aba Jogos, **Mandar para: Xbox 360 pela rede** manda a fila pelo FTP, sem disco externo. Os ISOs são convertidos no Mac antes. Tudo vai para a pasta dos jogos no console com a mesma organização do disco, e DLC e Title Updates vão para `Content`.
- **FTP › Jogos:** mostra os jogos instalados numa pasta do Xbox 360 (padrão `/Hdd1/Put_Games_Here`), com capa, ficha e tamanho.
- **Mandar pela biblioteca:** o botão **Mandar jogos para o Xbox 360…**, ou arrastar os jogos para a lista, leva tudo para a fila com o destino Xbox 360.
- **Baixar para o Mac:** traz um jogo do Xbox 360 com a mesma organização de pastas.
- **Jogos de vários discos:** o disco mandado vai para a pasta onde os outros discos já estão no Xbox 360. O aviso de disco que falta também olha o que já está lá.
- **Aurora:** cadastra sozinho a pasta `Games` do disco externo nos caminhos de busca, com um script que roda na primeira vez que o Aurora abre.
- O botão de pasta de um jogo mandado pela rede abre a pasta dele na aba FTP.

**Mudanças**

- O app diz "Xbox 360" em todo lugar, e o nome padrão do disco formatado passou a ser `XBOX360`.
- A versão aparece no app e no log.

## 2.0.0 — 4 de dezembro de 2026

O ISO2GOD virou o **iXbox360**, com quatro abas:

- **Preparar disco:** formata o disco externo em FAT32 (MBR).
- **Exploit:** instala ou completa o pacote do exploit sem apagar o que é seu.
- **Jogos:** recebe ISO, `.zip`/`.7z`/`.rar`, GOD, XBLA, DLC, Title Update e pastas com `default.xex`, e põe cada coisa no lugar certo.
- **FTP:** navega no Xbox 360 pela rede, manda e baixa arquivos.

## 1.x — 3 e 4 de dezembro de 2026

O **ISO2GOD** era um conversor de ISO para Games on Demand (iso2god) com interface. Tinha fila, tempo restante, cópia conferida para o disco externo, capas e informações pela internet, preparação no Aurora e ISOs dentro de arquivos compactados.
