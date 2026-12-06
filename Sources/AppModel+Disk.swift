import SwiftUI
import AppKit

// As abas "Preparar disco" (formatar em FAT32) e "Exploit" (copiar o pacote para a raiz do disco).
extension AppModel {

    // MARK: - Discos físicos

    /// Imagens de disco só entram na lista para testar (IXBOX360_DISK_IMAGES=1).
    nonisolated static var allowDiskImages: Bool {
        ProcessInfo.processInfo.environment["IXBOX360_DISK_IMAGES"] == "1" || UserDefaults.standard.bool(forKey: "allowDiskImages")
    }

    var selectedDisk: ExternalDisk? { disks.first { $0.id == formatDiskID } }

    /// O disco físico do volume escolhido no topo da janela.
    var diskOfSelectedVolume: ExternalDisk? {
        guard let v = selectedVolume else { return nil }
        return disks.first { $0.contains(mountPoint: v.url.path) }
    }

    func refreshDisks() {
        diskListGeneration += 1
        let generation = diskListGeneration
        let images = Self.allowDiskImages
        loadingDisks = true
        Task {
            let list = await Task.detached { DiskUtil.externalDisks(includeImages: images) }.value
            guard generation == diskListGeneration else { return }
            loadingDisks = false
            if list != disks { disks = list }
            if selectedDisk == nil {
                formatDiskID = diskOfSelectedVolume?.id ?? list.first?.id ?? ""
            }
        }
    }

    /// Escolher um disco na lista também escolhe o volume dele (se o macOS montou algum) para as outras abas.
    func selectDisk(_ disk: ExternalDisk) {
        formatDiskID = disk.id
        if let mount = disk.partitions.compactMap(\.mountPoint).first, volumes.contains(where: { $0.id == mount }) {
            selectedVolumePath = mount
        }
    }

    var diskFooterText: String {
        if disks.isEmpty { return loadingDisks ? String(localized: "Procurando discos externos…") : String(localized: "Conecte um disco externo no Mac") }
        guard let d = selectedDisk else { return String(localized: "Escolha um disco na lista") }
        if d.isReadyForXbox { return String(localized: "\(d.displayName) já está em FAT32: o próximo passo é a aba Exploit") }
        return String(localized: "\(d.displayName): \(d.xboxProblem ?? String(localized: "precisa formatar"))")
    }

    /// Passos já feitos no disco escolhido (o ✓ nas abas).
    var diskStepDone: Bool { diskOfSelectedVolume?.isReadyForXbox ?? (selectedVolume?.isFAT32 == true) }
    var exploitStepDone: Bool { exploitStatus?.isComplete == true }

    // MARK: - Formatar

    /// Pergunta antes: apaga tudo que está no disco.
    func formatSelectedDisk() {
        guard !isRunning, let disk = selectedDisk else { return }
        if disk.tooBigForMBR {
            statusText = String(localized: "\(disk.displayName) tem mais de 2 TB: em FAT32 com MBR (o que o Xbox 360 lê) não dá")
            return
        }
        let label = DiskUtil.volumeLabel(formatLabel)
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = String(localized: "Apagar tudo em “\(disk.displayName)”?")
        var info = String(localized: "\(formatBytes(disk.size)) · agora: \(disk.stateDescription)") + "\n\n"
        info += String(localized: "Todos os arquivos deste disco vão ser apagados. Ele vai ser formatado em FAT32 (MBR) com o nome \(label), o formato que o Xbox 360 lê. Não dá para desfazer.")
        alert.informativeText = info
        alert.addButton(withTitle: String(localized: "Cancelar"))
        let erase = alert.addButton(withTitle: String(localized: "Apagar e formatar"))
        erase.hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        Task { await performFormat(disk, label: label) }
    }

    /// Formata (sem perguntar: quem chama já confirmou), cria a pasta de jogos e instala o exploit se estiver marcado.
    func performFormat(_ disk: ExternalDisk, label: String) async {
        guard !isRunning else { return }
        isRunning = true
        busy = .format
        cancelFlag = CancelFlag()
        overallProgress = 0
        taskDetail = ""
        statusText = String(localized: "Formatando \(disk.displayName)…")
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Formatando o disco")
        defer {
            ProcessInfo.processInfo.endActivity(activity)
            overallProgress = nil
            taskDetail = ""
            NSApp.dockTile.badgeLabel = nil
            isRunning = false
        }
        appendLog("▶ " + String(localized: "Formatando \(disk.displayName) (\(disk.id), \(formatBytes(disk.size)), antes: \(disk.stateDescription)) em FAT32/MBR com o nome \(label)"))

        let images = Self.allowDiskImages
        if let problem = await Task.detached(operation: { DiskUtil.verifyBeforeErase(disk, allowImages: images) }).value {
            statusText = String(localized: "Não formatado: \(problem)")
            appendLog("  " + statusText)
            refreshDisks()
            return
        }

        let args = DiskUtil.eraseArguments(disk: disk.id, label: label)
        var (code, lines) = await runDiskutil(args)
        if code != 0, DiskUtil.needsAdmin(lines) {
            appendLog("  " + String(localized: "O macOS pediu a senha de administrador"))
            statusText = String(localized: "Digite a senha de administrador do Mac para formatar…")
            (code, lines) = await runAsAdmin(args)
        }
        guard code == 0 else {
            let canceled = lines.joined().contains("-128") || lines.joined().lowercased().contains("user canceled")
            statusText = canceled ? String(localized: "Formatação cancelada: o disco não foi alterado") : String(localized: "Não foi possível formatar: \(DiskUtil.eraseError(lines))")
            appendLog(String(localized: "ERRO: \(lines.suffix(3).joined(separator: " / "))"))
            refreshDisks()
            refreshVolumes()
            return
        }
        appendLog("  " + String(localized: "Formatado em FAT32"))

        // espera o macOS montar a partição nova
        statusText = String(localized: "Esperando o macOS montar o disco…")
        var mount: String?
        for _ in 0..<30 {
            mount = await Task.detached { DiskUtil.mountPoint(ofFirstPartitionOf: disk.id) }.value
            refreshVolumes()
            if let m = mount, volumes.contains(where: { $0.id == m }) { break }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        refreshDisks()
        guard let m = mount, let volume = volumes.first(where: { $0.id == m }) else {
            statusText = String(localized: "Formatado, mas o macOS não montou o disco: desconecte e conecte de novo")
            appendLog(statusText)
            return
        }
        selectedVolumePath = volume.id
        formatDiskID = disk.id

        var done = [String(localized: "\(volume.name) formatado em FAT32")]
        if createGamesFolder, !gamesFolderComponents.isEmpty {
            let games = gamesFolderURL(in: volume)
            do {
                try FileManager.default.createDirectory(at: games, withIntermediateDirectories: true)
                appendLog("  " + String(localized: "Pasta criada: \(games.path)"))
                done.append(String(localized: "pasta \(gamesFolderComponents.joined(separator: "/")) criada"))
            } catch {
                appendLog("  " + String(localized: "Não foi possível criar \(games.path): \(error.localizedDescription)"))
            }
        }
        var exploitOK = true
        if installExploitAfterFormat {
            if exploit == nil {
                appendLog("  " + String(localized: "Exploit não instalado: \(exploitProblem ?? String(localized: "escolha a pasta do exploit na aba Exploit"))"))
                exploitOK = false
            } else {
                busy = .exploit
                exploitOK = await runExploitInstall(on: volume)
                if exploitOK { done.append(String(localized: "exploit instalado")) }
            }
        }
        _ = await cleanVolume(volume)
        refreshExploitStatus()
        refreshAurora()
        if exploitOK {
            statusText = String(localized: "Pronto: \(done.joined(separator: ", "))")
            if done.contains(String(localized: "exploit instalado")) { tab = .games }
        } else {
            statusText = done.joined(separator: ", ") + " · " + String(localized: "o exploit não foi instalado (veja o log)")
        }
        appendLog(statusText)
        NSSound(named: NSSound.Name("Glass"))?.play()
    }

    private func runDiskutil(_ args: [String]) async -> (Int32, [String]) {
        let runner = ProcessRunner()
        var lines: [String] = []
        do {
            let stream = try runner.start(executable: DiskUtil.executable, arguments: args)
            for await line in stream {
                lines.append(line)
                appendLog("  " + line)
                if let stage = DiskUtil.eraseStage(line) {
                    overallProgress = stage.fraction
                    taskDetail = stage.text
                    statusText = String(localized: "Formatando: \(stage.text.lowercased())")
                    NSApp.dockTile.badgeLabel = "\(Int(stage.fraction * 100))%"
                }
            }
        } catch {
            lines.append(error.localizedDescription)
        }
        return (runner.exitCode, lines)
    }

    /// O macOS pede a senha de administrador (só se o diskutil não deixou formatar sem ela).
    private func runAsAdmin(_ args: [String]) async -> (Int32, [String]) {
        overallProgress = nil
        taskDetail = String(localized: "Formatando como administrador…")
        let runner = ProcessRunner()
        var lines: [String] = []
        do {
            let stream = try runner.start(executable: URL(fileURLWithPath: "/usr/bin/osascript"), arguments: ["-e", DiskUtil.adminScript(args)])
            for await line in stream {
                lines.append(line)
                appendLog("  " + line)
            }
        } catch {
            lines.append(error.localizedDescription)
        }
        return (runner.exitCode, lines)
    }

    // MARK: - Exploit

    /// A pasta do exploit: a escolhida pela pessoa ou a que vem dentro do app.
    nonisolated static func exploitFolder(custom: String) -> URL? {
        if !custom.isEmpty { return URL(fileURLWithPath: custom, isDirectory: true) }
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("Exploit", isDirectory: true),
           FileManager.default.fileExists(atPath: bundled.path) { return bundled }
        return nil
    }

    var exploitIsBundled: Bool { customExploitPath.isEmpty && exploit != nil }

    func loadExploit() {
        let custom = customExploitPath
        Task {
            let result = await Task.detached { () -> Result<ExploitPackage, Error>? in
                guard let folder = AppModel.exploitFolder(custom: custom) else { return nil }
                guard FileManager.default.fileExists(atPath: folder.path) else {
                    return .failure(AppError(String(localized: "A pasta \((folder.path as NSString).abbreviatingWithTildeInPath) não existe mais")))
                }
                return Result { try ExploitPackage.load(folder) }
            }.value
            guard custom == customExploitPath else { return }
            switch result {
            case .success(let pkg)?:
                exploit = pkg
                exploitProblem = nil
            case .failure(let error)?:
                exploit = nil
                exploitProblem = error.localizedDescription
            case nil:
                exploit = nil
                exploitProblem = BundleAccess.blockedFolder().map {
                    String(localized: "O macOS não deixou ler o exploit que vem dentro do app (pasta \($0)): veja o aviso no alto da janela")
                } ?? String(localized: "Nenhum exploit embutido no app: escolha a pasta do exploit")
            }
            refreshExploitStatus()
        }
    }

    func pickExploitFolder() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Pasta do exploit")
        panel.message = String(localized: "Escolha a pasta com o que vai na raiz do disco (BadUpdatePayload, launch.ini, Aurora…)")
        panel.prompt = String(localized: "Usar esta pasta")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let root = ExploitPackage.resolveRoot(url)
        if !ExploitPackage.looksLikeExploit(root) {
            statusText = String(localized: "Essa pasta não parece um exploit (não tem BadUpdatePayload, launch.ini nem Aurora), mas vai ser usada assim mesmo")
        }
        customExploitPath = root.path
    }

    func useBundledExploit() { customExploitPath = "" }

    func revealExploit() {
        if let root = exploit?.root { NSWorkspace.shared.activateFileViewerSelecting([root]) }
    }

    func revealSelectedVolume() {
        if let v = selectedVolume { NSWorkspace.shared.activateFileViewerSelecting([v.url]) }
    }

    func refreshExploitStatus() {
        guard let pkg = exploit, let volume = selectedVolume else {
            if exploitStatus != nil { exploitStatus = nil }
            return
        }
        let id = volume.id, url = volume.url
        Task {
            let status = await Task.detached { pkg.status(on: url) }.value
            if selectedVolumePath == id, exploit?.root == pkg.root { exploitStatus = status }
        }
    }

    var exploitFooterText: String {
        guard exploit != nil else { return exploitProblem ?? String(localized: "Escolha a pasta do exploit") }
        guard let v = selectedVolume else { return String(localized: "Conecte um disco externo") }
        if !v.isFAT32 { return String(localized: "\(v.name) não está em FAT32: formate na aba Preparar disco") }
        guard let s = exploitStatus else { return String(localized: "Conferindo \(v.name)…") }
        if s.isComplete { return String(localized: "Exploit instalado em \(v.name): o próximo passo é a aba Jogos") }
        if !s.isInstalled { return String(localized: "O exploit ainda não está em \(v.name)") }
        return s.toCopy == 1 ? String(localized: "Faltam 1 arquivo do exploit em \(v.name)")
                             : String(localized: "Faltam \(s.toCopy) arquivos do exploit em \(v.name)")
    }

    func installExploit() {
        guard !isRunning, let volume = selectedVolume, exploit != nil else { return }
        isRunning = true
        busy = .exploit
        cancelFlag = CancelFlag()
        Task {
            let ok = await runExploitInstall(on: volume)
            if ok, cleanJunk { _ = await cleanVolume(volume) }
            refreshAurora()
            isRunning = false
            NSSound(named: NSSound.Name(ok ? "Glass" : "Basso"))?.play()
        }
    }

    /// Copia o que falta (ou mudou) do pacote para a raiz do disco e confere. Mantém o banco e as configurações
    /// do Aurora e os perfis que já estão no disco. Devolve true se no fim o exploit está completo.
    @discardableResult
    func runExploitInstall(on volume: VolumeInfo) async -> Bool {
        guard let pkg = exploit else { return false }
        guard volume.isFAT32 else {
            statusText = String(localized: "\(volume.name) não está em FAT32: o Xbox 360 não lê. Formate na aba Preparar disco")
            appendLog(statusText)
            return false
        }
        statusText = String(localized: "Exploit: conferindo o que já está em \(volume.name)…")
        let url = volume.url
        let before = await Task.detached { pkg.status(on: url) }.value
        let plan = pkg.plan(for: before)
        let files = plan.filter { !$0.isDir }
        if files.isEmpty {
            exploitStatus = before
            statusText = String(localized: "O exploit já está completo em \(volume.name)")
            appendLog(statusText)
            await syncAuroraScanScript(on: volume)
            return true
        }
        let total = FileCopier.totalSize(files)
        let needed = total - (await Task.detached { FileCopier.existingSize(files, at: url) }.value)
        if let free = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity, needed > Int64(free) {
            statusText = String(localized: "Espaço insuficiente em \(volume.name) para o exploit (precisa de \(formatBytes(needed)))")
            appendLog(statusText)
            return false
        }
        appendLog("▶ " + (files.count == 1 ? String(localized: "Instalando o exploit (\(pkg.root.path)) em \(volume.name): 1 arquivo, \(formatBytes(total))")
                                           : String(localized: "Instalando o exploit (\(pkg.root.path)) em \(volume.name): \(files.count) arquivos, \(formatBytes(total))")))
        if !before.outdated.isEmpty { appendLog("  " + String(localized: "\(before.outdated.count) arquivo(s) de outra versão vão ser substituídos")) }
        if before.keptUserData > 0 {
            appendLog("  " + String(localized: "\(before.keptUserData) arquivo(s) do Aurora/perfis que já estavam no disco foram mantidos (lista de jogos e configurações)"))
        }

        statusText = String(localized: "Instalando o exploit em \(volume.name)…")
        overallProgress = 0
        let counter = ByteCounter()
        let flag = cancelFlag
        let root = pkg.root
        let started = Date()
        let task = Task.detached(priority: .userInitiated) {
            defer { counter.finish() }
            try FileCopier.copy(items: plan, from: root, to: url, counter: counter, cancel: flag)
        }
        while !counter.isFinished {
            try? await Task.sleep(nanoseconds: 200_000_000)
            let done = counter.bytes
            let fraction = total > 0 ? Double(done) / Double(total) : 1
            overallProgress = fraction
            NSApp.dockTile.badgeLabel = "\(Int(fraction * 100))%"
            let elapsed = Date().timeIntervalSince(started)
            var detail = String(localized: "\(formatBytes(done)) de \(formatBytes(total))")
            if elapsed > 1 { detail += " · " + String(localized: "\(formatBytes(Int64(Double(done) / elapsed)))/s") }
            taskDetail = detail
        }
        defer {
            overallProgress = nil
            taskDetail = ""
            NSApp.dockTile.badgeLabel = nil
        }
        do {
            try await task.value
            taskDetail = String(localized: "Conferindo…")
            if let bad = await Task.detached(operation: { FileCopier.firstMismatch(files, at: url) }).value {
                throw AppError(String(localized: "A cópia de \(bad) ficou incompleta"))
            }
        } catch is CancellationError {
            statusText = String(localized: "Instalação do exploit cancelada: clique em “Completar instalação” para terminar")
            appendLog(statusText)
            refreshExploitStatus()
            return false
        } catch {
            statusText = String(localized: "Erro ao instalar o exploit: \(error.localizedDescription)")
            appendLog(String(localized: "ERRO: \(error.localizedDescription)"))
            refreshExploitStatus()
            return false
        }
        let after = await Task.detached { pkg.status(on: url) }.value
        exploitStatus = after
        statusText = after.isComplete ? String(localized: "Exploit instalado em \(volume.name)")
            : after.toCopy == 1 ? String(localized: "Exploit copiado, mas ainda falta 1 arquivo")
            : String(localized: "Exploit copiado, mas ainda faltam \(after.toCopy) arquivos")
        appendLog("  " + String(localized: "\(formatBytes(total)) copiados e conferidos em \(Int(Date().timeIntervalSince(started)))s") + " · " + statusText)
        await syncAuroraScanScript(on: volume)
        return after.isComplete
    }

    /// Deixa (ou tira) no Aurora do disco o script que cadastra a pasta dos jogos no primeiro boot (veja AuroraScanScript).
    func syncAuroraScanScript(on volume: VolumeInfo) async {
        let url = volume.url, components = gamesFolderComponents, enabled = auroraScanPath
        let result = await Task.detached {
            Result { try AuroraScanScript.sync(volume: url, gamesComponents: components, enabled: enabled) }
        }.value
        switch result {
        case .success(.installed), .success(.updated):
            appendLog("  " + String(localized: "Aurora: a pasta \(components.joined(separator: "/")) vai ser cadastrada sozinha quando o Aurora abrir no Xbox 360 (ele reinicia uma vez para ler a pasta)"))
        case .success(.removed):
            appendLog("  " + String(localized: "Aurora: cadastro automático da pasta dos jogos desligado; o script saiu do disco"))
        case .success(.gamesAtRoot):
            appendLog("  " + String(localized: "Aurora: os jogos ficam na raiz do disco, então a pasta não é cadastrada sozinha. No Aurora: Settings › Content › Scan Paths"))
        case .success:
            break
        case .failure(let error):
            appendLog("  " + String(localized: "Aurora: não deu para gravar o cadastro automático da pasta dos jogos: \(error.localizedDescription)"))
        }
    }
}
