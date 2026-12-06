// Biblioteca: os jogos que já estão no disco externo (DiskLibrary).
import Foundation

func diskLibraryTests(tmp: URL) throws {
    let fm = FileManager.default
    let volume = tmp.appendingPathComponent("XBOX360")
    let exploitDir = tmp.appendingPathComponent("exploit")
    let mb = 1_048_576

    /// Um pacote com o cabeçalho de verdade, completado com zeros até `size` bytes (e a pasta .data, se pedir).
    func package(_ path: String, in root: URL, type: UInt32, titleID: UInt32, name: String, disc: UInt8 = 1, of count: UInt8 = 1,
                 size: Int = 0xA000, data: Int? = nil) throws {
        let url = root.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var bytes = XboxPackage.makeHeader(type: type, titleID: titleID, mediaID: titleID &+ UInt32(disc), disc: disc, of: count,
                                           displayName: name, titleName: name)
        if size > bytes.count { bytes.append(Data(count: size - bytes.count)) }
        try bytes.write(to: url)
        if let data {
            let folder = URL(fileURLWithPath: url.path + ".data")
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(count: data).write(to: folder.appendingPathComponent("Data0000"))
        }
    }
    func file(_ path: String, in root: URL, _ data: Data) throws {
        let url = root.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    // jogos: Halo 3 (GOD, só o disco 1 de 2), Castle Crashers (XBLA) e um jogo extraído
    try package("Games/Halo 3/4D5307E6/00007000/5FB8D7D1", in: volume, type: 0x7000, titleID: 0x4D53_07E6, name: "Halo 3",
                disc: 1, of: 2, data: mb)
    try package("Games/Castle Crashers/58410A0E/000D0000/58410A0E00000001", in: volume, type: 0xD_0000, titleID: 0x5841_0A0E,
                name: "Castle Crashers", size: 2 * mb)
    try file("Games/Meu Jogo/default.xex", in: volume, Data("XEX2".utf8) + Data(count: 300))
    try file("Games/Meu Jogo/media/fase1.bin", in: volume, Data(count: 700))
    // não são jogos: DLC, o lixo do macOS e o que está escondido
    try package("Content/0000000000000000/4D530910/00000002/4D53091000B3C2A1", in: volume, type: 0x2, titleID: 0x4D53_0910, name: "Pacote de Carros")
    try file("._Games", in: volume, Data([0x00, 0x05, 0x16, 0x07]))
    try package(".Trashes/501/Halo 3/4D5307E6/00007000/5FB8D7D2", in: volume, type: 0x7000, titleID: 0x4D53_07E6, name: "Halo 3", disc: 2, of: 2)
    // o exploit: o mesmo no pacote e no disco
    for root in [exploitDir, volume] {
        try file("launch.ini", in: root, Data("[Paths]\n".utf8))
        try file("_Tools/Aurora/default.xex", in: root, Data("XEX2".utf8) + Data(count: 300))
        try package("Content/0000000000000000/C0DE9999/00007000/C0DE999900000001", in: root, type: 0x7000, titleID: 0xC0DE_9999, name: "Exploit")
    }

    let root = volume.path
    check(DiskLibrary.relative(root + "/Games/Halo 3", to: root) == "Games/Halo 3", "biblioteca no disco: caminho relativo ao disco")
    check(DiskLibrary.relative("/Volumes/XBOX360 1/Games", to: "/Volumes/XBOX360") == "/Volumes/XBOX360 1/Games",
          "biblioteca no disco: outro disco com nome parecido não é relativo")
    let top = try DiskLibrary.list(root).map(\.name)
    check(!top.contains(".Trashes") && !top.contains("._Games") && top.contains("Games"), "biblioteca no disco: lista sem o que é escondido (\(top))")

    let exploit = try ExploitPackage.load(exploitDir)
    let folders = DiskLibrary.exploitFolders(exploit)
    check(folders.contains("content/0000000000000000/c0de9999/00007000") && folders.contains("_tools/aurora"), "biblioteca no disco: pastas do exploit")

    let all = try DiskLibrary.find(in: root, exploitFolders: [])
    check(all.games.count == 5, "biblioteca no disco: sem filtro, acha os jogos e o que é do exploit (\(all.games.count))")
    let found = try DiskLibrary.find(in: root, exploitFolders: folders)
    let byName = Dictionary(found.games.map { (FTPListing.name($0.folder), $0) }, uniquingKeysWith: { a, _ in a })
    check(found.games.count == 3 && !found.truncated, "biblioteca no disco: 3 jogos, sem o Aurora e o pacote do exploit (\(found.games.map(\.folderName)))")
    check(!found.games.contains { $0.folder.contains(".Trashes") }, "biblioteca no disco: lixeira de fora")

    if let halo = byName["4D5307E6"].map(DiskLibrary.readDetails) {
        check(halo.name == "Halo 3" && halo.titleID == "4D5307E6" && halo.folderName == "Halo 3", "biblioteca no disco: Halo 3 pelo cabeçalho")
        check(halo.discCount == 2 && halo.discNumbers == [1] && halo.missingDiscs == [2], "biblioteca no disco: falta o disco 2 (\(halo.missingDiscs))")
        check(halo.size == Int64(0xA000 + mb), "biblioteca no disco: tamanho com a pasta .data (\(halo.size ?? -1))")
    } else {
        check(false, "biblioteca no disco: Halo 3 não apareceu")
    }
    if let xbla = byName["58410A0E"].map(DiskLibrary.readDetails) {
        check(xbla.kind == .package(0xD_0000) && xbla.shortType == "XBLA" && xbla.missingDiscs.isEmpty, "biblioteca no disco: XBLA")
        check(xbla.size == Int64(2 * mb), "biblioteca no disco: tamanho do XBLA")
    } else {
        check(false, "biblioteca no disco: Castle Crashers não apareceu")
    }
    if let extracted = byName["Meu Jogo"].map(DiskLibrary.readDetails) {
        check(extracted.kind == .extracted && extracted.problem != nil, "biblioteca no disco: jogo extraído sem Title ID avisa")
        check(extracted.size == 304 + 700, "biblioteca no disco: tamanho do jogo extraído (\(extracted.size ?? -1))")
    } else {
        check(false, "biblioteca no disco: jogo extraído não apareceu")
    }

    // sem nada: disco recém-formatado
    let empty = tmp.appendingPathComponent("VAZIO")
    try fm.createDirectory(at: empty, withIntermediateDirectories: true)
    check(try DiskLibrary.find(in: empty.path, exploitFolders: folders).games.isEmpty, "biblioteca no disco: disco vazio")
}
