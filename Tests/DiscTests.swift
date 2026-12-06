import Foundation

/// ISO de Xbox 360 pequeno, mas de verdade (o mesmo que o app usa para perguntar o nome ao iso2god).
func makeFakeXboxISO(at url: URL, titleID: UInt32, mediaID: UInt32, disc: UInt8, of count: UInt8,
                     partition: Int = 0, extraFiles: [String] = []) throws {
    try XboxDisc.stubISO(titleID: titleID, mediaID: mediaID, disc: disc, of: count, partition: partition, extraFiles: extraFiles)
        .write(to: url)
}

/// Testes dos jogos de mais de um disco: leitura do disco, conversão de dois discos na mesma pasta e cópia só do disco novo.
func discTests(exe: URL?, tmp: URL) async throws {
    let fm = FileManager.default
    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmp) }

    // Leitura do disco (sem o iso2god)
    let d1 = tmp.appendingPathComponent("Jogo (Disc 1).iso"), d2 = tmp.appendingPathComponent("Jogo (Disc 2).iso")
    try makeFakeXboxISO(at: d1, titleID: 0x4D53_0910, mediaID: 0x1111_AAAA, disc: 1, of: 2, extraFiles: ["$SystemUpdate", "nxeart"])
    try makeFakeXboxISO(at: d2, titleID: 0x4D53_0910, mediaID: 0x2222_BBBB, disc: 2, of: 2)
    let r1 = XboxDisc.read(iso: d1), r2 = XboxDisc.read(iso: d2)
    check(r1 == DiscInfo(titleID: "4D530910", mediaID: "1111AAAA", number: 1, count: 2), "disco: lê disco 1 de 2 (\(r1.map { "\($0.label) \($0.mediaID)" } ?? "-"))")
    check(r2?.label == "Disco 2 de 2" && r2?.mediaID == "2222BBBB" && r2?.isMultiDisc == true, "disco: lê disco 2 de 2")
    let xgd2 = tmp.appendingPathComponent("xgd2.iso")
    try makeFakeXboxISO(at: xgd2, titleID: 0x4541_080F, mediaID: 0x0BAD_F00D, disc: 1, of: 1, partition: 0xFD9_0000)
    check(XboxDisc.read(iso: xgd2).map { $0.titleID == "4541080F" && !$0.isMultiDisc } == true, "disco: partição XGD2 (jogo de um disco)")
    try? fm.removeItem(at: xgd2)
    let zero = DiscInfo(titleID: "X", mediaID: "Y", number: 0, count: 0)
    check(zero.number == 1 && zero.count == 1 && !zero.isMultiDisc, "disco: 0 de 0 vira 1 de 1")
    let garbage = tmp.appendingPathComponent("lixo.iso")
    try Data(repeating: 0x41, count: 0x30000).write(to: garbage)
    check(XboxDisc.read(iso: garbage) == nil, "disco: arquivo que não é ISO → nil")
    // começo de um ISO (o que o app lê de dentro de um compactado): sem o default.xex inteiro, não inventa nada
    let cut = tmp.appendingPathComponent("cortado.iso")
    try Data(try Data(contentsOf: d1).prefix(0x22 * 0x800 + 10)).write(to: cut)
    check(XboxDisc.read(iso: cut) == nil, "disco: ISO cortado antes do default.xex → nil")
    check(XboxDisc.missing(count: 2, have: [1]) == [2] && XboxDisc.missing(count: 3, have: [2]) == [1, 3]
          && XboxDisc.missing(count: 1, have: []) == [], "disco: quais faltam")
    check(XboxDisc.describe([2]) == "o disco 2" && XboxDisc.describe([1, 3]) == "os discos 1 e 3"
          && XboxDisc.describe([1, 2, 3]) == "os discos 1, 2 e 3", "disco: texto dos que faltam")
    check(XboxDisc.missing(count: 3, have: [1, 3]) == [2] && XboxDisc.missing(count: 4, have: [1, 2, 3, 4]) == [], "disco: 3 e 4 discos")

    // Só os arquivos de um disco na cópia
    let items: [FileCopier.Item] = [
        .init(rel: "00007000", isDir: true, size: 0),
        .init(rel: "00007000/1111AAAA", isDir: false, size: 10),
        .init(rel: "00007000/1111AAAA.data", isDir: true, size: 0),
        .init(rel: "00007000/1111AAAA.data/Data0000", isDir: false, size: 100),
        .init(rel: "00007000/2222BBBB", isDir: false, size: 10),
        .init(rel: "00007000/2222BBBB.data", isDir: true, size: 0),
        .init(rel: "00007000/2222BBBB.data/Data0000", isDir: false, size: 200),
    ]
    let only2 = FileCopier.only(disc: "2222BBBB", in: items)
    check(only2.map(\.rel) == ["00007000", "00007000/2222BBBB", "00007000/2222BBBB.data", "00007000/2222BBBB.data/Data0000"],
          "cópia: só o disco 2 (\(only2.map(\.rel)))")
    check(FileCopier.only(disc: "33333333", in: items).count == items.count, "cópia: disco que não está lá → copia tudo, como antes")

    guard let exe else { return }

    // Os dois discos convertidos pelo iso2god de verdade vão para a mesma pasta <TitleID>/00007000
    let out = tmp.appendingPathComponent("GOD")
    for iso in [d1, d2] {
        let runner = ProcessRunner()
        var lines: [String] = []
        for await l in try runner.start(executable: exe, arguments: [iso.path, out.path, "--game-title", "Jogo de Dois Discos"]) { lines.append(l) }
        check(runner.exitCode == 0, "iso2god: converteu \(iso.lastPathComponent) (\(Iso2God.errorMessage(from: lines) ?? "ok"))")
    }
    let titleDir = out.appendingPathComponent("4D530910")
    let found = XboxDisc.discs(inTitleFolder: titleDir)
    check(found.map(\.number) == [1, 2] && found.map(\.count) == [2, 2] && found.map(\.mediaID) == ["1111AAAA", "2222BBBB"],
          "iso2god: os dois discos lado a lado em 4D530910/00007000, com o número no cabeçalho (\(found.map(\.label)))")
    check(fm.fileExists(atPath: titleDir.appendingPathComponent("00007000/2222BBBB.data/Data0000").path), "iso2god: dados do disco 2")

    // Disco externo de mentira: o disco 1 já está em Games/<nome escolhido antes>
    let games = tmp.appendingPathComponent("XBOX/Games")
    let src = try FileCopier.scan(titleDir)
    let first = FileCopier.only(disc: "1111AAAA", in: src)
    let oldFolder = games.appendingPathComponent("Nome Antigo do Jogo/4D530910")
    try FileCopier.copy(items: first, from: titleDir, to: oldFolder, counter: ByteCounter(), cancel: CancelFlag())
    try fm.createDirectory(at: games.appendingPathComponent("Outro Jogo/41560855/00007000"), withIntermediateDirectories: true)
    let onDrive = XboxDisc.gameFolder(containing: "4D530910", in: games)
    check(onDrive?.folder.lastPathComponent == "Nome Antigo do Jogo" && onDrive?.discs.map(\.number) == [1],
          "disco externo: acha a pasta que já tem o disco 1 (\(onDrive?.folder.lastPathComponent ?? "-"))")
    check(XboxDisc.gameFolder(containing: "41560855", in: games) == nil, "disco externo: pasta sem cabeçalho de disco não conta")
    check(XboxDisc.gameFolder(containing: "4D530910", in: tmp.appendingPathComponent("nada")) == nil, "disco externo: sem pasta de jogos")

    // O disco 2 vai para a mesma pasta, sem copiar o disco 1 de novo; o espaço já usado pelo disco 1 não conta
    let second = FileCopier.only(disc: "2222BBBB", in: src)
    check(FileCopier.existingSize(second, at: oldFolder) == 0 && FileCopier.existingSize(first, at: oldFolder) == FileCopier.totalSize(first),
          "disco externo: espaço que falta conta só o disco novo")
    let counter = ByteCounter()
    try FileCopier.copy(items: second, from: titleDir, to: oldFolder, counter: counter, cancel: CancelFlag())
    check(counter.bytes == FileCopier.totalSize(second), "cópia: copiou só os bytes do disco 2")
    check(XboxDisc.discs(inTitleFolder: oldFolder).map(\.number) == [1, 2] && FileCopier.firstMismatch(second, at: oldFolder) == nil,
          "cópia: os dois discos juntos no disco externo")

    // Jogo de três discos (Final Fantasy XIII): convertidos fora de ordem, os três lado a lado
    let ff = tmp.appendingPathComponent("FF13")
    let ffISOs = (1...3).map { tmp.appendingPathComponent("FF13 (Disc \($0)).iso") }
    for (i, iso) in ffISOs.enumerated() {
        try makeFakeXboxISO(at: iso, titleID: 0x5351_07E4, mediaID: 0xF000_0000 + UInt32(i + 1), disc: UInt8(i + 1), of: 3)
    }
    check(ffISOs.compactMap { XboxDisc.read(iso: $0) }.map(\.label) == ["Disco 1 de 3", "Disco 2 de 3", "Disco 3 de 3"], "3 discos: lê os três")
    for iso in [ffISOs[2], ffISOs[0], ffISOs[1]] {
        let runner = ProcessRunner()
        for await _ in try runner.start(executable: exe, arguments: [iso.path, ff.path]) {}
        check(runner.exitCode == 0, "3 discos: iso2god converteu \(iso.lastPathComponent)")
    }
    let ffDir = ff.appendingPathComponent("535107E4")
    let ffDiscs = XboxDisc.discs(inTitleFolder: ffDir)
    check(ffDiscs.map(\.label) == ["Disco 1 de 3", "Disco 2 de 3", "Disco 3 de 3"], "3 discos: os três na mesma pasta (\(ffDiscs.map(\.label)))")
    let ffItems = try FileCopier.scan(ffDir)
    let only3 = FileCopier.only(disc: "F0000003", in: ffItems)
    check(only3.count == 4 && only3.allSatisfy { $0.rel == "00007000" || $0.rel.hasPrefix("00007000/F0000003") },
          "3 discos: cópia só do disco 3 (\(only3.map(\.rel)))")

    // Começo de um ISO com uma pasta perto do fim do disco (o disco 3 do L.A. Noire tem pastas a ~7 GB):
    // o iso2god falha, mas o default.xex está no começo e o jogo é identificado mesmo assim
    let head = tmp.appendingPathComponent("comeco-disco-3.iso")
    var bytes = [UInt8](XboxDisc.stubISO(titleID: 0x5351_07E4, mediaID: 0xF000_0003, disc: 3, of: 3, extraFiles: ["final"]))
    let entry = 0x21 * 0x800 // primeira entrada da raiz: "final" vira uma pasta no setor 0x37F000 (~7 GB)
    bytes.replaceSubrange((entry + 4)..<(entry + 8), with: [0x00, 0xF0, 0x37, 0x00])
    bytes.replaceSubrange((entry + 8)..<(entry + 12), with: [0x00, 0x08, 0x00, 0x00])
    bytes[entry + 12] = 0x10
    try Data(bytes).write(to: head)
    check(await Iso2God.dryRun(exe, iso: head).info == nil, "começo do ISO: o iso2god sozinho não lê (pasta depois do fim)")
    let id = await Iso2God.identify(partialISO: head, exe: exe)
    check(id?.0.titleID == "535107E4" && id?.0.name.isEmpty == false && id?.0.name != "(unknown)" && id?.1?.label == "Disco 3 de 3"
          && id?.1?.mediaID == "F0000003",
          "começo do ISO: identifica pelo default.xex (\(id.map { "\($0.0.name) [\($0.0.titleID)] \($0.1?.label ?? "-")" } ?? "nil"))")
    let byIso2god = await Iso2God.identify(partialISO: ffISOs[0], exe: exe)
    check(byIso2god?.0 == (await Iso2God.dryRun(exe, iso: ffISOs[0]).info) && byIso2god?.1?.number == 1,
          "começo do ISO: quando o iso2god lê, usa o que ele diz")
    let noXex = tmp.appendingPathComponent("sem-xex.iso")
    try Data(bytes.prefix(0x22 * 0x800)).write(to: noXex)
    check(await Iso2God.identify(partialISO: noXex, exe: exe) == nil, "começo do ISO: sem o default.xex → nil (lê mais do compactado)")
    let leftovers = (try? fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path))?.filter { $0.hasPrefix("iso2god-nome-") } ?? []
    check(leftovers.isEmpty, "começo do ISO: o ISO mínimo temporário foi apagado")
}
