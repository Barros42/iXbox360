// Aba Biblioteca: os jogos que já estão no disco externo, com capa e descrição.

import SwiftUI
import AppKit

extension AppModel {
    /// O disco da lista na tela ainda é o selecionado (a lista é dele).
    var libraryIsCurrent: Bool { libraryVolume != nil && libraryVolume == selectedVolume?.id }

    /// "12 jogos (14 discos)": cada pacote GOD é um disco.
    var libraryCountText: String {
        gamesText((games: libraryGames.count, discs: libraryGames.reduce(0) { $0 + max($1.game.files.count, 1) }))
    }

    /// Quanto os jogos ocupam no disco.
    var librarySize: Int64 { libraryGames.reduce(0) { $0 + ($1.game.size ?? 0) } }

    /// Em cima da lista: "3 jogos (4 discos) em XBOX360 · 568,5 MB".
    var librarySummaryText: String {
        guard let volume = selectedVolume else { return "" }
        if libraryScanning { return libraryProgress }
        guard libraryIsCurrent else { return "" }
        if libraryGames.isEmpty { return String(localized: "Nenhum jogo em \(volume.name)") }
        var text = String(localized: "\(libraryCountText) em \(volume.name) · \(formatBytes(librarySize))")
        if libraryTruncated { text += " " + String(localized: "(disco grande demais: parei em \(FTPGameScan.maxFolders) pastas)") }
        return text
    }

    var libraryFooterText: String {
        guard selectedVolume != nil else { return String(localized: "Conecte o disco externo para ver os jogos que estão nele") }
        if libraryScanning { return libraryProgress }
        if let error = libraryError { return error }
        guard libraryIsCurrent, !libraryGames.isEmpty else { return "" }
        return String(localized: "Clique num jogo para ver a ficha, com as screenshots · arraste jogos para cá para mandar para o disco")
    }

    /// Algo pode ter mudado no disco (outro disco, jogos copiados, formatação): a lista é lida de novo quando
    /// a aba Biblioteca estiver aberta (agora, se já estiver).
    func libraryDiskChanged() {
        libraryStale = true
        if tab == .library { libraryScanIfNeeded() }
    }

    /// Lê o disco se a lista é de outro disco ou pode estar velha.
    func libraryScanIfNeeded() {
        guard let volume = selectedVolume else {
            libraryCancel.cancel()
            libraryGames = []
            libraryVolume = nil
            libraryScanning = false
            libraryError = nil
            return
        }
        guard libraryStale || libraryVolume != volume.id else { return }
        libraryScan()
    }

    /// Procura os jogos no disco externo selecionado (se já estava lendo, começa de novo). Os que já estavam na
    /// lista continuam com a capa e as informações; só os novos vão buscar na internet.
    func libraryScan() {
        guard let volume = selectedVolume else { return }
        libraryCancel.cancel()
        let root = volume.url.path
        let sameDisk = libraryVolume == volume.id
        // outro disco: a lista aparece enquanto lê; o mesmo disco: a lista velha fica até a nova ficar pronta
        let incremental = !sameDisk || libraryGames.isEmpty
        let previous = sameDisk ? Dictionary(libraryGames.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) : [:]
        libraryCancel = CancelFlag()
        let flag = libraryCancel
        libraryStale = false
        libraryScanning = true
        libraryError = nil
        libraryTruncated = false
        libraryVolume = volume.id
        if incremental { libraryGames = [] }
        libraryProgress = String(localized: "Procurando jogos em \(volume.name)…")
        let folders = DiskLibrary.exploitFolders(exploit)
        let state = GameScanState()

        let (covers, coverQueue) = AsyncStream.makeStream(of: RemoteGame.self)
        Task { await loadCovers(covers) }

        Task {
            let task = Task.detached(priority: .userInitiated) { () throws -> Bool in
                defer { state.finish() }
                let found = try DiskLibrary.find(in: root, exploitFolders: folders, cancel: flag) { dir, n in
                    state.say(n > 0 ? String(localized: "Procurando jogos em \(dir)… (\(n) até agora)") : String(localized: "Procurando jogos em \(dir)…"))
                }
                for (i, game) in found.games.enumerated() {
                    if flag.isCancelled { throw CancellationError() }
                    state.say(String(localized: "Lendo os jogos (\(i + 1) de \(found.games.count)): \(game.folderName)"))
                    state.add(DiskLibrary.readDetails(game))
                }
                return found.truncated
            }
            var all: [RemoteGame] = []
            @MainActor func collect() {
                let (text, games) = state.take()
                guard libraryCancel === flag else { return }
                if !text.isEmpty { libraryProgress = text }
                guard !games.isEmpty else { return }
                for g in games {
                    if let old = previous[g.id], old.game == g {
                        all.append(old)
                    } else {
                        let item = RemoteGame(g)
                        all.append(item)
                        coverQueue.yield(item)
                    }
                }
                all.sort { $0.game.name.localizedStandardCompare($1.game.name) == .orderedAscending }
                if incremental { libraryGames = all }
            }
            while !state.isFinished {
                try? await Task.sleep(nanoseconds: 200_000_000)
                collect()
            }
            let result = await task.result
            collect()
            coverQueue.finish()
            // outro disco foi escolhido no meio: a leitura nova cuida da lista
            guard libraryCancel === flag else { return }
            libraryScanning = false
            switch result {
            case .success(let truncated):
                libraryGames = all
                libraryTruncated = truncated
                appendLog(String(localized: "Biblioteca: \(libraryCountText) em \(volume.name) (\(formatBytes(librarySize)))"))
            case .failure(let error) where error is CancellationError:
                libraryGames = all
                libraryStale = true
            case .failure(let error):
                libraryGames = all
                libraryStale = true
                libraryError = String(localized: "Não deu para ler \(volume.name): \(error.localizedDescription)")
                appendLog(String(localized: "ERRO: Biblioteca: \(error.localizedDescription)"))
            }
        }
    }

    /// Onde o jogo está, para mostrar na tela: "XBOX360/Games/Halo 3/4D5307E6" (sem o disco: "Games/Halo 3/4D5307E6").
    func libraryLocation(_ game: XboxGame, withDisk: Bool = true) -> String {
        guard let volume = selectedVolume else { return game.folder }
        let path = DiskLibrary.relative(game.folder, to: volume.url.path)
        return withDisk ? volume.name + "/" + path : path
    }

    func libraryReveal(_ game: RemoteGame) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: game.game.folder)])
    }
}
