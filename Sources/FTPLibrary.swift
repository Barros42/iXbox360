// Os jogos instalados no Xbox 360, achados pela rede (FTP): pacotes GOD/XBLA e jogos extraídos (default.xex).
// Só lista as pastas e lê o começo de cada jogo (o cabeçalho), sem baixar o jogo.
// Só depende do Foundation, para poder ser testado fora do app.

import Foundation

/// Um jogo numa pasta do Xbox 360.
struct XboxGame: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// Pacote (GOD, XBLA, demo, indie), com o tipo do conteúdo.
        case package(UInt32)
        /// Pasta com o default.xex.
        case extracted
    }

    /// A pasta do tipo (…/4D5307E6/00007000) ou a pasta do jogo extraído.
    let id: String
    /// Pasta do jogo: a do Title ID (pacotes) ou a que tem o default.xex.
    let folder: String
    let kind: Kind
    var titleID: String
    var mediaID = ""
    /// Nome do cabeçalho do pacote ou, no jogo extraído, o nome da pasta.
    var name: String
    /// Um pacote por disco, ou o default.xex.
    var files: [String]
    /// Pastas <pacote>.data, com o resto dos dados.
    var dataFolders: [String] = []
    var discCount = 1
    /// Os discos que estão lá (GOD de mais de um disco: um pacote por disco).
    var discNumbers: [Int] = []
    /// Tamanho no Xbox 360 (nil: não somado, como nos jogos extraídos).
    var size: Int64?
    /// Ícone 64×64 que vem dentro do pacote.
    var icon: Data?
    /// Não deu para ler o cabeçalho.
    var problem: String?

    var shortType: String {
        switch kind {
        case .package(let t): return XboxPackage.shortType(t)
        case .extracted: return String(localized: "Extraído")
        }
    }

    var typeName: String {
        switch kind {
        case .package(let t): return XboxPackage.typeName(t)
        case .extracted: return String(localized: "Jogo extraído (pasta com default.xex)")
        }
    }

    /// A pasta acima do Title ID, que é o nome que a pessoa deu ("Halo 3"); no extraído, a própria pasta.
    var folderName: String {
        switch kind {
        case .package: return FTPListing.name(FTPListing.parent(folder))
        case .extracted: return FTPListing.name(folder)
        }
    }
}

enum FTPGameScan {
    /// Onde os pacotes de HD prontos costumam deixar os jogos.
    static let defaultFolder = "/Hdd1/Put_Games_Here"
    /// Pastas de tipo de conteúdo que são jogos: 00007000 (GOD), 000D0000 (XBLA), 00080000 (demo)…
    static let typeFolders: [String: UInt32] = Dictionary(uniqueKeysWithValues: XboxPackage.gameTypes.map { (String(format: "%08X", $0), $0) })
    /// Quantos níveis abaixo da pasta escolhida: Games › Coleção › Nome › TitleID › 00007000.
    static let maxDepth = 5
    /// Para não ficar listando para sempre se a pasta escolhida for um disco inteiro.
    static let maxFolders = 5000

    static func isTitleID(_ name: String) -> Bool { name.count == 8 && name.allSatisfy(\.isHexDigit) }

    /// Aceita também o jeito do Xbox 360: "Hdd1:\Put_Games_Here\" → "/Hdd1/Put_Games_Here".
    static func normalizedFolder(_ text: String) -> String {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/").map(String.init)
        guard var drive = parts.first else { return "/" }
        if drive.hasSuffix(":") { drive.removeLast() }
        return "/" + ([drive] + parts.dropFirst()).joined(separator: "/")
    }

    /// Procura os jogos listando as pastas. `progress` recebe a pasta que está sendo lida e quantos jogos já achou.
    static func find(in root: String, list: (String) throws -> [FTPEntry], cancel: CancelFlag? = nil,
                     progress: ((String, Int) -> Void)? = nil) throws -> (games: [XboxGame], truncated: Bool) {
        var games: [XboxGame] = []
        var visited = 0
        var truncated = false

        func walk(_ dir: String, _ depth: Int, _ entries: [FTPEntry]) throws {
            if let xex = entries.first(where: { !$0.isDir && $0.name.lowercased() == "default.xex" }) {
                games.append(XboxGame(id: dir, folder: dir, kind: .extracted, titleID: "", name: FTPListing.name(dir),
                                      files: [FTPListing.join(dir, xex.name)]))
                return
            }
            if isTitleID(FTPListing.name(dir)) {
                var found = false
                for sub in entries where sub.isDir {
                    guard let type = typeFolders[sub.name.uppercased()] else { continue }
                    let typeDir = FTPListing.join(dir, sub.name)
                    let inside = try open(typeDir)
                    let packages = inside.filter { !$0.isDir && $0.size >= 0x171A }
                        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                    guard !packages.isEmpty else { continue }
                    let dataNames = Set(inside.filter(\.isDir).map { $0.name.lowercased() })
                    games.append(XboxGame(id: typeDir, folder: dir, kind: .package(type), titleID: FTPListing.name(dir).uppercased(),
                                          name: "", files: packages.map { FTPListing.join(typeDir, $0.name) },
                                          dataFolders: packages.filter { dataNames.contains($0.name.lowercased() + ".data") }
                                              .map { FTPListing.join(typeDir, $0.name + ".data") },
                                          discCount: packages.count, size: packages.reduce(0) { $0 + $1.size }))
                    found = true
                }
                if found { return }
            }
            guard depth < maxDepth else { return }
            for sub in entries where sub.isDir && !sub.name.lowercased().hasSuffix(".data") && !sub.name.hasPrefix("$") {
                guard !truncated else { return }
                let path = FTPListing.join(dir, sub.name)
                try walk(path, depth + 1, try open(path))
            }
        }

        func open(_ dir: String) throws -> [FTPEntry] {
            if cancel?.isCancelled == true { throw CancellationError() }
            visited += 1
            if visited > maxFolders { truncated = true; return [] }
            progress?(dir, games.count)
            return try list(dir)
        }

        try walk(root, 0, try open(root))
        return (games, truncated)
    }

    /// Lê o cabeçalho do jogo (nome, Title ID, ícone) e soma as pastas .data. `head` lê o começo de um arquivo.
    static func readDetails(_ game: XboxGame, head: (String, Int) throws -> Data, list: (String) throws -> [FTPEntry]) -> XboxGame {
        var g = game
        guard let first = g.files.first else { return g }
        do {
            switch g.kind {
            case .package:
                let data = try head(first, XboxPackage.headerSize)
                guard let p = XboxPackage.parse(data, url: URL(fileURLWithPath: first)) else {
                    g.problem = String(localized: "Cabeçalho do pacote ilegível")
                    g.name = g.folderName
                    return g
                }
                g.name = p.name.isEmpty ? g.folderName : p.name
                if isTitleID(p.titleID), p.titleID != "00000000" { g.titleID = p.titleID }
                g.mediaID = p.mediaID
                g.discCount = max(p.discCount, g.files.count, 1)
                g.icon = p.thumbnail ?? p.titleThumbnail
                g.discNumbers = [p.discNumber]
                for file in g.files.dropFirst() {
                    if let d = try? head(file, 0x171A), let other = XboxPackage.parse(d, url: URL(fileURLWithPath: file)) { g.discNumbers.append(other.discNumber) }
                }
                for folder in g.dataFolders {
                    g.size = (g.size ?? 0) + (try list(folder)).filter { !$0.isDir }.reduce(0) { $0 + $1.size }
                }
            case .extracted:
                var data = try head(first, 64 * 1024)
                if XboxDisc.executionInfo(in: data) == nil, let need = XboxDisc.xexHeaderSize(data), need > data.count, need <= 4 << 20 {
                    data = try head(first, need)
                }
                guard let info = XboxDisc.executionInfo(in: data) else {
                    g.problem = String(localized: "O default.xex não tem Title ID")
                    return g
                }
                g.titleID = info.titleID
                g.mediaID = info.mediaID
                g.discCount = info.count
            }
        } catch {
            g.problem = error.localizedDescription
            if g.name.isEmpty { g.name = g.folderName }
        }
        return g
    }
}

extension XboxDisc {
    /// O campo de execução de um XEX a partir dos bytes do começo dele.
    static func executionInfo(in data: Data) -> DiscInfo? {
        let b = [UInt8](data)
        return executionInfo(at: 0) { offset, count in
            guard count > 0, offset + UInt64(count) <= UInt64(b.count) else { return nil }
            return Array(b[Int(offset)..<(Int(offset) + count)])
        }
    }

    /// Tamanho do cabeçalho do XEX (onde começa o código): o campo de execução está antes disso.
    static func xexHeaderSize(_ data: Data) -> Int? {
        guard data.count >= 12, data.prefix(4) == Data("XEX2".utf8) else { return nil }
        let b = [UInt8](data.prefix(12))
        return Int(UInt32(b[8]) << 24 | UInt32(b[9]) << 16 | UInt32(b[10]) << 8 | UInt32(b[11]))
    }
}

// MARK: - Mandar jogos pela rede

/// Para onde mandar os jogos pela rede.
struct FTPTarget: Sendable {
    let client: FTPClient
    /// A pasta dos jogos no Xbox 360 ("/Hdd1/Put_Games_Here").
    let root: String
    /// O disco dessa pasta ("/Hdd1"): DLC e Title Updates vão para Content nele, onde o jogo procura.
    var drive: String { "/" + (root.split(separator: "/").first.map(String.init) ?? "Hdd1") }

    /// <pasta dos jogos>/<Nome>/<TitleID> (ou <pasta dos jogos>/<Nome> num jogo extraído).
    func gameDir(_ name: String, titleID: String? = nil) -> String {
        let game = FTPListing.join(root, name)
        return titleID.map { FTPListing.join(game, $0) } ?? game
    }

    /// <disco>/Content/<perfil>/<TitleID>.
    func contentDir(profile: String, titleID: String) -> String {
        [profile, titleID].reduce(FTPListing.join(drive, "Content")) { FTPListing.join($0, $1) }
    }
}

extension FTPTransfer {
    /// O que mandar: as pastas que levam até `remoteDir` (menos o disco, que já existe) e depois `items`
    /// (caminhos relativos a `base`, ou com `src` próprio), as pastas antes do que tem dentro.
    static func sendPlan(_ items: [FileCopier.Item], from base: URL, to remoteDir: String) -> [FTPTransferItem] {
        var plan: [FTPTransferItem] = []
        let parts = remoteDir.split(separator: "/").map(String.init)
        var cursor = "/" + (parts.first ?? "")
        for part in parts.dropFirst() {
            cursor = FTPListing.join(cursor, part)
            plan.append(FTPTransferItem(local: base, remote: cursor, isDir: true, size: 0))
        }
        // upload(plan:) cria as pastas na ordem do plano antes de mandar os arquivos
        for item in items {
            plan.append(FTPTransferItem(local: item.src ?? base.appendingPathComponent(item.rel), remote: FTPListing.join(remoteDir, item.rel),
                                        isDir: item.isDir, size: item.isDir ? 0 : item.size, offset: item.isDir ? nil : item.offset))
        }
        return plan
    }
}

// MARK: - Desinstalar

/// O que sai do Xbox 360 para desinstalar um jogo: os arquivos do jogo e, depois, as pastas acima dele que ficarem vazias,
/// até a pasta dos jogos (que fica). DLC, Title Updates e saves ficam em Content e não são tocados.
struct FTPUninstallPlan: Equatable, Sendable {
    struct Item: Equatable, Sendable {
        let path: String
        let isDir: Bool
    }

    /// Pacotes e pastas .data, ou a pasta do jogo extraído (com tudo o que tem dentro).
    var items: [Item]
    /// Pastas que saem se ficarem vazias, de dentro para fora. Para na primeira que tiver outra coisa.
    var emptyFolders: [String]
}

extension FTPGameScan {
    /// nil: o jogo não está dentro de `root` (por exemplo, a pasta escaneada é a do próprio jogo extraído).
    static func uninstallPlan(_ game: XboxGame, root: String) -> FTPUninstallPlan? {
        let base = root == "/" ? "" : root
        // dentro da pasta dos jogos, e nunca o disco inteiro (/Hdd1)
        func inside(_ path: String) -> Bool {
            path.hasPrefix(base + "/") && path != root && path.split(separator: "/").count >= 2
        }
        let items: [FTPUninstallPlan.Item]
        let first: String
        switch game.kind {
        case .package:
            items = game.files.map { .init(path: $0, isDir: false) } + game.dataFolders.map { .init(path: $0, isDir: true) }
            first = game.id // a pasta do tipo (…/4D5307E6/00007000)
        case .extracted:
            items = [.init(path: game.folder, isDir: true)]
            first = FTPListing.parent(game.folder)
        }
        guard !items.isEmpty, items.allSatisfy({ inside($0.path) }) else { return nil }
        var folders: [String] = []
        var folder = first
        while inside(folder) {
            folders.append(folder)
            folder = FTPListing.parent(folder)
        }
        return FTPUninstallPlan(items: items, emptyFolders: folders)
    }
}

extension FTPClient {
    /// Apaga o jogo e as pastas que ficaram vazias. O que já não estava lá (desinstalação interrompida antes) é pulado.
    func uninstall(_ plan: FTPUninstallPlan, progress: FTPProgress? = nil, cancel: CancelFlag? = nil) throws {
        progress?.plan(files: plan.items.count, bytes: 0)
        for (i, item) in plan.items.enumerated() {
            if cancel?.isCancelled == true { throw CancellationError() }
            let name = FTPListing.name(item.path)
            progress?.file(name, index: i + 1)
            do {
                try deleteRecursively(item.path, isDir: item.isDir, cancel: cancel)
            } catch {
                // conexão caiu: não dá para saber, então é erro
                if error is CancellationError || !isConnected { throw error }
                let stillThere = (try? list(FTPListing.parent(item.path)))?.contains { $0.name == name } ?? false
                if stillThere || !isConnected { throw error }
            }
        }
        for folder in plan.emptyFolders {
            guard (try? removeIfEmpty(folder)) == true else { break }
        }
    }
}
