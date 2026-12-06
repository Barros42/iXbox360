// Testes do Aurora pela rede: a lista de jogos, as imagens e as descrições em /Game, num servidor FTP local que imita o do Aurora.
import Foundation

func auroraFTPUnitTests() {
    let entries = [FTPEntry(name: "gc4D5307D5.asset", isDir: false, size: 657_408, date: ""),
                   FTPEntry(name: "BK4D5307D5.asset", isDir: false, size: 2048, date: ""),
                   FTPEntry(name: "GL4D5307D5.asset", isDir: false, size: 30_000, date: ""),
                   FTPEntry(name: "SS4D5307D5.asset", isDir: true, size: 0, date: ""),
                   FTPEntry(name: "GC415608C3.asset", isDir: false, size: 657_408, date: "")]
    check(AuroraFTP.assetsPresent(in: entries, titleID: "4D5307D5") == [.cover, .iconBanner],
          "aurora ftp: imagens que o jogo já tem (o .asset vazio, de 2048 bytes, não conta; outro Title ID também não)")

    let sqlite = Data("SQLite format 3\0".utf8)
    check(AuroraFTP.isRollbackJournal(sqlite + Data([0x10, 0x00, 1, 1])), "aurora ftp: banco com journal comum pode ser trocado")
    check(!AuroraFTP.isRollbackJournal(sqlite + Data([0x10, 0x00, 2, 2])), "aurora ftp: banco em modo WAL não pode")
    check(!AuroraFTP.isRollbackJournal(Data(repeating: 1, count: 100)), "aurora ftp: arquivo que não é SQLite não pode")

    let busy = [FTPEntry(name: "Content.db", isDir: false, size: 900_000, date: ""),
                FTPEntry(name: "Content.db-wal", isDir: false, size: 0, date: ""),
                FTPEntry(name: "content.db-journal", isDir: false, size: 512, date: ""),
                FTPEntry(name: "Settings.db-wal", isDir: false, size: 512, date: "")]
    check(AuroraFTP.busyFiles(busy) == ["content.db-journal"], "aurora ftp: journal com dados ao lado do banco = Aurora gravando (\(AuroraFTP.busyFiles(busy)))")

    let item = AuroraLibrary.Item(id: 26, titleID: "415608C3", name: "Call of Duty: Black Ops II",
                                  fields: [.description: "", .developer: "Treyarch", .publisher: " ", .releaseDate: ""])
    let game = AuroraFTP.Game(item: item, assets: [.cover])
    check(game.missing(Set(AuroraFTP.Part.allCases)) == [.background, .iconBanner, .screenshots, .info], "aurora ftp: o que falta no jogo")
    check(game.missing([.cover]).isEmpty, "aurora ftp: só a capa pedida, e ele já tem")
    check(AuroraFTP.assetPath(.screenshots, for: item) == "/Game/Data/GameData/415608C3_0000001A/SS415608C3.asset", "aurora ftp: caminho das screenshots")

    var m = GameMetadata(titleID: "415608C3", title: "Black Ops II")
    m.summary = "Descrição"; m.developer = "Outra"; m.publisher = "Activision"
    m.releaseDate = GameMetadata.utc.date(from: DateComponents(year: 2012, month: 11, day: 13))
    let ups = AuroraLibrary.updates(for: item, from: m, dateStyle: .ymdDash(padded: true))
    check(ups == [.init(id: 26, field: .description, value: "Descrição"), .init(id: 26, field: .publisher, value: "Activision"),
                  .init(id: 26, field: .releaseDate, value: "2012-11-13")], "aurora: só os campos vazios recebem informação (\(ups))")
    check(AuroraLibrary.updates(for: item, from: m, dateStyle: nil).allSatisfy { $0.field != .releaseDate }, "aurora: sem formato de data, a data fica de fora")
    check(AuroraLibrary.updatesLabel(ups) == "descrição" && AuroraLibrary.updatesLabel(Array(ups.dropFirst())) == "informações"
          && AuroraLibrary.updatesLabel([]) == nil, "aurora: o que dizer no log")
}

func auroraFTPServerTests(tmp: URL, startServer: (URL) throws -> (Process, UInt16)) throws {
    let fm = FileManager.default
    let root = tmp.appendingPathComponent("xbox")
    let data = root.appendingPathComponent("Game/Data")
    let dbURL = data.appendingPathComponent("DataBases/Content.db")
    let gears = data.appendingPathComponent("GameData/4D5307D5_00000003")
    for d in [dbURL.deletingLastPathComponent(), gears, root.appendingPathComponent("Hdd1")] {
        try fm.createDirectory(at: d, withIntermediateDirectories: true)
    }
    try makeContentDB(dbURL)
    try Data(repeating: 0, count: 2048).write(to: gears.appendingPathComponent("GC4D5307D5.asset"))   // vazio: não tem capa
    try Data(repeating: 7, count: 10_000).write(to: gears.appendingPathComponent("BK4D5307D5.asset"))

    let (server, port) = try startServer(root)
    defer { server.terminate() }
    let client = FTPClient(host: "127.0.0.1", port: port, user: "xboxftp", password: "xboxftp")
    client.timeout = 5
    try client.connect()

    // a lista do Aurora
    let temp1 = tmp.appendingPathComponent("lista")
    var progress: [Int] = []
    var games = try client.auroraGames(temp: temp1, cancel: CancelFlag()) { i, _ in progress.append(i) }
    check(games.map(\.item.titleID) == ["415608C3", "4D5307D5"], "aurora ftp: só os jogos, em ordem de nome (\(games.map(\.item.titleID)))")
    check(progress == [1, 2], "aurora ftp: progresso por jogo (\(progress))")
    check(!fm.fileExists(atPath: temp1.path), "aurora ftp: a cópia do banco no Mac é apagada")
    guard games.count == 2 else { return }
    var cod = games[0], gow = games[1]
    check(gow.assets == [.background] && cod.assets.isEmpty, "aurora ftp: imagens de cada jogo (\(gow.assets), \(cod.assets))")
    check(!cod.hasInfo && !gow.hasInfo, "aurora ftp: os dois estão sem publisher ou descrição")

    // as imagens, numa pasta que o Aurora ainda não criou
    let art = AuroraArt(cover: png(900, 600, (0.2, 0.3, 0.8)), icon: png(64, 64, (1, 1, 0)), banner: png(420, 95, (0, 1, 1)),
                        screenshots: [png(1000, 562, (0.5, 0.5, 0.5))])
    let assets = art.assets([.cover, .background, .iconBanner, .screenshots])
    check(assets.map(\.label) == ["capa", "ícone", "1 screenshot"], "aurora ftp: fundo sem imagem fica de fora (\(assets.map(\.label)))")
    let counter = ByteCounter()
    try client.sendAuroraAssets(assets.map { (kind: $0.kind, data: $0.file.data) }, for: cod.item, counter: counter)
    let codDir = data.appendingPathComponent("GameData/415608C3_0000001A")
    let coverData = try? Data(contentsOf: codDir.appendingPathComponent("GC415608C3.asset"))
    check(coverData == assets[0].file.data, "aurora ftp: a capa chegou inteira na pasta nova do jogo")
    let cover = coverData.flatMap(AuroraAssetFile.parse)?.entries[AuroraAssetFile.cover].flatMap { AuroraTexture.describe(header: $0.header) }
    check(cover.map { $0.width == 900 && $0.height == 600 } == true, "aurora ftp: capa 900×600")
    check(counter.bytes == Int64(assets.reduce(0) { $0 + $1.file.data.count }), "aurora ftp: bytes mandados contados")
    games = try client.auroraGames(temp: tmp.appendingPathComponent("lista2"), cancel: CancelFlag())
    cod = games[0]; gow = games[1]
    check(cod.assets == [.cover, .iconBanner, .screenshots], "aurora ftp: lendo de novo, o jogo tem as imagens novas (\(cod.assets))")
    try client.sendAuroraAssets([(kind: .cover, data: assets[0].file.data)], for: gow.item)
    check((try? Data(contentsOf: gears.appendingPathComponent("GC4D5307D5.asset"))) == assets[0].file.data
          && (try? Data(contentsOf: gears.appendingPathComponent("BK4D5307D5.asset")))?.count == 10_000,
          "aurora ftp: o .asset vazio é substituído e o fundo que já estava lá fica")

    // as descrições no banco
    let before = try Data(contentsOf: dbURL)
    let backups = tmp.appendingPathComponent("backups")
    let temp2 = tmp.appendingPathComponent("banco")
    let ups = [AuroraLibrary.Update(id: 3, field: .description, value: "Descrição nova"),
               AuroraLibrary.Update(id: 26, field: .publisher, value: "Activision"),
               AuroraLibrary.Update(id: 26, field: .description, value: "NÃO PODE TROCAR")]
    let r = try client.updateAuroraDatabase(ups, temp: temp2, backupName: "Xbox360", backupFolder: backups, cancel: CancelFlag())
    check(r.changed == 2, "aurora ftp: 2 campos vazios preenchidos no Content.db do Xbox 360 (\(r.changed))")
    check(r.backup.flatMap { try? Data(contentsOf: $0) } == before, "aurora ftp: cópia de segurança igual ao banco de antes")
    check(r.backup?.lastPathComponent.hasPrefix("Content-Xbox360-") == true, "aurora ftp: nome da cópia (\(r.backup?.lastPathComponent ?? "-"))")
    check(try sqliteValue(dbURL, "SELECT Description FROM ContentItems WHERE Id = 3") == "Descrição nova", "aurora ftp: descrição gravada")
    check(try sqliteValue(dbURL, "SELECT Description || '|' || Publisher FROM ContentItems WHERE Id = 26") == "Já tem|Activision",
          "aurora ftp: não troca a descrição que já existe")
    check(try SQLiteDB(dbURL, writable: false).quickCheck(), "aurora ftp: banco íntegro no Xbox 360")
    let leftovers = (try? fm.contentsOfDirectory(atPath: dbURL.deletingLastPathComponent().path)) ?? []
    check(leftovers == ["Content.db"], "aurora ftp: nada sobrando ao lado do banco (\(leftovers))")
    check(!fm.fileExists(atPath: temp2.path), "aurora ftp: as cópias de trabalho no Mac são apagadas")
    games = try client.auroraGames(temp: tmp.appendingPathComponent("lista3"), cancel: CancelFlag())
    check(games.first?.item.text(.publisher) == "Activision", "aurora ftp: a lista lida de novo tem a publisher nova")

    // nada a mudar: o banco não é mandado de novo
    let same = try Data(contentsOf: dbURL)
    let none = try client.updateAuroraDatabase([AuroraLibrary.Update(id: 26, field: .description, value: "x")], temp: temp2,
                                               backupName: "Xbox360", backupFolder: backups, cancel: CancelFlag())
    check(try none.changed == 0 && Data(contentsOf: dbURL) == same, "aurora ftp: sem campo vazio, o banco fica como está")

    // o Aurora gravando (journal com dados): não troca
    let journal = URL(fileURLWithPath: dbURL.path + "-journal")
    try Data(repeating: 1, count: 512).write(to: journal)
    var refused = ""
    do { _ = try client.updateAuroraDatabase(ups, temp: temp2, backupName: "Xbox360", backupFolder: backups, cancel: CancelFlag()) }
    catch { refused = error.localizedDescription }
    check(try refused.contains("gravando") && Data(contentsOf: dbURL) == same, "aurora ftp: com o Aurora gravando, o banco não é trocado (\(refused))")
    try fm.removeItem(at: journal)

    // banco em modo WAL: não troca
    var wal = [UInt8](same)
    wal[18] = 2; wal[19] = 2
    try Data(wal).write(to: dbURL)
    refused = ""
    do { _ = try client.updateAuroraDatabase([AuroraLibrary.Update(id: 3, field: .developer, value: "Epic")], temp: temp2,
                                             backupName: "Xbox360", backupFolder: backups, cancel: CancelFlag()) }
    catch { refused = error.localizedDescription }
    check(try refused.contains("WAL") && Data(contentsOf: dbURL) == Data(wal), "aurora ftp: banco em modo WAL não é trocado (\(refused))")
    try same.write(to: dbURL)

    // sem o Aurora (Freestyle, ou outro FTP): mensagem clara
    try fm.moveItem(at: root.appendingPathComponent("Game"), to: root.appendingPathComponent("Outro"))
    var missing = ""
    do { _ = try client.auroraGames(temp: tmp.appendingPathComponent("lista4"), cancel: CancelFlag()) } catch { missing = error.localizedDescription }
    check(missing.contains("Aurora não foi encontrado") && client.isConnected, "aurora ftp: sem /Game, avisa que não achou o Aurora (\(missing))")
    try fm.moveItem(at: root.appendingPathComponent("Outro"), to: root.appendingPathComponent("Game"))
    client.disconnect()
}
