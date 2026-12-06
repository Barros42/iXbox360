// Capa e informações do jogo, buscadas na internet pelo Title ID.
//  • Catálogo da Xbox Live: nome, datas, desenvolvedora, publisher, gênero, nota, jogadores, capa e screenshots.
//  • Xbox Unity: capa de reserva (a arte da caixa inteira; aqui fica só a frente).
//  • Wikidata: data de lançamento original, quando o catálogo traz a data da versão Games on Demand.
// Só depende do Foundation/ImageIO, para poder ser testado fora do app.

import Foundation
import ImageIO
import UniformTypeIdentifiers

struct GameMetadata: Codable, Equatable {
    var titleID: String
    var title: String
    var releaseDate: Date?
    var releaseYearOnly = false
    var releaseSource: String?
    var developer: String?
    var publisher: String?
    var genres: [String] = []
    var summary: String?
    var rating: Double?
    var ratingCount: Int?
    var playersOffline: Int?
    var playersOnline: Int?
    var boxArtURL: URL?
    var screenshotURLs: [URL] = []
    var coverSource: String?
    // Artes que o Aurora usa (já no tamanho dele): fundo 1280×720, ícone 64×64, banner 420×95
    var backgroundURL: URL?
    var iconURL: URL?
    var bannerURL: URL?

    var year: String? {
        releaseDate.map { String(Self.utc.component(.year, from: $0)) }
    }

    /// "9 de novembro de 2010" ou só "2007", no idioma do app
    var releaseText: String? {
        guard let releaseDate else { return nil }
        if releaseYearOnly { return year }
        let f = DateFormatter()
        f.locale = AppLanguage.locale
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateStyle = .long
        return f.string(from: releaseDate)
    }

    /// "Treyarch · Activision" (sem repetir quando é a mesma empresa)
    var companies: String? {
        let names = [developer, publisher].compactMap { $0 }.filter { !$0.isEmpty }
        var seen = Set<String>()
        let unique = names.filter { seen.insert($0.lowercased()).inserted }
        return unique.isEmpty ? nil : unique.joined(separator: " · ")
    }

    /// Linha curta para a lista: "2010 · Treyarch · Activision · Tiro"
    var shortLine: String {
        [year, companies, genres.first].compactMap { $0 }.joined(separator: " · ")
    }

    var playersText: String? {
        var parts: [String] = []
        if let p = playersOffline, p > 0 { parts.append(p == 1 ? String(localized: "1 jogador") : String(localized: "1–\(p) jogadores")) }
        if let p = playersOnline, p > 1 { parts.append(String(localized: "até \(p) online")) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
}

enum MetaText {
    /// Tira ®, ™, © e prefixos de loja ("Full Game - ").
    static func cleanTitle(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "®", with: "").replacingOccurrences(of: "™", with: "")
                 .replacingOccurrences(of: "©", with: "")
        // prefixo da loja, em inglês ou português: "Full Game - ", "Jogo Completo – "
        if let r = t.range(of: #"^\s*(Full Game|Jogo Completo)\s*[-–—:]\s*"#, options: [.regularExpression, .caseInsensitive]) {
            t.removeSubrange(r)
        }
        return t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Para comparar nomes: minúsculo, sem acentos e sem pontuação.
    static func normalized(_ s: String) -> String {
        let folded = cleanTitle(s).folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        let mapped = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(mapped).split(separator: " ").joined(separator: " ")
    }

    static func cleanSummary(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "(Online Interactions Not Rated by the ESRB)", with: "")
        t = t.replacingOccurrences(of: "\r", with: "")
        let paragraphs = t.components(separatedBy: "\n").map {
            $0.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
        }
        return paragraphs.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// O gênero do catálogo (vem sempre em inglês) no idioma do app.
    static func genreName(_ name: String) -> String {
        switch name {
        case "Action & Adventure": return String(localized: "Ação e aventura")
        case "Card & Board": return String(localized: "Cartas e tabuleiro")
        case "Classics": return String(localized: "Clássicos")
        case "Educational": return String(localized: "Educativo")
        case "Family": return String(localized: "Família")
        case "Fighting": return String(localized: "Luta")
        case "Music": return String(localized: "Música")
        case "Other": return String(localized: "Outros")
        case "Platformer": return String(localized: "Plataforma")
        case "Puzzle & Trivia": return String(localized: "Quebra-cabeça")
        case "Racing & Flying": return String(localized: "Corrida e voo")
        case "Role Playing": return String(localized: "RPG", comment: "Gênero de jogo (Role Playing)")
        case "Shooter": return String(localized: "Tiro", comment: "Gênero de jogo (Shooter)")
        case "Sports & Recreation": return String(localized: "Esportes")
        case "Strategy & Simulation": return String(localized: "Estratégia e simulação")
        default: return name
        }
    }
}

// MARK: - Catálogo da Xbox Live

enum XboxCatalog {
    static func url(titleID: String, locale: String) -> URL {
        let mediaID = "66acd000-77fe-1000-9115-d802" + titleID.lowercased()
        var c = URLComponents(string: "https://catalog.xboxlive.com/Catalog/Catalog.asmx/Query")!
        var items = [URLQueryItem(name: "methodName", value: "FindGames")]
        let pairs: [(String, String)] = [
            ("Locale", locale), ("LegalLocale", locale), ("Store", "1"), ("PageSize", "10"), ("PageNum", "1"),
            ("DetailView", "5"), ("OfferFilterLevel", "1"), ("MediaIds", mediaID), ("UserTypes", "2"),
            ("MediaTypes", "1"), ("MediaTypes", "21"), ("MediaTypes", "23"), ("MediaTypes", "37"), ("MediaTypes", "46"),
        ]
        for (n, v) in pairs { items += [URLQueryItem(name: "Names", value: n), URLQueryItem(name: "Values", value: v)] }
        c.queryItems = items
        return c.url!
    }

    /// nil se o catálogo não conhece o jogo.
    static func parse(_ data: Data, titleID: String) -> GameMetadata? {
        let p = CatalogParser()
        let xml = XMLParser(data: data)
        xml.delegate = p
        guard xml.parse(), p.entries > 0 else { return nil }
        let f = p.fields
        guard let rawTitle = f["fullTitle"] ?? f["reducedTitle"], !rawTitle.isEmpty else { return nil }

        var m = GameMetadata(titleID: titleID.uppercased(), title: MetaText.cleanTitle(rawTitle))
        if let d = f["releaseDate"].flatMap(parseDate) { m.releaseDate = d; m.releaseSource = "Xbox Live" }
        m.developer = f["developer"].flatMap { $0.isEmpty ? nil : $0 }
        m.publisher = f["publisher"].flatMap { $0.isEmpty ? nil : $0 }
        m.genres = p.categories
            .filter { $0.system == 3000 && $0.id != 3000 && $0.id != 3027 }
            .map { MetaText.genreName($0.name) }
        if let s = f["reducedDescription"] ?? f["description"] {
            let clean = MetaText.cleanSummary(s)
            if !clean.isEmpty, MetaText.normalized(clean) != MetaText.normalized(rawTitle) { m.summary = clean }
        }
        m.rating = f["ratingAggregate"].flatMap(Double.init)
        m.ratingCount = f["numberOfRatings"].flatMap { Int($0) }
        m.playersOffline = f["offlinePlayersMax"].flatMap { Int($0) }
        m.playersOnline = [f["onlineMultiplayerMax"], f["onlineCoopPlayersMax"]].compactMap { $0.flatMap { Int($0) } }.max()
        m.boxArtURL = p.images.first { $0.url.contains("boxartlg") }.flatMap { URL(string: $0.url) }
            ?? p.images.first { $0.relationshipType == 33 }.flatMap { URL(string: $0.url) }
        m.screenshotURLs = p.screenshots.compactMap(URL.init(string:))
        func image(_ types: [Int]) -> URL? {
            types.lazy.compactMap { t in p.images.first { $0.relationshipType == t }.flatMap { URL(string: $0.url) } }.first
        }
        m.backgroundURL = image([25])
        m.iconURL = image([23, 15])
        m.bannerURL = image([27])
        return m
    }

    /// "2010-11-09T00:00:00" (sem fuso: é UTC)
    static func parseDate(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f.date(from: String(s.prefix(19)))
    }
}

private final class CatalogParser: NSObject, XMLParserDelegate {
    struct Category { let id: Int; let system: Int; let name: String }
    struct Image { let relationshipType: Int?; let url: String }

    var entries = 0
    var fields: [String: String] = [:]
    var categories: [Category] = []
    var images: [Image] = []
    var screenshots: [String] = []

    private var stack: [String] = []
    private var text = ""
    private var current: [String: String] = [:]

    private func local(_ name: String) -> String {
        name.split(separator: ":").last.map(String.init) ?? name
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = local(elementName)
        if name == "entry" { entries += 1 }
        if name == "category" || name == "image" { current = [:] }
        stack.append(name)
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = local(elementName)
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        defer { stack.removeLast() }
        guard entries == 1, stack.contains("entry") else { return } // só a primeira entrada
        let parent = stack.dropLast().last ?? ""

        switch name {
        case "category":
            if let id = current["categoryId"].flatMap({ Int($0) }), let name = current["name"] {
                categories.append(Category(id: id, system: current["system"].flatMap { Int($0) } ?? 0, name: name))
            }
        case "image":
            if let url = current["fileUrl"] {
                if stack.contains("slideShow") { screenshots.append(url) }
                else { images.append(Image(relationshipType: current["relationshipType"].flatMap { Int($0) }, url: url)) }
            }
        default:
            if parent == "category" || parent == "image" {
                current[name] = value
            } else if parent == "media" || parent == "gameCapabilities", fields[name] == nil {
                fields[name] = value
            }
        }
    }
}

// MARK: - Xbox Unity (capa de reserva)

enum XboxUnity {
    static func coverInfoURL(titleID: String) -> URL {
        URL(string: "https://xboxunity.net/Resources/Lib/CoverInfo.php?titleid=\(titleID.uppercased())")!
    }

    static func coverURL(id: String) -> URL {
        URL(string: "https://xboxunity.net/Resources/Lib/Cover.php?size=large&cid=\(id)")!
    }

    /// Escolhe a capa oficial mais bem avaliada.
    static func bestCoverID(_ data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let covers = obj["Covers"] as? [[String: Any]] else { return nil }
        func str(_ v: Any?) -> String? { (v as? String) ?? (v as? NSNumber)?.stringValue }
        let ranked = covers.compactMap { c -> (id: String, official: Bool, rating: Double)? in
            guard let id = str(c["CoverID"]), !id.isEmpty else { return nil }
            return (id, str(c["Official"]) == "1", Double(str(c["Rating"]) ?? "") ?? 0)
        }
        return ranked.sorted { ($0.official ? 1 : 0, $0.rating) > ($1.official ? 1 : 0, $1.rating) }.first?.id
    }
}

enum CoverImage {
    /// Confere se os bytes são mesmo uma imagem.
    static func isImage(_ data: Data) -> Bool {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetCount(src) > 0 && CGImageSourceCreateImageAtIndex(src, 0, nil) != nil
    }

    /// A arte da caixa do Xbox 360 tem verso + lombada + frente (273 × 183 mm, frente com 129,5 mm).
    /// Se a imagem for larga assim, fica só a frente; devolve JPEG.
    static func frontCover(_ data: Data) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        var out = image
        if Double(image.width) > Double(image.height) * 1.2 {
            let frontWidth = Int((Double(image.width) * 129.5 / 273).rounded())
            guard let cropped = image.cropping(to: CGRect(x: image.width - frontWidth, y: 0,
                                                          width: frontWidth, height: image.height)) else { return nil }
            out = cropped
        }
        let buffer = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(buffer, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, out, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        return CGImageDestinationFinalize(dst) ? buffer as Data : nil
    }

    static func size(_ data: Data) -> (Int, Int)? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return (img.width, img.height)
    }
}

// MARK: - Wikidata (data de lançamento original)

enum Wikidata {
    static let xbox360 = "Q48263"

    static func searchURL(_ name: String) -> URL {
        var c = URLComponents(string: "https://www.wikidata.org/w/api.php")!
        c.queryItems = [.init(name: "action", value: "wbsearchentities"), .init(name: "search", value: name),
                        .init(name: "language", value: "en"), .init(name: "type", value: "item"),
                        .init(name: "limit", value: "7"), .init(name: "format", value: "json")]
        return c.url!
    }

    static func entitiesURL(_ ids: [String]) -> URL {
        var c = URLComponents(string: "https://www.wikidata.org/w/api.php")!
        c.queryItems = [.init(name: "action", value: "wbgetentities"), .init(name: "ids", value: ids.joined(separator: "|")),
                        .init(name: "props", value: "claims"), .init(name: "format", value: "json")]
        return c.url!
    }

    /// Resultados da busca cujo nome (ou apelido) é exatamente o procurado.
    static func matchingIDs(_ data: Data, name: String) -> [String] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = obj["search"] as? [[String: Any]] else { return [] }
        let wanted = MetaText.normalized(name)
        return results.compactMap { r in
            guard let id = r["id"] as? String else { return nil }
            let label = (r["label"] as? String).map(MetaText.normalized)
            let match = ((r["match"] as? [String: Any])?["text"] as? String).map(MetaText.normalized)
            return label == wanted || match == wanted ? id : nil
        }
    }

    /// Data de lançamento do primeiro item que é jogo de Xbox 360 (P400).
    /// Prefere a data marcada para o Xbox 360; senão, a mais antiga. Devolve (data, só o ano?).
    static func releaseDate(_ data: Data, ids: [String]) -> (Date, Bool)? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entities = obj["entities"] as? [String: Any] else { return nil }
        for id in ids {
            guard let claims = (entities[id] as? [String: Any])?["claims"] as? [String: Any] else { continue }
            let platforms = (claims["P400"] as? [[String: Any]] ?? []).compactMap(entityID)
            guard platforms.contains(xbox360) else { continue }
            var dates: [(forXbox: Bool, date: Date, yearOnly: Bool)] = []
            for st in claims["P577"] as? [[String: Any]] ?? [] where (st["rank"] as? String) != "deprecated" {
                guard let value = ((st["mainsnak"] as? [String: Any])?["datavalue"] as? [String: Any])?["value"] as? [String: Any],
                      let time = value["time"] as? String,
                      let (date, yearOnly) = parseTime(time, precision: value["precision"] as? Int ?? 11) else { continue }
                let qualifiers = ((st["qualifiers"] as? [String: Any])?["P400"] as? [[String: Any]] ?? []).compactMap(qualifierID)
                dates.append((qualifiers.contains(xbox360), date, yearOnly))
            }
            let best = dates.filter(\.forXbox).min { $0.date < $1.date } ?? dates.min { $0.date < $1.date }
            if let best { return (best.date, best.yearOnly) }
        }
        return nil
    }

    private static func entityID(_ claim: [String: Any]) -> String? {
        (((claim["mainsnak"] as? [String: Any])?["datavalue"] as? [String: Any])?["value"] as? [String: Any])?["id"] as? String
    }

    private static func qualifierID(_ q: [String: Any]) -> String? {
        ((q["datavalue"] as? [String: Any])?["value"] as? [String: Any])?["id"] as? String
    }

    /// "+2007-09-25T00:00:00Z" → data; precisão 9 = só o ano.
    static func parseTime(_ time: String, precision: Int) -> (Date, Bool)? {
        let digits = time.drop { $0 == "+" }
        let parts = digits.prefix(10).split(separator: "-")
        guard parts.count == 3, let y = Int(parts[0]) else { return nil }
        let yearOnly = precision < 11
        let month = yearOnly ? 1 : max(1, Int(parts[1]) ?? 1)
        let day = yearOnly ? 1 : max(1, Int(parts[2]) ?? 1)
        guard let date = GameMetadata.utc.date(from: DateComponents(year: y, month: month, day: day)) else { return nil }
        return (date, yearOnly)
    }
}

// MARK: - Busca com cache

/// Busca e guarda em ~/Library/Caches. Um jogo só vai para a internet uma vez (de novo depois de 90 dias,
/// ou 3 dias se não foi encontrado).
actor MetadataFetcher {
    static let shared = MetadataFetcher()

    struct Result {
        var metadata: GameMetadata?
        var cover: Data?
        var networkFailed = false
    }

    private struct Cached: Codable {
        var metadata: GameMetadata?
        var fetchedAt: Date
        var wikidataChecked: Bool
        /// O idioma do catálogo usado (sem ele, é o português: o cache de antes dos idiomas).
        var locale: String?
    }

    let cacheDir: URL
    private let session: URLSession

    /// ~/Library/Caches/iXbox360/Jogos. Traz as capas já baixadas quando o app se chamava ISO2GOD.
    static func defaultCacheDir() -> URL {
        let fm = FileManager.default
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = caches.appendingPathComponent("iXbox360/Jogos", isDirectory: true)
        let old = caches.appendingPathComponent("local.iso2god.gui/Jogos", isDirectory: true)
        if !fm.fileExists(atPath: dir.path), fm.fileExists(atPath: old.path) {
            try? fm.createDirectory(at: dir.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.moveItem(at: old, to: dir)
        }
        return dir
    }
    private var lastWikidata = Date.distantPast

    init(cacheDir: URL? = nil) {
        self.cacheDir = cacheDir ?? Self.defaultCacheDir()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.httpAdditionalHeaders = ["User-Agent": "iXbox360/1.0 (macOS)"]
        session = URLSession(configuration: config)
    }

    func lookup(titleID: String, name: String, allowNetwork: Bool) async -> Result {
        let tid = titleID.uppercased()
        let dir = cacheDir.appendingPathComponent(tid, isDirectory: true)
        let infoURL = dir.appendingPathComponent("info.json")
        let coverURL = dir.appendingPathComponent("cover.jpg")

        let decoder = JSONDecoder()
        let cached = (try? Data(contentsOf: infoURL)).flatMap { try? decoder.decode(Cached.self, from: $0) }
        let cachedCover = try? Data(contentsOf: coverURL)
        if let cached {
            let maxAge: TimeInterval = cached.metadata == nil ? 3 * 86400 : 90 * 86400
            // com o app em outro idioma, busca de novo (nome, descrição e gêneros vêm no idioma do catálogo)
            let sameLanguage = (cached.locale ?? "pt-BR") == AppLanguage.catalogLocales[0]
            let fresh = Date().timeIntervalSince(cached.fetchedAt) < maxAge && sameLanguage
            if !allowNetwork || (fresh && cached.wikidataChecked) {
                return Result(metadata: cached.metadata, cover: cachedCover)
            }
        }
        guard allowNetwork else { return Result(metadata: nil, cover: cachedCover) }

        // 1. Catálogo da Xbox Live (no idioma do app, depois em inglês)
        var metadata: GameMetadata?
        do {
            metadata = try await catalog(tid)
        } catch {
            // sem internet: fica com o que tinha
            return Result(metadata: cached?.metadata, cover: cachedCover, networkFailed: true)
        }

        // 2. Capa: oficial da Microsoft, senão do Xbox Unity
        var cover = cachedCover
        if cover == nil, let url = metadata?.boxArtURL, let data = try? await get(url), CoverImage.isImage(data) {
            cover = CoverImage.frontCover(data) ?? data
            metadata?.coverSource = "Xbox Live"
        }
        if cover == nil, let info = try? await get(XboxUnity.coverInfoURL(titleID: tid)),
           let id = XboxUnity.bestCoverID(info), let data = try? await get(XboxUnity.coverURL(id: id)),
           CoverImage.isImage(data) {
            cover = CoverImage.frontCover(data)
            metadata?.coverSource = "Xbox Unity"
        }
        if metadata?.coverSource == nil, cover != nil { metadata?.coverSource = cached?.metadata?.coverSource }

        // 3. Data original no Wikidata (o catálogo às vezes traz a data da versão Games on Demand)
        // o nome do catálogo pode vir em português; o nome de dentro do ISO costuma ser o original
        var names: [String] = []
        for n in [metadata?.title, MetaText.cleanTitle(name)].compactMap({ $0 }) where !n.isEmpty
            && !names.contains(where: { MetaText.normalized($0) == MetaText.normalized(n) }) { names.append(n) }
        var wikidataChecked = false
        if !names.isEmpty, let (date, yearOnly) = try? await wikidataRelease(names) {
            wikidataChecked = true
            if let date {
                if metadata == nil { metadata = GameMetadata(titleID: tid, title: MetaText.cleanTitle(name)) }
                let current = metadata?.releaseDate
                // só troca se for anterior (por ano): evita pegar outra edição do jogo
                if current == nil || GameMetadata.utc.component(.year, from: date) < GameMetadata.utc.component(.year, from: current!) {
                    metadata?.releaseDate = date
                    metadata?.releaseYearOnly = yearOnly
                    metadata?.releaseSource = "Wikidata"
                }
            }
        }

        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let entry = Cached(metadata: metadata, fetchedAt: Date(), wikidataChecked: wikidataChecked,
                           locale: AppLanguage.catalogLocales[0])
        if let data = try? JSONEncoder().encode(entry) { try? data.write(to: infoURL, options: .atomic) }
        if let cover, cover != cachedCover { try? cover.write(to: coverURL, options: .atomic) }
        return Result(metadata: metadata, cover: cover)
    }

    /// Lança erro só quando não deu para falar com o catálogo (sem internet).
    func auroraArt(titleID: String, cover wantCover: Bool, background wantBackground: Bool,
                   iconBanner wantIconBanner: Bool, screenshots maxScreenshots: Int) async throws -> AuroraArt {
        let tid = titleID.uppercased()
        var art = AuroraArt()
        let m = try await catalog(tid)

        func image(_ url: URL?) async -> Data? {
            guard let url, let data = try? await get(url), CoverImage.isImage(data) else { return nil }
            return data
        }
        if wantCover {
            if let info = try? await get(XboxUnity.coverInfoURL(titleID: tid)), let id = XboxUnity.bestCoverID(info),
               let data = await image(XboxUnity.coverURL(id: id)), let (w, h) = CoverImage.size(data), Double(w) > Double(h) * 1.2 {
                art.cover = data
            } else {
                art.coverFrontOnly = await image(m?.boxArtURL)
            }
        }
        if wantBackground { art.background = await image(m?.backgroundURL) }
        if wantIconBanner {
            art.icon = await image(m?.iconURL)
            art.banner = await image(m?.bannerURL)
        }
        for url in (m?.screenshotURLs ?? []).prefix(maxScreenshots) {
            if let data = await image(url) { art.screenshots.append(data) }
        }
        return art
    }

    /// O jogo no catálogo, no primeiro idioma que tiver (o do app, depois o inglês).
    private func catalog(_ tid: String) async throws -> GameMetadata? {
        for locale in AppLanguage.catalogLocales {
            if let m = XboxCatalog.parse(try await get(XboxCatalog.url(titleID: tid, locale: locale)), titleID: tid) { return m }
        }
        return nil
    }

    /// (data, só o ano?) — data nil se o Wikidata não conhece o jogo; lança erro se não deu para perguntar.
    private func wikidataRelease(_ names: [String]) async throws -> (Date?, Bool) {
        var ids: [String] = []
        for name in names where ids.isEmpty {
            await throttle()
            ids = Wikidata.matchingIDs(try await get(Wikidata.searchURL(name)), name: name)
        }
        guard !ids.isEmpty else { return (nil, false) }
        await throttle()
        guard let (date, yearOnly) = Wikidata.releaseDate(try await get(Wikidata.entitiesURL(ids)), ids: ids) else {
            return (nil, false)
        }
        return (date, yearOnly)
    }

    /// O Wikidata recusa (429) quem pergunta rápido demais: no máximo um pedido por segundo.
    private func throttle() async {
        let wait = lastWikidata.addingTimeInterval(1.1).timeIntervalSinceNow
        if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
        lastWikidata = Date()
    }

    private func get(_ url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }
}
