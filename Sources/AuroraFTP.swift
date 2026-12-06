// O Aurora que está aberto no Xbox 360, pela rede (FTP): capa, fundo, ícone, banner, screenshots e descrição dos jogos.
// O FTP do Aurora mostra a pasta do próprio Aurora como /Game (é o caminho que o Aurora Asset Editor usa):
//  • a lista de jogos fica em /Game/Data/DataBases/Content.db;
//  • as imagens ficam em /Game/Data/GameData/<TitleID>_<Id>/GC<TitleID>.asset (BK fundo, GL ícone e banner, SS screenshots).
// As imagens vão direto para a pasta do jogo. A descrição fica no banco, que o Aurora deixa aberto enquanto roda: o app baixa
// o banco de novo, guarda uma cópia no Mac, preenche só os campos vazios, manda de volta e confere byte a byte. Se não
// chegar igual, põe o original de volta.
// Só depende do Foundation (e do SQLite, pelo Aurora.swift), para poder ser testado fora do app.

import Foundation

enum AuroraFTP {
    static let databaseDir = "/Game/Data/DataBases"
    static let databaseName = "Content.db"
    static let gameDataDir = "/Game/Data/GameData"
    static var databasePath: String { FTPListing.join(databaseDir, databaseName) }
    /// Um .asset sem imagem é só o cabeçalho (2048 bytes): maior que isso tem imagem.
    static let emptyAssetSize: Int64 = 2048
    /// O banco do Aurora tem alguns MB; muito maior que isso não é ele.
    static let maxDatabaseSize: Int64 = 512 * 1024 * 1024

    /// O que dá para colocar num jogo.
    enum Part: String, CaseIterable, Hashable, Sendable {
        case cover, background, iconBanner, screenshots, info

        var assetKind: AuroraLibrary.AssetKind? {
            switch self {
            case .cover: return .cover
            case .background: return .background
            case .iconBanner: return .iconBanner
            case .screenshots: return .screenshots
            case .info: return nil
            }
        }
    }

    /// Um jogo da lista do Aurora e o que ele já tem no Xbox 360.
    struct Game: Identifiable, Equatable, Sendable {
        var item: AuroraLibrary.Item
        /// Imagens que já estão na pasta do jogo.
        var assets: Set<AuroraLibrary.AssetKind>
        var id: Int64 { item.id }

        /// Já tem descrição, desenvolvedora e publisher. A data não conta: ela só entra quando o banco tem outra
        /// data para copiar o formato.
        var hasInfo: Bool { [AuroraLibrary.Field.description, .developer, .publisher].allSatisfy { !item.text($0).isEmpty } }
        func has(_ part: Part) -> Bool { part.assetKind.map { assets.contains($0) } ?? hasInfo }
        func missing(_ parts: Set<Part>) -> Set<Part> { parts.filter { !has($0) } }
    }

    static func folder(for item: AuroraLibrary.Item) -> String { FTPListing.join(gameDataDir, item.folderName) }

    static func assetPath(_ kind: AuroraLibrary.AssetKind, for item: AuroraLibrary.Item) -> String {
        FTPListing.join(folder(for: item), kind.rawValue + item.titleID + ".asset")
    }

    /// As imagens que já estão na pasta do jogo, pela listagem (o tamanho basta: o FATX não diferencia maiúsculas).
    static func assetsPresent(in entries: [FTPEntry], titleID: String) -> Set<AuroraLibrary.AssetKind> {
        let sizes = Dictionary(entries.filter { !$0.isDir }.map { ($0.name.uppercased(), $0.size) }, uniquingKeysWith: max)
        return Set(AuroraLibrary.AssetKind.allCases.filter {
            (sizes[($0.rawValue + titleID + ".asset").uppercased()] ?? 0) > emptyAssetSize
        })
    }

    /// O banco usa o journal comum (não WAL): dá para trocar o arquivo inteiro. Bytes 18 e 19 do cabeçalho do SQLite.
    static func isRollbackJournal(_ header: Data) -> Bool {
        let b = [UInt8](header.prefix(20))
        return b.count == 20 && b.prefix(16) == ArraySlice(Array("SQLite format 3\0".utf8)) && b[18] == 1 && b[19] == 1
    }

    static var notFound: AppError {
        AppError(String(localized: "O Aurora não foi encontrado pelo FTP (falta \(databasePath)). Abra o Aurora no Xbox 360 e conecte no FTP dele: o do Freestyle não serve"))
    }

    /// Arquivos que o SQLite deixa ao lado do banco enquanto grava: com eles lá, o banco não pode ser trocado.
    static func busyFiles(_ entries: [FTPEntry]) -> [String] {
        entries.filter { e in
            !e.isDir && e.size > 0 && ["-wal", "-journal"].contains { e.name.lowercased() == databaseName.lowercased() + $0 }
        }.map(\.name)
    }
}

extension FTPClient {
    /// Baixa o Content.db do Aurora para `file`. Devolve a listagem da pasta do banco.
    @discardableResult
    func downloadAuroraDatabase(to file: URL, cancel: CancelFlag) throws -> [FTPEntry] {
        let entries: [FTPEntry]
        do {
            entries = try list(AuroraFTP.databaseDir)
        } catch {
            if !isConnected { throw error }
            throw AuroraFTP.notFound
        }
        guard let db = entries.first(where: { !$0.isDir && $0.name.lowercased() == AuroraFTP.databaseName.lowercased() }), db.size > 0 else {
            throw AuroraFTP.notFound
        }
        guard db.size <= AuroraFTP.maxDatabaseSize else { throw AppError(String(localized: "O Content.db do Xbox 360 tem \(formatBytes(db.size)): grande demais para ser do Aurora")) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try download(FTPListing.join(AuroraFTP.databaseDir, db.name), to: file, counter: ByteCounter(), cancel: cancel)
        let got = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard got == db.size else {
            throw AppError(String(localized: "\(db.name) chegou incompleto no Mac (\(formatBytes(got)) de \(formatBytes(db.size)))"))
        }
        // em modo WAL, o que o Aurora gravou por último ainda está no -wal
        if let wal = entries.first(where: { !$0.isDir && $0.size > 0 && $0.name.lowercased() == db.name.lowercased() + "-wal" }) {
            try download(FTPListing.join(AuroraFTP.databaseDir, wal.name), to: URL(fileURLWithPath: file.path + "-wal"), counter: ByteCounter(), cancel: cancel)
        }
        return entries
    }

    /// Os jogos do Aurora que está aberto e as imagens que cada um já tem. `temp`: pasta do Mac para a cópia do banco
    /// (apagada no fim). `progress` recebe o jogo que está sendo conferido e o total.
    func auroraGames(temp: URL, cancel: CancelFlag, progress: ((Int, Int) -> Void)? = nil) throws -> [AuroraFTP.Game] {
        defer { try? FileManager.default.removeItem(at: temp) }
        let copy = temp.appendingPathComponent(AuroraFTP.databaseName)
        try downloadAuroraDatabase(to: copy, cancel: cancel)
        let items: [AuroraLibrary.Item]
        do {
            items = try AuroraLibrary.readItems(database: copy, writable: true).filter(\.isGame)
        } catch {
            throw AppError(String(localized: "O \(AuroraFTP.databasePath) do Xbox 360 não é do Aurora (\(error.localizedDescription))"))
        }
        // pastas que o Aurora já criou em GameData; jogo sem pasta não tem imagem nenhuma
        var folders = Set<String>()
        do {
            folders = Set(try list(AuroraFTP.gameDataDir).filter(\.isDir).map { $0.name.uppercased() })
        } catch {
            if !isConnected { throw error }
        }
        var games: [AuroraFTP.Game] = []
        for (i, item) in items.enumerated() {
            if cancel.isCancelled { throw CancellationError() }
            progress?(i + 1, items.count)
            var assets = Set<AuroraLibrary.AssetKind>()
            if folders.contains(item.folderName.uppercased()) {
                do {
                    assets = AuroraFTP.assetsPresent(in: try list(AuroraFTP.folder(for: item)), titleID: item.titleID)
                } catch {
                    if !isConnected { throw error }
                }
            }
            games.append(AuroraFTP.Game(item: item, assets: assets))
        }
        return games.sorted { $0.item.name.localizedStandardCompare($1.item.name) == .orderedAscending }
    }

    /// Manda os .asset de um jogo para a pasta dele em GameData (cria a pasta, se faltar) e confere o tamanho de cada um.
    func sendAuroraAssets(_ assets: [(kind: AuroraLibrary.AssetKind, data: Data)], for item: AuroraLibrary.Item,
                          counter: ByteCounter? = nil, cancel: CancelFlag? = nil) throws {
        guard !assets.isEmpty else { return }
        let folder = AuroraFTP.folder(for: item)
        try makeDirectories(folder)
        for asset in assets {
            try store(asset.data, to: AuroraFTP.assetPath(asset.kind, for: item), counter: counter, cancel: cancel)
        }
        let sizes = Dictionary(try list(folder).filter { !$0.isDir }.map { ($0.name.uppercased(), $0.size) }, uniquingKeysWith: max)
        for asset in assets {
            let name = FTPListing.name(AuroraFTP.assetPath(asset.kind, for: item)), want = Int64(asset.data.count)
            guard let got = sizes[name.uppercased()] else {
                throw AppError(String(localized: "\(name) chegou incompleto no Xbox 360 (não está lá de \(formatBytes(want)))"))
            }
            guard got == want else {
                throw AppError(String(localized: "\(name) chegou incompleto no Xbox 360 (\(formatBytes(got)) de \(formatBytes(want)))"))
            }
        }
    }

    /// Preenche os campos vazios no Content.db do Aurora aberto no Xbox 360:
    ///  1. baixa o banco de novo (o Aurora pode ter mudado alguma coisa desde a leitura) e guarda uma cópia no Mac;
    ///  2. grava numa cópia de trabalho, só nos campos vazios, e confere o banco;
    ///  3. confere que o Aurora não mexeu no banco enquanto isso, manda de volta e baixa outra vez para comparar.
    /// Se o envio falhar ou o banco não chegar igual, manda o original de volta. Devolve quantos campos mudaram e a cópia.
    func updateAuroraDatabase(_ updates: [AuroraLibrary.Update], temp: URL, backupName: String,
                              backupFolder: URL? = nil, cancel: CancelFlag) throws -> (changed: Int, backup: URL?) {
        guard !updates.isEmpty else { return (0, nil) }
        let fm = FileManager.default
        defer { try? fm.removeItem(at: temp) }
        let original = temp.appendingPathComponent("original/" + AuroraFTP.databaseName)
        let entries = try downloadAuroraDatabase(to: original, cancel: cancel)
        let busy = AuroraFTP.busyFiles(entries)
        guard busy.isEmpty else {
            throw AppError(String(localized: "o Aurora está gravando no banco agora (\(busy.joined(separator: ", "))); tente de novo daqui a pouco"))
        }
        let originalBytes = try Data(contentsOf: original)
        guard AuroraFTP.isRollbackJournal(originalBytes) else {
            throw AppError(String(localized: "o banco do Aurora está num modo (WAL) que não deixa trocar o arquivo pela rede"))
        }
        let backup = try AuroraLibrary.backupDatabase(original, name: backupName, in: backupFolder)

        let edited = temp.appendingPathComponent("editado/" + AuroraFTP.databaseName)
        try fm.createDirectory(at: edited.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: original, to: edited)
        let changed = try AuroraLibrary.apply(updates, database: edited)
        guard changed > 0 else { return (0, backup) }
        guard try SQLiteDB(edited, writable: false).quickCheck() else {
            throw AppError(String(localized: "O banco do Aurora (Content.db) está danificado"))
        }
        let newBytes = try Data(contentsOf: edited)

        // o Aurora mexeu no banco enquanto isso? então não troca (perderia o que ele gravou)
        let current = temp.appendingPathComponent("atual/" + AuroraFTP.databaseName)
        let again = try downloadAuroraDatabase(to: current, cancel: cancel)
        guard AuroraFTP.busyFiles(again).isEmpty, try Data(contentsOf: current) == originalBytes else {
            throw AppError(String(localized: "o Aurora mudou o banco enquanto o app preparava as descrições; tente de novo"))
        }

        let path = AuroraFTP.databasePath
        func restore() -> Bool {
            (try? ensureConnected()) != nil && (try? store(originalBytes, to: path, deleteOnFailure: false)) != nil
        }
        do {
            try store(newBytes, to: path, deleteOnFailure: false)
        } catch {
            let back = restore()
            throw AppError(back ? String(localized: "o Content.db não chegou ao Xbox 360 (\(error.localizedDescription)); o original foi posto de volta")
                                : String(localized: "o Content.db não chegou ao Xbox 360 (\(error.localizedDescription)). A cópia de segurança está em \(backup.path)"))
        }
        let check = temp.appendingPathComponent("conferido/" + AuroraFTP.databaseName)
        let arrived = (try? downloadAuroraDatabase(to: check, cancel: CancelFlag())) != nil && (try? Data(contentsOf: check)) == newBytes
        guard arrived else {
            let back = restore()
            throw AppError(back ? String(localized: "o Content.db chegou diferente ao Xbox 360; o original foi posto de volta")
                                : String(localized: "o Content.db chegou diferente ao Xbox 360. A cópia de segurança está em \(backup.path)"))
        }
        return (changed, backup)
    }
}
