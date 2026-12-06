# iXbox360

[Português](README.md) · [English](README.en.md) · **Español**

App para Mac que prepara un disco externo para la Xbox 360 desbloqueada. Formatea el disco en FAT32, instala el exploit y coloca cada juego en su sitio. El ISO es solo uno de los formatos admitidos. Con la Xbox 360 encendida, también envía juegos y archivos por la red, a través del FTP de Aurora, muestra los juegos que ya están instalados y completa las carátulas y descripciones que faltan en Aurora.

![Pestaña Juegos: cada elemento muestra adónde ha ido en el disco](docs/jogos.png)

## Qué hace

La app tiene cinco pestañas, en la barra lateral de la izquierda. Las tres primeras son los pasos para preparar el disco, en ese orden. La cuarta, **Biblioteca**, muestra los juegos que ya están en el disco. La quinta, **FTP**, funciona con la Xbox 360 encendida.

### 1. Preparar disco

- Muestra los discos externos conectados e indica si cada uno ya está listo para la Xbox 360.
- Formatea en **FAT32 con tabla de particiones MBR**, el único formato que lee la Xbox 360. MBR admite hasta 2 TB.
- Antes de borrar, vuelve a comprobar que es el mismo disco que has elegido (nombre y tamaño), para no formatear el disco equivocado si cambias los discos de sitio.
- Avisa cuando el disco tiene FAT32 con tabla GPT: el Mac lo acepta, pero la Xbox 360 no lo lee.
- Después de formatear, puede crear la carpeta `Games` e instalar el exploit en el mismo paso.

![Pestaña Preparar disco](docs/preparar-disco.png)

### 2. Exploit

- Copia el paquete del exploit a la raíz del disco. La app reconoce BadUpdate, XeUnshackle, Aurora, Freestyle y Dash Launch.
- Solo copia lo que falta o ha cambiado. Si la copia se interrumpe, **Completar instalación** continúa donde se quedó.
- Nunca sobrescribe lo que es tuyo: la lista de juegos y la configuración de Aurora (`Data/`, archivos `.db`) y los perfiles de `Content/`.
- **Añade la carpeta de juegos a Aurora** automáticamente. Aurora vincula cada ruta de búsqueda a un número del disco que solo calcula la Xbox 360, así que la app deja un script Lua en `Aurora/User/Scripts/Content/Filters/iXbox360.lua`. La primera vez que se abre Aurora, el script añade la carpeta `Games` en *Settings › Content › Scan Paths* y reinicia Aurora una vez. Se puede desactivar en las opciones de la pestaña Juegos ("Añadir la carpeta de juegos a Aurora"); si está desactivado, el script se quita del disco.
- El paquete puede venir integrado en la app (consulta [Cómo compilar](#cómo-compilar)) o puedes elegir cualquier carpeta con **Usar otra carpeta…**.

![Pestaña Exploit](docs/exploit.png)

### 3. Juegos

Arrastra a la ventana lo que quieras enviar al disco. La app averigua por sí sola qué es cada cosa:

| Lo que arrastras | Lo que hace la app | Dónde queda en el disco |
|---|---|---|
| ISO de Xbox 360 | Lo convierte a Games on Demand con [iso2god-rs](https://github.com/iliazeus/iso2god-rs) | `Games/<Nombre>/<TitleID>/00007000/` |
| ISO de disco de instalación (GTA V disco 1) | No lo convierte: copia los paquetes que hay dentro del ISO | `Content/<perfil>/<TitleID>/00000002/` |
| `.zip`, `.7z`, `.rar`, `.tar.*` | Lo abre con el `tar` del propio macOS, sin instalar nada, y procesa lo que haya dentro | depende del contenido |
| Paquete GOD, XBLA, demo o indie | Lo copia | `Games/<Nombre>/<TitleID>/<tipo>/` |
| DLC, Title Update, partida guardada, tema | Lo copia | `Content/<perfil>/<TitleID>/<tipo>/` |
| Carpeta de juego extraído (con `default.xex`) | La copia | `Games/<Nombre>/` |
| Cualquier carpeta | Busca juegos dentro de ella | — |

Y además:

- **Juegos de varios discos:** junta todos los discos del juego en la misma carpeta, que es como la Xbox 360 cambia de disco, y avisa si falta alguno.
- **Discos de instalación:** algunos juegos traen un disco solo de datos para instalar en el disco duro, como el disco 1 de GTA V. Ese disco no se convierte a GOD. La app copia los paquetes que contiene directamente del ISO a `Content/0000000000000000/<TitleID>/00000002/`, donde el juego los busca, y convierte el disco de juego de la forma habitual.
- **Convertir directamente en el disco**, sin ocupar espacio en el Mac.
- **Dos juegos a la vez:** mientras uno va al disco externo (o a la Xbox 360), el siguiente ya se extrae y se convierte en el Mac. La parte lenta es escribir en el disco externo, así que más juegos a la vez no servirían de nada.
- **Carátula e información del juego** desde internet, si activas la opción: catálogo de Xbox Live, Xbox Unity y Wikidata.
- **Preparar en Aurora:** guarda carátulas, fondos y descripciones en la base de datos de Aurora que hay en el disco, y antes hace una copia de seguridad. Solo funciona con juegos que Aurora ya ha escaneado en la Xbox 360.
- **Copia verificada:** comprueba el tamaño de cada archivo copiado, borra los archivos `._` y `.DS_Store` que macOS va dejando (a la Xbox 360 no le gustan) y expulsa el disco al final, si quieres.
- **Cancelar con seguridad:** si cancelas o hay un error, borra lo que se ha quedado a medias.
- **Enviar por la red, sin disco externo:** en **Enviar a**, elige **Xbox 360 por la red** y conéctate en la pestaña FTP. Los juegos van a la carpeta de juegos de la consola (por defecto `/Hdd1/Put_Games_Here`) con la misma organización que en el disco: `<carpeta de juegos>/<Nombre>/<TitleID>/…`. Los DLC y Title Updates van a `Content/<perfil>/<TitleID>/` en la misma unidad de la Xbox 360. Los ISO se convierten antes en el Mac y, si quieres, se borran del Mac después de enviarlos. Si vuelves a enviar, el envío continúa donde se quedó. Los juegos aparecen en Aurora cuando vuelve a escanear la carpeta; si no está en *Settings › Content › Scan Paths*, añádela allí (en los discos duros ya preparados, la carpeta `Put_Games_Here` normalmente ya está añadida).

### Biblioteca

Los juegos que ya están en el disco externo seleccionado, con carátula, información y descripción. Está en **En el disco externo**, en la barra lateral (⌘5).

![Pestaña Biblioteca](docs/biblioteca.png)

- **Todo el disco:** busca juegos GOD, XBLA, demos y carpetas con `default.xex` en todo el disco, hasta 5 carpetas de profundidad: la carpeta de juegos, `Content` y las carpetas que hayas creado. Lo que viene con el exploit (Aurora, Freestyle, BadUpdate) queda fuera, y los DLC y Title Updates no entran en la lista.
- **Cada juego** muestra la carátula, el formato, el Title ID, el año, la desarrolladora, el género, el principio de la descripción, el tamaño y la carpeta donde está. Al hacer clic, se abre la ficha con la descripción completa y las capturas. También se pueden ver solo las carátulas y filtrar por nombre o Title ID.
- **Discos que faltan:** un juego de varios discos al que le falta alguno aparece con el aviso “Falta el disco 2”.
- **Siempre al día:** la lista se vuelve a leer después de copiar juegos, formatear o cambiar de disco. Las carátulas salen de la misma caché que la pestaña Juegos.

### FTP

Con la Xbox 360 encendida y Aurora (o Freestyle) abierto, en la misma red que el Mac:

- **Conectar:** busca la Xbox 360 en la red o acepta la IP que muestra Aurora cuando pulsas **Back** en el mando.
- **Inicio de sesión:** usa el usuario y la contraseña de fábrica (`xboxftp`/`xboxftp` en Aurora, `xbox`/`xbox` en Freestyle) si los que has escrito no funcionan.
- **Navegar y organizar:** recorre las unidades de la Xbox 360 (`Hdd1`, `Usb0`…), crea carpetas, renombra y borra.
- **Enviar y descargar:** archivos y carpetas enteras, también arrastrando desde el Finder.
- **Continuar donde se quedó:** al volver a enviar, los archivos grandes que ya habían llegado no se repiten, y al final la app comprueba el tamaño de cada uno.
- **Avisar antes:** rechaza lo que la Xbox 360 no aceptaría, como archivos de 4 GB o más y nombres de más de 42 caracteres en el disco duro interno.

![Pestaña FTP, Archivos](docs/ftp.png)

En el modo **Juegos**, la app muestra los juegos instalados en una carpeta de la Xbox 360, con carátula e información:

- Los juegos se buscan automáticamente en cuanto la app se conecta a la Xbox 360, mientras usas el modo Archivos. El botón **Juegos** muestra cuántos ha encontrado. **Escanear** vuelve a buscar.
- La carpeta por defecto es `/Hdd1/Put_Games_Here`. Puedes escribir otra (también con el formato de la Xbox 360, `Hdd1:\Juegos`), elegir una habitual en el menú **Elegir** o hacer clic con el botón derecho en una carpeta en Archivos y usar **Ver los juegos de esta carpeta**.
- Encuentra juegos GOD, XBLA, demos y carpetas con `default.xex`, hasta 5 carpetas de profundidad.
- Solo lee el principio de cada juego (nombre, Title ID, icono); no se descarga nada.
- La carátula y la información vienen de internet a partir del Title ID, como en la pestaña Juegos. Sin internet, aparece el icono que viene dentro del paquete.
- Haz clic en un juego para ver su ficha: lanzamiento, desarrolladora, formato, Title ID, discos, tamaño y dónde está en la Xbox 360.
- **Enviar juegos:** el botón **Enviar juegos a la Xbox 360…**, o arrastrar los juegos a la lista, lo lleva todo a la cola de la pestaña Juegos con el destino **Xbox 360 por la red**. Cuando termina el envío, la lista vuelve a buscar y aparecen los juegos nuevos.
- **Juegos de varios discos:** el disco que envías va a la misma carpeta donde ya están los otros discos del juego en la Xbox 360. Así la consola cambia de disco sola.
- **Descargar al Mac:** haz clic con el botón derecho en un juego (o abre su ficha) y usa **Descargar al Mac…**. El juego llega con la misma organización de carpetas, listo para pasarlo después a un disco externo.
- **Desinstalar:** en el mismo menú, o en la ficha, **Desinstalar…** borra el juego de la Xbox 360 después de pedir confirmación. Se eliminan todos los discos, las carpetas `.data` y las carpetas que se queden vacías. La carpeta de juegos se mantiene, igual que los DLC, Title Updates y partidas guardadas, que están en `Content`. Si el juego sigue en la lista de Aurora, vuelve a escanear la carpeta.

![Pestaña FTP, Juegos](docs/ftp-jogos.png)

Con la Xbox 360 conectada, el botón **Instalar Bad Avatar HDD…** copia la carpeta Bad Avatar HDD, que viene dentro de la app, a la raíz del disco duro de la Xbox 360:

- **Elegir la unidad:** por defecto es `Hdd1`, pero puedes elegir otra unidad que muestre la Xbox 360 (USB, unidad de memoria). El paquete está hecho para el disco duro interno, así que la app avisa si eliges otra.
- **Carpeta de juegos:** crea la carpeta `Put_Games_Here` en la raíz de la unidad, si todavía no existe.
- **Comprobar antes:** muestra si el paquete no está instalado, está instalado en parte o está completo, y envía solo lo que falta o ha cambiado.
- **No sobrescribir lo que es tuyo:** los datos de Aurora (carpetas `Data` y bases de datos `.db`) y los perfiles de `Content` se quedan como están.
- **Continuar donde se quedó:** si la instalación se detiene a medias, al volver a instalar se termina el trabajo.

El botón **Carátulas en Aurora…** añade a los juegos de Aurora lo que les falte, directamente en la Xbox 360, por la red:

- **Qué se añade:** carátula (la caja entera: portada, lomo y contraportada), fondo, icono y banner, capturas (hasta 20) y descripción, desarrolladora, distribuidora y fecha de lanzamiento. Puedes desmarcar lo que no quieras y elegir los juegos.
- **De dónde viene:** de internet, por el Title ID: el catálogo de Xbox Live y Xbox Unity, como en la pestaña Juegos.
- **Adónde va:** la app lee la lista de juegos de Aurora abierto (el FTP de Aurora muestra su propia carpeta como `/Game`). Las imágenes van a `/Game/Data/GameData/<TitleID>_<Id>/`, en el formato de Aurora.
- **Descripciones:** están en la base de datos de Aurora (`Content.db`). La app descarga la base de datos, guarda una copia en `~/Library/Application Support/iXbox360/Backups`, rellena solo los campos vacíos, la vuelve a enviar y la comprueba. Si la base de datos no llega idéntica, el original vuelve a la Xbox 360. Si Aurora está escribiendo en la base de datos en ese momento, la app no la toca.
- **Después:** reinicia Aurora para ver las carátulas y descripciones nuevas.
- Solo aparecen los juegos que Aurora ya ha escaneado. Un juego que acaba de llegar entra en la lista cuando Aurora escanea su carpeta.

### Idiomas

La app está en portugués de Brasil, inglés (EE. UU.) y español (España). Por defecto, sigue el idioma de macOS y, si macOS está en otro idioma, se abre en inglés. Para cambiarlo: **iXbox360 › Ajustes…** (⌘,) › **Idioma** y **Reabrir ahora**.

## Descargar

La app lista está en [Releases](https://github.com/Barros42/iXbox360/releases/latest), con iso2god, el exploit y Bad Avatar HDD dentro:

1. En **Assets**, descarga `iXbox360-<versión>.zip` y ábrelo. Sale **iXbox360.app**.
2. Arrastra la app a la carpeta **Aplicaciones**.
3. Abre la app. La primera vez, macOS no la abre y avisa de que no puede verificarla, porque no está firmada con un certificado de Apple. Ve a **Ajustes del Sistema › Privacidad y seguridad**, baja hasta el final y pulsa **Abrir igualmente**. O, en Terminal: `xattr -dr com.apple.quarantine /Applications/iXbox360.app`.

Para compilarla tú mismo, mira [Cómo compilar](#cómo-compilar).

## Requisitos

- Mac con Apple Silicon (M1 o posterior) y **macOS 14 Sonoma** o posterior.
- **Herramientas de línea de comandos de Xcode**, para compilar: `xcode-select --install`.

iso2god, que convierte los ISO, el paquete del exploit y Bad Avatar HDD ya vienen en el repositorio, en la carpeta `Dependencias/`.

## Cómo compilar

1. Descarga este repositorio (botón **Code › Download ZIP**, o `git clone`). Las dependencias vienen incluidas, en la carpeta `Dependencias/`, cada una en una carpeta `<nombre>_<versión>`:

   ```
   iXbox360/                      ← este repositorio
   ├── Dependencias/
   │   ├── iso2god_1.8.0/
   │   │   └── iso2god            ← el binario de iso2god-rs (obligatorio)
   │   ├── bad_avatar_1.3/        ← el exploit ABadAvatar: va en la raíz del disco externo (opcional)
   │   └── bad_avatar_hdd_1.01/   ← ABadAvatarHDD: va en la raíz del disco duro de la Xbox 360 (opcional)
   ├── Sources/
   └── build.sh
   ```

   Qué es cada una, de dónde viene y su licencia están en [Dependencias/README.md](Dependencias/README.md).

2. Compila:

   ```sh
   ./build.sh
   ```

   La app se genera en la carpeta superior al repositorio (`../iXbox360.app`), con iso2god, el exploit y Bad Avatar HDD dentro. Las traducciones de `Localization/` también se incluyen en la app.

Para usar dependencias que están en otro sitio, `build.sh` acepta estas variables:

| Variable | Para qué sirve | Por defecto |
|---|---|---|
| `ISO2GOD_BIN` | El binario de iso2god | `Dependencias/iso2god_<versión>/iso2god` |
| `EXPLOIT_DIR` | La carpeta del exploit. Si no existe, la app pide la carpeta en la pestaña Exploit | `Dependencias/bad_avatar_<versión>` |
| `BADAVATAR_DIR` | La carpeta de Bad Avatar HDD. Si no existe, la app pide la carpeta al instalar | `Dependencias/bad_avatar_hdd_<versión>` |

Ejemplo:

```sh
ISO2GOD_BIN=~/bin/iso2god EXPLOIT_DIR=~/Downloads/Exploit ./build.sh
```

### Actualizar las dependencias

El número del final del nombre de la carpeta es la versión del paquete. Para actualizar una dependencia, pon la versión nueva en una carpeta nueva (por ejemplo, `iso2god_1.9.0/`). Cuando hay más de una versión, `build.sh` usa la más alta.

- **iso2god:** descarga `iso2god-aarch64-macos` de la [página de releases de iso2god-rs](https://github.com/iliazeus/iso2god-rs/releases) y ponlo en `Dependencias/iso2god_<versión>/` con el nombre `iso2god`. Para ver la versión, usa `iso2god --version`:

  ```sh
  mkdir -p Dependencias/iso2god_1.9.0
  mv ~/Downloads/iso2god-aarch64-macos Dependencias/iso2god_1.9.0/iso2god
  chmod +x Dependencias/iso2god_1.9.0/iso2god
  ```

- **Exploit (`bad_avatar_<versión>`)** y **Bad Avatar HDD (`bad_avatar_hdd_<versión>`):** el contenido de cada paquete, tal como va en la raíz del disco.

### Después de compilar

- **Pon la app en Aplicaciones.** En el Escritorio, en Documentos o en Descargas, macOS pide permiso incluso para que la app lea lo que lleva dentro. Como la app solo está firmada localmente, ese permiso se vuelve a pedir en cada compilación. Si se deniega, la app muestra un aviso con un botón para abrir Ajustes del Sistema.
- Para formatear, macOS puede pedir la contraseña de administrador.
- En la pestaña FTP, macOS pregunta si la app puede acceder a la red local. Tienes que permitirlo.

### Publicar una versión

1. Sube la versión en `Info.plist` (`CFBundleShortVersionString` y `CFBundleVersion`) y escribe su entrada en `CHANGELOG.md`: se convierte en el texto del release.
2. Haz el commit y súbelo a GitHub.
3. Sube la etiqueta de la versión:

   ```sh
   git tag v2.8.0
   git push origin v2.8.0
   ```

   El workflow **Release** (`.github/workflows/release.yml`) ejecuta las pruebas en un Mac de GitHub, compila la app con `release.sh` y publica el release con `iXbox360-<versión>.zip` y las notas. Síguelo en la pestaña **Actions**.

Sin GitHub Actions, `./release.sh` prepara el `.zip` y las notas en `build/release/`, y `./release.sh --publicar` también crea el release. Para eso, [gh](https://cli.github.com) tiene que tener la sesión iniciada en una cuenta con permiso en el repositorio.

## Cómo usar

El paso a paso de abajo también está dentro de la app: botón **Manual**, abajo en la barra lateral, o **Ayuda › Manual de iXbox360** (⌘?).

### Manual: del disco externo a Bad Avatar HDD

Al final, la Xbox 360 abre Aurora directamente desde el disco duro, sin disco externo. Sigue los pasos en orden:

1. **Formatear el disco externo.** Conecta el disco externo al Mac. En la pestaña **Preparar disco**, elige el disco y haz clic en **Borrar y formatear…**. Queda en FAT32, el formato que lee la Xbox 360. Se borra todo lo que hay en el disco.
2. **Instalar el exploit.** En la pestaña **Exploit**, haz clic en **Instalar exploit**. Si has marcado **Instalar el exploit** al formatear, esto ya está hecho. Al final, expulsa el disco.
3. **Encender la Xbox 360, abrir Aurora y activar el FTP.** Conecta el disco externo a la Xbox 360 y enciende la consola. El exploit se ejecuta y abre Aurora; si te pide algún paso, sigue sus instrucciones. En Aurora, comprueba que el servidor FTP está activado y pulsa **Back** en el mando para ver la IP de la Xbox 360. Con el Mac en la misma red, conéctate en la pestaña **FTP**.
4. **Instalar Bad Avatar HDD.** En la pestaña **FTP**, haz clic en **Instalar Bad Avatar HDD…**, deja la unidad **Hdd1** y haz clic en **Instalar**. La app copia Bad Avatar HDD a la raíz del disco duro de la Xbox 360 y crea la carpeta `Put_Games_Here`, donde van los juegos.
5. **Desconectar el disco externo.** Cuando termine la instalación, desconecta el disco externo de la Xbox 360. A partir de ahora, el exploit se ejecuta desde el disco duro.
6. **Reiniciar la Xbox 360.** Apaga la Xbox 360 y vuelve a encenderla, sin el disco externo.
7. **Probar.** Bad Avatar HDD se ejecuta solo y abre Aurora. Si se ha abierto, ya está listo. Si no, vuelve a conectar el disco externo, ejecuta el exploit y abre **Instalar Bad Avatar HDD…** en la pestaña **FTP**: la ventana muestra si falta algo.

Después, los juegos:

- En Aurora, añade la carpeta de juegos: en **Settings › Content › Scan Paths**, añade `Hdd1:\Put_Games_Here`.
- Envía los juegos desde la pestaña **Juegos**, con **Enviar a: Xbox 360 por la red**. Van a `/Hdd1/Put_Games_Here`.
- En la pestaña **FTP**, en el modo **Juegos**, consulta los juegos instalados, descárgalos al Mac o desinstálalos.

**Juegos en el disco externo.** Si pones los juegos en el disco externo (pestaña **Juegos**, **Enviar a: Disco externo**), el Aurora del disco duro no los encuentra solo. Haz **una** de estas dos cosas:

1. **Pasar los juegos al disco duro interno:** copia las carpetas que hay dentro de `Games`, en el disco externo, a `Hdd1:\Put_Games_Here` con el gestor de archivos de Aurora. La próxima vez, al enviar por la red los juegos ya van directamente al disco duro.
2. **O apuntar Aurora al disco externo:** en **Settings › Content › Scan Paths**, añade `Usb0:\Games`. En ese caso, el disco externo tiene que quedarse conectado a la Xbox 360 para jugar.

### Jugar desde el disco externo

Para dejar los juegos en el disco externo, sin instalar nada en el disco duro de la Xbox 360 (si ya has instalado Bad Avatar HDD, consulta **Juegos en el disco externo**, más arriba):

1. Haz los pasos 1 y 2 del manual.
2. **Juegos:** arrastra los juegos a la ventana y haz clic en **Convertir** (o **Copiar al disco**, cuando no hay ningún ISO en la lista).
3. Expulsa el disco, conéctalo a la Xbox 360 y ejecuta el exploit siguiendo sus instrucciones. La primera vez, Aurora añade la carpeta `Games` automáticamente y se reinicia una vez; después, los juegos aparecen cuando termina de escanear.

Así queda el disco al final:

```
XBOX360/                       ← FAT32, MBR
├── (archivos del exploit: launch.ini, BadUpdatePayload/, _Tools/Aurora/…)
├── Games/
│   ├── Halo 3/
│   │   └── 4D5307E6/00007000/      ← los dos discos, uno al lado del otro
│   └── Castle Crashers/
│       └── 58410A0E/000D0000/
└── Content/
    └── 0000000000000000/
        └── 4D530910/
            ├── 00000002/          ← DLC
            └── 000B0000/          ← Title Update
```

## Pruebas

Las pruebas se ejecutan sin Xcode. Con `-` en lugar del ISO, crean ellas mismas un ISO mínimo:

```sh
swiftc -swift-version 5 Sources/Core.swift Sources/Metadata.swift Sources/Language.swift Sources/Aurora.swift Sources/AuroraFTP.swift \
  Sources/AuroraScript.swift Sources/Content.swift Sources/Exploit.swift Sources/DiskPrep.swift Sources/FTP.swift Sources/FTPLibrary.swift \
  Sources/FTPInstall.swift Sources/InstallDisc.swift Sources/DiskLibrary.swift Tests/*.swift -o /tmp/ixbox360-testes
/tmp/ixbox360-testes "$PWD/Dependencias/iso2god_1.8.0/iso2god" - "$(mktemp -d)" --sem-internet
```

- La carpeta temporal tiene que ser nueva y estar vacía.
- Las pruebas formatean una imagen de disco real, creada solo para eso (no se toca ninguno de tus discos). Usa `--sem-imagem-de-disco` para saltarte esa parte.
- Las pruebas de FTP levantan un servidor FTP local en Python (`Tests/ftp_server.py`) que imita el de Aurora. Usa `--sem-ftp` para saltarlas.
- Sin `--sem-internet`, las pruebas también buscan carátulas en internet.

## Código

| Archivo | Qué contiene |
|---|---|
| `Sources/App.swift`, `AppModel*.swift` | Estado de la app y lo que hace cada botón |
| `Sources/Views.swift`, `DiskViews.swift`, `LibraryViews.swift`, `FTPViews.swift`, `BadAvatarViews.swift` | Pantallas (SwiftUI) |
| `Sources/ManualView.swift` | El manual (el paso a paso de este README, dentro de la app) |
| `Sources/Language.swift`, `SettingsView.swift` | Idioma de la app y la ventana de Ajustes (⌘,) |
| `Localization/` | Traducciones: `en.json` y `es.json` (texto en portugués → traducción) e `InfoPlist.json` (solicitudes de permiso) |
| `Sources/AuroraScript.swift` | El script Lua que añade la carpeta de juegos a Aurora |
| `Sources/Core.swift` | iso2god, copia verificada, archivos comprimidos, lectura de ISO y XEX |
| `Sources/DiskPrep.swift` | Listar y formatear discos (`diskutil`) |
| `Sources/Exploit.swift` | Paquete del exploit: lo que falta, lo que ha cambiado, lo que no se puede sobrescribir |
| `Sources/Content.swift` | Paquetes de Xbox 360 (GOD, XBLA, DLC, TU) y búsqueda de juegos en carpetas |
| `Sources/Aurora.swift` | Carátulas y base de datos de Aurora |
| `Sources/AuroraFTP.swift` | Carátulas y descripciones en Aurora de la Xbox 360, por la red |
| `Sources/Metadata.swift` | Carátula e información desde internet |
| `Sources/FTP.swift` | Cliente FTP y búsqueda de la Xbox 360 en la red |
| `Sources/DiskLibrary.swift` | Búsqueda de los juegos que ya están en el disco externo (pestaña Biblioteca) |
| `Sources/FTPLibrary.swift` | Búsqueda de los juegos instalados en la Xbox 360 por FTP y rutas para enviar juegos |
| `Sources/FTPInstall.swift` | Instalación de un paquete (Bad Avatar HDD) en la raíz de una unidad de la Xbox 360 por FTP |
| `Tests/` | Pruebas y el servidor FTP falso |
| `CHANGELOG.md` | Qué ha cambiado en cada versión (la versión está en `Info.plist`) |
| `Dependencias/` | iso2god, el exploit y Bad Avatar HDD, que `build.sh` mete dentro de la app ([qué es cada uno](Dependencias/README.md)) |
| `release.sh` | Prepara el `.zip` y las notas de una versión y publica el release (`./release.sh --publicar`) |
| `.github/workflows/release.yml` | Publica el release cuando llega una etiqueta `v<versión>` |
| `screenshots.sh`, `make_screenshots.swift` | Las capturas de `docs/`, hechas con la app de verdad y discos, juegos y Xbox 360 de prueba (`./screenshots.sh`) |
| `build.sh`, `make_icon.swift`, `make_strings.swift`, `Info.plist` | Montaje del `.app` (`make_strings` genera los `.lproj`) |

El proyecto no usa Xcode ni paquetes externos: solo `swiftc` y lo que ya viene con macOS.

## Agradecimientos

Gracias a quienes han creado los proyectos de los que depende iXbox360:

- **[iso2god-rs](https://github.com/iliazeus/iso2god-rs)**, de iliazeus (licencia MIT): convierte los ISO a Games on Demand. La app lleva iso2god integrado.
- **[ABadAvatar](https://github.com/shutterbug2000/ABadAvatar)**, de shutterbug2000: el exploit en el que se basa el Bad Avatar HDD que instala la pestaña FTP.
- **[ABadAvatarHDD](https://github.com/rain2591/badavatarHDD-rain2591)**, de rain2591: el Bad Avatar HDD que la pestaña FTP instala en el disco duro de la Xbox 360.
- **[BadUpdate](https://github.com/grimdoomer/Xbox360BadUpdate)**, de Grimdoomer, y **[XeUnshackle](https://github.com/Byrom90/XeUnshackle)**, de Byrom90: la base del exploit.
- **[Aurora](https://phoenix.xboxunity.net/)**, del equipo Phoenix, **Freestyle** y **Dash Launch**, que vienen en los paquetes del exploit.

## Créditos

- [AuroraAssetEditor](https://github.com/XboxUnity/AuroraAssetEditor): referencia del formato de las carátulas de Aurora.
- [ConsoleMods Wiki](https://consolemods.org/wiki/Xbox_360:Aurora): información sobre el FTP de Aurora y de Freestyle.
- Carátulas e información: catálogo de Xbox Live, Xbox Unity y Wikidata.

## Aviso

Este proyecto no tiene relación con Microsoft ni con los equipos de Aurora, Freestyle, BadUpdate o XeUnshackle. Xbox y Xbox 360 son marcas de Microsoft. El repositorio no incluye juegos: úsalo con juegos que sean tuyos. Los programas de `Dependencias/` son de sus autores y siguen sus condiciones. Formatear borra todo lo que hay en el disco. Úsalo bajo tu propia responsabilidad; el software se ofrece sin garantía.
