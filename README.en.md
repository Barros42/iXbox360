# iXbox360

[Português](README.md) · **English** · [Español](README.es.md)

A Mac app that prepares an external drive for a modded Xbox 360. It formats the drive as FAT32, installs the exploit and puts each game in the right place. ISO is just one of the formats it accepts. With the Xbox 360 turned on, it also sends games and files over the network, through Aurora's FTP, shows the games that are already installed and fills in the covers and descriptions missing in Aurora.

![Games tab: each item shows where it went on the drive](docs/jogos.png)

## What it does

The app has five tabs, in the sidebar on the left. The first three are the steps to prepare the drive, in that order. The fourth, **Library**, shows the games already on the drive. The fifth, **FTP**, works with the Xbox 360 turned on.

### 1. Prepare Drive

- Lists the connected external drives and tells you whether each one is ready for the Xbox 360.
- Formats as **FAT32 with an MBR partition table**, the only format the Xbox 360 reads. MBR goes up to 2 TB.
- Before erasing, it checks again that it's the same drive you chose (name and size), so it doesn't format the wrong drive if you swap drives around.
- Warns you when the drive is FAT32 with a GPT table: the Mac accepts it, but the Xbox 360 can't read it.
- After formatting, it can create the `Games` folder and install the exploit right away.

![Prepare Drive tab](docs/preparar-disco.png)

### 2. Exploit

- Copies the exploit package to the root of the drive. The app recognizes BadUpdate, XeUnshackle, Aurora, Freestyle and Dash Launch.
- Copies only what's missing or changed. If the copy is interrupted, **Complete Installation** picks up where it left off.
- Never overwrites your own data: Aurora's game list and settings (`Data/`, `.db` files) and the profiles in `Content/`.
- **Adds the games folder to Aurora** on its own. Aurora ties each scan path to a drive number that only the Xbox 360 can work out, so the app leaves a Lua script in `Aurora/User/Scripts/Content/Filters/iXbox360.lua`. The first time Aurora opens, the script adds the `Games` folder in *Settings › Content › Scan Paths* and restarts Aurora once. You can turn this off in the Games tab options ("Add the games folder to Aurora"); when it's off, the script is removed from the drive.
- The package can come bundled in the app (see [How to build](#how-to-build)), or you can choose any folder with **Use Another Folder…**.

![Exploit tab](docs/exploit.png)

### 3. Games

Drag whatever you want to send to the drive into the window. The app works out on its own what each item is:

| What you drag | What the app does | Where it goes on the drive |
|---|---|---|
| Xbox 360 ISO | Converts it to Games on Demand with [iso2god-rs](https://github.com/iliazeus/iso2god-rs) | `Games/<Name>/<TitleID>/00007000/` |
| Install disc ISO (GTA V disc 1) | Doesn't convert it: copies the packages from inside the ISO | `Content/<profile>/<TitleID>/00000002/` |
| `.zip`, `.7z`, `.rar`, `.tar.*` | Opens it with macOS's own `tar`, without installing anything, and handles whatever is inside | depends on the contents |
| GOD, XBLA, demo or indie package | Copies it | `Games/<Name>/<TitleID>/<type>/` |
| DLC, Title Update, save, theme | Copies it | `Content/<profile>/<TitleID>/<type>/` |
| Extracted game folder (with `default.xex`) | Copies it | `Games/<Name>/` |
| Any folder | Looks for games inside it | — |

Also:

- **Multi-disc games:** puts all of a game's discs in the same folder, which is how the Xbox 360 switches discs, and warns you if one is missing.
- **Install discs:** some games come with a data-only disc that you install to the hard drive, like GTA V disc 1. That disc doesn't become GOD. The app copies the packages inside it straight from the ISO to `Content/0000000000000000/<TitleID>/00000002/`, where the game looks for them, and converts the play disc as usual.
- **Convert directly on the drive**, without using space on the Mac.
- **Two games at a time:** while one goes to the external drive (or to the Xbox 360), the next one is already being extracted and converted on the Mac. The slow part is writing to the external drive, so more games at once wouldn't help.
- **Game cover and info** from the internet, if you turn the option on: Xbox Live catalog, Xbox Unity and Wikidata.
- **Prepare in Aurora:** writes covers, backgrounds and descriptions to the Aurora database on the drive, and backs it up first. Only works for games that Aurora has already scanned on the Xbox 360.
- **Verified copy:** checks the size of every copied file, deletes the `._` and `.DS_Store` files that macOS scatters around (the Xbox 360 doesn't like them), and ejects the drive at the end, if you want.
- **Safe cancel:** if you cancel or something fails, it deletes whatever was left half-done.
- **Send over the network, without an external drive:** in **Send to**, choose **Xbox 360 over the network** and connect in the FTP tab. Games go to the games folder on the console (by default `/Hdd1/Put_Games_Here`), organized the same way as on the drive: `<games folder>/<Name>/<TitleID>/…`. DLC and Title Updates go to `Content/<profile>/<TitleID>/` on the same Xbox 360 drive. ISOs are converted on the Mac first and, if you want, deleted from the Mac once they're sent. If you send again, the transfer picks up where it left off. The games show up in Aurora after it scans the folder again; if the folder isn't in *Settings › Content › Scan Paths*, add it there (the `Put_Games_Here` folder on ready-made hard drives is usually already there).

### Library

The games already on the selected external drive, with cover, info and description. It's under **On the external drive** in the sidebar (⌘5).

![Library tab](docs/biblioteca.png)

- **The whole drive:** looks for GOD, XBLA and demo games and folders with `default.xex` across the drive, up to 5 folders deep: the games folder, `Content` and the folders you created. What comes with the exploit (Aurora, Freestyle, BadUpdate) is left out, and DLC and Title Updates aren't listed.
- **Each game** shows its cover, format, Title ID, year, developer, genre, the start of the description, size and the folder it's in. Click it to open the details, with the full description and the screenshots. You can also show covers only and filter by name or Title ID.
- **Missing discs:** a multi-disc game missing one of its discs shows a “Disc 2 is missing” warning.
- **Always up to date:** the list is read again after copying games, formatting or switching drives. Covers come from the same cache as the Games tab.

### FTP

With the Xbox 360 on and Aurora (or Freestyle) open, on the same network as the Mac:

- **Connect:** finds the Xbox 360 on the network, or takes the IP that Aurora shows when you press **Back** on the controller.
- **Login:** uses the default username and password (`xboxftp`/`xboxftp` in Aurora, `xbox`/`xbox` in Freestyle) if the ones you typed don't work.
- **Browse and organize:** moves through the Xbox 360's drives (`Hdd1`, `Usb0`…), creates folders, renames and deletes.
- **Send and download:** files and whole folders, including by dragging from the Finder.
- **Pick up where it left off:** when you send again, large files that already arrived aren't sent again, and at the end the app checks the size of each one.
- **Warn first:** refuses what the Xbox 360 wouldn't accept, like files of 4 GB or more and names longer than 42 characters on the internal hard drive.

![FTP tab, Files](docs/ftp.png)

In **Games** mode, the app shows the games installed in a folder on the Xbox 360, with cover and info:

- The app looks for games on its own as soon as it connects to the Xbox 360, while you use Files mode. The **Games** button shows how many it found. **Scan** looks again.
- The default folder is `/Hdd1/Put_Games_Here`. You can type another one (Xbox 360 style works too, `Hdd1:\Games`), pick a common one from the **Choose** menu, or right-click a folder in Files and use **Show Games in This Folder**.
- Finds GOD and XBLA games, demos and folders with `default.xex`, up to 5 folders deep.
- Reads only the start of each game (name, Title ID, icon); nothing is downloaded.
- The cover and info come from the internet by Title ID, as in the Games tab. Without internet, you see the icon that comes inside the package.
- Click a game to see its details: release date, developer, format, Title ID, discs, size and where it is on the Xbox 360.
- **Send games:** the **Send Games to Xbox 360…** button, or dragging games onto the list, puts everything in the Games tab queue with the destination set to **Xbox 360 over the network**. When the transfer finishes, the list scans again and the new games show up.
- **Multi-disc games:** the disc you send goes to the same folder where the game's other discs already are on the Xbox 360. That way the console switches discs on its own.
- **Download to Mac:** right-click a game (or open its details) and use **Download to Mac…**. The game comes with the same folder layout, ready to go on an external drive later.
- **Uninstall:** in the same menu, or in the details, **Uninstall…** deletes the game from the Xbox 360 after asking you. All its discs, the `.data` folders and any folders left empty are removed. The games folder stays, and so do DLC, Title Updates and saves, which are in `Content`. If the game is still on Aurora's list, scan the folder again.

![FTP tab, Games](docs/ftp-jogos.png)

With the Xbox 360 connected, the **Install Bad Avatar HDD…** button copies the Bad Avatar HDD folder, which comes inside the app, to the root of the Xbox 360's hard drive:

- **Choose the drive:** the default is `Hdd1`, but you can choose another drive the Xbox 360 shows (USB, memory unit). The package is made for the internal hard drive, so the app warns you if you choose another one.
- **Games folder:** creates the `Put_Games_Here` folder at the root of the drive, if it doesn't exist yet.
- **Check first:** shows whether the package is not installed, partly installed or complete, and sends only what's missing or changed.
- **Doesn't overwrite your data:** Aurora's data (`Data` folders and `.db` databases) and the profiles in `Content` stay as they are.
- **Pick up where it left off:** if the installation stops partway, installing again finishes the job.

The **Covers in Aurora…** button adds whatever Aurora's games are missing, straight to the Xbox 360, over the network:

- **What goes in:** cover (the whole box: front, spine and back), background, icon and banner, screenshots (up to 20), and description, developer, publisher and release date. You can uncheck what you don't want and choose the games.
- **Where it comes from:** the internet, by Title ID: the Xbox Live catalog and Xbox Unity, as in the Games tab.
- **Where it goes:** the app reads the game list of the Aurora that's running (Aurora's FTP shows its own folder as `/Game`). Images go to `/Game/Data/GameData/<TitleID>_<Id>/`, in Aurora's format.
- **Descriptions:** they live in Aurora's database (`Content.db`). The app downloads the database, keeps a copy in `~/Library/Application Support/iXbox360/Backups`, fills in only the empty fields, sends it back and checks it. If the database doesn't arrive identical, the original goes back to the Xbox 360. If Aurora is writing to the database at that moment, the app leaves it alone.
- **Afterwards:** restart Aurora to see the new covers and descriptions.
- Only games Aurora has already scanned show up. A game that just arrived enters the list after Aurora scans its folder.

### Languages

The app is available in Brazilian Portuguese, English (US) and Spanish (Spain). By default, it follows the macOS language; if macOS is set to another language, it opens in English. To change it: **iXbox360 › Settings…** (⌘,) › **Language**, then **Reopen Now**.

## Download

The ready-to-use app is on [Releases](https://github.com/Barros42/iXbox360/releases/latest), with iso2god, the exploit and Bad Avatar HDD inside it:

1. Under **Assets**, download `iXbox360-<version>.zip` and open it. You get **iXbox360.app**.
2. Drag the app to the **Applications** folder.
3. Open the app. The first time, macOS won't open it and says it can't verify the app, because it isn't signed with an Apple certificate. Go to **System Settings › Privacy & Security**, scroll to the bottom and click **Open Anyway**. Or, in Terminal: `xattr -dr com.apple.quarantine /Applications/iXbox360.app`.

To build it yourself, see [How to build](#how-to-build).

## Requirements

- A Mac with Apple silicon (M1 or later) and **macOS 14 Sonoma** or later.
- **Xcode Command Line Tools**, to build: `xcode-select --install`.

iso2god, which converts the ISOs, the exploit package and Bad Avatar HDD already come with the repository, in the `Dependencias/` folder.

## How to build

1. Download this repository (the **Code › Download ZIP** button, or `git clone`). The dependencies come with it, in the `Dependencias/` folder, each in a `<name>_<version>` folder:

   ```
   iXbox360/                      ← this repository
   ├── Dependencias/
   │   ├── iso2god_1.8.0/
   │   │   └── iso2god            ← the iso2god-rs binary (required)
   │   ├── bad_avatar_1.3/        ← the ABadAvatar exploit: goes at the root of the external drive (optional)
   │   └── bad_avatar_hdd_1.01/   ← ABadAvatarHDD: goes at the root of the Xbox 360's hard drive (optional)
   ├── Sources/
   └── build.sh
   ```

   What each one is, where it comes from and its license are in [Dependencias/README.md](Dependencias/README.md).

2. Build:

   ```sh
   ./build.sh
   ```

   The app is created in the folder above the repository (`../iXbox360.app`), with iso2god, the exploit and Bad Avatar HDD inside. The translations in `Localization/` also go into the app.

To use dependencies stored somewhere else, `build.sh` accepts these variables:

| Variable | What it's for | Default |
|---|---|---|
| `ISO2GOD_BIN` | The iso2god binary | `Dependencias/iso2god_<version>/iso2god` |
| `EXPLOIT_DIR` | The exploit folder. If it doesn't exist, the app asks for the folder in the Exploit tab | `Dependencias/bad_avatar_<version>` |
| `BADAVATAR_DIR` | The Bad Avatar HDD folder. If it doesn't exist, the app asks for the folder when you install | `Dependencias/bad_avatar_hdd_<version>` |

Example:

```sh
ISO2GOD_BIN=~/bin/iso2god EXPLOIT_DIR=~/Downloads/Exploit ./build.sh
```

### Updating the dependencies

The number at the end of the folder name is the package version. To update a dependency, put the new version in a new folder (for example, `iso2god_1.9.0/`). When there's more than one version, `build.sh` uses the highest.

- **iso2god:** download `iso2god-aarch64-macos` from the [iso2god-rs releases page](https://github.com/iliazeus/iso2god-rs/releases) and put it in `Dependencias/iso2god_<version>/` with the name `iso2god`. To see the version, run `iso2god --version`:

  ```sh
  mkdir -p Dependencias/iso2god_1.9.0
  mv ~/Downloads/iso2god-aarch64-macos Dependencias/iso2god_1.9.0/iso2god
  chmod +x Dependencias/iso2god_1.9.0/iso2god
  ```

- **Exploit (`bad_avatar_<version>`)** and **Bad Avatar HDD (`bad_avatar_hdd_<version>`):** the contents of each package, laid out exactly as they go at the root of the drive.

### After building

- **Put the app in Applications.** On the Desktop or in Documents or Downloads, macOS asks for permission even for the app to read what's inside it. Because the app is only signed locally, this permission is requested again after every build. If it's denied, the app shows a warning with a button that opens System Settings.
- To format a drive, macOS may ask for the administrator password.
- In the FTP tab, macOS asks whether the app can access the local network. You need to allow it.

### Publishing a version

1. Bump the version in `Info.plist` (`CFBundleShortVersionString` and `CFBundleVersion`) and write its entry in `CHANGELOG.md`: it becomes the release text.
2. Commit and push to GitHub.
3. Push the version tag:

   ```sh
   git tag v2.8.0
   git push origin v2.8.0
   ```

   The **Release** workflow (`.github/workflows/release.yml`) runs the tests on a GitHub Mac, builds the app with `release.sh` and publishes the release with `iXbox360-<version>.zip` and the notes. Follow it in the **Actions** tab.

Without GitHub Actions, `./release.sh` builds the `.zip` and the notes in `build/release/`, and `./release.sh --publicar` also creates the release. For that, [gh](https://cli.github.com) must be logged in to an account with permission on the repository.

## How to use

The step-by-step guide below is also in the app: the **Manual** button at the bottom of the sidebar, or **Help › iXbox360 Manual** (⌘?).

### Manual: from the external drive to Bad Avatar HDD

In the end, the Xbox 360 opens Aurora straight from the hard drive, without an external drive. Follow the steps in order:

1. **Format the external drive.** Connect the external drive to the Mac. In the **Prepare Drive** tab, choose the drive and click **Erase and Format…**. It's formatted as FAT32, the format the Xbox 360 reads. Everything on the drive is erased.
2. **Install the exploit.** In the **Exploit** tab, click **Install Exploit**. If you checked **Install the exploit** when formatting, this is already done. At the end, eject the drive.
3. **Turn on the Xbox 360, open Aurora and enable FTP.** Connect the external drive to the Xbox 360 and turn on the console. The exploit runs and opens Aurora; if it asks you to do anything, follow its instructions. In Aurora, check that the FTP server is on and press **Back** on the controller to see the Xbox 360's IP. With the Mac on the same network, connect in the **FTP** tab.
4. **Install Bad Avatar HDD.** In the **FTP** tab, click **Install Bad Avatar HDD…**, leave the drive set to **Hdd1** and click **Install**. The app copies Bad Avatar HDD to the root of the Xbox 360's hard drive and creates the `Put_Games_Here` folder, where the games go.
5. **Remove the external drive.** When the installation finishes, remove the external drive from the Xbox 360. From now on, the exploit runs from the hard drive.
6. **Restart the Xbox 360.** Turn the Xbox 360 off and on again, without the external drive.
7. **Test.** Bad Avatar HDD runs on its own and opens Aurora. If it opened, you're all set. If it didn't, connect the external drive again, run the exploit and open **Install Bad Avatar HDD…** in the **FTP** tab: the window shows if anything is missing.

After that, the games:

- In Aurora, add the games folder: in **Settings › Content › Scan Paths**, add `Hdd1:\Put_Games_Here`.
- Send the games from the **Games** tab, with **Send to: Xbox 360 over the network**. They go to `/Hdd1/Put_Games_Here`.
- In the **FTP** tab, in **Games** mode, see the installed games, download them to the Mac or uninstall them.

**Games on the external drive.** If you put the games on the external drive (**Games** tab, **Send to: External drive**), the hard drive's Aurora won't find them on its own. Do **one** of these two things:

1. **Move the games to the internal hard drive:** copy the folders inside `Games`, on the external drive, to `Hdd1:\Put_Games_Here` with Aurora's file manager. Next time, sending over the network puts the games straight on the hard drive.
2. **Or point Aurora to the external drive:** in **Settings › Content › Scan Paths**, add `Usb0:\Games`. The external drive then has to stay connected to the Xbox 360 for you to play.

### Play from the external drive

To keep the games on the external drive, without installing anything on the Xbox 360's hard drive (if you've already installed Bad Avatar HDD, see **Games on the external drive**, above):

1. Do steps 1 and 2 of the manual.
2. **Games:** drag the games into the window and click **Convert** (or **Copy to Drive**, when there's no ISO in the list).
3. Eject the drive, connect it to the Xbox 360 and run the exploit, following its instructions. The first time, Aurora adds the `Games` folder on its own and restarts once; after that, the games show up when it finishes scanning.

What the drive looks like at the end:

```
XBOX360/                       ← FAT32, MBR
├── (exploit files: launch.ini, BadUpdatePayload/, _Tools/Aurora/…)
├── Games/
│   ├── Halo 3/
│   │   └── 4D5307E6/00007000/      ← both discs, side by side
│   └── Castle Crashers/
│       └── 58410A0E/000D0000/
└── Content/
    └── 0000000000000000/
        └── 4D530910/
            ├── 00000002/          ← DLC
            └── 000B0000/          ← Title Update
```

## Tests

The tests run without Xcode. With `-` in place of the ISO, they create a minimal ISO on their own:

```sh
swiftc -swift-version 5 Sources/Core.swift Sources/Metadata.swift Sources/Language.swift Sources/Aurora.swift Sources/AuroraFTP.swift \
  Sources/AuroraScript.swift Sources/Content.swift Sources/Exploit.swift Sources/DiskPrep.swift Sources/FTP.swift Sources/FTPLibrary.swift \
  Sources/FTPInstall.swift Sources/InstallDisc.swift Sources/DiskLibrary.swift Tests/*.swift -o /tmp/ixbox360-testes
/tmp/ixbox360-testes "$PWD/Dependencias/iso2god_1.8.0/iso2god" - "$(mktemp -d)" --sem-internet
```

- The temporary folder must be new and empty.
- The tests format a real disk image, created just for this (none of your drives are touched). Use `--sem-imagem-de-disco` to skip this part.
- The FTP tests start a local FTP server in Python (`Tests/ftp_server.py`) that mimics Aurora's. Use `--sem-ftp` to skip them.
- Without `--sem-internet`, the tests also fetch covers from the internet.

## Code

| File | What's in it |
|---|---|
| `Sources/App.swift`, `AppModel*.swift` | App state and what each button does |
| `Sources/Views.swift`, `DiskViews.swift`, `LibraryViews.swift`, `FTPViews.swift`, `BadAvatarViews.swift` | Screens (SwiftUI) |
| `Sources/ManualView.swift` | The manual (this README's step-by-step guide, inside the app) |
| `Sources/Language.swift`, `SettingsView.swift` | App language and the Settings window (⌘,) |
| `Localization/` | Translations: `en.json` and `es.json` (Portuguese text → translation) and `InfoPlist.json` (permission requests) |
| `Sources/AuroraScript.swift` | The Lua script that adds the games folder to Aurora |
| `Sources/Core.swift` | iso2god, verified copy, archives, ISO and XEX reading |
| `Sources/DiskPrep.swift` | Listing and formatting drives (`diskutil`) |
| `Sources/Exploit.swift` | Exploit package: what's missing, what changed, what must not be overwritten |
| `Sources/Content.swift` | Xbox 360 packages (GOD, XBLA, DLC, TU) and finding games in folders |
| `Sources/Aurora.swift` | Aurora covers and database |
| `Sources/AuroraFTP.swift` | Covers and descriptions in the Xbox 360's Aurora, over the network |
| `Sources/Metadata.swift` | Cover and info from the internet |
| `Sources/FTP.swift` | FTP client and finding the Xbox 360 on the network |
| `Sources/DiskLibrary.swift` | Finding the games already on the external drive (Library tab) |
| `Sources/FTPLibrary.swift` | Finding the games installed on the Xbox 360 over FTP, and paths for sending games |
| `Sources/FTPInstall.swift` | Installing a package (Bad Avatar HDD) at the root of an Xbox 360 drive over FTP |
| `Tests/` | Tests and the fake FTP server |
| `CHANGELOG.md` | What changed in each version (the version is in `Info.plist`) |
| `Dependencias/` | iso2god, the exploit and Bad Avatar HDD, which `build.sh` puts inside the app ([what each one is](Dependencias/README.md)) |
| `release.sh` | Builds a version's `.zip` and notes and publishes the release (`./release.sh --publicar`) |
| `.github/workflows/release.yml` | Publishes the release when a `v<version>` tag arrives |
| `screenshots.sh`, `make_screenshots.swift` | The screenshots in `docs/`, taken from the real app with fake drives, games and Xbox 360 (`./screenshots.sh`) |
| `build.sh`, `make_icon.swift`, `make_strings.swift`, `Info.plist` | Building the `.app` (`make_strings` generates the `.lproj` folders) |

The project uses neither Xcode nor external packages: only `swiftc` and what already comes with macOS.

## Acknowledgments

Thanks to the people who made the projects iXbox360 depends on:

- **[iso2god-rs](https://github.com/iliazeus/iso2god-rs)**, by iliazeus (MIT license): converts the ISOs to Games on Demand. The app ships with iso2god inside it.
- **[ABadAvatar](https://github.com/shutterbug2000/ABadAvatar)**, by shutterbug2000: the exploit that the Bad Avatar HDD installed by the FTP tab is based on.
- **[ABadAvatarHDD](https://github.com/rain2591/badavatarHDD-rain2591)**, by rain2591: the Bad Avatar HDD that the FTP tab installs on the Xbox 360's hard drive.
- **[BadUpdate](https://github.com/grimdoomer/Xbox360BadUpdate)**, by Grimdoomer, and **[XeUnshackle](https://github.com/Byrom90/XeUnshackle)**, by Byrom90: the basis of the exploit.
- **[Aurora](https://phoenix.xboxunity.net/)**, by the Phoenix team, **Freestyle** and **Dash Launch**, which come in the exploit packages.

## Credits

- [AuroraAssetEditor](https://github.com/XboxUnity/AuroraAssetEditor): reference for Aurora's cover format.
- [ConsoleMods Wiki](https://consolemods.org/wiki/Xbox_360:Aurora): information about Aurora's and Freestyle's FTP.
- Covers and info: Xbox Live catalog, Xbox Unity and Wikidata.

## Disclaimer

This project isn't affiliated with Microsoft or with the Aurora, Freestyle, BadUpdate or XeUnshackle teams. Xbox and Xbox 360 are trademarks of Microsoft. The repository includes no games: use it with games you own. The programs in `Dependencias/` belong to their authors and follow their terms. Formatting erases everything on the drive. Use at your own risk; the software comes with no warranty.
