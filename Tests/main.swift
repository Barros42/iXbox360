// Testes da lógica. Uso: tests <iso2god> <arquivo.iso | -> <pasta-temporária vazia> [--sem-internet] [--sem-imagem-de-disco] [--sem-ftp]
// Com "-" no lugar do ISO, os testes criam um ISO mínimo do Forza Motorsport 4 (o iso2god conhece o Title ID).
import Foundation
import CoreGraphics
import ImageIO

var failures = 0
func check(_ cond: Bool, _ msg: String) {
    print((cond ? "OK    " : "FALHA ") + msg)
    if !cond { failures += 1 }
}

// Nomes de pasta
check(Naming.folderName(for: "Call of Duty: Black Ops") == "Call of Duty Black Ops", "nome: dois-pontos")
check(Naming.folderName(for: "Batman: Arkham City™") == "Batman Arkham City", "nome: símbolo ™")
check(Naming.folderName(for: "Pokémon <Edição>?") == "Pokemon Edicao", "nome: acentos e símbolos")
check(Naming.folderName(for: "   ") == "Jogo", "nome: vazio")
check(Naming.folderName(for: String(repeating: "a", count: 60)).count == 42, "nome: limite de 42")
check(Naming.folderName(for: "Game. ") == "Game", "nome: ponto no final")

// Pasta escolhida no disco externo → caminho dentro do disco
let xbox = URL(fileURLWithPath: "/Volumes/XBOX", isDirectory: true)
check(Naming.relativePath(of: URL(fileURLWithPath: "/Volumes/XBOX/Games"), inside: xbox) == "Games", "pasta no disco: Games")
check(Naming.relativePath(of: URL(fileURLWithPath: "/Volumes/XBOX/Jogos/360/"), inside: xbox) == "Jogos/360", "pasta no disco: subpasta")
check(Naming.relativePath(of: URL(fileURLWithPath: "/Volumes/XBOX/"), inside: xbox) == "", "pasta no disco: raiz")
check(Naming.relativePath(of: URL(fileURLWithPath: "/Volumes/XBOX 1/Games"), inside: xbox) == nil, "pasta no disco: outro disco com nome parecido")
check(Naming.relativePath(of: URL(fileURLWithPath: "/Users/eu/Desktop"), inside: xbox) == nil, "pasta no disco: fora do disco")

// Leitura da saída do iso2god
let info = Iso2God.parseInfo(["The default number of threads was changed to 1", "extracting ISO metadata",
                              "Title ID: 41560855", "    Name: Call of Duty: Black Ops", "    Type: Games on Demand"])
check(info == GameInfo(titleID: "41560855", name: "Call of Duty: Black Ops", kind: "Games on Demand"), "dry-run: parse")
check(Iso2God.parseInfo(["Error: not an Xbox 360 ISO"]) == nil, "dry-run: ISO inválido")
check(Iso2God.errorMessage(from: ["Error: not an Xbox 360 ISO"]) == "not an Xbox 360 ISO", "mensagem de erro")
check(Iso2God.partProgress("writing part files: 28/44").map { $0 == (28, 44) } == true, "progresso: partes")
check(Iso2God.progress(from: "writing part files: 44/44") == 0.90, "progresso: 44/44 = 90%")
check(Iso2God.progress(from: "done") == 1, "progresso: done")
check(Iso2God.errorMessage(from: ["Error: No space left on device (os error 28)"]) == "Sem espaço no disco de destino", "erro: sem espaço traduzido")
check(Iso2God.errorMessage(from: ["Error: invalid ISO format"]) == "Não é um ISO de Xbox 360", "erro: ISO inválido traduzido")

// Tempo restante
check(remainingText(20) == "falta menos de 1 min", "restante: < 1 min")
check(remainingText(65) == "falta ~1 min", "restante: 1 min")
check(remainingText(4 * 60 + 10) == "faltam ~4 min", "restante: 4 min")
check(remainingText(65 * 60) == "faltam ~1 h 05 min", "restante: 1 h 05")
var clock = ProgressClock()
let t0 = Date()
check(clock.remaining(at: 0.10, now: t0) == nil, "relógio: primeira leitura só marca o início")
check(clock.remaining(at: 0.11, now: t0.addingTimeInterval(1)) == nil, "relógio: espera alguns segundos")
let eta = clock.remaining(at: 0.30, now: t0.addingTimeInterval(20)) ?? -1  // 20% em 20 s → 70% em 70 s
check(abs(eta - 70) < 0.01, "relógio: estimativa linear (\(eta))")
check(clock.remaining(at: 1, now: t0.addingTimeInterval(90)) == nil, "relógio: 100% não tem estimativa")

// Aurora (formato .asset, banco Content.db)
let auroraTmp = FileManager.default.temporaryDirectory.appendingPathComponent("aurora-testes-\(UUID().uuidString)")
do { try auroraTests(tmp: auroraTmp) } catch { check(false, "aurora: \(error.localizedDescription)") }
try? FileManager.default.removeItem(at: auroraTmp)
let auroraScriptTmp = FileManager.default.temporaryDirectory.appendingPathComponent("aurora-script-testes-\(UUID().uuidString)")
do { try auroraScriptTests(tmp: auroraScriptTmp) } catch { check(false, "aurora script: \(error.localizedDescription)") }
let archiveTmp = FileManager.default.temporaryDirectory.appendingPathComponent("compactados-testes-\(UUID().uuidString)")
do { try await archiveTests(tmp: archiveTmp) } catch { check(false, "compactados: \(error.localizedDescription)") }

let discTmp = FileManager.default.temporaryDirectory.appendingPathComponent("discos-testes-\(UUID().uuidString)")
let discExe = CommandLine.arguments.count >= 2 ? URL(fileURLWithPath: CommandLine.arguments[1]) : nil
do { try await discTests(exe: discExe, tmp: discTmp) } catch { check(false, "discos: \(error.localizedDescription)") }
let installTmp = FileManager.default.temporaryDirectory.appendingPathComponent("instalacao-testes-\(UUID().uuidString)")
do { try await installDiscTests(exe: discExe, tmp: installTmp) } catch { check(false, "instalação: \(error.localizedDescription)") }

let prepTmp = FileManager.default.temporaryDirectory.appendingPathComponent("ixbox360-testes-\(UUID().uuidString)")
do { try await prepTests(tmp: prepTmp) } catch { check(false, "iXbox360: \(error.localizedDescription)") }

let ftpTmp = FileManager.default.temporaryDirectory.appendingPathComponent("ftp-testes-\(UUID().uuidString)")
do { try ftpTests(tmp: ftpTmp) } catch { check(false, "ftp: \(error.localizedDescription)") }

let libraryTmp = FileManager.default.temporaryDirectory.appendingPathComponent("biblioteca-testes-\(UUID().uuidString)")
do { try diskLibraryTests(tmp: libraryTmp) } catch { check(false, "biblioteca no disco: \(error.localizedDescription)") }
try? FileManager.default.removeItem(at: libraryTmp)

if let dir = ProcessInfo.processInfo.environment["AURORA_FIXTURES"] {
    auroraFixtureTests(URL(fileURLWithPath: dir))
}

let args = CommandLine.arguments
guard args.count >= 4 else { print("faltam argumentos"); exit(1) }
let exe = URL(fileURLWithPath: args[1])
var iso = args[2]
let tmp = URL(fileURLWithPath: args[3])
let fm = FileManager.default
if iso == "-" {
    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    let stub = tmp.appendingPathComponent("teste-forza.iso")
    try XboxDisc.stubISO(titleID: 0x4D530910, mediaID: 0x1A2B3C4D, disc: 1, of: 1).write(to: stub)
    iso = stub.path
}

// iso2god real (dry-run)
let runner = ProcessRunner()
let stream = try runner.start(executable: exe, arguments: ["--dry-run", iso, tmp.path])
var lines: [String] = []
for await l in stream { lines.append(l) }
let real = Iso2God.parseInfo(lines)
// Qualquer ISO de Xbox 360 serve: confere só que veio um Title ID de 8 dígitos hexadecimais e um nome.
check(runner.exitCode == 0 && real?.titleID.range(of: "^[0-9A-F]{8}$", options: .regularExpression) != nil && real?.name.isEmpty == false,
      "dry-run real: \(real?.name ?? "-") [\(real?.titleID ?? "-")]")

// Arquivo que não é ISO
let fake = tmp.appendingPathComponent("falso.iso")
try Data(repeating: 0, count: 4096).write(to: fake)
let r2 = ProcessRunner()
let s2 = try r2.start(executable: exe, arguments: ["--dry-run", fake.path, tmp.path])
var l2: [String] = []
for await l in s2 { l2.append(l) }
check(r2.exitCode != 0 && Iso2God.parseInfo(l2) == nil, "ISO falso rejeitado: \(Iso2God.errorMessage(from: l2) ?? "-")")

// Cópia: pula ._ e .DS_Store, copia o resto byte a byte
let appleDouble = Data([0x00, 0x05, 0x16, 0x07]) + Data(repeating: 0, count: 100)
let src = tmp.appendingPathComponent("src/41560855")
try fm.createDirectory(at: src.appendingPathComponent("00007000/ABC.data"), withIntermediateDirectories: true)
let payload = Data((0..<9_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
try payload.write(to: src.appendingPathComponent("00007000/ABC.data/Data0000"))
try Data("header".utf8).write(to: src.appendingPathComponent("00007000/ABC"))
try appleDouble.write(to: src.appendingPathComponent("00007000/._ABC"))
try Data().write(to: src.appendingPathComponent(".DS_Store"))
let items = try FileCopier.scan(src)
check(items.filter { !$0.isDir }.count == 2, "scan: 2 arquivos (lixo ignorado)")
let dst = tmp.appendingPathComponent("usb/Games/Jogo/41560855")
let counter = ByteCounter()
try FileCopier.copy(items: items, from: src, to: dst, counter: counter, cancel: CancelFlag())
check(counter.bytes == Int64(payload.count + 6), "cópia: contador de bytes")
check((try? Data(contentsOf: dst.appendingPathComponent("00007000/ABC.data/Data0000"))) == payload, "cópia: conteúdo idêntico")
check(!fm.fileExists(atPath: dst.appendingPathComponent("00007000/._ABC").path), "cópia: ._ não foi copiado")
check(!fm.fileExists(atPath: dst.appendingPathComponent(".DS_Store").path), "cópia: .DS_Store não foi copiado")

check(FileCopier.firstMismatch(items, at: dst) == nil, "conferência: cópia completa")
let truncated = tmp.appendingPathComponent("usb-trunc/41560855")
try FileCopier.copy(items: items, from: src, to: truncated, counter: ByteCounter(), cancel: CancelFlag())
let h = try FileHandle(forWritingTo: truncated.appendingPathComponent("00007000/ABC.data/Data0000"))
try h.truncate(atOffset: 1000); try h.close()
check(FileCopier.firstMismatch(items, at: truncated) == "00007000/ABC.data/Data0000", "conferência: detecta arquivo truncado")

// Desfazer gravação incompleta
let god = tmp.appendingPathComponent("rb/GOD")
let p1 = PartialOutput.snapshot([god, god.appendingPathComponent("41560855"), god.appendingPathComponent("41560855/00007000")])
try fm.createDirectory(at: god.appendingPathComponent("41560855/00007000/X.data"), withIntermediateDirectories: true)
check(p1.rollback() == 1 && !fm.fileExists(atPath: god.path), "desfazer: pasta criada agora é apagada inteira")
let inner = god.appendingPathComponent("41560855/00007000")
try fm.createDirectory(at: inner.appendingPathComponent("DISCO1.data"), withIntermediateDirectories: true)
try Data("d1".utf8).write(to: inner.appendingPathComponent("DISCO1"))
let p2 = PartialOutput.snapshot([god, god.appendingPathComponent("41560855"), inner])
try fm.createDirectory(at: inner.appendingPathComponent("DISCO2.data"), withIntermediateDirectories: true)
try Data("d2".utf8).write(to: inner.appendingPathComponent("DISCO2"))
check(p2.rollback() == 2, "desfazer: só os 2 itens novos")
check(fm.fileExists(atPath: inner.appendingPathComponent("DISCO1").path)
      && fm.fileExists(atPath: inner.appendingPathComponent("DISCO1.data").path), "desfazer: disco que já existia ficou")
check(!fm.fileExists(atPath: inner.appendingPathComponent("DISCO2").path), "desfazer: disco novo apagado")
check(PartialOutput.snapshot([god, inner]).rollback() == 0, "desfazer: nada novo, nada apagado")

// Cópia cancelada
let flag = CancelFlag(); flag.cancel()
do {
    try FileCopier.copy(items: items, from: src, to: tmp.appendingPathComponent("usb2"), counter: ByteCounter(), cancel: flag)
    check(false, "cancelamento")
} catch is CancellationError { check(true, "cancelamento interrompe a cópia") }

// Limpeza do "disco externo"
let vol = tmp.appendingPathComponent("usb")
try appleDouble.write(to: vol.appendingPathComponent("._Games"))
try appleDouble.write(to: vol.appendingPathComponent("Games/._Jogo"))
try Data().write(to: vol.appendingPathComponent("Games/.DS_Store"))
try Data("não sou AppleDouble".utf8).write(to: vol.appendingPathComponent("._legitimo"))
try Data("x".utf8).write(to: vol.appendingPathComponent("_underline.txt"))
try fm.createDirectory(at: vol.appendingPathComponent(".fseventsd"), withIntermediateDirectories: true)
try fm.createDirectory(at: vol.appendingPathComponent(".Spotlight-V100"), withIntermediateDirectories: true)
try appleDouble.write(to: vol.appendingPathComponent(".Spotlight-V100/._dentro"))
let result = MacJunk.clean(volume: vol)
check(result.removed == 3 && result.failed == 0, "limpeza: 3 removidos (removidos: \(result.removed))")
check(fm.fileExists(atPath: vol.appendingPathComponent("._legitimo").path), "limpeza: ._ que não é do macOS foi mantido")
check(fm.fileExists(atPath: vol.appendingPathComponent("_underline.txt").path), "limpeza: arquivo com _ normal mantido")
check(!fm.fileExists(atPath: vol.appendingPathComponent(".fseventsd").path), "limpeza: .fseventsd removida")
check(fm.fileExists(atPath: vol.appendingPathComponent(".Spotlight-V100/._dentro").path), "limpeza: não entra em .Spotlight-V100")
check(fm.fileExists(atPath: dst.appendingPathComponent("00007000/ABC.data/Data0000").path), "limpeza: jogo intacto")

// Limpeza só da pasta do jogo (conversão direta no disco)
let vol2 = tmp.appendingPathComponent("usb2")
let game2 = vol2.appendingPathComponent("Games/Red Dead Redemption/5454082B/00007000")
try fm.createDirectory(at: game2.appendingPathComponent("2AAB34E2.data"), withIntermediateDirectories: true)
try Data("dados".utf8).write(to: game2.appendingPathComponent("2AAB34E2.data/Data0000"))
for p in ["._Games", "Games/._Red Dead Redemption", "Games/Red Dead Redemption/._5454082B",
          "Games/Red Dead Redemption/5454082B/00007000/2AAB34E2.data/._Data0000", "Games/._Outro Jogo"] {
    try appleDouble.write(to: vol2.appendingPathComponent(p))
}
let r2c = MacJunk.clean(folder: vol2.appendingPathComponent("Games/Red Dead Redemption"), upTo: vol2)
check(r2c.removed == 4 && r2c.failed == 0, "limpeza do jogo: os ._ do jogo e das pastas acima (removidos: \(r2c.removed))")
check(fm.fileExists(atPath: vol2.appendingPathComponent("Games/._Outro Jogo").path), "limpeza do jogo: não mexe em outro jogo")
check(fm.fileExists(atPath: game2.appendingPathComponent("2AAB34E2.data/Data0000").path), "limpeza do jogo: dados intactos")

// MARK: Capa e informações (sem internet)
let sampleXML = """
<?xml version="1.0" encoding="utf-8"?><feed xmlns:live="http://www.live.com/marketplace" xmlns="http://www.w3.org/2005/Atom">\
<live:totalItems>1</live:totalItems><entry><title>X</title><live:media><live:mediaType>1</live:mediaType>\
<live:reducedDescription>(Online Interactions Not Rated by the ESRB)  Uma   descrição.</live:reducedDescription>\
<live:releaseDate>2010-11-09T00:00:00</live:releaseDate><live:developer>Treyarch</live:developer>\
<live:publisher>Activision</live:publisher><live:fullTitle>Call of Duty®: Black Ops</live:fullTitle>\
<live:gameCapabilities><live:offlinePlayersMax>4</live:offlinePlayersMax><live:onlineMultiplayerMax>18</live:onlineMultiplayerMax>\
<live:onlineCoopPlayersMax>4</live:onlineCoopPlayersMax></live:gameCapabilities>\
<live:ratingAggregate>4.25</live:ratingAggregate><live:numberOfRatings>582947</live:numberOfRatings></live:media>\
<live:categories><live:category><live:categoryId>3000</live:categoryId><live:system>3000</live:system><live:name>Game Genres</live:name></live:category>\
<live:category><live:categoryId>3011</live:categoryId><live:system>3000</live:system><live:name>Shooter</live:name></live:category>\
<live:category><live:categoryId>3027</live:categoryId><live:system>3000</live:system><live:name>Xbox LIVE Games</live:name></live:category></live:categories>\
<live:images><live:image><live:relationshipType>27</live:relationshipType><live:fileUrl>http://x/banner.png</live:fileUrl></live:image>\
<live:image><live:relationshipType>33</live:relationshipType><live:fileUrl>http://x/boxartsm.jpg</live:fileUrl></live:image>\
<live:image><live:relationshipType>33</live:relationshipType><live:fileUrl>http://x/boxartlg.jpg</live:fileUrl></live:image></live:images>\
<live:slideShows><live:slideShow><live:image><live:fileUrl>http://x/screenlg1.jpg</live:fileUrl></live:image>\
<live:image><live:fileUrl>http://x/screenlg2.jpg</live:fileUrl></live:image></live:slideShow></live:slideShows></entry></feed>
"""
let parsed = XboxCatalog.parse(Data(sampleXML.utf8), titleID: "41560855")
check(parsed?.title == "Call of Duty: Black Ops", "catálogo: nome sem ® (\(parsed?.title ?? "-"))")
check(parsed?.year == "2010" && parsed?.releaseText == "9 de novembro de 2010", "catálogo: data (\(parsed?.releaseText ?? "-"))")
check(parsed?.companies == "Treyarch · Activision" && parsed?.genres == ["Tiro"], "catálogo: empresas e gênero em português")
check(parsed?.shortLine == "2010 · Treyarch · Activision · Tiro", "catálogo: linha curta")
check(parsed?.summary == "Uma descrição.", "catálogo: descrição limpa (\(parsed?.summary ?? "-"))")
check(parsed?.playersText == "1–4 jogadores, até 18 online", "catálogo: jogadores (\(parsed?.playersText ?? "-"))")
check(parsed?.rating == 4.25 && parsed?.ratingCount == 582947, "catálogo: nota")
check(parsed?.boxArtURL?.absoluteString == "http://x/boxartlg.jpg" && parsed?.screenshotURLs.count == 2, "catálogo: capa grande e 2 screenshots")
check(XboxCatalog.parse(Data("<feed><live:totalItems>0</live:totalItems></feed>".utf8), titleID: "X") == nil, "catálogo: jogo desconhecido → nil")
check(MetaText.cleanTitle("Full Game - Minecraft: Xbox 360 Edition") == "Minecraft: Xbox 360 Edition", "nome: tira 'Full Game -'")
check(MetaText.cleanTitle("Jogo Completo - Minecraft: Xbox 360 Edition") == "Minecraft: Xbox 360 Edition", "nome: tira 'Jogo Completo -'")
check(MetaText.normalized("Call of Duty®: Black Ops") == MetaText.normalized("call of duty – black ops"), "nome: comparação normalizada")
check(Wikidata.parseTime("+2007-09-25T00:00:00Z", precision: 11).map { GameMetadata.utc.component(.day, from: $0.0) == 25 && !$0.1 } == true,
      "wikidata: data completa")
check(Wikidata.parseTime("+2007-00-00T00:00:00Z", precision: 9).map { $0.1 } == true, "wikidata: só o ano")
check(XboxUnity.bestCoverID(Data(#"{"Covers":[{"CoverID":"9","Rating":"5","Official":"0"},{"CoverID":"41","Rating":"4","Official":"1"}]}"#.utf8)) == "41",
      "unity: prefere a capa oficial")

// Recorte da frente da capa (imagem larga 900×600 → 427×600)
let ctx = CGContext(data: nil, width: 900, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
ctx.setFillColor(CGColor(red: 0, green: 0.6, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 900, height: 600))
let wideData = NSMutableData()
let wideDst = CGImageDestinationCreateWithData(wideData, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(wideDst, ctx.makeImage()!, nil); CGImageDestinationFinalize(wideDst)
let front = CoverImage.frontCover(wideData as Data)
check(front.flatMap(CoverImage.size).map { $0 == (427, 600) } == true, "capa: recorta só a frente (\(front.flatMap(CoverImage.size).map { "\($0.0)×\($0.1)" } ?? "-"))")
check(!CoverImage.isImage(Data("<html>404</html>".utf8)), "capa: HTML não é imagem")

// MARK: Capa e informações (internet de verdade)
if CommandLine.arguments.contains("--sem-internet") {
    print("(testes de internet pulados)")
} else {
    let cache = tmp.appendingPathComponent("cache")
    let fetcher = MetadataFetcher(cacheDir: cache)
    let t1 = Date()
    let bo = await fetcher.lookup(titleID: "41560855", name: "Call of Duty: Black Ops", allowNetwork: true)
    let m = bo.metadata
    check(m?.title == "Call of Duty: Black Ops" && m?.developer == "Treyarch" && m?.publisher == "Activision" && m?.year == "2010",
          "web: Black Ops → \(m?.shortLine ?? "-") (\(String(format: "%.1f", Date().timeIntervalSince(t1)))s)")
    check(bo.cover.flatMap(CoverImage.size).map { $0.1 > $0.0 } == true && m?.coverSource == "Xbox Live",
          "web: capa oficial \(bo.cover.flatMap(CoverImage.size).map { "\($0.0)×\($0.1)" } ?? "-") de \(m?.coverSource ?? "-")")
    check(fm.fileExists(atPath: cache.appendingPathComponent("41560855/cover.jpg").path), "web: capa guardada no cache")
    let t2 = Date()
    let again = await fetcher.lookup(titleID: "41560855", name: "", allowNetwork: true)
    check(again.metadata == m && again.cover == bo.cover && Date().timeIntervalSince(t2) < 0.2, "web: segunda vez vem do cache, sem internet")
    let offline = await MetadataFetcher(cacheDir: cache).lookup(titleID: "41560855", name: "", allowNetwork: false)
    check(offline.metadata?.title == m?.title, "web: busca desligada ainda usa o cache")

    let halo = await fetcher.lookup(titleID: "4D5307E6", name: "Halo 3", allowNetwork: true)
    check(halo.metadata?.year == "2007" && halo.metadata?.releaseSource == "Wikidata",
          "web: Halo 3 → ano original \(halo.metadata?.year ?? "-") (\(halo.metadata?.releaseSource ?? "-")), catálogo dizia 2010")
    let mine = await fetcher.lookup(titleID: "584111F7", name: "Minecraft", allowNetwork: true)
    check(mine.metadata?.title == "Minecraft: Xbox 360 Edition" && mine.metadata?.year == "2012",
          "web: Minecraft → \(mine.metadata?.title ?? "-") \(mine.metadata?.year ?? "-") (não confunde com outra edição)")
    let none = await fetcher.lookup(titleID: "0000ABCD", name: "Jogo Que Nao Existe 123", allowNetwork: true)
    check(none.metadata == nil && none.cover == nil && !none.networkFailed, "web: jogo desconhecido → nada")

    // Xbox Unity (capa de reserva), direto
    let session = URLSession(configuration: .ephemeral)
    if let (info, _) = try? await session.data(from: XboxUnity.coverInfoURL(titleID: "41560855")),
       let id = XboxUnity.bestCoverID(info),
       let (img, _) = try? await session.data(from: XboxUnity.coverURL(id: id)),
       let cut = CoverImage.frontCover(img), let s = CoverImage.size(cut) {
        check(s.1 > s.0, "web: capa do Xbox Unity recortada para \(s.0)×\(s.1) (capa \(id))")
    } else {
        check(false, "web: Xbox Unity respondeu")
    }
}

if !CommandLine.arguments.contains("--sem-internet") {
    await auroraWebTests(MetadataFetcher(cacheDir: tmp.appendingPathComponent("cache-aurora")), tmp: tmp)
}

print(failures == 0 ? "\nTODOS OS TESTES PASSARAM" : "\n\(failures) FALHA(S)")
exit(failures == 0 ? 0 : 1)
