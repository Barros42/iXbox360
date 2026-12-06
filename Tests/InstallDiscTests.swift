import Foundation

/// ISO de disco de instalação de mentira, montado como o disco 1 do GTA V: na raiz, um arquivo vazio (disc1.rsn)
/// na primeira entrada da tabela, o default.xex, a pasta content/<perfil>/<TitleID>/00000002/ com pacotes PIRS e,
/// se `gameBytes` > 0, um arquivo de jogo (game.rpf) desse tamanho (assim vira um disco de jogar com um extra).
/// Devolve os pacotes, para comparar depois da cópia.
@discardableResult
func makeFakeInstallISO(at url: URL, titleID: UInt32, mediaID: UInt32, disc: UInt8, of count: UInt8,
                        packages: Int = 2, packageBytes: Int = 0xA000, gameBytes: Int = 0) throws -> [(name: String, data: Data)] {
    let sector = 0x800
    func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)] }
    func le32(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24 & 0xFF)] }
    func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
    func sectors(_ bytes: Int) -> Int { max(1, (bytes + sector - 1) / sector) }
    struct E { let name: String; let sector: Int; let size: Int; let dir: Bool; var left = 0; var right = 0 }
    // uma tabela de pasta num setor; as entradas em sequência, com os ponteiros da árvore (em múltiplos de 4 bytes)
    func table(_ entries: [E]) -> [UInt8] {
        var out: [UInt8] = []
        for e in entries {
            var b = le16(e.left / 4) + le16(e.right / 4) + le32(e.sector) + le32(e.size) + [e.dir ? 0x10 : 0x20, UInt8(e.name.utf8.count)]
            b += Array(e.name.utf8)
            while b.count % 4 != 0 { b.append(0xFF) }
            out += b
        }
        return out + [UInt8](repeating: 0xFF, count: sector - out.count)
    }
    func entrySize(_ name: String) -> Int { (14 + name.utf8.count + 3) & ~3 }

    // dados: pacotes a partir do setor 0x30, depois o arquivo do jogo
    var pkgs: [(name: String, data: Data)] = []
    var next = 0x30
    var placed: [(name: String, sector: Int, data: Data)] = []
    for i in 0..<packages {
        var d = XboxPackage.makeHeader(magic: "PIRS", type: 2, titleID: titleID, displayName: "gtav - part\(i)", titleName: "gtav")
        var tail = [UInt8](repeating: 0, count: max(0, packageBytes - d.count))
        for j in stride(from: 0, to: tail.count, by: 512) { tail[j] = UInt8.random(in: 0...255) }
        d.append(contentsOf: tail)
        let name = String(format: "%08X%08X", titleID, i)
        pkgs.append((name, d))
        placed.append((name, next, d))
        next += sectors(d.count)
    }
    let gameSector = next

    var img = [UInt8](repeating: 0, count: (gameSector + (gameBytes > 0 ? sectors(gameBytes) : 0)) * sector)
    func put(_ bytes: [UInt8], at s: Int) { img.replaceSubrange((s * sector)..<(s * sector + bytes.count), with: bytes) }

    put(Array("MICROSOFT*XBOX*MEDIA".utf8) + le32(0x21) + le32(sector), at: 0x20)
    // raiz: disc1.rsn (vazio) primeiro, como no GTA V. Árvore: disc1.rsn ← default.xex ← content; disc1.rsn → game.rpf
    let o1 = entrySize("disc1.rsn"), o2 = o1 + entrySize("default.xex"), o3 = o2 + entrySize("content")
    var root = [E(name: "disc1.rsn", sector: 0, size: 0, dir: false, left: o1, right: gameBytes > 0 ? o3 : 0),
                E(name: "default.xex", sector: 0x22, size: sector, dir: false, left: o2),
                E(name: "content", sector: 0x23, size: sector, dir: true)]
    if gameBytes > 0 { root.append(E(name: "game.rpf", sector: gameSector, size: gameBytes, dir: false)) }
    put(table(root), at: 0x21)
    var xex: [UInt8] = Array("XEX2".utf8) + be32(1) + be32(0x800) + be32(0) + be32(0) + be32(1)
    xex += be32(0x0004_0006) + be32(0x20)
    xex += be32(mediaID) + be32(0x2000) + be32(0) + be32(titleID) + [0, 0, disc, count] + be32(0)
    put(xex, at: 0x22)
    put(table([E(name: "0000000000000000", sector: 0x24, size: sector, dir: true)]), at: 0x23)
    put(table([E(name: String(format: "%08X", titleID), sector: 0x25, size: sector, dir: true)]), at: 0x24)
    put(table([E(name: "00000002", sector: 0x26, size: sector, dir: true)]), at: 0x25)
    // pacotes em sequência, ligados pela direita
    var offs: [Int] = [], o = 0
    for p in placed { offs.append(o); o += entrySize(p.name) }
    put(table(placed.enumerated().map { i, p in
        E(name: p.name, sector: p.sector, size: p.data.count, dir: false, right: i + 1 < offs.count ? offs[i + 1] : 0)
    }), at: 0x26)
    for p in placed { put([UInt8](p.data), at: p.sector) }
    if gameBytes > 0 { put(Array(repeating: 0x47, count: 16), at: gameSector) }
    try Data(img).write(to: url)
    return pkgs
}

/// Discos de instalação (o disco 1 do GTA V): leitura da raiz com um arquivo vazio, pacotes de content e cópia direto do ISO.
func installDiscTests(exe: URL?, tmp: URL) async throws {
    let fm = FileManager.default
    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmp) }
    let gta: UInt32 = 0x5454_08A7

    // Tabela da raiz: arquivo vazio na frente (o iso2god parava aí), árvore e sequência
    let iso = tmp.appendingPathComponent("GTA V (Disc 1) (Install).iso")
    let pkgs = try makeFakeInstallISO(at: iso, titleID: gta, mediaID: 0x0C48_794E, disc: 1, of: 2, packages: 3)
    let disc = XboxDisc.read(iso: iso)
    check(disc == DiscInfo(titleID: "545408A7", mediaID: "0C48794E", number: 1, count: 2),
          "instalação: lê o default.xex depois de um arquivo vazio na raiz (\(disc.map { "\($0.titleID) \($0.label)" } ?? "-"))")
    let h = try FileHandle(forReadingFrom: iso)
    let bytes = XboxDisc.reader(h)
    if let v = XboxDisc.volume(bytes), let t = XboxDisc.table(sector: v.rootSector, size: v.rootSize, base: v.base, bytes) {
        let names = XboxDisc.entries(inTable: t).map(\.name)
        check(names == ["disc1.rsn", "default.xex", "content"], "instalação: as 3 entradas da raiz (\(names))")
        check(XboxDisc.entry(named: "disc1.rsn", inRootTable: t) == nil, "instalação: arquivo vazio não conta como encontrado")
        // só pela árvore (sequência cortada depois da primeira entrada): ainda acha tudo
        // 0x40 bytes zerados depois da primeira entrada; os ponteiros da árvore corrigidos para o deslocamento
        let first = (14 + "disc1.rsn".utf8.count + 3) & ~3, second = first + ((14 + "default.xex".utf8.count + 3) & ~3)
        var cut = Array(t[0..<first]) + [UInt8](repeating: 0, count: 0x40) + Array(t[first..<(t.count - 0x40)])
        cut[0] = UInt8((first + 0x40) / 4); cut[1] = 0      // disc1.rsn ← default.xex
        cut[first + 0x40] = UInt8((second + 0x40) / 4)      // default.xex ← content
        check(cut[first + 0x40 + 1] == 0, "instalação: ponteiro de 1 byte no teste")
        let viaTree = XboxDisc.entries(inTable: cut).map(\.name)
        check(viaTree.contains("default.xex") && viaTree.contains("content"), "instalação: segue a árvore quando a sequência para (\(viaTree))")
    } else {
        check(false, "instalação: volume e tabela da raiz")
    }
    try? h.close()

    // Conteúdo de instalação
    let content = InstallDisc.read(iso: iso)
    check(content != nil, "instalação: é disco de instalação")
    if let content {
        check(content.destinationText == "Content/0000000000000000/545408A7/00000002", "instalação: destino \(content.destinationText)")
        check(content.fileCount == 3 && content.packages.count == 3, "instalação: 3 pacotes")
        check(content.packages.allSatisfy { $0.contentType == 2 && $0.titleID == "545408A7" }, "instalação: pacotes 00000002 do 545408A7")
        check(content.size == Int64(pkgs.reduce(0) { $0 + $1.data.count }), "instalação: tamanho")
        let group = content.groups[0]
        check(group.items.first?.rel == "00000002" && group.items.first?.isDir == true, "instalação: começa pela pasta do tipo")
        // cópia direto do ISO, sem extrair
        let dst = tmp.appendingPathComponent("Content/0000000000000000/545408A7")
        let counter = ByteCounter()
        try FileCopier.copy(items: group.items, from: iso, to: dst, counter: counter, cancel: CancelFlag())
        let same = pkgs.allSatisfy { (try? Data(contentsOf: dst.appendingPathComponent("00000002/" + $0.name))) == $0.data }
        check(same, "instalação: pacotes copiados do ISO iguais aos originais")
        check(FileCopier.firstMismatch(group.items, at: dst) == nil && counter.bytes == content.size, "instalação: tamanhos conferem")
        // o pacote copiado é lido como DLC do jogo
        let copied = XboxPackage.read(dst.appendingPathComponent("00000002/" + pkgs[0].name))
        check(copied?.typeFolder == "00000002" && copied?.titleID == "545408A7" && copied?.isGame == false, "instalação: pacote copiado é um complemento")
    }

    // Disco de jogar com um extra em content: o jogo é a maior parte do disco
    let play = tmp.appendingPathComponent("jogo-com-extra.iso")
    try makeFakeInstallISO(at: play, titleID: gta, mediaID: 0x1234_5678, disc: 1, of: 1, packages: 1, gameBytes: 0x40000)
    check(XboxDisc.read(iso: play)?.titleID == "545408A7", "instalação: disco de jogar com extra é lido")
    check(InstallDisc.read(iso: play) == nil, "instalação: disco de jogar com extra não é de instalação")
    // Um ISO comum (sem content) não é de instalação
    let plain = tmp.appendingPathComponent("comum.iso")
    try makeFakeXboxISO(at: plain, titleID: 0x4D53_0910, mediaID: 1, disc: 1, of: 1, extraFiles: ["nxeart"])
    check(InstallDisc.read(iso: plain) == nil && XboxDisc.read(iso: plain) != nil, "instalação: ISO comum não é de instalação")

    // Mensagem do iso2god traduzida
    check(Iso2God.errorMessage(from: ["extracting ISO metadata", "Error: error reading image executable", "", "Caused by:",
                                      "    no executable found in this image"])
          == "O iso2god não achou o executável do jogo (default.xex) neste disco", "instalação: erro do iso2god traduzido")

    // O iso2god de verdade não lê esse disco (o defeito dele); o app identifica pelo default.xex
    if let exe {
        let dry = await Iso2God.dryRun(exe, iso: iso)
        check(dry.info == nil && dry.lines.joined(separator: " ").contains("no executable found"),
              "instalação: o iso2god falha nesse disco (\(dry.lines.suffix(1)))")
        let id = await Iso2God.identify(partialISO: iso, exe: exe)
        check(id?.0.titleID == "545408A7" && id?.1?.number == 1, "instalação: identificado pelo default.xex (\(id.map { $0.0.name } ?? "-"))")
    }

    // Pela rede: o FTP manda o pedaço do ISO
    if !CommandLine.arguments.contains("--sem-ftp"), let content {
        let root = tmp.appendingPathComponent("xbox")
        try fm.createDirectory(at: root.appendingPathComponent("Hdd1"), withIntermediateDirectories: true)
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ftp_server.py")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = ["-I", script.path, root.path]
        let out = Pipe()
        p.standardOutput = out
        try p.run()
        defer { p.terminate() }
        var text = ""
        while !text.contains("\n") {
            let d = out.fileHandleForReading.availableData
            if d.isEmpty { break }
            text += String(decoding: d, as: UTF8.self)
        }
        if let port = UInt16(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            let client = FTPClient(host: "127.0.0.1", port: port, user: "xboxftp", password: "xboxftp")
            try client.connect()
            let target = FTPTarget(client: client, root: "/Hdd1/Put_Games_Here")
            let dir = target.contentDir(profile: content.groups[0].profile, titleID: content.groups[0].titleID)
            check(dir == "/Hdd1/Content/0000000000000000/545408A7", "instalação: pasta no Xbox 360 \(dir)")
            let plan = FTPTransfer.sendPlan(content.groups[0].items, from: iso, to: dir)
            check(plan.filter { !$0.isDir }.allSatisfy { $0.offset != nil }, "instalação: o plano do FTP lê do ISO")
            _ = try client.upload(plan, progress: FTPProgress(), cancel: CancelFlag())
            let sent = root.appendingPathComponent("Hdd1/Content/0000000000000000/545408A7/00000002")
            let ok = pkgs.allSatisfy { (try? Data(contentsOf: sent.appendingPathComponent($0.name))) == $0.data }
            check(ok, "instalação: pacotes mandados pelo FTP iguais aos originais")
            client.disconnect()
        } else {
            check(false, "instalação: servidor FTP de teste")
        }
    }
}
