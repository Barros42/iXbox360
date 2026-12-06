// Aba FTP › Instalar Bad Avatar HDD: copia a pasta Bad Avatar HDD (vem dentro do app, ou outra escolhida) para a raiz de
// um disco do Xbox 360 (Hdd1, ou outro que a pessoa escolher). Manda só o que falta ou mudou.

import SwiftUI
import AppKit

extension AppModel {
    /// A pasta do Bad Avatar HDD: a escolhida pela pessoa ou a que vem dentro do app.
    nonisolated static func badAvatarFolder(custom: String) -> URL? {
        if !custom.isEmpty { return URL(fileURLWithPath: custom, isDirectory: true) }
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("BadAvatarHDD", isDirectory: true),
           FileManager.default.fileExists(atPath: bundled.path) { return bundled }
        return nil
    }

    var badAvatarIsBundled: Bool { customBadAvatarPath.isEmpty && badAvatar != nil }
    var badAvatarRoot: String { "/" + badAvatarDrive }
    /// Quanto falta mandar para o disco escolhido.
    var badAvatarBytesToCopy: Int64 {
        guard let pkg = badAvatar, let s = badAvatarStatus else { return 0 }
        return FileCopier.totalSize(pkg.plan(for: s))
    }
    var canInstallBadAvatar: Bool {
        guard let s = badAvatarStatus else { return false }
        return ftpConnected && !isRunning && !badAvatarChecking && (s.toCopy > 0 || !badAvatarMissingFolders.isEmpty)
    }
    /// Instalado por inteiro, com a pasta dos jogos.
    var badAvatarComplete: Bool { badAvatarStatus?.isComplete == true && badAvatarMissingFolders.isEmpty }

    func openBadAvatar() {
        guard ftpConnected, !ftpBusy else { return }
        showBadAvatar = true
        if badAvatar == nil { loadBadAvatar() } else { refreshBadAvatarDrives() }
    }

    func loadBadAvatar() {
        let custom = customBadAvatarPath
        badAvatarStatus = nil
        Task {
            let result = await Task.detached { () -> Result<ExploitPackage, Error>? in
                guard let folder = AppModel.badAvatarFolder(custom: custom) else { return nil }
                guard FileManager.default.fileExists(atPath: folder.path) else {
                    return .failure(AppError(String(localized: "A pasta \((folder.path as NSString).abbreviatingWithTildeInPath) não existe mais")))
                }
                return Result { try ExploitPackage.load(folder) }
            }.value
            guard custom == customBadAvatarPath else { return }
            switch result {
            case .success(let pkg)?:
                badAvatar = pkg
                badAvatarProblem = nil
            case .failure(let error)?:
                badAvatar = nil
                badAvatarProblem = error.localizedDescription
            case nil:
                badAvatar = nil
                badAvatarProblem = BundleAccess.blockedFolder().map {
                    String(localized: "O macOS não deixou ler o Bad Avatar HDD que vem dentro do app (pasta \($0)): veja o aviso no alto da janela")
                } ?? String(localized: "O Bad Avatar HDD não veio dentro do app: escolha a pasta dele")
            }
            refreshBadAvatarDrives()
        }
    }

    /// Lista os discos do Xbox 360 e confere o que já está no escolhido.
    func refreshBadAvatarDrives() {
        guard let client = ftpClient, ftpConnected, !ftpBusy else { return }
        // não mostra a conferência antiga enquanto confere de novo
        badAvatarGeneration += 1
        badAvatarStatus = nil
        badAvatarCheckError = nil
        badAvatarChecking = badAvatar != nil
        Task {
            let found = await Task.detached { FTPPackageInstall.drives((try? client.list("/")) ?? []) }.value
            badAvatarDrives = found.isEmpty ? [FTPPackageInstall.defaultDrive] : found
            if badAvatarDrives.contains(badAvatarDrive) {
                refreshBadAvatarStatus()
            } else {
                badAvatarDrive = FTPPackageInstall.preferredDrive(badAvatarDrives) // confere pelo didSet
            }
        }
    }

    /// Confere o que do pacote já está no disco escolhido.
    func refreshBadAvatarStatus() {
        badAvatarGeneration += 1
        badAvatarStatus = nil
        badAvatarCheckError = nil
        guard let client = ftpClient, ftpConnected, let pkg = badAvatar, !ftpBusy else { badAvatarChecking = false; return }
        let generation = badAvatarGeneration, drive = badAvatarRoot
        badAvatarChecking = true
        Task {
            let result = await Task.detached { () -> Result<FTPRemoteState, Error> in
                Result { try FTPPackageInstall.remoteState(pkg, on: drive, list: { try client.list($0) }) }
            }.value
            guard generation == badAvatarGeneration else { return }
            badAvatarChecking = false
            switch result {
            case .success(let state) where client.isConnected:
                badAvatarStatus = FTPPackageInstall.status(pkg, state)
                badAvatarMissingFolders = FTPPackageInstall.missingFolders([FTPPackageInstall.gamesFolderName], in: state)
            case .success:
                badAvatarCheckError = String(localized: "O Xbox 360 parou de responder")
                if ftpClient === client { ftpLost(AppError(String(localized: "o Xbox 360 parou de responder"))) }
            case .failure(let error):
                badAvatarCheckError = error.localizedDescription
            }
        }
    }

    func installBadAvatar() {
        guard canInstallBadAvatar, let pkg = badAvatar, let status = badAvatarStatus else { return }
        let drive = badAvatarRoot
        // a pasta dos jogos vai junto (se já existir, fica como está)
        let plan = FTPPackageInstall.plan(pkg, status: status, drive: badAvatarDrive, folders: [FTPPackageInstall.gamesFolderName])
        let newFolder = badAvatarMissingFolders.contains(FTPPackageInstall.gamesFolderName)
        if let problem = FTPTransfer.uploadProblem(plan) {
            badAvatarCheckError = problem
            return
        }
        showBadAvatar = false
        let bytes = badAvatarBytesToCopy, count = status.toCopy, kept = status.keptUserData
        appendLog("▶ " + (count == 1 ? String(localized: "FTP: instalando o Bad Avatar HDD em \(drive) (\(pkg.root.path)): 1 arquivo, \(formatBytes(bytes))")
                                     : String(localized: "FTP: instalando o Bad Avatar HDD em \(drive) (\(pkg.root.path)): \(count) arquivos, \(formatBytes(bytes))"))
                  + (newFolder ? ", " + String(localized: "e a pasta \(FTPPackageInstall.gamesFolderName)") : ""))
        if kept > 0 {
            appendLog("  " + (kept == 1 ? String(localized: "1 arquivo do Aurora ou de perfis já estava lá, diferente, e fica como está")
                                       : String(localized: "\(kept) arquivos do Aurora ou de perfis já estavam lá, diferentes, e ficam como estão")))
        }
        runFTPTask(verb: String(localized: "Instalando"), cancelled: String(localized: "Instalação do Bad Avatar HDD interrompida: instale de novo para continuar de onde parou"),
                   then: { [weak self] in
                       self?.appendLog("  " + String(localized: "Para usar: reinicie o Xbox 360 e espere o Bad Avatar HDD abrir o Aurora"))
                   }) { client, progress, flag in
            _ = try client.upload(plan, progress: progress, cancel: flag)
            let folder = FTPPackageInstall.gamesFolderName
            if count == 0 { return String(localized: "Pasta \(folder) criada em \(drive)") }
            return (count == 1 ? String(localized: "Bad Avatar HDD instalado em \(drive): 1 arquivo mandado (\(formatBytes(bytes)))")
                               : String(localized: "Bad Avatar HDD instalado em \(drive): \(count) arquivos mandados (\(formatBytes(bytes)))"))
                + (newFolder ? ", " + String(localized: "com a pasta \(folder)") : "")
        }
    }

    func pickBadAvatarFolder() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Pasta do Bad Avatar HDD")
        panel.message = String(localized: "Escolha a pasta com o que vai na raiz do HD do Xbox 360 (Aurora, BU, Content, launch.ini…)")
        panel.prompt = String(localized: "Usar esta pasta")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        customBadAvatarPath = ExploitPackage.resolveRoot(url).path
    }

    func useBundledBadAvatar() { customBadAvatarPath = "" }
}
