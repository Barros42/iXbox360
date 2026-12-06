// Aba FTP › Capas no Aurora: lê a lista de jogos do Aurora aberto no Xbox 360 e coloca, nos que estão sem, capa, fundo,
// ícone e banner, screenshots e descrição, tudo baixado da internet pelo Title ID. As imagens vão direto para a pasta
// do Aurora; a descrição entra no banco dele (Content.db), só nos campos vazios e com uma cópia guardada no Mac antes.

import SwiftUI
import AppKit

/// O texto da leitura, escrito fora da thread principal.
private final class LockedText: @unchecked Sendable {
    private let lock = NSLock()
    private var value = ""
    private var done = false
    var text: String { lock.lock(); defer { lock.unlock() }; return value }
    var isDone: Bool { lock.lock(); defer { lock.unlock() }; return done }
    func set(_ s: String) { lock.lock(); value = s; lock.unlock() }
    func finish() { lock.lock(); done = true; lock.unlock() }
}

extension AppModel {
    /// Os jogos marcados que vão receber alguma coisa, com o que falta em cada um.
    var auroraFTPPlan: [(game: AuroraFTP.Game, missing: Set<AuroraFTP.Part>)] {
        (auroraFTPGames ?? []).compactMap { g in
            guard !auroraFTPExcluded.contains(g.id) else { return nil }
            let missing = g.missing(auroraFTPParts)
            return missing.isEmpty ? nil : (g, missing)
        }
    }

    func openAuroraFTP() {
        guard ftpConnected, !ftpBusy else { return }
        showAuroraFTP = true
        loadAuroraFTP()
    }

    /// Baixa (numa cópia) a lista de jogos do Aurora e confere as imagens que cada jogo já tem.
    func loadAuroraFTP() {
        guard let client = ftpClient, ftpConnected, !isRunning, !auroraFTPLoading else { return }
        auroraFTPGeneration += 1
        let generation = auroraFTPGeneration
        auroraFTPLoading = true
        auroraFTPError = nil
        auroraFTPProgress = String(localized: "Lendo a lista de jogos do Aurora…")
        let state = LockedText()
        Task {
            let task = Task.detached(priority: .userInitiated) { () throws -> [AuroraFTP.Game] in
                defer { state.finish() }
                try client.ensureConnected()
                let temp = FileManager.default.temporaryDirectory.appendingPathComponent("ixbox360-aurora-\(UUID().uuidString)", isDirectory: true)
                return try client.auroraGames(temp: temp, cancel: CancelFlag()) { i, n in
                    state.set(String(localized: "Conferindo as imagens que cada jogo já tem (\(i) de \(n))…"))
                }
            }
            while !state.isDone {
                try? await Task.sleep(nanoseconds: 200_000_000)
                if generation == auroraFTPGeneration, !state.text.isEmpty { auroraFTPProgress = state.text }
            }
            let result = await task.result
            guard generation == auroraFTPGeneration else { return }
            auroraFTPLoading = false
            switch result {
            case .success(let games):
                auroraFTPGames = games
                auroraFTPExcluded.formIntersection(games.map(\.id))
                let noCover = games.filter { !$0.has(.cover) }.count, noInfo = games.filter { !$0.hasInfo }.count
                appendLog("▶ " + String(localized: "Aurora no Xbox 360: \(games.count) jogos na lista, \(noCover) sem capa, \(noInfo) sem descrição"))
            case .failure(let error):
                auroraFTPError = error.localizedDescription
                appendLog(String(localized: "ERRO: FTP: \(error.localizedDescription)"))
                if !client.isConnected, ftpClient === client { ftpLost(error) }
            }
        }
    }

    func setAuroraFTPPart(_ part: AuroraFTP.Part, _ on: Bool) {
        if on { auroraFTPParts.insert(part) } else { auroraFTPParts.remove(part) }
    }

    /// Marca ou desmarca todos os jogos.
    func setAllAuroraFTPGames(_ on: Bool) {
        auroraFTPExcluded = on ? [] : Set((auroraFTPGames ?? []).map(\.id))
    }

    /// Fecha a janela e coloca o que falta nos jogos marcados, com o progresso embaixo da janela principal.
    func sendAuroraFTP() {
        guard let client = ftpClient, ftpConnected, !isRunning else { return }
        let plan = auroraFTPPlan
        guard !plan.isEmpty else { return }
        let items = (auroraFTPGames ?? []).map(\.item)
        showAuroraFTP = false
        cancelFlag = CancelFlag()
        isRunning = true
        busy = .ftp
        overallProgress = 0
        taskDetail = ""
        statusText = String(localized: "Aurora: jogo \(1) de \(plan.count) — \(plan[0].game.item.name)")
        Task {
            await runAuroraFTP(plan, items: items, client: client)
            overallProgress = nil
            taskDetail = ""
            NSApp.dockTile.badgeLabel = nil
            isRunning = false
        }
    }

    private func runAuroraFTP(_ plan: [(game: AuroraFTP.Game, missing: Set<AuroraFTP.Part>)], items: [AuroraLibrary.Item],
                              client: FTPClient) async {
        let host = ftpHost
        appendLog("▶ " + (plan.count == 1 ? String(localized: "Aurora no Xbox 360 (\(host)): completando 1 jogo")
                                          : String(localized: "Aurora no Xbox 360 (\(host)): completando \(plan.count) jogos")))
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Colocando capas no Aurora")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let flag = cancelFlag
        let sent = ByteCounter()
        let started = Date()

        // as imagens de um Title ID são baixadas uma vez só (jogo de vários discos tem uma linha por disco)
        var wanted: [String: Set<AuroraLibrary.AssetKind>] = [:]
        for p in plan { wanted[p.game.item.titleID, default: []].formUnion(p.missing.compactMap(\.assetKind)) }
        var artCache: [String: AuroraArt] = [:]

        let dateStyle = AuroraDate.style(from: items.map { $0.text(.releaseDate) })
        if plan.contains(where: { $0.missing.contains(.info) }), dateStyle == nil {
            appendLog("  " + String(localized: "(nenhum jogo do banco tem data de lançamento para copiar o formato; a data fica em branco)"))
        }
        var updates: [AuroraLibrary.Update] = []
        var ready = 0, nothing = 0, failed = 0, offline = false
        var lost: Error?

        for (i, entry) in plan.enumerated() {
            if flag.isCancelled { break }
            let item = entry.game.item, missing = entry.missing
            statusText = String(localized: "Aurora: jogo \(i + 1) de \(plan.count) — \(item.name)")
            overallProgress = Double(i) / Double(plan.count)
            NSApp.dockTile.badgeLabel = "\(Int(Double(i) / Double(plan.count) * 100))%"
            var done: [String] = []
            var gameFailed = false

            if missing.contains(.info) {
                let r = await metadataFetcher.lookup(titleID: item.titleID, name: item.name, allowNetwork: true)
                if r.networkFailed { offline = true; break }
                if let m = r.metadata {
                    let new = AuroraLibrary.updates(for: item, from: m, dateStyle: dateStyle)
                    updates += new
                    if let label = AuroraLibrary.updatesLabel(new) { done.append(label) }
                }
            }

            let kinds = Set(missing.compactMap(\.assetKind))
            if !kinds.isEmpty {
                do {
                    let tid = item.titleID
                    let art: AuroraArt
                    if let cached = artCache[tid] {
                        art = cached
                    } else {
                        let w = wanted[tid] ?? kinds
                        art = try await metadataFetcher.auroraArt(titleID: tid, cover: w.contains(.cover), background: w.contains(.background),
                                                                  iconBanner: w.contains(.iconBanner),
                                                                  screenshots: w.contains(.screenshots) ? AuroraArt.maxScreenshots : 0)
                        artCache[tid] = art
                    }
                    if flag.isCancelled { break }
                    // converter para o formato do Xbox 360 leva alguns segundos: fora da thread principal
                    let assets = await Task.detached { art.assets(kinds).map { (kind: $0.kind, data: $0.file.data, label: $0.label) } }.value
                    if !assets.isEmpty {
                        let files = assets.map { (kind: $0.kind, data: $0.data) }
                        try await Task.detached(priority: .userInitiated) {
                            try client.ensureConnected()
                            try client.sendAuroraAssets(files, for: item, counter: sent, cancel: flag)
                        }.value
                        done += assets.map(\.label)
                        markAuroraFTP(item.id) { $0.assets.formUnion(assets.map(\.kind)) }
                    }
                } catch let e as URLError where Self.isOffline(e) {
                    offline = true
                    break
                } catch is CancellationError {
                    break
                } catch {
                    if !client.isConnected { lost = error; break }
                    gameFailed = true
                    failed += 1
                    appendLog("  \(item.name) [\(item.titleID)]: " + String(localized: "ERRO: \(error.localizedDescription)"))
                }
            }
            let elapsed = Date().timeIntervalSince(started)
            if sent.bytes > 0 {
                taskDetail = String(localized: "\(formatBytes(sent.bytes)) mandados") + (elapsed > 1 ? " · " + String(localized: "\(formatBytes(Int64(Double(sent.bytes) / elapsed)))/s") : "")
            }
            if gameFailed && done.isEmpty { continue }
            // "sem nada na internet" só quando faltava o principal (capa ou descrição) e nada veio
            let lackedMain = missing.contains(.cover) || (missing.contains(.info) && item.text(.description).isEmpty)
            if !done.isEmpty { ready += 1 } else if lackedMain { nothing += 1 }
            appendLog("  \(item.name) [\(item.titleID)]: " + (!done.isEmpty ? done.joined(separator: ", ")
                                                              : lackedMain ? String(localized: "nada encontrado na internet") : String(localized: "nada novo")))
        }

        // as descrições vão todas de uma vez, no fim: o banco é trocado uma vez só
        var problem: String?
        if !updates.isEmpty, lost == nil {
            statusText = String(localized: "Aurora: gravando as descrições no banco do Xbox 360…")
            overallProgress = nil
            do {
                let temp = FileManager.default.temporaryDirectory.appendingPathComponent("ixbox360-aurora-\(UUID().uuidString)", isDirectory: true)
                let pending = updates, backups = auroraBackupFolder
                let r = try await Task.detached(priority: .userInitiated) {
                    try client.ensureConnected()
                    return try client.updateAuroraDatabase(pending, temp: temp, backupName: "Xbox360", backupFolder: backups, cancel: CancelFlag())
                }.value
                if let backup = r.backup { appendLog("  " + String(localized: "Cópia de segurança do banco do Aurora: \(backup.path)")) }
                appendLog("  " + (r.changed == 1 ? String(localized: "1 informação gravada no Content.db") : String(localized: "\(r.changed) informações gravadas no Content.db")))
                for u in pending { markAuroraFTP(u.id) { $0.item.fields[u.field] = u.value } }
            } catch {
                problem = String(localized: "não foi possível gravar as descrições (\(error.localizedDescription))")
                appendLog(String(localized: "ERRO: \(problem!)"))
                if !client.isConnected { lost = error }
            }
        }

        var summary = flag.isCancelled ? String(localized: "Aurora: cancelado")
            : ready == 0 && nothing == 0 && failed == 0 ? String(localized: "Aurora: nada novo para colocar")
            : ready == 1 ? String(localized: "Aurora: 1 jogo preparado") : String(localized: "Aurora: \(ready) jogos preparados")
        if nothing > 0 { summary += String(localized: ", \(nothing) sem nada na internet") }
        if failed > 0 { summary += ", " + (failed == 1 ? String(localized: "1 com erro (veja o log)") : String(localized: "\(failed) com erro (veja o log)")) }
        if offline { summary += " · " + String(localized: "sem internet, tente de novo") }
        if let problem { summary += " · \(problem)" }
        if ready > 0 { summary += " · " + String(localized: "reinicie o Aurora no Xbox 360 para ver") }
        statusText = summary
        appendLog(summary)
        NSSound(named: NSSound.Name("Glass"))?.play()
        if let lost, ftpClient === client { ftpLost(lost) }
    }

    /// Atualiza o que a janela sabe de um jogo depois de mandar alguma coisa para ele.
    private func markAuroraFTP(_ id: Int64, _ change: (inout AuroraFTP.Game) -> Void) {
        guard var games = auroraFTPGames, let i = games.firstIndex(where: { $0.id == id }) else { return }
        change(&games[i])
        auroraFTPGames = games
    }
}
