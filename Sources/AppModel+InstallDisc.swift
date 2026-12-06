// Disco de instalação na fila (o disco 1 do GTA V): não vira GOD. Os pacotes dele vão direto do ISO, sem extrair,
// para Content/<perfil>/<TitleID>/ no disco externo, no Xbox 360 pela rede ou na pasta de saída do Mac.
// O disco de jogar (o disco 2 do GTA V) é convertido para GOD como qualquer outro.

import Foundation

extension AppModel {
    /// Lê as pastas do ISO em segundo plano: o conteúdo de instalação, ou nil se for um disco de jogar.
    nonisolated static func readInstallContent(_ iso: URL) async -> InstallContent? {
        await Task.detached { InstallDisc.read(iso: iso) }.value
    }

    /// Olha se o ISO (solto ou já extraído) é um disco de instalação e anota no item.
    func detectInstallDisc(_ job: Job) async -> Bool {
        if job.installContent == nil, let content = await Self.readInstallContent(job.isoURL) {
            job.installContent = content
        }
        guard let content = job.installContent else { return false }
        appendLog("  " + (content.fileCount == 1
            ? String(localized: "Disco de instalação: 1 pacote (\(formatBytes(content.size))) vai para \(content.destinationText), sem converter para GOD")
            : String(localized: "Disco de instalação: \(content.fileCount) pacotes (\(formatBytes(content.size))) vão para \(content.destinationText), sem converter para GOD")))
        return true
    }

    /// Copia (ou manda pela rede) os pacotes do disco de instalação, lendo direto do ISO.
    /// Sem disco externo nem Xbox 360, vão para a pasta de saída do Mac, já em Content/…, para copiar depois.
    func deliverInstallContent(_ job: Job, _ content: InstallContent, volume: VolumeInfo?, copyISOs: Bool, xbox: FTPTarget?) async throws {
        let what = String(localized: "disco de instalação")
        for group in content.groups {
            let inner = group.typeFolders.count == 1 ? group.typeFolders[0] : nil
            if let xbox {
                let dir = xbox.contentDir(profile: group.profile, titleID: group.titleID)
                try await sendItems(job, items: group.items, from: job.isoURL, to: dir, target: xbox, what: what)
                job.xboxPath = inner.map { FTPListing.join(dir, $0) } ?? dir
                continue
            }
            let onDisk = copyISOs ? volume : nil
            let out = outputDirectory(for: job)
            let target = onDisk ?? VolumeInfo(url: out, name: out.lastPathComponent, free: 0, fsType: "")
            guard let dest = try await copyItems(job, items: group.items, from: job.isoURL, to: target,
                                                 components: ["Content", group.profile, group.titleID], inner: inner, what: what) else { continue }
            let shown = inner.map { dest.appendingPathComponent($0, isDirectory: true) } ?? dest
            if onDisk != nil {
                job.usbFolder = shown
            } else {
                job.usbFolder = nil
                job.outputFolder = shown
            }
        }
    }
}
