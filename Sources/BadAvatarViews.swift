// Aba FTP › Instalar Bad Avatar HDD: escolher o pacote e o disco do Xbox 360, ver o que já está lá e instalar.

import SwiftUI

struct BadAvatarSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    private var root: String { model.badAvatarRoot }
    private var drives: [String] { model.badAvatarDrives.isEmpty ? [model.badAvatarDrive] : model.badAvatarDrives }
    private var onHDD: Bool { model.badAvatarDrive.lowercased().hasPrefix("hdd") }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "externaldrive.badge.plus")
                    .font(.system(size: 30))
                    .foregroundStyle(Color.app)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Instalar Bad Avatar HDD").font(.title3.weight(.semibold))
                    Text("Copia o conteúdo da pasta Bad Avatar HDD para a raiz de um disco do Xbox 360, pela rede, e cria a pasta \(FTPPackageInstall.gamesFolderName) para os jogos.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 14) {
                GridRow {
                    Text("Pacote").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                    packageInfo
                }
                GridRow {
                    Text("Disco").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 6) {
                        Picker("Disco", selection: $model.badAvatarDrive) {
                            ForEach(drives, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .disabled(model.isRunning)
                        if !onHDD {
                            Label("O Bad Avatar HDD é feito para o HD interno: os arquivos dele apontam para Hdd:. Em \(model.badAvatarDrive) ele pode não rodar.",
                                  systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                GridRow {
                    Text("No Xbox 360").foregroundStyle(.secondary)
                    statusInfo
                }
            }

            Text("O que já estiver em \(root) com o mesmo nome é substituído, menos os dados do Aurora (pastas Data e bancos .db) e os perfis em Content.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button { model.refreshBadAvatarDrives() } label: { Label("Conferir de novo", systemImage: "arrow.clockwise") }
                    .disabled(model.badAvatarChecking || model.badAvatar == nil || model.isRunning)
                Spacer()
                Button("Cancelar") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(installTitle) { model.installBadAvatar() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canInstallBadAvatar)
            }
        }
        .padding(20)
        .frame(width: 580)
    }

    private var installTitle: String {
        guard let s = model.badAvatarStatus else { return String(localized: "Instalar") }
        if s.isComplete && !model.badAvatarMissingFolders.isEmpty { return String(localized: "Criar a pasta \(FTPPackageInstall.gamesFolderName)") }
        return s.isInstalled && !s.isComplete ? String(localized: "Completar instalação") : String(localized: "Instalar")
    }

    private var folder: String { FTPPackageInstall.gamesFolderName }
    private var folderMissing: Bool { !model.badAvatarMissingFolders.isEmpty }

    @ViewBuilder private var packageInfo: some View {
        if let pkg = model.badAvatar {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.badAvatarIsBundled ? "\(pkg.files.count) arquivos, \(formatBytes(pkg.totalSize)) · vem com o app"
                                              : "\(pkg.files.count) arquivos, \(formatBytes(pkg.totalSize))")
                Text((pkg.root.path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(pkg.root.path)
                folderButtons
            }
        } else if let problem = model.badAvatarProblem {
            VStack(alignment: .leading, spacing: 6) {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                folderButtons
            }
        } else {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Lendo o pacote…").foregroundStyle(.secondary)
            }
        }
    }

    private var folderButtons: some View {
        HStack(spacing: 8) {
            Button(model.badAvatar == nil ? "Escolher a pasta…" : "Usar outra pasta…") { model.pickBadAvatarFolder() }
            if !model.customBadAvatarPath.isEmpty, AppModel.badAvatarFolder(custom: "") != nil {
                Button("Usar a que vem com o app") { model.useBundledBadAvatar() }
            }
        }
        .controlSize(.small)
        .disabled(model.isRunning)
    }

    @ViewBuilder private var statusInfo: some View {
        if model.badAvatarChecking {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Conferindo o que já está em \(root)…").foregroundStyle(.secondary)
            }
        } else if let error = model.badAvatarCheckError {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        } else if let s = model.badAvatarStatus {
            VStack(alignment: .leading, spacing: 4) {
                if s.isComplete && !folderMissing {
                    Label("Já está instalado em \(root), com a pasta \(folder)", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.app)
                } else if s.isComplete {
                    Text("O Bad Avatar HDD já está em \(root), mas falta a pasta \(folder), onde vão os jogos.")
                } else if !s.isInstalled {
                    Text(folderMissing ? "Não está instalado em \(root). Vão \(s.toCopy) arquivos (\(formatBytes(model.badAvatarBytesToCopy))) e a pasta \(folder)."
                                       : "Não está instalado em \(root). Vão \(s.toCopy) arquivos (\(formatBytes(model.badAvatarBytesToCopy))).")
                } else {
                    Text(partialText(s) + (folderMissing ? " " + String(localized: "Falta também a pasta \(folder).") : ""))
                }
                if s.keptUserData > 0 {
                    Text(s.keptUserData == 1 ? "1 arquivo do Aurora ou de perfis está diferente e fica como está."
                                              : "\(s.keptUserData) arquivos do Aurora ou de perfis estão diferentes e ficam como estão.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("—").foregroundStyle(.secondary)
        }
    }

    /// "Instalado em parte: faltam 12 arquivos e 3 estão com outro tamanho (40 MB para mandar)."
    private func partialText(_ s: ExploitPackage.Status) -> String {
        var parts: [String] = []
        if !s.missing.isEmpty { parts.append(s.missing.count == 1 ? String(localized: "falta 1 arquivo") : String(localized: "faltam \(s.missing.count) arquivos")) }
        if !s.outdated.isEmpty { parts.append(s.outdated.count == 1 ? String(localized: "1 está com outro tamanho") : String(localized: "\(s.outdated.count) estão com outro tamanho")) }
        let list = parts.joined(separator: String(localized: " e "))
        return String(localized: "Instalado em parte: \(list) (\(formatBytes(model.badAvatarBytesToCopy)) para mandar).")
    }
}
