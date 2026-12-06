// Testes do Aurora.swift: formato .asset, banco Content.db, datas e gravação das imagens.
// Com AURORA_FIXTURES=<pasta fixtures/codec do AuroraAssetEditor>, confere também contra os arquivos
// gerados pela biblioteca original do Aurora.
import Foundation
import CoreGraphics
import ImageIO
import CryptoKit
import SQLite3

func auroraTests(tmp: URL) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)

    // Cabeçalho da textura (valores da biblioteca do Aurora para 256×256)
    check(hex(AuroraTexture.header(width: 256, height: 256, format: .dxt5))
          == "0000000300000001000000000000000000000000ffff0000ffff00000200000200000054001fe0ff00000d100000000000000a00",
          "aurora: cabeçalho DXT 256×256")
    check(hex(AuroraTexture.header(width: 256, height: 256, format: .argb))
          == "0000000300000001000000000000000000000000ffff0000ffff00000200000200000086001fe0ff00000c140000000000000a00",
          "aurora: cabeçalho ARGB 256×256")
    // Tamanhos gravados (tabela do Aurora Asset Editor)
    let sizes: [(Int, Int, AuroraTexture.Format, Int)] = [
        (900, 600, .dxt5, 655_360), (900, 600, .argb, 2_334_720), (1280, 720, .dxt5, 983_040),
        (1000, 562, .dxt5, 655_360), (420, 95, .dxt5, 65_536), (64, 64, .dxt5, 16_384), (1280, 720, .argb, 3_768_320)]
    for (w, h, f, n) in sizes {
        check(AuroraTexture.layout(width: w, height: h, format: f).paddedLength == n, "aurora: \(w)×\(h) \(f) ocupa \(n) bytes")
    }

    // DXT5: comprimir e ler de volta fica perto do original
    var grad = RGBAImage(width: 130, height: 70, fill: (0, 0, 0, 255))
    for y in 0..<70 { for x in 0..<130 {
        let i = (y * 130 + x) * 4
        grad.pixels[i] = UInt8(x * 255 / 129); grad.pixels[i + 1] = UInt8(y * 255 / 69); grad.pixels[i + 2] = UInt8((x + y) % 256)
    } }
    let (gh, gd) = AuroraTexture.encode(grad, format: .dxt5)
    let back = AuroraTexture.decode(header: gh, data: gd)
    check(back.map { meanError($0, grad) < 4 } == true, "aurora: DXT5 de um degradê volta com erro médio \(back.map { String(format: "%.2f", meanError($0, grad)) } ?? "-")")
    let (ah, ad) = AuroraTexture.encode(grad, format: .argb)
    check(AuroraTexture.decode(header: ah, data: ad) == grad, "aurora: ARGB volta idêntico")
    let flat = RGBAImage(width: 8, height: 8, fill: (10, 200, 30, 255))
    let (fh, fd) = AuroraTexture.encode(flat, format: .dxt5)
    check(AuroraTexture.decode(header: fh, data: fd).map { meanError($0, flat) < 3 } == true, "aurora: DXT5 de cor única")

    // Arquivo .asset: capa + 2 screenshots
    var file = AuroraAssetFile()
    file.set(AuroraAssetFile.cover, RGBAImage(width: 900, height: 600, fill: (200, 0, 0, 255)))
    file.set(AuroraAssetFile.firstScreenshot, RGBAImage(width: 1000, height: 562, fill: (0, 200, 0, 255)))
    file.set(AuroraAssetFile.firstScreenshot + 1, RGBAImage(width: 1000, height: 562, fill: (0, 0, 200, 255)))
    let bytes = [UInt8](file.data)
    func u32(_ o: Int) -> UInt32 { UInt32(bytes[o]) << 24 | UInt32(bytes[o + 1]) << 16 | UInt32(bytes[o + 2]) << 8 | UInt32(bytes[o + 3]) }
    check(u32(0) == 0x52584541 && u32(4) == 1, "asset: RXEA versão 1")
    check(u32(8) == 655_360 * 3 && bytes.count == 2048 + 655_360 * 3, "asset: tamanho dos dados")
    check(u32(12) == (1 << 2 | 1 << 5 | 1 << 6) && u32(16) == 2, "asset: entradas usadas e 2 screenshots")
    check(u32(20 + 2 * 64) == 0 && u32(20 + 5 * 64) == 655_360 && u32(20 + 6 * 64) == 1_310_720, "asset: posições das imagens")
    let parsed = AuroraAssetFile.parse(file.data)
    check(parsed.map { Set($0.entries.keys) == [2, 5, 6] && $0.entries[5]!.data == file.entries[5]!.data } == true, "asset: lê de volta")
    check(AuroraAssetFile.parse(Data("nada".utf8)) == nil, "asset: rejeita lixo")

    // Datas no formato do banco
    check(AuroraDate.style(from: ["2007-09-25", "", "2010-11-09"]) == .ymdDash(padded: true), "data: aaaa-mm-dd")
    check(AuroraDate.style(from: ["09/25/2007"]) == .mdy(padded: true), "data: mm/dd/aaaa")
    check(AuroraDate.style(from: ["25/09/2007", "01/02/2010"]) == .dmy(padded: true), "data: dd/mm/aaaa")
    check(AuroraDate.style(from: ["01/02/2010"]) == nil, "data: ambígua → não adivinha")
    check(AuroraDate.style(from: ["", "  "]) == nil, "data: sem exemplos → não adivinha")
    check(AuroraDate.style(from: ["9/5/2007", "12/25/2008"]) == .mdy(padded: false), "data: sem zero à esquerda")
    let halo = GameMetadata.utc.date(from: DateComponents(year: 2007, month: 9, day: 5))!
    check(AuroraDate.format(halo, yearOnly: false, style: .ymdDash(padded: true)) == "2007-09-05", "data: grava 2007-09-05")
    check(AuroraDate.format(halo, yearOnly: false, style: .dmy(padded: true)) == "05/09/2007", "data: grava 05/09/2007")
    check(AuroraDate.format(halo, yearOnly: true, style: .ymdDash(padded: true)) == nil, "data: só o ano não vira data inventada")
    check(AuroraDate.format(halo, yearOnly: true, style: .year) == "2007", "data: só o ano")

    // Disco de mentira com o Aurora e um Content.db com as colunas do Aurora
    let vol = tmp.appendingPathComponent("XBOX", isDirectory: true)
    let dbDir = vol.appendingPathComponent("Aurora/Data/DataBases", isDirectory: true)
    try fm.createDirectory(at: dbDir, withIntermediateDirectories: true)
    try fm.createDirectory(at: vol.appendingPathComponent("Games"), withIntermediateDirectories: true)
    let dbURL = dbDir.appendingPathComponent("Content.db")
    try makeContentDB(dbURL)
    let lib = AuroraLibrary.find(onVolume: vol)
    check(lib?.root.lastPathComponent == "Aurora", "aurora: encontrado em XBOX/Aurora")
    check(AuroraLibrary.find(onVolume: tmp.appendingPathComponent("vazio")) == nil, "aurora: disco sem Aurora")
    guard let lib else { return }
    let items = try lib.items()
    check(items.map(\.titleID) == ["4D5307D5", "415608C3", "FFFE07D1", "00000000"], "banco: Title IDs em hexadecimal (\(items.map(\.titleID)))")
    check(items.map(\.isGame) == [true, true, false, false], "banco: entrada sem Title ID ou de sistema (FFFE07D1) não é jogo")
    check(items[0].folderName == "4D5307D5_00000003", "banco: pasta do jogo \(items[0].folderName)")
    check(items[1].text(.description) == "Já tem", "banco: lê a descrição")
    check(lib.assetURL(.cover, for: items[0]).path.hasSuffix("XBOX/Aurora/Data/GameData/4D5307D5_00000003/GC4D5307D5.asset"),
          "banco: caminho da capa")

    let updates = [AuroraLibrary.Update(id: 3, field: .description, value: "Descrição nova"),
                   AuroraLibrary.Update(id: 3, field: .developer, value: "Epic Games"),
                   AuroraLibrary.Update(id: 26, field: .description, value: "NÃO PODE TROCAR"),
                   AuroraLibrary.Update(id: 26, field: .publisher, value: "Activision")]
    let changed = try AuroraLibrary.apply(updates, database: dbURL)
    let after = try AuroraLibrary.readItems(database: dbURL)
    check(changed == 3, "banco: 3 campos vazios preenchidos (\(changed))")
    check(after[0].text(.description) == "Descrição nova" && after[0].text(.developer) == "Epic Games", "banco: gravou descrição e desenvolvedora")
    check(after[1].text(.description) == "Já tem" && after[1].text(.publisher) == "Activision", "banco: não sobrescreve o que já existe")
    check(after[2] == items[2] && after[3] == items[3], "banco: outros jogos intactos")
    check(try sqliteValue(dbURL, "SELECT TitleName FROM ContentItems WHERE Id = 3") == "Gears of War", "banco: nome do jogo intacto")
    check(!fm.fileExists(atPath: dbURL.path + "-journal"), "banco: sem arquivo de journal sobrando")

    // Cópia de segurança fora do disco
    let backups = tmp.appendingPathComponent("backups")
    let backup = try lib.backupDatabase(volumeName: "XBOX", in: backups)
    check(fm.contentsEqual(atPath: backup.path, andPath: dbURL.path), "banco: cópia de segurança igual ao original")

    // Gravar as imagens de um jogo
    let gears = after[0]
    check(!lib.hasAsset(.cover, for: gears), "asset: ainda sem capa")
    let wrap = png(900, 600, (0.2, 0.3, 0.8)), front = png(219, 300, (0.9, 0.1, 0.1))
    var art = AuroraArt(cover: wrap, background: png(1280, 720, (0, 0.5, 0)), icon: png(64, 64, (1, 1, 0)),
                        banner: png(420, 95, (0, 1, 1)), screenshots: [png(1000, 562, (0.5, 0.5, 0.5)), png(800, 450, (0.1, 0.1, 0.1))])
    let written = try lib.write(art, for: gears, missing: Set(AuroraLibrary.AssetKind.allCases))
    check(written == ["capa", "fundo", "ícone", "2 screenshots"], "asset: gravou \(written)")
    check(AuroraLibrary.AssetKind.allCases.allSatisfy { lib.hasAsset($0, for: gears) }, "asset: os 4 arquivos estão lá")
    let coverFile = (try? Data(contentsOf: lib.assetURL(.cover, for: gears))).flatMap(AuroraAssetFile.parse)
    let coverImg = coverFile?.entries[AuroraAssetFile.cover].flatMap { AuroraTexture.decode(header: $0.header, data: $0.data) }
    check(coverImg.map { $0.width == 900 && $0.height == 600 && abs(Int($0.pixels[2]) - 204) < 8 } == true, "asset: capa 900×600 com a cor certa")
    let shots = (try? Data(contentsOf: lib.assetURL(.screenshots, for: gears))).flatMap(AuroraAssetFile.parse)
    check(shots.flatMap { $0.entries[6].flatMap { AuroraTexture.describe(header: $0.header) } }.map { $0.width == 1000 && $0.height == 562 } == true,
          "asset: screenshot redimensionada para 1000×562")
    let leftovers = (try? fm.subpathsOfDirectory(atPath: lib.gameData.path))?.filter { $0.hasSuffix(".part") } ?? ["?"]
    check(leftovers.isEmpty, "asset: nenhum arquivo .part sobrando")

    // Só a frente da caixa: o app monta a caixa inteira, com a frente à direita
    art = AuroraArt(coverFrontOnly: front)
    let cod = after[1]
    _ = try lib.write(art, for: cod, missing: [.cover])
    let codCover = (try? Data(contentsOf: lib.assetURL(.cover, for: cod))).flatMap(AuroraAssetFile.parse)?
        .entries[AuroraAssetFile.cover].flatMap { AuroraTexture.decode(header: $0.header, data: $0.data) }
    if let c = codCover {
        let right = (300 * 900 + 800) * 4, left = (300 * 900 + 100) * 4
        check(c.pixels[right] > 200 && c.pixels[left] < 100, "capa: frente à direita, verso escurecido (\(c.pixels[right]), \(c.pixels[left]))")
    } else {
        check(false, "capa: montada a partir da frente")
    }
    check(!lib.hasAsset(.background, for: cod), "asset: só grava o que faltava")
}

/// Confere contra os arquivos gerados pela biblioteca original do Aurora (AuroraAsset.dll).
func auroraFixtureTests(_ dir: URL) {
    guard let manifest = try? String(contentsOf: dir.appendingPathComponent("manifest.toml"), encoding: .utf8) else {
        check(false, "referência: manifest.toml em \(dir.path)"); return
    }
    var fixtures: [[String: String]] = []
    for chunk in manifest.components(separatedBy: "[[fixture]]").dropFirst() {
        var f: [String: String] = [:]
        for line in chunk.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2 { f[parts[0]] = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
        }
        fixtures.append(f)
    }
    var headerOK = 0, headerTotal = 0, argbOK = 0, argbTotal = 0, invisibleOnly = 0
    var dxtWorst = 0.0, smoothWorst = 0.0, dxtLines: [String] = []
    // imagens lisas (não ruído aleatório), onde um DXT bem lido fica perto do original
    let smooth: Set<String> = ["grad", "sines", "near_black", "near_white", "ph_cover", "ph_background", "ph_screenshot", "ph_banner", "ph_icon"]
    var decodeMax = 0, decodeTotal = 0
    for f in fixtures {
        guard let name = f["name"], let w = f["width"].flatMap({ Int($0) }), let h = f["height"].flatMap({ Int($0) }) else { continue }
        for (key, format) in [("dxt_header", AuroraTexture.Format.dxt5), ("argb_header", .argb)] {
            guard let expected = f[key] else { continue }
            headerTotal += 1
            if hex(AuroraTexture.header(width: w, height: h, format: format)) == expected { headerOK += 1 }
            else if headerTotal - headerOK <= 3 { print("      cabeçalho diferente: \(name) \(w)×\(h) \(format)") }
        }
        guard let pngData = try? Data(contentsOf: dir.appendingPathComponent("inputs/\(name).png")),
              let cg = AuroraImage.load(pngData), let input = AuroraImage.rgba(cg, width: w, height: h) else { continue }
        // ARGB: byte a byte igual ao da biblioteca do Aurora
        if let sha = f["argb_video_sha256"] {
            argbTotal += 1
            let mine = AuroraTexture.encodeARGB(input)
            if SHA256.hash(data: mine).map({ String(format: "%02x", $0) }).joined() == sha {
                argbOK += 1
            } else if let theirs = try? Data(contentsOf: dir.appendingPathComponent("argb/\(name).vid")),
                      onlyInvisibleDiffer(mine, [UInt8](theirs)) {
                // o leitor de PNG do macOS zera a cor de pixels 100% transparentes; o Xbox não mostra esses pixels
                argbOK += 1; invisibleOnly += 1
            } else {
                print("      ARGB diferente: \(name)")
            }
        }
        // DXT: ler o arquivo da biblioteca do Aurora e comparar com a nossa compressão
        if let vid = try? Data(contentsOf: dir.appendingPathComponent("dxt/\(name).vid")),
           let header = f["dxt_header"].map(unhex),
           let theirs = AuroraTexture.decode(header: header, data: [UInt8](vid)) {
            let (mh, md) = AuroraTexture.encode(input, format: .dxt5)
            if let ours = AuroraTexture.decode(header: mh, data: md) {
                let e1 = meanError(theirs, input, opaqueOnly: true), e2 = meanError(ours, input, opaqueOnly: true)
                if smooth.contains(name) { smoothWorst = max(smoothWorst, e1) }
                dxtWorst = max(dxtWorst, e2 - e1)
                dxtLines.append(String(format: "%@ %.1f/%.1f", name, e2, e1))
            }
            if let ref = try? Data(contentsOf: dir.appendingPathComponent("decoded/\(name).dxt.rgba")), ref.count == w * h * 4 {
                let refImg = RGBAImage(width: w, height: h, pixels: [UInt8](ref))
                decodeTotal += 1
                decodeMax = max(decodeMax, maxDiff(theirs, refImg, opaqueOnly: true))
            }
        }
    }
    check(headerTotal >= 40 && headerOK == headerTotal, "referência: cabeçalhos iguais aos do Aurora em \(headerOK) de \(headerTotal) casos")
    check(argbTotal > 15 && argbOK == argbTotal,
          "referência: ARGB byte a byte igual em \(argbOK) de \(argbTotal) imagens (\(invisibleOnly) só difere em pixels invisíveis)")
    check(!dxtLines.isEmpty && smoothWorst < 5, "referência: DXT do Aurora lido corretamente (erro médio até \(String(format: "%.1f", smoothWorst)) em imagens lisas)")
    check(!dxtLines.isEmpty && dxtWorst < 3, "referência: nossa compressão DXT no nível da do Aurora (pior diferença \(String(format: "%+.1f", dxtWorst)))")
    print("      nosso/Aurora: " + dxtLines.joined(separator: ", "))
    check(decodeTotal > 0 && decodeMax <= 2, "referência: leitura DXT igual à do Aurora (±\(decodeMax)) em \(decodeTotal) imagens")
}

/// Rede: baixa as imagens de um jogo real e monta os .asset.
func auroraWebTests(_ fetcher: MetadataFetcher, tmp: URL) async {
    do {
        let art = try await fetcher.auroraArt(titleID: "4D5307D5", cover: true, background: true, iconBanner: true, screenshots: 3)
        let s = { (d: Data?) in d.flatMap(CoverImage.size).map { "\($0.0)×\($0.1)" } ?? "-" }
        check(art.cover.flatMap(CoverImage.size).map { $0 == (900, 600) } == true, "web aurora: caixa inteira do Xbox Unity \(s(art.cover))")
        check(art.background.flatMap(CoverImage.size).map { $0 == (1280, 720) } == true, "web aurora: fundo \(s(art.background))")
        check(art.icon.flatMap(CoverImage.size).map { $0 == (64, 64) } == true && art.banner.flatMap(CoverImage.size).map { $0 == (420, 95) } == true,
              "web aurora: ícone \(s(art.icon)) e banner \(s(art.banner))")
        check(art.screenshots.count == 3, "web aurora: 3 screenshots \(art.screenshots.first.flatMap(CoverImage.size).map { "\($0.0)×\($0.1)" } ?? "-")")
        let lib = AuroraLibrary(root: tmp.appendingPathComponent("web/Aurora"))
        let item = AuroraLibrary.Item(id: 7, titleID: "4D5307D5", name: "Gears of War", fields: [:])
        let t = Date()
        let written = try lib.write(art, for: item, missing: Set(AuroraLibrary.AssetKind.allCases))
        check(written.count == 4, "web aurora: \(written.joined(separator: ", ")) em \(String(format: "%.1f", Date().timeIntervalSince(t)))s")
        let none = try await fetcher.auroraArt(titleID: "0000ABCD", cover: true, background: true, iconBanner: true, screenshots: 3)
        check(none.cover == nil && none.coverFrontOnly == nil && none.background == nil, "web aurora: jogo desconhecido → nada")
    } catch {
        check(false, "web aurora: \(error.localizedDescription)")
    }
}

// MARK: - Ajudantes

/// As diferenças são só na cor (não no alfa) de pixels com alfa 0.
func onlyInvisibleDiffer(_ a: [UInt8], _ b: [UInt8]) -> Bool {
    guard a.count == b.count else { return false }
    for i in stride(from: 0, to: a.count, by: 4) where a[i..<i + 4] != b[i..<i + 4] {
        if a[i] != 0 || b[i] != 0 { return false } // ARGB: o byte 0 é o alfa
    }
    return true
}

func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }

func unhex(_ s: String) -> [UInt8] {
    var out: [UInt8] = []
    var i = s.startIndex
    while i < s.endIndex, let j = s.index(i, offsetBy: 2, limitedBy: s.endIndex) {
        out.append(UInt8(s[i..<j], radix: 16) ?? 0); i = j
    }
    return out
}

func meanError(_ a: RGBAImage, _ b: RGBAImage, opaqueOnly: Bool = false) -> Double {
    var sum = 0, n = 0
    for p in 0..<(a.width * a.height) where !opaqueOnly || (a.pixels[p * 4 + 3] == 255 && b.pixels[p * 4 + 3] == 255) {
        for c in 0..<3 { sum += abs(Int(a.pixels[p * 4 + c]) - Int(b.pixels[p * 4 + c])) }
        n += 3
    }
    return n == 0 ? 0 : Double(sum) / Double(n)
}

func maxDiff(_ a: RGBAImage, _ b: RGBAImage, opaqueOnly: Bool) -> Int {
    var m = 0
    for p in 0..<(a.width * a.height) where !opaqueOnly || (a.pixels[p * 4 + 3] == 255 && b.pixels[p * 4 + 3] == 255) {
        for c in 0..<4 { m = max(m, abs(Int(a.pixels[p * 4 + c]) - Int(b.pixels[p * 4 + c]))) }
    }
    return m
}

func png(_ w: Int, _ h: Int, _ rgb: (CGFloat, CGFloat, CGFloat)) -> Data {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(CGColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    let out = NSMutableData()
    let dst = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dst, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(dst)
    return out as Data
}

/// Content.db com as colunas da tabela ContentItems do Aurora 0.7.
func makeContentDB(_ url: URL) throws {
    let cols = ["Id INTEGER PRIMARY KEY AUTOINCREMENT", "Directory TEXT", "Executable TEXT", "TitleId INTEGER", "MediaId INTEGER",
                "BaseVersion INTEGER", "DiscNum INTEGER", "DiscsInSet INTEGER", "TitleName TEXT", "Description TEXT",
                "Publisher TEXT", "Developer TEXT", "LiveRating REAL", "LiveRaters INTEGER", "ReleaseDate TEXT", "GenreFlag INTEGER",
                "ContentFlags INTEGER", "Hash TEXT", "GameCapsOnline INTEGER", "GameCapsOffline INTEGER", "GameCapsFlags INTEGER",
                "FileType INTEGER", "ContentType INTEGER", "ContentGroup INTEGER", "DefaultGroup INTEGER", "DateAdded INTEGER",
                "FoundAtDepth INTEGER", "SystemLink INTEGER", "ScanPathId INTEGER", "CaseIndex INTEGER"]
    try? FileManager.default.removeItem(at: url)
    var db: OpaquePointer?
    guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw AppError("sqlite") }
    defer { sqlite3_close(db) }
    let sql = """
    CREATE TABLE ContentItems (\(cols.joined(separator: ", ")));
    INSERT INTO ContentItems (Id, Directory, TitleId, TitleName, Description, Publisher, Developer, ReleaseDate)
      VALUES (3, '\\Games\\Gears of War\\4D5307D5', 1297287125, 'Gears of War', '', NULL, '', '');
    INSERT INTO ContentItems (Id, Directory, TitleId, TitleName, Description, Publisher, Developer, ReleaseDate)
      VALUES (26, '\\Games\\Black Ops II\\415608C3', 1096157379, 'Call of Duty: Black Ops II', 'Já tem', '', 'Treyarch', '2012-11-13');
    INSERT INTO ContentItems (Id, TitleId, TitleName, Description) VALUES (27, -129071, 'Aurora', 'x');
    INSERT INTO ContentItems (Id, TitleId, TitleName, Description) VALUES (28, 0, 'Homebrew', '');
    """
    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw AppError(String(cString: sqlite3_errmsg(db))) }
}

func sqliteValue(_ url: URL, _ sql: String) throws -> String {
    try SQLiteDB(url, writable: false).rows(sql) { $0.text(0) }.first ?? ""
}
