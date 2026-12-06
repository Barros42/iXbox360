// Aba FTP: o Xbox 360 ligado com o Aurora (ou Freestyle), na mesma rede do Mac.

import SwiftUI
import AppKit

enum FTPState: Equatable {
    case disconnected
    case connecting
    case connected(banner: String)
    case failed(String)

    var isConnected: Bool { if case .connected = self { return true }; return false }
}

extension AppModel {
    var ftpConnected: Bool { ftpState.isConnected }

    /// O que está selecionado na pasta aberta.
    var ftpSelectedEntries: [FTPEntry] { ftpEntries.filter { ftpSelection.contains($0.id) } }

    /// Na raiz só aparecem os discos do Xbox 360 (Hdd1, Usb0…): ali não dá para gravar, renomear nem apagar.
    var ftpAtRoot: Bool { ftpPath == "/" }

    /// Atalhos para as pastas que mais se usa no Xbox 360.
    var ftpShortcuts: [(title: String, path: String, symbol: String)] {
        let games = gamesFolder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let g = games.isEmpty ? "Games" : games
        return [
            (String(localized: "Jogos no HD do Xbox 360"), "/Hdd1/\(g)", "internaldrive"),
            (String(localized: "Jogos no disco externo"), "/Usb0/\(g)", "externaldrive"),
            (String(localized: "DLC e Title Updates do HD"), "/Hdd1/Content/0000000000000000", "shippingbox"),
            (String(localized: "Todos os discos do Xbox 360"), "/", "square.grid.2x2"),
        ]
    }

    var ftpFooterText: String {
        switch ftpState {
        case .disconnected, .failed:
            return String(localized: "Ligue o Xbox 360 com o Aurora aberto, na mesma rede do Mac, e conecte no FTP dele")
        case .connecting:
            return String(localized: "Conectando em \(ftpHost)…")
        case .connected:
            if ftpMode == .games { return ftpGamesFooterText }
            if ftpLoading { return String(localized: "Abrindo \(ftpPath)…") }
            var text = ftpEntries.isEmpty ? String(localized: "\(ftpPath) está vazia") : String(localized: "\(Self.itemsText(ftpEntries.count)) em \(ftpPath)")
            let sel = ftpSelection.count
            if sel > 0 { text += " · " + (sel == 1 ? String(localized: "1 selecionado") : String(localized: "\(sel) selecionados")) }
            return text + " · " + (ftpAtRoot ? String(localized: "abra um disco para mandar arquivos") : String(localized: "arraste arquivos do Finder para mandar para o Xbox 360"))
        }
    }

    // MARK: - Conexão

    func ftpConnect(to address: String? = nil) {
        if let address { ftpHost = address }
        let parsed = FTPListing.address(ftpHost)
        if parsed.host != ftpHost { ftpHost = parsed.host }
        if let p = parsed.port { ftpPort = p }
        let host = parsed.host
        guard !host.isEmpty else {
            ftpState = .failed(String(localized: "Digite o IP do Xbox 360 (no Aurora, aperte Back no controle para ver)"))
            return
        }
        guard (1...65535).contains(ftpPort) else { ftpState = .failed(String(localized: "Porta inválida: \(String(ftpPort))")); return }
        if let old = ftpClient { Task.detached { old.disconnect() } }
        ftpClient = nil
        ftpGeneration += 1
        ftpGamesCancel.cancel()
        ftpGamesScanning = false
        ftpGames = []
        ftpGamesScanned = nil
        ftpGamesError = nil
        // pode ser outro Xbox 360: a lista do Aurora é lida de novo
        auroraFTPGeneration += 1
        auroraFTPLoading = false
        auroraFTPGames = nil
        auroraFTPError = nil
        auroraFTPExcluded = []
        let generation = ftpGeneration
        let client = FTPClient(host: host, port: UInt16(ftpPort), user: ftpUser, password: ftpPassword)
        ftpState = .connecting
        appendLog("▶ " + String(localized: "FTP: conectando em \(host):\(String(ftpPort))…"))
        Task {
            do {
                try await Task.detached { try client.connect() }.value
                guard generation == ftpGeneration else { client.disconnect(); return }
                ftpClient = client
                if client.user != ftpUser {
                    appendLog("  " + String(localized: "O usuário \(ftpUser) não serviu; entrou com o de fábrica (\(client.user))"))
                    ftpUser = client.user
                    ftpPassword = client.password
                }
                ftpState = .connected(banner: client.banner)
                appendLog("  " + (client.banner.isEmpty ? String(localized: "Conectado em \(host)") : String(localized: "Conectado em \(host) (\(client.banner))")))
                await ftpLoad(ftpPath, fallbackToRoot: true)
                // já procura os jogos: o modo Jogos abre pronto e a fila sabe o que já está no Xbox 360
                if generation == ftpGeneration, xboxGamesRoot != "/" { ftpScanGames(show: false) }
            } catch {
                guard generation == ftpGeneration else { return }
                ftpState = .failed(error.localizedDescription)
                appendLog(String(localized: "ERRO: FTP: \(error.localizedDescription)"))
            }
        }
    }

    func ftpDisconnect() {
        guard !ftpBusy else { return }
        ftpGeneration += 1
        ftpGamesCancel.cancel()
        ftpGamesScanning = false
        if let c = ftpClient { Task.detached { c.disconnect() } }
        ftpClient = nil
        ftpState = .disconnected
        ftpEntries = []
        ftpSelection = []
        if tab == .ftp { statusText = "" }
        appendLog("  " + String(localized: "FTP: desconectado"))
    }

    /// A conexão caiu e não voltou.
    func ftpLost(_ error: Error) {
        ftpGeneration += 1
        ftpGamesCancel.cancel()
        ftpGamesScanning = false
        ftpClient = nil
        ftpEntries = []
        ftpSelection = []
        ftpState = .failed(String(localized: "A conexão com o Xbox 360 caiu: \(error.localizedDescription)"))
        appendLog(String(localized: "ERRO: FTP: a conexão caiu (\(error.localizedDescription))"))
    }

    /// Procura servidores FTP na rede local (o Xbox 360 com o Aurora aparece primeiro).
    func ftpSearch() {
        guard !ftpSearching else { return }
        ftpSearching = true
        let port = UInt16(clamping: ftpPort)
        appendLog("▶ " + String(localized: "FTP: procurando o Xbox 360 na rede…"))
        Task {
            let (subnets, hosts) = await Task.detached { () -> ([String], [FTPDiscovery.Host]) in
                let nets = FTPDiscovery.localSubnets()
                return (nets.map(\.own), FTPDiscovery.scan(nets.flatMap(\.candidates), port: port))
            }.value
            ftpHosts = hosts
            ftpSearching = false
            ftpSearched = true
            if subnets.isEmpty {
                appendLog("  " + String(localized: "Este Mac não está em nenhuma rede local (Wi‑Fi ou cabo)"))
            } else {
                let nets = subnets.joined(separator: ", ")
                let found = hosts.map { $0.address + ($0.banner.isEmpty ? "" : " (\($0.banner))") }.joined(separator: ", ")
                appendLog("  " + (hosts.isEmpty ? String(localized: "Rede de \(nets): nenhum FTP achado") : String(localized: "Rede de \(nets): \(found)")))
            }
            if ftpHost.isEmpty || !ftpConnected, let best = hosts.first(where: \.looksLikeXbox) ?? (hosts.count == 1 ? hosts.first : nil) {
                ftpHost = best.address
            }
        }
    }

    // MARK: - Navegar

    func ftpOpen(_ path: String) {
        Task { await ftpLoad(path) }
    }

    func ftpOpen(_ entry: FTPEntry) {
        guard entry.isDir else { return }
        ftpOpen(FTPListing.join(ftpPath, entry.name))
    }

    func ftpGoUp() {
        guard !ftpAtRoot else { return }
        let from = FTPListing.name(ftpPath)
        Task {
            await ftpLoad(FTPListing.parent(ftpPath))
            if ftpEntries.contains(where: { $0.id == from }) { ftpSelection = [from] }
        }
    }

    func ftpRefresh() { ftpOpen(ftpPath) }

    /// Lista a pasta e passa a mostrar ela. `fallbackToRoot`: se não abrir (a pasta lembrada sumiu), abre a raiz.
    func ftpLoad(_ path: String, fallbackToRoot: Bool = false) async {
        guard let client = ftpClient, ftpConnected, !ftpLoading else { return }
        let generation = ftpGeneration
        ftpLoading = true
        defer { ftpLoading = false }
        let candidates = fallbackToRoot && path != "/" ? [path, "/"] : [path]
        var lastError: Error?
        for candidate in candidates {
            do {
                let entries = try await Task.detached { () throws -> [FTPEntry] in
                    try client.ensureConnected()
                    return try client.list(candidate)
                }.value
                guard generation == ftpGeneration else { return }
                if candidate != ftpPath { ftpSelection = [] }
                ftpSelection.formIntersection(entries.map(\.id))
                ftpEntries = entries
                ftpPath = candidate
                if tab == .ftp, !isRunning { statusText = "" }
                return
            } catch {
                lastError = error
            }
        }
        guard generation == ftpGeneration, let lastError else { return }
        if !client.isConnected {
            ftpLost(lastError)
        } else {
            statusText = lastError.localizedDescription
            appendLog(String(localized: "ERRO: FTP: \(lastError.localizedDescription)"))
        }
    }

    // MARK: - Pastas e arquivos

    /// Por que o nome não serve para o Xbox 360 (nil se serve).
    func ftpNameProblem(_ name: String, in dir: String, except old: String? = nil) -> String? {
        if !FTPListing.isValidName(name) { return String(localized: "Nome inválido: não pode ter \\ / : * ? \" < > |") }
        if FTPTransfer.isOnHDD(dir), name.count > FTPTransfer.fatxNameLimit {
            return String(localized: "O HD do Xbox 360 não aceita nomes com mais de \(FTPTransfer.fatxNameLimit) letras")
        }
        if name != old, ftpEntries.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame && $0.name != old }) {
            return String(localized: "Já existe “\(name)” nesta pasta")
        }
        return nil
    }

    func ftpCreateFolder(_ rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespaces)
        guard !ftpAtRoot else { return }
        if let problem = ftpNameProblem(name, in: ftpPath) { statusText = problem; return }
        let path = FTPListing.join(ftpPath, name)
        ftpQuick(String(localized: "pasta \(path) criada"), select: name) { try $0.makeDirectory(path) }
    }

    func ftpRename(_ entry: FTPEntry, to rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespaces)
        guard name != entry.name, !ftpAtRoot else { return }
        if let problem = ftpNameProblem(name, in: ftpPath, except: entry.name) { statusText = problem; return }
        let from = FTPListing.join(ftpPath, entry.name), to = FTPListing.join(ftpPath, name)
        ftpQuick(String(localized: "\(from) renomeado para \(name)"), select: name) { try $0.rename(from, to: to) }
    }

    /// Operação rápida (criar pasta, renomear), depois lista de novo.
    private func ftpQuick(_ done: String, select: String?, _ op: @escaping @Sendable (FTPClient) throws -> Void) {
        guard let client = ftpClient, !ftpLoading, !(isRunning && busy == .ftp) else { return }
        ftpLoading = true
        Task {
            var failed = false
            do {
                try await Task.detached {
                    try client.ensureConnected()
                    try op(client)
                }.value
                appendLog("  " + String(localized: "FTP: \(done)"))
            } catch {
                failed = true
                statusText = error.localizedDescription
                appendLog(String(localized: "ERRO: FTP: \(error.localizedDescription)"))
            }
            ftpLoading = false
            let message = statusText
            await ftpLoad(ftpPath)
            if failed { statusText = message }
            if !failed, let select, ftpEntries.contains(where: { $0.id == select }) { ftpSelection = [select] }
        }
    }

    func ftpDeleteSelected() {
        let entries = ftpSelectedEntries
        guard !entries.isEmpty, !ftpAtRoot, !isRunning else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = entries.count == 1 ? String(localized: "Apagar “\(entries[0].name)” do Xbox 360?") : String(localized: "Apagar \(entries.count) itens do Xbox 360?")
        alert.informativeText = entries.contains(where: \.isDir) ? String(localized: "As pastas são apagadas com tudo o que tem dentro. Não dá para desfazer.")
                                                                 : String(localized: "Não dá para desfazer.")
        alert.addButton(withTitle: String(localized: "Apagar")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancelar"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let dir = ftpPath
        appendLog("▶ " + String(localized: "FTP: apagando de \(dir): \(entries.map(\.name).joined(separator: ", "))"))
        runFTPTask(verb: String(localized: "Apagando"), cancelled: String(localized: "Cancelado: o que já tinha sido apagado não volta")) { client, progress, flag in
            progress.plan(files: entries.count, bytes: 0)
            for (i, e) in entries.enumerated() {
                progress.file(e.name, index: i + 1)
                try client.deleteRecursively(FTPListing.join(dir, e.name), isDir: e.isDir, cancel: flag)
            }
            return entries.count == 1 ? String(localized: "“\(entries[0].name)” apagado do Xbox 360") : String(localized: "\(entries.count) itens apagados do Xbox 360")
        }
    }

    // MARK: - Transferências

    func ftpPickUpload() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Mandar para o Xbox 360")
        panel.message = String(localized: "Escolha arquivos ou pastas para mandar para \(ftpPath) no Xbox 360")
        panel.prompt = String(localized: "Mandar")
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        ftpUpload(panel.urls)
    }

    /// Manda arquivos e pastas do Mac para a pasta aberta no Xbox 360.
    func ftpUpload(_ urls: [URL]) {
        guard ftpConnected else { statusText = String(localized: "Conecte no Xbox 360 antes de mandar arquivos"); return }
        guard !isRunning else { statusText = String(localized: "Espere terminar o que está rodando"); return }
        guard !ftpAtRoot else { statusText = String(localized: "Abra um disco do Xbox 360 (Hdd1, Usb0…) antes de mandar arquivos"); return }
        let urls = urls.filter { $0.isFileURL }
        guard !urls.isEmpty else { return }
        ftpMode = .files
        let dir = ftpPath
        appendLog("▶ " + String(localized: "FTP: mandando para \(dir): \(urls.map(\.lastPathComponent).joined(separator: ", "))"))
        runFTPTask(verb: String(localized: "Enviando"), cancelled: String(localized: "Envio cancelado: mandando de novo, continua de onde parou")) { client, progress, flag in
            let plan = try FTPTransfer.uploadPlan(urls, to: dir)
            if let problem = FTPTransfer.uploadProblem(plan) { throw AppError(problem) }
            let files = plan.filter { !$0.isDir }
            let r = try client.upload(plan, progress: progress, cancel: flag)
            let total = formatBytes(files.reduce(0) { $0 + $1.size })
            var text = files.count == 1 ? String(localized: "\(FTPListing.name(files[0].remote)) mandado para \(dir)")
                                        : String(localized: "\(files.count) arquivos (\(total)) mandados para \(dir)")
            if r.skipped > 0 { text += " " + (r.skipped == 1 ? String(localized: "(1 já estava lá)") : String(localized: "(\(r.skipped) já estavam lá)")) }
            if files.isEmpty { text = String(localized: "Pasta criada em \(dir)") }
            return String(localized: "\(text) e conferidos")
        }
    }

    func ftpPickDownload() {
        let entries = ftpSelectedEntries
        guard !entries.isEmpty, !ftpAtRoot else { return }
        let panel = NSOpenPanel()
        panel.title = String(localized: "Baixar do Xbox 360")
        panel.message = entries.count == 1 ? String(localized: "Onde guardar “\(entries[0].name)”") : String(localized: "Onde guardar os \(entries.count) itens")
        panel.prompt = String(localized: "Baixar aqui")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        ftpDownload(entries, to: dest)
    }

    /// Baixa do Xbox 360 para uma pasta do Mac (as pastas com tudo o que tem dentro).
    func ftpDownload(_ entries: [FTPEntry], to dest: URL) {
        guard ftpConnected, !isRunning, !entries.isEmpty else { return }
        let dir = ftpPath
        appendLog("▶ " + String(localized: "FTP: baixando de \(dir) para \(dest.path): \(entries.map(\.name).joined(separator: ", "))"))
        runFTPTask(verb: String(localized: "Baixando"), cancelled: String(localized: "Download cancelado: baixando de novo, continua de onde parou")) { client, progress, flag in
            let plan = try client.downloadPlan(entries, in: dir, to: dest, cancel: flag)
            let files = plan.filter { !$0.isDir }
            if let free = try? dest.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
               files.reduce(0, { $0 + $1.size }) > free {
                throw AppError(String(localized: "Não cabe no Mac: precisa de \(formatBytes(files.reduce(0) { $0 + $1.size })), tem \(formatBytes(free)) livres"))
            }
            let r = try client.download(plan, progress: progress, cancel: flag)
            var text = files.count == 1 ? String(localized: "\(files[0].local.lastPathComponent) baixado em \(dest.lastPathComponent)")
                                        : String(localized: "\(files.count) arquivos baixados em \(dest.lastPathComponent)")
            if r.skipped > 0 { text += " " + (r.skipped == 1 ? String(localized: "(1 já estava lá)") : String(localized: "(\(r.skipped) já estavam lá)")) }
            return text
        }
    }

    /// Roda uma transferência (ou apagar) na conexão do FTP, mostrando o progresso no rodapé. Dá para cancelar.
    /// `then`: roda no fim, só se deu certo.
    func runFTPTask(verb: String, cancelled: String, then: (@MainActor () -> Void)? = nil,
                            _ work: @escaping @Sendable (FTPClient, FTPProgress, CancelFlag) throws -> String) {
        guard let client = ftpClient, !isRunning else { return }
        cancelFlag = CancelFlag()
        let flag = cancelFlag
        isRunning = true
        busy = .ftp
        statusText = String(localized: "\(verb)…")
        overallProgress = nil
        taskDetail = ""
        let progress = FTPProgress()
        Task {
            let task = Task.detached(priority: .userInitiated) { () throws -> String in
                defer { progress.bytes.finish() }
                try client.ensureConnected()
                return try work(client, progress, flag)
            }
            let started = Date()
            var clock = ProgressClock()
            while !progress.bytes.isFinished {
                try? await Task.sleep(nanoseconds: 200_000_000)
                updateFTPProgress(verb: verb, progress, started: started, clock: &clock)
            }
            do {
                let summary = try await task.value
                statusText = summary
                appendLog("  " + summary)
                then?()
            } catch is CancellationError {
                statusText = cancelled
                appendLog("  " + cancelled)
            } catch {
                statusText = String(localized: "Erro: \(error.localizedDescription)")
                appendLog(String(localized: "ERRO: FTP: \(error.localizedDescription)"))
            }
            overallProgress = nil
            taskDetail = ""
            NSApp.dockTile.badgeLabel = nil
            isRunning = false
            let message = statusText
            if client.isConnected {
                await ftpLoad(ftpPath)
                statusText = message
            } else if ftpClient === client {
                ftpLost(AppError(String(localized: "o Xbox 360 parou de responder")))
            }
        }
    }

    private func updateFTPProgress(verb: String, _ p: FTPProgress, started: Date, clock: inout ProgressClock) {
        let count = p.count, index = p.index
        guard count > 0, index > 0 else { return }
        statusText = count > 1 ? String(localized: "\(verb) \(p.name) (\(index) de \(count))…") : String(localized: "\(verb) \(p.name)…")
        let total = p.total
        let done = p.bytes.bytes
        let fraction = total > 0 ? min(1, Double(done) / Double(total)) : Double(index - 1) / Double(count)
        overallProgress = fraction
        NSApp.dockTile.badgeLabel = "\(Int(fraction * 100))%"
        guard total > 0 else { taskDetail = ""; return }
        var detail = String(localized: "\(formatBytes(done)) de \(formatBytes(total))")
        let elapsed = Date().timeIntervalSince(started)
        let moved = done - p.skipped
        if elapsed > 1, moved > 0 { detail += " · " + String(localized: "\(formatBytes(Int64(Double(moved) / elapsed)))/s") }
        if let r = clock.remaining(at: fraction) { detail += " · " + remainingText(r) }
        taskDetail = detail
    }
}
