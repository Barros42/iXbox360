import Foundation

/// Testes do iXbox360: discos (lista e formatação), exploit, pacotes do Xbox 360 e a busca de jogos em pastas.
func prepTests(tmp: URL) async throws {
    let fm = FileManager.default
    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmp) }

    diskListTests()
    let home = "/Users/eu"
    check(BundleAccess.protectedFolder(of: "/Users/eu/Desktop/Xbox360/iXbox360.app", home: home) == "Mesa"
          && BundleAccess.protectedFolder(of: "/Users/eu/Downloads/iXbox360.app", home: home) == "Downloads"
          && BundleAccess.protectedFolder(of: "/Applications/iXbox360.app", home: home) == nil
          && BundleAccess.protectedFolder(of: "/Users/eu/DesktopX/iXbox360.app", home: home) == nil,
          "privacidade: pastas protegidas do macOS")
    check(BundleAccess.blockedFolder(bundle: URL(fileURLWithPath: "/Applications/Safari.app")) == nil, "privacidade: app fora da Mesa não é bloqueado")
    try exploitTests(tmp: tmp.appendingPathComponent("exploit"))
    try packageTests(tmp: tmp.appendingPathComponent("pacotes"))
    try auroraFindTests(tmp: tmp.appendingPathComponent("aurora-find"))
    if !CommandLine.arguments.contains("--sem-imagem-de-disco") {
        try await formatImageTest(tmp: tmp.appendingPathComponent("imagem"))
    }
}

// MARK: - Discos

private func diskListTests() {
    // saída do `diskutil list -plist external` com: pendrive MBR/FAT32, HD GPT com EFI + exFAT,
    // disco sem formatação e o contêiner APFS sintetizado (que não é um aparelho)
    let list: [String: Any] = ["AllDisksAndPartitions": [
        ["DeviceIdentifier": "disk4", "Size": 32_010_928_128, "Content": "FDisk_partition_scheme", "OSInternal": false,
         "Partitions": [["DeviceIdentifier": "disk4s1", "Size": 32_009_879_552, "Content": "DOS_FAT_32", "VolumeName": "XBOX",
                         "MountPoint": "/Volumes/XBOX"]]],
        ["DeviceIdentifier": "disk5", "Size": 1_000_204_886_016, "Content": "GUID_partition_scheme",
         "Partitions": [["DeviceIdentifier": "disk5s1", "Size": 209_715_200, "Content": "EFI", "VolumeName": "EFI"],
                        ["DeviceIdentifier": "disk5s2", "Size": 999_995_129_856, "Content": "Microsoft Basic Data", "VolumeName": "Seagate",
                         "MountPoint": "/Volumes/Seagate"]]],
        ["DeviceIdentifier": "disk6", "Size": 16_000_000_000, "Content": ""],
        ["DeviceIdentifier": "disk7", "Size": 500_000_000_000, "Content": "Apple_APFS_Container", "APFSPhysicalStores": [["DeviceIdentifier": "disk3s2"]],
         "APFSVolumes": [["DeviceIdentifier": "disk7s1", "VolumeName": "Backup"]]],
    ]]
    let data = try! PropertyListSerialization.data(fromPropertyList: list, format: .xml, options: 0)
    var disks = DiskUtil.parseList(data)
    check(disks.map(\.id) == ["disk4", "disk5", "disk6"], "discos: lê a lista e ignora o contêiner APFS (\(disks.map(\.id)))")
    guard disks.count == 3 else { return }
    DiskUtil.apply(info: ["MediaName": "SanDisk Ultra ", "BusProtocol": "USB", "Internal": false, "VirtualOrPhysical": "Physical"], to: &disks[0])
    disks[0].partitions[0].filesystem = "MS-DOS FAT32"
    disks[1].partitions[1].filesystem = "ExFAT"
    let usb = disks[0], hd = disks[1], blank = disks[2]
    check(usb.displayName == "SanDisk Ultra" && usb.bus == "USB" && !usb.isVirtual, "disco: modelo e barramento do diskutil info")
    check(usb.isMBR && usb.isReadyForXbox && usb.xboxProblem == nil && usb.stateDescription == "XBOX (FAT32)", "disco: FAT32 MBR está pronto")
    check(usb.contains(mountPoint: "/Volumes/XBOX/") && !usb.contains(mountPoint: "/Volumes/XBOX 1"), "disco: acha o disco do volume")
    check(!hd.isReadyForXbox && hd.visiblePartitions.count == 1 && hd.stateDescription == "Seagate (exFAT)"
          && hd.xboxProblem == "Está em exFAT: o Xbox 360 só lê FAT32", "disco: exFAT precisa formatar (EFI escondida)")
    check(hd.displayName == "Seagate", "disco: sem modelo, usa o nome da partição")
    check(blank.stateDescription == "Sem formatação" && blank.xboxProblem == "Precisa formatar" && blank.displayName == "Disco externo",
          "disco: sem formatação")
    var gpt = usb
    gpt = ExternalDisk(id: "disk8", size: usb.size, scheme: "GUID_partition_scheme", partitions: usb.partitions)
    check(gpt.xboxProblem?.contains("só lê MBR") == true, "disco: FAT32 em tabela GUID não serve")
    let two = ExternalDisk(id: "disk9", size: usb.size, scheme: "FDisk_partition_scheme", partitions: usb.partitions + usb.partitions)
    check(two.xboxProblem?.contains("mais de uma partição") == true, "disco: duas partições")
    let huge = ExternalDisk(id: "disk10", size: 3_000_000_000_000, scheme: "", partitions: [])
    check(huge.tooBigForMBR && !usb.tooBigForMBR, "disco: mais de 2 TB não cabe em MBR")

    // nome do volume e argumentos
    check(DiskUtil.volumeLabel("xbox") == "XBOX", "nome: maiúsculas")
    check(DiskUtil.volumeLabel("Meu Disco Xbox 360") == "MEU_DISCO_X", "nome: espaço vira _ e corta em 11")
    check(DiskUtil.volumeLabel("Ação!") == "ACAO" && DiskUtil.volumeLabel("") == "XBOX360" && DiskUtil.volumeLabel("'; rm") == "RM",
          "nome: sem acentos, símbolos nem aspas; vazio vira XBOX")
    check(DiskUtil.eraseArguments(disk: "disk4", label: "xbox") == ["eraseDisk", "FAT32", "XBOX", "MBRFormat", "/dev/disk4"],
          "formatação: FAT32 + MBR no disco inteiro")
    check(DiskUtil.adminScript(DiskUtil.eraseArguments(disk: "disk4", label: "XBOX"))
          == "do shell script \"'/usr/sbin/diskutil' 'eraseDisk' 'FAT32' 'XBOX' 'MBRFormat' '/dev/disk4' 2>&1\" with administrator privileges",
          "formatação: comando de administrador")
    check(DiskUtil.eraseStage("Formatting disk4s1 as MS-DOS (FAT32) with name XBOX")?.fraction == 0.6
          && DiskUtil.eraseStage("Finished erase on disk4")?.fraction == 1 && DiskUtil.eraseStage("512 bytes per physical sector") == nil,
          "formatação: etapas")
    check(DiskUtil.eraseError(["Started erase on disk4", "Unmounting disk", "Error: -69888: Couldn't unmount disk"]).contains("em uso"),
          "formatação: disco em uso")
    check(DiskUtil.needsAdmin(["Error: -69877: Couldn't open device"]) && !DiskUtil.needsAdmin(["Error: -69888: Couldn't unmount disk"]),
          "formatação: quando pedir senha")

    // conferência antes de apagar
    let ok: [String: Any] = ["WholeDisk": true, "Internal": false, "VirtualOrPhysical": "Physical", "BusProtocol": "USB",
                             "Size": usb.size, "MediaName": "SanDisk Ultra"]
    check(DiskUtil.checkBeforeErase(info: ok, expected: usb, allowImages: false) == nil, "apagar: o mesmo disco")
    check(DiskUtil.checkBeforeErase(info: ok.merging(["Internal": true]) { $1 }, expected: usb, allowImages: false) != nil, "apagar: recusa disco interno")
    check(DiskUtil.checkBeforeErase(info: ok.merging(["Size": 64_000_000_000]) { $1 }, expected: usb, allowImages: false)?.contains("mudou") == true,
          "apagar: recusa se outro disco pegou o mesmo nome")
    check(DiskUtil.checkBeforeErase(info: ok.merging(["WholeDisk": false]) { $1 }, expected: usb, allowImages: false) != nil, "apagar: só disco inteiro")
    let image = ok.merging(["VirtualOrPhysical": "Virtual", "BusProtocol": "Disk Image"]) { $1 }
    check(DiskUtil.checkBeforeErase(info: image, expected: usb, allowImages: false) != nil
          && DiskUtil.checkBeforeErase(info: image, expected: usb, allowImages: true) == nil, "apagar: imagem de disco só nos testes")
}

/// Formata de verdade uma imagem de disco (o mesmo caminho do app, sem tocar em discos reais).
private func formatImageTest(tmp: URL) async throws {
    let fm = FileManager.default
    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    let dmg = tmp.appendingPathComponent("teste.dmg")
    func run(_ exe: String, _ args: [String]) -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try? p.run()
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return (p.terminationStatus, out)
    }
    guard run("/usr/bin/hdiutil", ["create", "-size", "300m", "-layout", "GPTSPUD", "-fs", "ExFAT", "-volname", "ANTES", dmg.path]).0 == 0 else {
        check(false, "imagem: hdiutil create"); return
    }
    let (code, out) = run("/usr/bin/hdiutil", ["attach", "-nobrowse", dmg.path])
    guard code == 0, let dev = out.split(separator: "\n").first?.split(separator: "\t").first?.trimmingCharacters(in: .whitespaces),
          dev.hasPrefix("/dev/disk") else { check(false, "imagem: hdiutil attach (\(out))"); return }
    let id = String(dev.dropFirst("/dev/".count))
    defer { _ = run("/usr/bin/hdiutil", ["detach", "-force", dev]) }

    let found = DiskUtil.externalDisks(includeImages: true).first { $0.id == id }
    check(found != nil && found?.bus == "Disk Image" && found?.isReadyForXbox == false && found?.stateDescription.contains("exFAT") == true,
          "imagem: aparece na lista como exFAT (\(found?.stateDescription ?? "-"))")
    check(!DiskUtil.externalDisks(includeImages: false).contains { $0.id == id }, "imagem: fora da lista normal")
    guard let disk = found else { return }
    check(DiskUtil.verifyBeforeErase(disk, allowImages: false) != nil, "imagem: recusa apagar sem permitir imagens")
    check(DiskUtil.verifyBeforeErase(disk, allowImages: true) == nil, "imagem: confere antes de apagar")
    let (ec, eout) = run(DiskUtil.executable.path, DiskUtil.eraseArguments(disk: id, label: "ixteste"))
    check(ec == 0 && eout.contains("Finished erase"), "imagem: formatada em FAT32")
    let after = DiskUtil.externalDisks(includeImages: true).first { $0.id == id }
    check(after?.isReadyForXbox == true && after?.visiblePartitions.first?.name == "IXTESTE",
          "imagem: agora MBR + FAT32 (\(after?.stateDescription ?? "-"), \(after?.scheme ?? "-"))")
    let mount = DiskUtil.mountPoint(ofFirstPartitionOf: id)
    check(mount.map { fm.fileExists(atPath: $0) } == true, "imagem: montada em \(mount ?? "-")")
}

// MARK: - Exploit

private func exploitTests(tmp: URL) throws {
    let fm = FileManager.default
    // pacote dentro de uma pasta "embrulho" (como sai de um .rar)
    let wrapper = tmp.appendingPathComponent("Exploit BadUpdate By Fulano")
    let pkgRoot = wrapper.appendingPathComponent("Exploit 1.3")
    func write(_ rel: String, _ size: Int, in root: URL = pkgRoot) throws {
        let url = root.appendingPathComponent(rel)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: UInt8(size & 0xFF), count: size).write(to: url)
    }
    try write("BadUpdatePayload/default.xex", 3000)
    try write("BadUpdatePayload/XeUnshackleConfig.txt", 40)
    try write("launch.ini", 1200)
    try write("lhelper.xex", 500)
    try write("_Tools/Aurora/default.xex", 9000)
    try write("_Tools/Aurora/Data/Databases/settings.db", 700)
    try write("_Tools/Freestyle/default.xex", 8000)
    try write("Content/0000000000000000/5841122D/00000001/DaTArrest", 4000)
    try write("Content/E0002FF78DFBDE7B/FFFE07D1/00010000/E0002FF78DFBDE7B", 2000)
    try write(".DS_Store", 10)
    try Data([0x00, 0x05, 0x16, 0x07]).write(to: pkgRoot.appendingPathComponent("._launch.ini"))

    check(ExploitPackage.resolveRoot(wrapper).standardizedFileURL == pkgRoot.standardizedFileURL, "exploit: desce na pasta de dentro")
    let pkg = try ExploitPackage.load(wrapper)
    check(pkg.files.count == 9, "exploit: 9 arquivos, sem o lixo do macOS (\(pkg.files.count))")
    check(pkg.components == ["BadUpdate", "XeUnshackle", "Aurora", "Freestyle", "Dash Launch"], "exploit: reconhece \(pkg.components)")
    check(pkg.topLevel == ["_Tools", "BadUpdatePayload", "Content", "launch.ini", "lhelper.xex"], "exploit: o que vai na raiz \(pkg.topLevel)")

    check(ExploitPackage.isUserData("_Tools/Aurora/Data/Databases/settings.db"), "dados: banco do Aurora")
    check(ExploitPackage.isUserData("_Tools/Freestyle/Data/Skins/Default.xzp/Settings/MenuSettings.xml"), "dados: configurações do Freestyle")
    check(ExploitPackage.isUserData("Content/E0002FF78DFBDE7B/FFFE07D1/00010000/E0002FF78DFBDE7B"), "dados: perfil")
    check(!ExploitPackage.isUserData("Content/0000000000000000/5841122D/00000001/DaTArrest"), "dados: conteúdo do exploit não é dado")
    check(!ExploitPackage.isUserData("BadUpdatePayload/update_data.bin") && !ExploitPackage.isUserData("launch.ini")
          && !ExploitPackage.isUserData("_Tools/Aurora/default.xex"), "dados: payload, launch.ini e programas são do pacote")

    let volume = tmp.appendingPathComponent("XBOX")
    try fm.createDirectory(at: volume, withIntermediateDirectories: true)
    let s0 = pkg.status(on: volume)
    check(!s0.isInstalled && s0.missing.count == 9 && pkg.plan(for: s0).filter { !$0.isDir }.count == 9, "exploit: disco vazio, falta tudo")

    try FileCopier.copy(items: pkg.plan(for: s0), from: pkg.root, to: volume, counter: ByteCounter(), cancel: CancelFlag())
    let s1 = pkg.status(on: volume)
    check(s1.isComplete && s1.present == 9, "exploit: instalado e completo")
    check(!fm.fileExists(atPath: volume.appendingPathComponent(".DS_Store").path), "exploit: .DS_Store não vai para o disco")

    // o Xbox usou o disco: o Aurora gravou o banco e o perfil mudou; alguém apagou o lhelper e trocou o launch.ini
    try write("_Tools/Aurora/Data/Databases/settings.db", 64000, in: volume)
    try write("Content/E0002FF78DFBDE7B/FFFE07D1/00010000/E0002FF78DFBDE7B", 9000, in: volume)
    try write("_Tools/Aurora/Data/Databases/content.db", 128, in: volume) // não é do pacote: fica
    try fm.removeItem(at: volume.appendingPathComponent("lhelper.xex"))
    try write("launch.ini", 99, in: volume)
    let s2 = pkg.status(on: volume)
    check(s2.missing == ["lhelper.xex"] && s2.outdated == ["launch.ini"] && s2.keptUserData == 2 && !s2.isComplete,
          "exploit: incompleto (falta \(s2.missing), outra versão \(s2.outdated), dados mantidos \(s2.keptUserData))")
    let plan = pkg.plan(for: s2).filter { !$0.isDir }.map(\.rel).sorted()
    check(plan == ["launch.ini", "lhelper.xex"], "exploit: completar copia só o que falta (\(plan))")
    try FileCopier.copy(items: pkg.plan(for: s2), from: pkg.root, to: volume, counter: ByteCounter(), cancel: CancelFlag())
    let s3 = pkg.status(on: volume)
    let db = (try? fm.attributesOfItem(atPath: volume.appendingPathComponent("_Tools/Aurora/Data/Databases/settings.db").path))?[.size] as? Int
    check(s3.isComplete && db == 64000 && fm.fileExists(atPath: volume.appendingPathComponent("_Tools/Aurora/Data/Databases/content.db").path),
          "exploit: completo de novo, com o banco do Aurora intacto")

    // o exploit de verdade, se estiver em Dependencias/bad_avatar_<versão> (a versão mais alta, como no build.sh;
    // o número logo depois do _ deixa de fora o bad_avatar_hdd_<versão>)
    let deps = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Dependencias")
    let newest = ((try? fm.contentsOfDirectory(atPath: deps.path)) ?? [])
        .filter { $0.range(of: #"^bad_avatar_[0-9]"#, options: .regularExpression) != nil }
        .max { $0.compare($1, options: .numeric) == .orderedAscending }
    if let newest, let p = try? ExploitPackage.load(deps.appendingPathComponent(newest)) {
        check(p.components.contains("BadUpdate") && p.components.contains("Aurora") && p.files.count > 100
              && !p.files.contains { MacJunk.isJunkName(($0.rel as NSString).lastPathComponent) },
              "exploit real: \(p.files.count) arquivos, \(formatBytes(p.totalSize)), \(p.components.joined(separator: ", "))")
    }
}

// MARK: - Pacotes e busca de jogos

private func packageTests(tmp: URL) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(repeating: 7, count: 200)

    let dlcURL = tmp.appendingPathComponent("Soltos/5841122D0F586558")
    try fm.createDirectory(at: dlcURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try XboxPackage.makeHeader(type: 0x2, titleID: 0x4D53_0910, displayName: "Pacote de Carros", titleName: "Forza Motorsport 4", thumbnail: png)
        .write(to: dlcURL)
    let dlc = XboxPackage.read(dlcURL)
    check(dlc?.titleID == "4D530910" && dlc?.typeFolder == "00000002" && dlc?.isGame == false && dlc?.shortType == "DLC"
          && dlc?.name == "Pacote de Carros" && dlc?.titleName == "Forza Motorsport 4" && dlc?.profileFolder == "0000000000000000",
          "pacote: DLC (\(dlc?.name ?? "-"), \(dlc?.typeName ?? "-"))")
    check(dlc?.thumbnail == png && dlc?.titleThumbnail == png && dlc?.dataFolder == nil, "pacote: imagem PNG do cabeçalho")

    let xblaURL = tmp.appendingPathComponent("Soltos/Castle Crashers.xbla")
    try XboxPackage.makeHeader(type: 0xD_0000, titleID: 0x5841_0A0E, displayName: "Castle Crashers", titleName: "Castle Crashers").write(to: xblaURL)
    let xbla = XboxPackage.read(xblaURL)
    check(xbla?.isGame == true && xbla?.shortType == "XBLA" && xbla?.typeFolder == "000D0000" && xbla?.disc == nil
          && xbla?.fileNameOnDrive == "Castle Crashers.xbla", "pacote: XBLA é jogo")

    let tuURL = tmp.appendingPathComponent("Soltos/TU_16L61V1_0000014000000.00000000000O2")
    try XboxPackage.makeHeader(magic: "LIVE", type: 0xB_0000, titleID: 0x5454_086C, displayName: "Title Update 2", titleName: "L.A. Noire").write(to: tuURL)
    check(XboxPackage.read(tuURL).map { $0.shortType == "TU" && !$0.isGame && $0.typeFolder == "000B0000" } == true, "pacote: Title Update")

    let save = XboxPackage.makeHeader(magic: "CON ", type: 0x1, titleID: 0x4D53_0910, profile: [0xE0, 0, 0x2F, 0xF7, 0x8D, 0xFB, 0xDE, 0x7B],
                                      displayName: "Save", titleName: "Forza")
    let saveURL = tmp.appendingPathComponent("Soltos/save")
    try save.write(to: saveURL)
    check(XboxPackage.read(saveURL)?.profileFolder == "E0002FF78DFBDE7B", "pacote: jogo salvo vai para a pasta do perfil")

    // GOD pronto: <TitleID>/00007000/<MediaID> + .data, disco 2 de 2
    let godTID = tmp.appendingPathComponent("Convertidos/Halo 3/4D5307E6/00007000")
    try fm.createDirectory(at: godTID.appendingPathComponent("5FB8D7D8.data"), withIntermediateDirectories: true)
    try XboxPackage.makeHeader(magic: "LIVE", type: 0x7000, titleID: 0x4D53_07E6, mediaID: 0x5FB8_D7D8, disc: 2, of: 2,
                               displayName: "Halo 3", titleName: "Halo 3").write(to: godTID.appendingPathComponent("5FB8D7D8"))
    try Data(repeating: 1, count: 5000).write(to: godTID.appendingPathComponent("5FB8D7D8.data/Data0000"))
    try Data(repeating: 2, count: 3000).write(to: godTID.appendingPathComponent("5FB8D7D8.data/Data0001"))
    let god = XboxPackage.read(godTID.appendingPathComponent("5FB8D7D8"))
    check(god?.isGOD == true && god?.disc == DiscInfo(titleID: "4D5307E6", mediaID: "5FB8D7D8", number: 2, count: 2)
          && god?.dataFolder?.lastPathComponent == "5FB8D7D8.data", "pacote: GOD com .data, disco 2 de 2")

    // não são pacotes
    let notPkg = tmp.appendingPathComponent("Soltos/LIVE.txt.bin")
    try (Data("LIVE".utf8) + Data(repeating: 0, count: 0x9000)).write(to: notPkg)
    check(XboxPackage.read(notPkg) == nil, "pacote: começa com LIVE mas o cabeçalho é vazio → não é")
    let tiny = tmp.appendingPathComponent("Soltos/CON")
    try Data("CON ".utf8).write(to: tiny)
    check(XboxPackage.read(tiny) == nil, "pacote: arquivo curto demais")

    // jogo extraído: pasta com default.xex (o XEX do ISO mínimo)
    let stub = XboxDisc.stubISO(titleID: 0x4541_080F, mediaID: 0x0BAD_F00D, disc: 1, of: 1)
    let xex = stub.subdata(in: (0x22 * 0x800)..<(0x23 * 0x800))
    let game = tmp.appendingPathComponent("Extraidos/The Orange Box")
    try fm.createDirectory(at: game.appendingPathComponent("media/fundo"), withIntermediateDirectories: true)
    try xex.write(to: game.appendingPathComponent("default.xex"))
    try Data(repeating: 3, count: 10_000).write(to: game.appendingPathComponent("media/fundo/arquivo.bin"))
    // um pacote dentro do jogo extraído não vira item separado
    try XboxPackage.makeHeader(type: 0x2, titleID: 1, displayName: "x", titleName: "y").write(to: game.appendingPathComponent("media/extra"))
    check(XboxDisc.read(xex: game.appendingPathComponent("default.xex"))?.titleID == "4541080F", "pasta: Title ID do default.xex")

    // ISO, compactado e lixo
    try Data(repeating: 0, count: 100).write(to: tmp.appendingPathComponent("Soltos/Jogo.iso"))
    try Data(repeating: 0, count: 100).write(to: tmp.appendingPathComponent("Soltos/Jogo2.7z"))
    try Data("leia".utf8).write(to: tmp.appendingPathComponent("Soltos/leia-me.txt"))
    try Data([0x00, 0x05, 0x16, 0x07]).write(to: tmp.appendingPathComponent("Soltos/._5841122D0F586558"))

    let found = GameScan.scan([tmp])
    func count(_ f: (FoundItem) -> Bool) -> Int { found.filter(f).count }
    let packages = found.compactMap { if case .package(let p, _) = $0 { return p } else { return nil } }
    check(count { if case .iso = $0 { return true }; return false } == 1, "busca: 1 ISO")
    check(count { if case .archive = $0 { return true }; return false } == 1, "busca: 1 compactado")
    check(packages.count == 5 && Set(packages.map(\.shortType)) == ["DLC", "XBLA", "TU", "Save", "GOD"],
          "busca: 5 pacotes (\(packages.map(\.shortType).sorted()))")
    let folders = found.compactMap { if case .folder(let u, let d, let s) = $0 { return (u, d, s) } else { return nil } }
    check(folders.count == 1 && folders.first?.1?.titleID == "4541080F" && (folders.first?.2 ?? 0) > 10_000,
          "busca: 1 jogo extraído, sem entrar nele")
    if case .package(_, let size)? = found.first(where: { if case .package(let p, _) = $0 { return p.isGOD }; return false }) {
        check(size == Int64(0xA000 + 8000), "busca: tamanho do GOD inclui o .data (\(size))")
    }
    check(GameScan.scan([game.appendingPathComponent("default.xex")]).count == 1, "busca: arrastar o default.xex = a pasta do jogo")
    check(GameScan.scan([tmp, tmp.appendingPathComponent("Soltos")]).count == found.count, "busca: o mesmo item não entra duas vezes")

    // cópia com origem própria (o pacote vai para outro caminho no disco)
    let dest = tmp.appendingPathComponent("Disco/Content/0000000000000000/4D530910")
    let items = [FileCopier.Item(rel: "00000002", isDir: true, size: 0),
                 FileCopier.Item(rel: "00000002/5841122D0F586558", isDir: false, size: GameScan.fileSize(dlcURL), src: dlcURL)]
    try FileCopier.copy(items: items, from: tmp, to: dest, counter: ByteCounter(), cancel: CancelFlag())
    check(FileCopier.firstMismatch(items, at: dest) == nil
          && (try? Data(contentsOf: dest.appendingPathComponent("00000002/5841122D0F586558"))) == (try? Data(contentsOf: dlcURL)),
          "cópia: pacote no caminho de Content")

    // listagem de compactado: todos os arquivos, sem lixo do macOS
    let listing = ["-rw-r--r--  0 0      0  7838695424 Jun 26  2011 Jogo/Jogo.iso",
                   "-rw-r--r--  0 0      0      123456 Jun 26  2011 XBLA/5841122D0F586558",
                   "-rw-r--r--  0 0      0          82 Jun 26  2011 __MACOSX/XBLA/._5841122D0F586558",
                   "-rw-r--r--  0 0      0          82 Jun 26  2011 XBLA/._5841122D0F586558",
                   "drwxr-xr-x  0 0      0           0 Jun 26  2011 XBLA/"]
    let entries = Archive.fileEntries(fromListing: listing, archive: URL(fileURLWithPath: "/x.zip"))
    check(entries.map(\.path) == ["Jogo/Jogo.iso", "XBLA/5841122D0F586558"]
          && Archive.isoEntries(fromListing: listing, archive: URL(fileURLWithPath: "/x.zip")).count == 1, "compactado: lista todos os arquivos")
}

private func auroraFindTests(tmp: URL) throws {
    let fm = FileManager.default
    let vol = tmp.appendingPathComponent("XBOX")
    // só o Freestyle (content.db minúsculo, mesmo caminho num disco que não diferencia maiúsculas): não é o Aurora
    try fm.createDirectory(at: vol.appendingPathComponent("_Tools/Freestyle/Data/Databases"), withIntermediateDirectories: true)
    try Data().write(to: vol.appendingPathComponent("_Tools/Freestyle/Data/Databases/content.db"))
    try fm.createDirectory(at: vol.appendingPathComponent("Games"), withIntermediateDirectories: true)
    check(AuroraLibrary.find(onVolume: vol) == nil || AuroraLibrary.find(onVolume: vol)?.root.lastPathComponent != "Freestyle",
          "aurora: não confunde com o Freestyle")
    try fm.createDirectory(at: vol.appendingPathComponent("_Tools/Aurora/Data/DataBases"), withIntermediateDirectories: true)
    try Data().write(to: vol.appendingPathComponent("_Tools/Aurora/Data/DataBases/Content.db"))
    check(AuroraLibrary.find(onVolume: vol)?.root.standardizedFileURL.path == vol.appendingPathComponent("_Tools/Aurora").standardizedFileURL.path,
          "aurora: acha em _Tools/Aurora (layout do exploit)")
}
