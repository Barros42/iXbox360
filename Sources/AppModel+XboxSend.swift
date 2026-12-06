// Aba Jogos com o destino "Xbox 360 pela rede": cada jogo vai pelo FTP para a pasta dos jogos no console,
// do mesmo jeito que iria para o disco externo (<pasta dos jogos>/<Nome>/<TitleID>/00007000/…; DLC e Title Updates
// em <disco>/Content/<perfil>/<TitleID>/<tipo>/). ISOs são convertidos no Mac antes.

import SwiftUI
import AppKit

enum GamesDestination: String {
    case disk, xbox
}

extension AppModel {
    var sendsToXbox: Bool { gamesDestination == .xbox }

    /// A conexão do FTP está em uso: envio pela aba FTP ou jogos indo pela fila.
    var ftpBusy: Bool { isRunning && (busy == .ftp || (busy == .games && sendingToXbox)) }

    /// A pasta dos jogos no Xbox 360, do jeito que o FTP usa.
    var xboxGamesRoot: String { FTPGameScan.normalizedFolder(ftpGamesFolder) }

    func xboxTarget() -> FTPTarget? {
        guard ftpConnected, let client = ftpClient, xboxGamesRoot != "/" else { return nil }
        return FTPTarget(client: client, root: xboxGamesRoot)
    }

    /// Da aba FTP (modo Jogos): os jogos vão para a fila da aba Jogos, com destino o Xbox 360.
    func sendGamesToXbox(_ urls: [URL]) {
        gamesDestination = .xbox
        add(urls)
        tab = .games
    }

    func pickGamesToSend() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Mandar jogos para o Xbox 360")
        panel.message = String(localized: "ISOs são convertidos no Mac e depois vão pela rede para \(xboxGamesRoot). GOD, XBLA, DLC e pastas vão direto.")
        panel.prompt = String(localized: "Mandar")
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        sendGamesToXbox(panel.urls)
    }

    // MARK: - Envio de cada jogo

    /// ISO convertido: <TitleID>/00007000/… vai para <pasta dos jogos>/<Nome>/<TitleID>. Num jogo de mais de um disco,
    /// manda só este disco, para a pasta onde os outros discos já estão.
    func send(_ job: Job, folder: URL, to target: FTPTarget) async throws {
        var items = try await Task.detached { try FileCopier.scan(folder) }.value
        if let disc = job.disc { items = FileCopier.only(disc: disc.mediaID, in: items) }
        let name = await xboxGameFolderName(for: job, target: target)
        let what = job.disc?.isMultiDisc == true ? job.disc!.label.lowercased() : nil
        try await sendItems(job, items: items, from: folder, to: target.gameDir(name, titleID: folder.lastPathComponent), target: target, what: what)
        job.xboxPath = target.gameDir(name)
    }

    /// Pacote: jogo em <pasta dos jogos>/<Nome>/<TitleID>/<tipo>/; complemento em <disco>/Content/<perfil>/<TitleID>/<tipo>/.
    func sendPackage(_ job: Job, _ p: XboxPackage, to target: FTPTarget) async throws {
        let file = p.fileNameOnDrive
        var items = [FileCopier.Item(rel: p.typeFolder, isDir: true, size: 0),
                     FileCopier.Item(rel: p.typeFolder + "/" + file, isDir: false, size: GameScan.fileSize(p.url), src: p.url)]
        if let data = p.dataFolder {
            let inside = try await Task.detached { try FileCopier.scan(data) }.value
            let base = p.typeFolder + "/" + file + ".data"
            items.append(FileCopier.Item(rel: base, isDir: true, size: 0))
            items += inside.map { FileCopier.Item(rel: base + "/" + $0.rel, isDir: $0.isDir, size: $0.size,
                                                  src: $0.isDir ? nil : data.appendingPathComponent($0.rel)) }
        }
        let dir = p.isGame ? target.gameDir(await xboxGameFolderName(for: job, target: target), titleID: p.titleID)
                           : target.contentDir(profile: p.profileFolder, titleID: p.titleID)
        let what = job.disc?.isMultiDisc == true ? job.disc!.label.lowercased() : nil
        try await sendItems(job, items: items, from: p.url.deletingLastPathComponent(), to: dir, target: target, what: what)
        job.xboxPath = p.isGame ? FTPListing.parent(dir) : FTPListing.join(dir, p.typeFolder)
    }

    /// Jogo extraído: a pasta inteira vai para <pasta dos jogos>/<Nome>.
    func sendFolder(_ job: Job, to target: FTPTarget) async throws {
        let folder = job.sourceURL
        let items = try await Task.detached { try FileCopier.scan(folder) }.value
        let dir = target.gameDir(await xboxExtractedFolderName(for: job, target: target))
        try await sendItems(job, items: items, from: folder, to: dir, target: target, what: nil)
        job.xboxPath = dir
    }

    /// Manda `items` para `dir` no Xbox 360, com o progresso no jogo. Arquivo grande que já está lá com o mesmo tamanho
    /// não vai de novo (mandar de novo continua de onde parou); no fim confere o tamanho de cada arquivo.
    func sendItems(_ job: Job, items: [FileCopier.Item], from base: URL, to dir: String, target: FTPTarget, what: String?) async throws {
        let plan = FTPTransfer.sendPlan(items, from: base, to: dir)
        if let problem = FTPTransfer.uploadProblem(plan) { throw AppError(problem) }
        job.status = .copying(0)
        job.sendingOverFTP = true
        job.detail = String(localized: "Preparando…")
        job.remaining = ""
        defer { job.sendingOverFTP = false }
        appendLog("▶ " + (what.map { String(localized: "Mandando o \($0) para o Xbox 360: \(dir)") } ?? String(localized: "Mandando para o Xbox 360: \(dir)")))

        let progress = FTPProgress()
        let flag = cancelFlag, client = target.client
        let started = Date()
        var clock = ProgressClock()
        let task = Task.detached(priority: .userInitiated) { () throws -> (sent: Int, skipped: Int) in
            defer { progress.bytes.finish() }
            try client.ensureConnected()
            return try client.upload(plan, progress: progress, cancel: flag)
        }
        while !progress.bytes.isFinished {
            try? await Task.sleep(nanoseconds: 250_000_000)
            let total = progress.total, done = progress.bytes.bytes
            guard total > 0 else { continue }
            let fraction = min(1, Double(done) / Double(total))
            job.status = .copying(fraction)
            var detail = String(localized: "\(formatBytes(done)) de \(formatBytes(total))")
            let elapsed = Date().timeIntervalSince(started), moved = done - progress.skipped
            if elapsed > 1, moved > 0 { detail += " · " + String(localized: "\(formatBytes(Int64(Double(moved) / elapsed)))/s") }
            job.detail = detail
            if let r = clock.remaining(at: fraction) { job.remaining = remainingText(r) }
        }
        let r = try await task.value
        let total = FileCopier.totalSize(items)
        var line = "  " + String(localized: "\(formatBytes(total)) mandados e conferidos em \(Int(Date().timeIntervalSince(started)))s")
        if r.skipped > 0 { line += " " + (r.skipped == 1 ? String(localized: "(1 arquivo já estava lá)") : String(localized: "(\(r.skipped) arquivos já estavam lá)")) }
        appendLog(line)
    }

    /// Nome da pasta do jogo no Xbox 360. Num jogo de mais de um disco, se outro disco já estiver lá, usa a mesma pasta:
    /// o Xbox 360 só troca de disco se todos estiverem juntos em <TitleID>/00007000.
    private func xboxGameFolderName(for job: Job, target: FTPTarget) async -> String {
        let own = Naming.folderName(for: job.displayName)
        guard let d = job.disc, d.isMultiDisc else { return own }
        let client = target.client, root = target.root
        let found = await Task.detached { () -> String? in
            func has(_ folder: String) -> Bool {
                ((try? client.list(FTPListing.join(root, folder))) ?? []).contains { $0.isDir && $0.name.uppercased() == d.titleID }
            }
            if has(own) { return own }
            let folders = ((try? client.list(root)) ?? []).filter(\.isDir).map(\.name)
            return folders.first(where: has)
        }.value
        guard let found else { return own }
        if found != own { appendLog("  " + String(localized: "Outro disco de \(job.displayName) já está em “\(found)” no Xbox 360: o \(d.label.lowercased()) vai para a mesma pasta")) }
        return found
    }

    /// Nome da pasta de um jogo extraído no Xbox 360. Se já existir uma pasta com esse nome com outro jogo, põe o Title ID junto.
    private func xboxExtractedFolderName(for job: Job, target: FTPTarget) async -> String {
        let own = Naming.folderName(for: job.displayName)
        let client = target.client, dir = target.gameDir(own), tid = job.disc?.titleID
        let clash = await Task.detached { () -> Bool in
            guard let inside = try? client.list(dir), !inside.isEmpty else { return false }
            guard let xex = inside.first(where: { !$0.isDir && $0.name.lowercased() == "default.xex" }) else { return true }
            let head = try? client.head(FTPListing.join(dir, xex.name), maxBytes: 64 * 1024)
            return head.flatMap { XboxDisc.executionInfo(in: $0) }?.titleID != tid
        }.value
        guard clash else { return own }
        let alt = Naming.folderName(for: own + " " + (tid ?? "2"))
        appendLog("  " + String(localized: "Já existe outro jogo em “\(own)” no Xbox 360: este vai para “\(alt)”"))
        return alt
    }
}
