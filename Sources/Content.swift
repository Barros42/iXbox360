// Os formatos de jogo além do ISO: pacotes do Xbox 360 (GOD, XBLA, DLC, Title Update…), jogos extraídos
// (pasta com default.xex) e a busca deles no que a pessoa arrasta para o app.
// Só depende do Foundation, para poder ser testado fora do app.

import Foundation

/// Um pacote do Xbox 360 (arquivo CON/LIVE/PIRS). Jogos GOD e alguns XBLA grandes têm ao lado uma pasta
/// <arquivo>.data com o resto dos dados.
struct XboxPackage: Equatable, Hashable, Sendable {
    let url: URL
    let magic: String
    let contentType: UInt32
    let titleID: String
    let mediaID: String
    /// XUID do perfil dono do conteúdo (jogos salvos, perfis); 0000000000000000 = de todos.
    let profileID: String
    let discNumber: Int
    let discCount: Int
    let displayName: String
    let titleName: String
    let thumbnail: Data?
    let titleThumbnail: Data?
    var dataFolder: URL?

    /// Nome da pasta do tipo de conteúdo: 00007000 (GOD), 000D0000 (XBLA), 00000002 (DLC)…
    var typeFolder: String { String(format: "%08X", contentType) }
    var typeName: String { Self.typeName(contentType) }
    var shortType: String { Self.shortType(contentType) }
    /// Jogo que se abre (vai para a pasta de jogos) ou complemento de um jogo (vai para Content, onde o jogo procura).
    var isGame: Bool { Self.gameTypes.contains(contentType) }
    var isGOD: Bool { contentType == 0x7000 || contentType == 0x5000 }

    /// Nome para mostrar: o do pacote ou, se não tiver, o do jogo.
    var name: String {
        let d = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return d.isEmpty ? titleName.trimmingCharacters(in: .whitespacesAndNewlines) : d
    }

    /// Pasta do perfil em Content: a do cabeçalho; num perfil, o próprio nome do arquivo (o XUID).
    var profileFolder: String {
        let file = url.lastPathComponent.uppercased()
        if contentType == 0x1_0000, file.count == 16, file.allSatisfy(\.isHexDigit) { return file }
        return profileID
    }

    /// Nome do arquivo no disco: o original, se o Xbox 360 aceitar (até 42 caracteres, sem acentos nem símbolos).
    var fileNameOnDrive: String {
        let original = url.lastPathComponent
        return Naming.folderName(for: original) == original ? original : Naming.folderName(for: original)
    }

    var disc: DiscInfo? {
        isGOD ? DiscInfo(titleID: titleID, mediaID: mediaID, number: discNumber, count: discCount) : nil
    }

    static let gameTypes: Set<UInt32> = [0x7000, 0x5000, 0xD_0000, 0x8_0000, 0x200_0000, 0xE_0000, 0xA_0000]

    static func typeName(_ t: UInt32) -> String {
        switch t {
        case 0x0000_0001: return String(localized: "Jogo salvo")
        case 0x0000_0002: return String(localized: "Conteúdo extra (DLC)")
        case 0x0000_0003: return String(localized: "Conteúdo da publisher")
        case 0x0000_1000: return String(localized: "Título do Xbox 360")
        case 0x0000_4000: return String(localized: "Jogo instalado no disco")
        case 0x0000_5000: return String(localized: "Jogo de Xbox original")
        case 0x0000_7000: return String(localized: "Games on Demand (GOD)")
        case 0x0000_9000: return String(localized: "Item de avatar")
        case 0x0001_0000: return String(localized: "Perfil")
        case 0x0002_0000: return String(localized: "Imagem de jogador")
        case 0x0003_0000: return String(localized: "Tema")
        case 0x0004_0000: return String(localized: "Cache")
        case 0x0005_0000: return String(localized: "Download")
        case 0x0006_0000: return String(localized: "Jogo salvo de Xbox original")
        case 0x0007_0000: return String(localized: "Download de Xbox original")
        case 0x0008_0000: return String(localized: "Demo")
        case 0x000A_0000: return String(localized: "Jogo")
        case 0x000B_0000: return String(localized: "Atualização do jogo (Title Update)")
        case 0x000C_0000: return String(localized: "Trailer")
        case 0x000D_0000: return String(localized: "Jogo Arcade (XBLA)")
        case 0x000E_0000: return String(localized: "Jogo XNA")
        case 0x000F_0000: return String(localized: "Licenças")
        case 0x0009_0000, 0x0010_0000, 0x0020_0000, 0x0030_0000, 0x0040_0000, 0x0050_0000, 0x0060_0000: return String(localized: "Vídeo")
        case 0x0200_0000: return String(localized: "Jogo indie")
        default: return String(localized: "Pacote \(String(format: "%08X", t))")
        }
    }

    /// Selo curto na lista: "GOD", "XBLA", "DLC", "TU"…
    static func shortType(_ t: UInt32) -> String {
        switch t {
        case 0x7000: return "GOD"
        case 0x5000: return String(localized: "Xbox original")
        case 0xD_0000: return "XBLA"
        case 0x2: return "DLC"
        case 0xB_0000: return "TU"
        case 0x8_0000: return String(localized: "Demo")
        case 0x200_0000, 0xE_0000: return String(localized: "Indie")
        case 0x9000: return String(localized: "Avatar")
        case 0x2_0000: return String(localized: "Imagem", comment: "Selo curto do tipo de pacote: imagem de jogador")
        case 0x3_0000: return String(localized: "Tema")
        case 0x1_0000: return String(localized: "Perfil")
        case 0x1: return String(localized: "Save", comment: "Selo curto do tipo de pacote: jogo salvo")
        default: return String(localized: "Pacote")
        }
    }

    /// Lê o cabeçalho (os primeiros ~38 KB). nil se não for um pacote do Xbox 360.
    static func read(_ url: URL) -> XboxPackage? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        guard let d = try? h.read(upToCount: headerSize), var package = parse(d, url: url) else { return nil }
        let dataFolder = url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".data", isDirectory: true)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: dataFolder.path, isDirectory: &isDir), isDir.boolValue { package.dataFolder = dataFolder }
        return package
    }

    /// Bytes do cabeçalho que interessam: até o fim da imagem do jogo.
    static let headerSize = 0x971A

    /// Lê o cabeçalho a partir dos bytes do começo do arquivo (o que veio do disco ou do FTP do Xbox 360).
    static func parse(_ d: Data, url: URL, dataFolder: URL? = nil) -> XboxPackage? {
        guard d.count >= 0x171A else { return nil }
        let b = [UInt8](d.prefix(headerSize))
        let magic = String(decoding: b[0..<4], as: UTF8.self)
        guard ["CON ", "LIVE", "PIRS"].contains(magic) else { return nil }
        let type = be32(b, 0x344)
        // cabeçalho que não faz sentido (arquivo qualquer que começa com "LIVE"): tamanho do cabeçalho e tipo zerados
        guard be32(b, 0x340) > 0, type != 0 else { return nil }
        let profile = b[0x371..<0x379].map { String(format: "%02X", $0) }.joined()
        func image(sizeAt: Int, dataAt: Int) -> Data? {
            let size = Int(be32(b, sizeAt))
            guard size > 8, size <= 0x4000, dataAt + size <= b.count else { return nil }
            let img = Data(b[dataAt..<(dataAt + size)])
            return img.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? img : nil // PNG
        }
        return XboxPackage(url: url, magic: magic.trimmingCharacters(in: .whitespaces), contentType: type,
                           titleID: String(format: "%08X", be32(b, 0x360)), mediaID: String(format: "%08X", be32(b, 0x354)),
                           profileID: profile, discNumber: Int(b[0x366]), discCount: Int(b[0x367]),
                           displayName: utf16BE(b, 0x411, 0x80), titleName: utf16BE(b, 0x1691, 0x80),
                           thumbnail: image(sizeAt: 0x1712, dataAt: 0x171A),
                           titleThumbnail: b.count >= 0x971A ? image(sizeAt: 0x1716, dataAt: 0x571A) : nil,
                           dataFolder: dataFolder)
    }

    /// Texto UTF-16 big-endian terminado em zero.
    static func utf16BE(_ b: [UInt8], _ offset: Int, _ length: Int) -> String {
        var units: [UInt16] = []
        var i = offset
        while i + 1 < min(offset + length, b.count) {
            let u = UInt16(b[i]) << 8 | UInt16(b[i + 1])
            if u == 0 { break }
            units.append(u)
            i += 2
        }
        return String(decoding: units, as: UTF16.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func be32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3])
    }

    /// Um cabeçalho de pacote mínimo, para os testes.
    static func makeHeader(magic: String = "LIVE", type: UInt32, titleID: UInt32, mediaID: UInt32 = 0, profile: [UInt8] = Array(repeating: 0, count: 8),
                           disc: UInt8 = 1, of count: UInt8 = 1, displayName: String, titleName: String, thumbnail: Data? = nil) -> Data {
        var b = [UInt8](repeating: 0, count: 0xA000)
        func put(_ bytes: [UInt8], _ at: Int) { b.replaceSubrange(at..<(at + bytes.count), with: bytes) }
        func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
        func utf16(_ s: String) -> [UInt8] { s.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] } }
        put(Array(magic.utf8), 0)
        put(be32(0xAD0E), 0x340)
        put(be32(type), 0x344)
        put(be32(2), 0x348)
        put(be32(mediaID), 0x354)
        put(be32(titleID), 0x360)
        put([0, 0, disc, count], 0x364)
        put(profile, 0x371)
        put(utf16(displayName), 0x411)
        put(utf16(titleName), 0x1691)
        if let thumbnail {
            put(be32(UInt32(thumbnail.count)), 0x1712)
            put(be32(UInt32(thumbnail.count)), 0x1716)
            put([UInt8](thumbnail), 0x171A)
            put([UInt8](thumbnail), 0x571A)
        }
        return Data(b)
    }
}

/// O que achou no que a pessoa arrastou.
enum FoundItem: Equatable, Sendable {
    case iso(URL)
    case archive(URL)
    case package(XboxPackage, size: Int64)
    /// Jogo extraído: pasta com default.xex. O disco (Title ID) vem do cabeçalho do default.xex.
    case folder(URL, disc: DiscInfo?, size: Int64)

    var url: URL {
        switch self {
        case .iso(let u), .archive(let u), .folder(let u, _, _): return u
        case .package(let p, _): return p.url
        }
    }
}

enum GameScan {
    /// Procura jogos e pacotes no arquivo solto ou dentro de pastas (até `depth` níveis).
    static func scan(_ urls: [URL], depth: Int = 6) -> [FoundItem] {
        var out: [FoundItem] = []
        var seen = Set<String>()
        for url in urls {
            for item in scan(url, depth: depth) where seen.insert(item.url.standardizedFileURL.path).inserted {
                out.append(item)
            }
        }
        return out
    }

    static func scan(_ url: URL, depth: Int) -> [FoundItem] {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return [] }
        if !isDir.boolValue {
            // arrastou o default.xex: é a pasta dele
            if url.lastPathComponent.lowercased() == "default.xex" { return folderItem(url.deletingLastPathComponent()).map { [$0] } ?? [] }
            return fileItem(url).map { [$0] } ?? []
        }
        if let game = folderItem(url) { return [game] }
        var out: [FoundItem] = []
        walk(url, level: 0, depth: depth, into: &out)
        return out
    }

    private static func walk(_ dir: URL, level: Int, depth: Int, into out: inout [FoundItem]) {
        guard level < depth else { return }
        let fm = FileManager.default
        let entries = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey],
                                                    options: [.skipsHiddenFiles, .skipsPackageDescendants])) ?? [])
            .filter { !MacJunk.isJunkName($0.lastPathComponent) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        for u in entries {
            let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
            if v?.isDirectory == true {
                // <MediaID>.data: dados do pacote que está ao lado, não tem nada para procurar
                if u.pathExtension.lowercased() == "data" { continue }
                if let game = folderItem(u) { out.append(game); continue }
                walk(u, level: level + 1, depth: depth, into: &out)
            } else if v?.isRegularFile == true, let item = fileItem(u) {
                out.append(item)
            }
        }
    }

    /// ISO, compactado ou pacote do Xbox 360.
    static func fileItem(_ url: URL) -> FoundItem? {
        let name = url.lastPathComponent
        if MacJunk.isJunkName(name) { return nil }
        let ext = url.pathExtension.lowercased()
        if ext == "iso" { return .iso(url) }
        if Archive.isArchive(url) { return .archive(url) }
        // pacotes não têm extensão (ou têm uma qualquer): o que vale é a assinatura no começo
        guard !ignoredExtensions.contains(ext), let pkg = XboxPackage.read(url) else { return nil }
        return .package(pkg, size: fileSize(url) + (pkg.dataFolder.map(folderSize) ?? 0))
    }

    /// Pasta com default.xex na raiz (jogo extraído). Pastas GOD (que também podem ter um default.xex perdido) não contam.
    static func folderItem(_ dir: URL) -> FoundItem? {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        guard let xex = names.first(where: { $0.lowercased() == "default.xex" }) else { return nil }
        let xexURL = dir.appendingPathComponent(xex)
        guard XboxDisc.isXEX(xexURL) else { return nil }
        return .folder(dir, disc: XboxDisc.read(xex: xexURL), size: folderSize(dir))
    }

    /// Arquivos que nunca são pacotes (não vale abrir para ler a assinatura).
    static let ignoredExtensions: Set<String> = ["txt", "nfo", "jpg", "jpeg", "png", "gif", "bmp", "pdf", "md", "html", "htm", "url",
                                                 "xex", "xbe", "dll", "exe", "ini", "xml", "json", "lua", "sfv", "md5", "sha1",
                                                 "mp4", "mkv", "avi", "mp3", "wav", "dmg", "app", "pkg"]

    static func fileSize(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    static func folderSize(_ dir: URL) -> Int64 {
        guard let en = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return 0 }
        var total: Int64 = 0
        for case let u as URL in en {
            let v = try? u.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if v?.isRegularFile == true { total += Int64(v?.fileSize ?? 0) }
        }
        return total
    }
}
