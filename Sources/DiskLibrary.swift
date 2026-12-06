// Os jogos que já estão no disco externo (aba Biblioteca). É a mesma busca da biblioteca do FTP (FTPGameScan),
// lendo as pastas do disco em vez das do Xbox 360: pacotes GOD/XBLA/demo e jogos extraídos (default.xex).
// Só depende do Foundation, para poder ser testado fora do app.

import Foundation

enum DiskLibrary {
    /// O que tem numa pasta do disco, no formato de uma listagem do FTP. Fica de fora o que o macOS esconde
    /// (.Trashes, .Spotlight-V100, ._Halo…) e os atalhos.
    static func list(_ path: String) throws -> [FTPEntry] {
        let fm = FileManager.default
        return try fm.contentsOfDirectory(atPath: path).sorted().compactMap { name in
            guard !name.hasPrefix(".") else { return nil }
            guard let attrs = try? fm.attributesOfItem(atPath: FTPListing.join(path, name)),
                  let type = attrs[.type] as? FileAttributeType, type == .typeDirectory || type == .typeRegular else { return nil }
            let isDir = type == .typeDirectory
            return FTPEntry(name: name, isDir: isDir, size: isDir ? 0 : (attrs[.size] as? NSNumber)?.int64Value ?? 0, date: "")
        }
    }

    /// Os primeiros `count` bytes de um arquivo (o cabeçalho do pacote, o começo do default.xex).
    static func head(_ path: String, _ count: Int) throws -> Data {
        let h = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? h.close() }
        return try h.read(upToCount: count) ?? Data()
    }

    /// Soma o tamanho dos arquivos de uma pasta e de tudo o que tem dentro.
    static func folderSize(_ path: String) -> Int64 {
        guard let en = FileManager.default.enumerator(atPath: path) else { return 0 }
        var total: Int64 = 0
        while en.nextObject() != nil {
            if let attrs = en.fileAttributes, attrs[.type] as? FileAttributeType == .typeRegular {
                total += (attrs[.size] as? NSNumber)?.int64Value ?? 0
            }
        }
        return total
    }

    /// "/Volumes/XBOX360/Games/Halo 3" → "Games/Halo 3"
    static func relative(_ path: String, to root: String) -> String {
        let base = root.hasSuffix("/") ? root : root + "/"
        return path.hasPrefix(base) ? String(path.dropFirst(base.count)) : path
    }

    /// As pastas que o pacote do exploit põe no disco (em minúsculas, relativas à raiz): o que estiver numa delas
    /// é do exploit (o Aurora, o Freestyle, o payload do BadUpdate e os pacotes dele em Content), não um jogo.
    static func exploitFolders(_ exploit: ExploitPackage?) -> Set<String> {
        Set((exploit?.items ?? []).filter(\.isDir).map { $0.rel.lowercased() })
    }

    /// Procura os jogos no disco inteiro, até `FTPGameScan.maxDepth` pastas para dentro (Games › Nome › TitleID e
    /// Content › 0000000000000000 › TitleID cabem), menos os que vieram com o exploit.
    static func find(in root: String, exploitFolders: Set<String>, cancel: CancelFlag? = nil,
                     progress: ((String, Int) -> Void)? = nil) throws -> (games: [XboxGame], truncated: Bool) {
        let found = try FTPGameScan.find(in: root, list: list, cancel: cancel) { dir, n in progress?(relative(dir, to: root), n) }
        let games = found.games.filter { !exploitFolders.contains(relative($0.id, to: root).lowercased()) }
        return (games, found.truncated)
    }

    /// Lê o cabeçalho do jogo (nome, Title ID, ícone, discos) e soma o tamanho dele no disco.
    static func readDetails(_ game: XboxGame) -> XboxGame {
        var g = FTPGameScan.readDetails(game, head: head, list: list)
        // no FTP, somar um jogo extraído seria listar milhares de pastas; aqui é rápido
        if g.kind == .extracted { g.size = folderSize(g.folder) }
        return g
    }
}

extension XboxGame {
    /// Os discos de um jogo GOD que não estão no disco (o cabeçalho diz "disco 1 de 2" e só tem o 1).
    var missingDiscs: [Int] {
        guard case .package = kind, discCount > 1, !discNumbers.isEmpty else { return [] }
        let have = Set(discNumbers)
        return (1...discCount).filter { !have.contains($0) }
    }
}
