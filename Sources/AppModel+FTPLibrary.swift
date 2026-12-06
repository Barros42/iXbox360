// Aba FTP, modo Jogos: os jogos instalados numa pasta do Xbox 360, com capa e informações.

import SwiftUI
import AppKit

enum FTPMode: Hashable {
    case files, games
}

/// Um jogo achado no Xbox 360 (aba FTP) ou no disco externo (aba Biblioteca), com o que veio da internet.
@MainActor
final class RemoteGame: ObservableObject, Identifiable {
    let id: String
    let game: XboxGame
    let icon: NSImage?
    @Published var metadata: GameMetadata?
    @Published var cover: NSImage?
    @Published var loadingMetadata = false
    /// A busca da capa e das informações já terminou (achando ou não).
    @Published var lookedUp = false

    init(_ game: XboxGame) {
        id = game.id
        self.game = game
        icon = game.icon.flatMap(NSImage.init(data:))
    }

    var title: String { metadata?.title ?? game.name }

    /// "4D5307E6 · 2007 · Bungie"
    var subtitle: String {
        var parts: [String] = []
        if !game.titleID.isEmpty { parts.append(game.titleID) }
        if let year = metadata?.year { parts.append(year) }
        if let company = metadata?.developer ?? metadata?.publisher { parts.append(company) }
        return parts.joined(separator: " · ")
    }

    var hasTitleID: Bool { FTPGameScan.isTitleID(game.titleID) && game.titleID != "00000000" }
}

/// O que o escaneamento, que roda fora da thread principal, já fez.
final class GameScanState: @unchecked Sendable {
    private let lock = NSLock()
    private var _text = ""
    private var _games: [XboxGame] = []
    private var _finished = false
    var isFinished: Bool { lock.lock(); defer { lock.unlock() }; return _finished }
    func finish() { lock.lock(); _finished = true; lock.unlock() }
    func say(_ text: String) { lock.lock(); _text = text; lock.unlock() }
    func add(_ game: XboxGame) { lock.lock(); _games.append(game); lock.unlock() }
    /// O texto atual e os jogos lidos desde a última vez.
    func take() -> (String, [XboxGame]) {
        lock.lock(); defer { lock.unlock() }
        let games = _games
        _games = []
        return (_text, games)
    }
}

extension AppModel {
    var ftpGamesFooterText: String {
        if ftpGamesScanning { return ftpGamesProgress }
        if ftpGames.isEmpty, let error = ftpGamesError { return error }
        guard let folder = ftpGamesScanned else { return String(localized: "Escolha a pasta dos jogos no Xbox 360 e clique em Escanear") }
        return ftpGames.isEmpty ? String(localized: "Nenhum jogo em \(folder)") : String(localized: "\(ftpGamesCountText) em \(folder)")
    }

    /// "12 jogos (14 discos)": cada pacote GOD é um disco.
    var ftpGamesCountText: String {
        gamesText((games: ftpGames.count, discs: ftpGames.reduce(0) { $0 + max($1.game.files.count, 1) }))
    }

    /// Procura os jogos numa pasta do Xbox 360 (a escrita no campo, se `folder` for nil). `show`: passa a mostrar os jogos.
    func ftpScanGames(_ folder: String? = nil, show: Bool = true) {
        guard let client = ftpClient, ftpConnected, !ftpGamesScanning else { return }
        let root = FTPGameScan.normalizedFolder(folder ?? ftpGamesFolder)
        guard root != "/" else {
            statusText = String(localized: "Escolha uma pasta dentro de um disco do Xbox 360 (por exemplo \(FTPGameScan.defaultFolder))")
            return
        }
        ftpGamesFolder = root
        if show { ftpMode = .games }
        ftpGamesCancel = CancelFlag()
        let flag = ftpGamesCancel
        let generation = ftpGeneration
        ftpGamesScanning = true
        ftpGames = []
        ftpGamesSelection = nil
        ftpGamesError = nil
        ftpGamesProgress = String(localized: "Procurando jogos em \(root)…")
        appendLog("▶ " + String(localized: "FTP: procurando jogos em \(root)"))
        let state = GameScanState()

        let (covers, coverQueue) = AsyncStream.makeStream(of: RemoteGame.self)
        Task { await loadCovers(covers) }

        Task {
            let task = Task.detached(priority: .userInitiated) { () throws -> Bool in
                defer { state.finish() }
                try client.ensureConnected()
                let found = try FTPGameScan.find(in: root, list: { try client.list($0) }, cancel: flag) { dir, n in
                    state.say(n > 0 ? String(localized: "Procurando jogos em \(dir)… (\(n) até agora)") : String(localized: "Procurando jogos em \(dir)…"))
                }
                for (i, game) in found.games.enumerated() {
                    if flag.isCancelled { throw CancellationError() }
                    state.say(String(localized: "Lendo os jogos (\(i + 1) de \(found.games.count)): \(game.folderName)"))
                    state.add(FTPGameScan.readDetails(game, head: { try client.head($0, maxBytes: $1) }, list: { try client.list($0) }))
                }
                return found.truncated
            }
            @MainActor func collect() {
                let (text, games) = state.take()
                if !text.isEmpty { ftpGamesProgress = text }
                guard !games.isEmpty, generation == ftpGeneration else { return }
                let items = games.map { RemoteGame($0) }
                ftpGames = (ftpGames + items).sorted { $0.game.name.localizedStandardCompare($1.game.name) == .orderedAscending }
                for item in items { coverQueue.yield(item) }
            }
            while !state.isFinished {
                try? await Task.sleep(nanoseconds: 250_000_000)
                collect()
            }
            let result = await task.result
            collect()
            coverQueue.finish()
            guard generation == ftpGeneration else { return }
            ftpGamesScanning = false
            switch result {
            case .success(let truncated):
                ftpGamesScanned = root
                var text = ftpGames.isEmpty ? String(localized: "Nenhum jogo em \(root)") : String(localized: "\(ftpGamesCountText) em \(root)")
                if truncated { text += " " + String(localized: "(pasta grande demais: parei em \(FTPGameScan.maxFolders) pastas)") }
                let unreadable = ftpGames.filter { $0.game.problem != nil }.count
                if unreadable > 0 { text += " · " + String(localized: "\(unreadable) sem cabeçalho legível") }
                // procura de novo depois de mandar jogos (show: false): deixa a mensagem da fila na tela
                if show { statusText = text }
                appendLog("  " + text)
            case .failure(let error) where error is CancellationError:
                ftpGamesScanned = root
                let text = String(localized: "Busca de jogos interrompida: \(ftpGamesCountText) até agora")
                if show { statusText = text }
                appendLog("  " + text)
            case .failure(let error):
                ftpGamesScanned = ftpGames.isEmpty ? nil : root
                let text = client.isConnected && ftpGames.isEmpty
                    ? String(localized: "Não deu para abrir \(root) no Xbox 360: confira o caminho ou escolha outra pasta")
                    : String(localized: "Erro ao procurar jogos: \(error.localizedDescription)")
                // escaneamento automático (ao conectar): o erro aparece quando abrir o modo Jogos
                if ftpGames.isEmpty { ftpGamesError = text }
                if show { statusText = text }
                appendLog(String(localized: "ERRO: FTP: \(error.localizedDescription)"))
                if !client.isConnected, ftpClient === client { ftpLost(error) }
            }
        }
    }

    func ftpStopGameScan() {
        ftpGamesCancel.cancel()
        ftpGamesProgress = String(localized: "Parando…")
    }

    /// Capa e informações pela internet (ou do cache), três jogos por vez.
    func loadCovers(_ games: AsyncStream<RemoteGame>) async {
        await withTaskGroup(of: Void.self) { group in
            var running = 0
            for await game in games where game.hasTitleID {
                if running >= 3 { _ = await group.next(); running -= 1 }
                group.addTask { await self.lookupCover(game) }
                running += 1
            }
        }
    }

    private func lookupCover(_ game: RemoteGame) async {
        game.loadingMetadata = true
        let r = await metadataFetcher.lookup(titleID: game.game.titleID, name: game.game.name, allowNetwork: fetchMetadata)
        game.loadingMetadata = false
        game.lookedUp = true
        game.metadata = r.metadata
        if let data = r.cover, let image = NSImage(data: data) { game.cover = image }
    }

    /// A fila mandou jogos para `root`: se a biblioteca mostra essa pasta, procura de novo para os jogos novos aparecerem.
    func ftpGamesSent(to root: String) {
        guard ftpConnected, ftpGamesScanned == root, !ftpGamesScanning else { return }
        ftpScanGames(root, show: false)
    }

    // MARK: - Desinstalar

    /// Pergunta antes de desinstalar o jogo do Xbox 360.
    func ftpConfirmUninstall(_ game: RemoteGame) {
        guard ftpConnected, !isRunning else { return }
        let g = game.game
        guard let root = ftpGamesScanned, FTPGameScan.uninstallPlan(g, root: root) != nil else {
            statusText = String(localized: "“\(game.title)” é a própria pasta escaneada: apague pela aba Arquivos")
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Desinstalar “\(game.title)” do Xbox 360?")
        let what: String
        switch g.kind {
        case .package:
            if let size = g.size {
                what = g.files.count > 1 ? String(localized: "Apaga os \(g.files.count) discos do jogo (\(formatBytes(size))) de \(g.id).")
                                         : String(localized: "Apaga o jogo (\(formatBytes(size))) de \(g.id).")
            } else {
                what = g.files.count > 1 ? String(localized: "Apaga os \(g.files.count) discos do jogo de \(g.id).")
                                         : String(localized: "Apaga o jogo de \(g.id).")
            }
        case .extracted:
            what = String(localized: "Apaga a pasta \(g.folder) com tudo o que tem dentro.")
        }
        alert.informativeText = what + " " + String(localized: "DLC, Title Updates e saves ficam. Não dá para desfazer.")
        alert.addButton(withTitle: String(localized: "Desinstalar")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancelar"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        ftpUninstall(game)
    }

    /// Apaga o jogo do Xbox 360 e as pastas que ficarem vazias acima dele (a pasta dos jogos fica).
    func ftpUninstall(_ game: RemoteGame) {
        guard ftpConnected, !isRunning, let root = ftpGamesScanned,
              let plan = FTPGameScan.uninstallPlan(game.game, root: root) else { return }
        let g = game.game, title = game.title
        appendLog("▶ " + String(localized: "FTP: desinstalando \(title) (\(g.kind == .extracted ? g.folder : g.id))"))
        runFTPTask(verb: String(localized: "Desinstalando"), cancelled: String(localized: "Desinstalação interrompida: parte de “\(title)” já saiu. Desinstale de novo para terminar"),
                   then: { [weak self] in self?.ftpGameRemoved(g, plan: plan, root: root) }) { client, progress, flag in
            try client.uninstall(plan, progress: progress, cancel: flag)
            return String(localized: "“\(title)” desinstalado do Xbox 360") + (g.size.map { " " + String(localized: "(\(formatBytes($0)) livres a mais)") } ?? "")
        }
    }

    private func ftpGameRemoved(_ g: XboxGame, plan: FTPUninstallPlan, root: String) {
        ftpGames.removeAll { $0.game.id == g.id }
        if ftpGamesSelection == g.id { ftpGamesSelection = nil }
        // a aba Arquivos estava dentro do que saiu: volta para a pasta dos jogos
        let gone = plan.items.filter(\.isDir).map(\.path) + plan.emptyFolders
        if gone.contains(where: { ftpPath == $0 || ftpPath.hasPrefix($0 + "/") }) { ftpPath = root }
        appendLog("  " + String(localized: "Aurora: se o jogo continuar na lista, escaneie a pasta de novo (Settings › Content)"))
    }

    /// Baixa o jogo do Xbox 360 para uma pasta do Mac: o pacote vai para <destino>/<Nome>/<TitleID>, o jogo extraído
    /// para <destino>/<pasta>. Para pôr no disco externo depois, é só arrastar a pasta para a aba Jogos.
    func ftpPickDownload(_ game: RemoteGame) {
        guard ftpConnected, !isRunning else { return }
        let panel = NSOpenPanel()
        panel.title = String(localized: "Baixar do Xbox 360")
        panel.message = String(localized: "Onde guardar “\(game.title)”")
        panel.prompt = String(localized: "Baixar aqui")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        ftpDownloadGame(game, to: dest)
    }

    func ftpDownloadGame(_ game: RemoteGame, to dest: URL) {
        guard ftpConnected, !isRunning else { return }
        let g = game.game, title = game.title
        let local: URL
        switch g.kind {
        case .package: local = dest.appendingPathComponent(Naming.folderName(for: title), isDirectory: true)
        case .extracted: local = dest
        }
        let parent = FTPListing.parent(g.folder), entry = FTPEntry(name: FTPListing.name(g.folder), isDir: true, size: 0, date: "")
        appendLog("▶ " + String(localized: "FTP: baixando \(title) (\(g.folder)) para \(local.path)"))
        runFTPTask(verb: String(localized: "Baixando"), cancelled: String(localized: "Download cancelado: baixando de novo, continua de onde parou")) { client, progress, flag in
            let plan = try client.downloadPlan([entry], in: parent, to: local, cancel: flag)
            let size = plan.filter { !$0.isDir }.reduce(0) { $0 + $1.size }
            if let free = try? dest.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
               size > free {
                throw AppError(String(localized: "Não cabe no Mac: precisa de \(formatBytes(size)), tem \(formatBytes(free)) livres"))
            }
            let r = try client.download(plan, progress: progress, cancel: flag)
            var text = String(localized: "\(title) baixado em \((local.path as NSString).abbreviatingWithTildeInPath) (\(formatBytes(size)))")
            if r.skipped > 0 { text += ", " + (r.skipped == 1 ? String(localized: "1 arquivo já estava lá") : String(localized: "\(r.skipped) arquivos já estavam lá")) }
            return text
        }
    }

    /// Volta para Arquivos, na pasta do jogo.
    func ftpShowInFiles(_ game: RemoteGame) {
        ftpMode = .files
        ftpOpen(game.game.folder)
    }

    /// Atalhos para a pasta dos jogos.
    var ftpGameFolderShortcuts: [(title: String, path: String)] {
        let games = gamesFolder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let g = games.isEmpty ? "Games" : games
        var list = [(String(localized: "Put_Games_Here no HD do Xbox 360 (padrão)"), FTPGameScan.defaultFolder),
                    (String(localized: "\(g) no HD do Xbox 360"), "/Hdd1/\(g)"),
                    (String(localized: "\(g) no disco externo"), "/Usb0/\(g)"),
                    (String(localized: "Content do HD (jogos da Xbox Live)"), "/Hdd1/Content/0000000000000000")]
        if !ftpAtRoot, !list.contains(where: { $0.1 == ftpPath }) { list.append((String(localized: "A pasta aberta em Arquivos"), ftpPath)) }
        return list
    }
}
