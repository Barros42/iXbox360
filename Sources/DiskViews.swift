import SwiftUI
import AppKit

extension Color {
    /// O verde do app (o mesmo do ícone e do `.tint`).
    static let app = Color(nsColor: .systemGreen)
    /// Verde mais escuro, para fundo com texto branco (contraste ~5:1).
    static let appStrong = Color(red: 0.11, green: 0.50, blue: 0.17)
}

// MARK: - Aba 1: Preparar disco

struct DiskTab: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    if model.disks.isEmpty {
                        VStack(spacing: 10) {
                            if model.loadingDisks {
                                ProgressView().controlSize(.small)
                                Text("Procurando discos externos…").foregroundStyle(.secondary)
                            } else {
                                Image(systemName: "externaldrive.badge.questionmark")
                                    .font(.system(size: 40, weight: .light))
                                    .foregroundStyle(.secondary)
                                Text("Nenhum disco externo conectado").font(.headline)
                                Text("Conecte no Mac o disco que vai usar no Xbox 360 (pode ser um disco sem formatação).")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding()
                    } else {
                        ScrollView {
                            VStack(spacing: 6) {
                                ForEach(model.disks) { disk in DiskRow(disk: disk) }
                            }
                            .padding(2)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(6)
            } label: {
                HStack {
                    Label("Discos externos conectados", systemImage: "externaldrive.connected.to.line.below")
                    Spacer()
                    if model.loadingDisks && !model.disks.isEmpty { ProgressView().controlSize(.mini) }
                    Button { model.refreshDisks() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless)
                        .help("Procurar discos de novo")
                }
            }
            .frame(minWidth: 340, idealWidth: 400, maxWidth: 460)

            GroupBox {
                FormatPanel()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(10)
            } label: {
                Label("Formatar para o Xbox 360", systemImage: "eraser.line.dashed")
            }
        }
        .padding(14)
    }
}

/// Um disco na lista: modelo, tamanho e se o Xbox 360 já lê.
struct DiskRow: View {
    @EnvironmentObject var model: AppModel
    let disk: ExternalDisk

    private var selected: Bool { model.formatDiskID == disk.id }

    var body: some View {
        Button { if !model.isRunning { model.selectDisk(disk) } } label: {
            HStack(spacing: 12) {
                Image(systemName: disk.isReadyForXbox ? "externaldrive.fill.badge.checkmark" : "externaldrive.fill")
                    .font(.system(size: 26))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(disk.isReadyForXbox ? Color.green : Color.secondary)
                    .frame(width: 36)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(disk.displayName).font(.headline).lineLimit(1)
                        Text(formatBytes(disk.size)).foregroundStyle(.secondary)
                    }
                    Text(disk.stateDescription)
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 6) {
                        if disk.isReadyForXbox {
                            Label("Pronto para o Xbox 360", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        } else {
                            Label(disk.xboxProblem ?? String(localized: "Precisa formatar"), systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Text([disk.bus == "Disk Image" ? String(localized: "imagem de disco") : disk.bus, disk.id].filter { !$0.isEmpty }.joined(separator: " · "))
                            .foregroundStyle(.tertiary)
                    }
                    .font(.caption)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Color.app.opacity(0.14) : Color.secondary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? Color.app : Color.clear, lineWidth: 1.5))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help(disk.xboxProblem ?? String(localized: "Já está em FAT32 com tabela MBR"))
    }
}

struct FormatPanel: View {
    @EnvironmentObject var model: AppModel

    private var labelBinding: Binding<String> {
        // enquanto digita: maiúsculas, sem acentos e até 11 caracteres (vazio vira XBOX só na hora de formatar)
        Binding(get: { model.formatLabel }, set: { model.formatLabel = DiskUtil.labelCharacters($0) })
    }

    var body: some View {
        if let disk = model.selectedDisk {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "externaldrive.fill")
                        .font(.system(size: 34))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Color.app)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(disk.displayName).font(.title3.weight(.semibold))
                        Text("\(formatBytes(disk.size)) · agora: \(disk.stateDescription)")
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                if disk.isReadyForXbox {
                    Label("Este disco já está em FAT32 (MBR): não precisa formatar. Pode ir direto para a aba Exploit.",
                          systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Label(disk.xboxProblem ?? String(localized: "Precisa formatar"), systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider()

                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow {
                        Text("Nome do disco").gridColumnAlignment(.trailing)
                        HStack(spacing: 8) {
                            TextField("XBOX360", text: labelBinding)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 140)
                            Text("até 11 letras ou números").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    GridRow {
                        Text("Formato").gridColumnAlignment(.trailing)
                        Text("FAT32, tabela de partições MBR").foregroundStyle(.secondary)
                    }
                    GridRow {
                        Text("Depois")
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle(model.gamesFolderComponents.isEmpty ? "Criar a pasta dos jogos" : "Criar a pasta “\(model.gamesFolderComponents.joined(separator: "/"))” para os jogos",
                                   isOn: $model.createGamesFolder)
                                .disabled(model.gamesFolderComponents.isEmpty)
                            Toggle("Instalar o exploit", isOn: $model.installExploitAfterFormat)
                                .disabled(model.exploit == nil)
                                .help(model.exploit == nil ? (model.exploitProblem ?? String(localized: "Escolha a pasta do exploit na aba Exploit"))
                                                           : String(localized: "Copia o exploit (\(model.exploit!.components.joined(separator: ", "))) para o disco logo depois de formatar"))
                        }
                    }
                }

                if disk.tooBigForMBR {
                    Label("Discos de mais de 2 TB não funcionam em FAT32 com MBR. Use um disco menor.", systemImage: "xmark.octagon.fill")
                        .foregroundStyle(.red)
                }

                if model.busy == .format || (model.busy == .exploit && model.tab == .disk) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let p = model.overallProgress { ProgressView(value: p) } else { ProgressView().progressViewStyle(.linear) }
                        Text(model.taskDetail.isEmpty ? model.statusText : model.taskDetail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 0)

                HStack(alignment: .bottom) {
                    Label("Tudo que está no disco é apagado.", systemImage: "exclamationmark.octagon")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(role: .destructive) { model.formatSelectedDisk() } label: {
                        Label("Apagar e formatar…", systemImage: "eraser.fill").padding(.horizontal, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.large)
                    .disabled(model.isRunning || disk.tooBigForMBR)
                }
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "arrow.left.circle")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(.secondary)
                Text(model.disks.isEmpty ? "Conecte um disco externo" : "Escolha um disco na lista")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Aba 2: Exploit

struct ExploitTab: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            GroupBox {
                ExploitPackagePanel()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(10)
            } label: {
                Label("Pacote do exploit", systemImage: "shippingbox")
            }
            .frame(minWidth: 340, idealWidth: 400, maxWidth: 460)

            GroupBox {
                ExploitDiskPanel()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(10)
            } label: {
                Label(model.selectedVolume.map { String(localized: "No disco \($0.name)") } ?? String(localized: "No disco externo"), systemImage: "externaldrive")
            }
        }
        .padding(14)
    }
}

struct ExploitPackagePanel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let pkg = model.exploit {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "shippingbox.fill")
                        .font(.system(size: 34))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Color.app)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.exploitIsBundled ? String(localized: "Embutido no iXbox360") : pkg.root.lastPathComponent)
                            .font(.title3.weight(.semibold))
                        Text("\(pkg.files.count) arquivos · \(formatBytes(pkg.totalSize))")
                            .foregroundStyle(.secondary)
                        if !model.exploitIsBundled {
                            Text((pkg.root.path as NSString).abbreviatingWithTildeInPath)
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(pkg.root.path)
                        }
                    }
                }
                if !pkg.components.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Tem").font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            ForEach(pkg.components, id: \.self) { c in
                                Text(c)
                                    .font(.callout.weight(.medium))
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(Capsule().fill(Color.app.opacity(0.15)))
                                    .foregroundStyle(Color.app)
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text("Vai para a raiz do disco").font(.caption).foregroundStyle(.secondary)
                    ForEach(pkg.topLevel, id: \.self) { name in
                        let isDir = pkg.items.contains { $0.isDir && $0.rel == name }
                        Label(name, systemImage: isDir ? "folder.fill" : "doc")
                            .foregroundStyle(isDir ? Color.primary : Color.secondary)
                    }
                }
                Spacer(minLength: 0)
                HStack {
                    Button("Usar outra pasta…") { model.pickExploitFolder() }
                    if !model.customExploitPath.isEmpty, AppModel.exploitFolder(custom: "") != nil {
                        Button("Usar o embutido") { model.useBundledExploit() }
                    }
                    Spacer()
                    Button { model.revealExploit() } label: { Image(systemName: "folder") }
                        .help("Mostrar no Finder")
                }
                .disabled(model.isRunning)
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "shippingbox")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(.secondary)
                Text(model.exploitProblem ?? String(localized: "Lendo o exploit…"))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                Button("Escolher a pasta do exploit…") { model.pickExploitFolder() }
                    .disabled(model.isRunning)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct ExploitDiskPanel: View {
    @EnvironmentObject var model: AppModel

    private struct Look {
        let symbol: String
        let color: Color
        let title: String
        let detail: String
    }

    private func look(_ v: VolumeInfo) -> Look {
        guard v.isFAT32 else {
            return Look(symbol: "exclamationmark.triangle.fill", color: .orange, title: String(localized: "\(v.name) não está em FAT32"),
                        detail: String(localized: "O Xbox 360 só lê FAT32. Formate o disco na aba Preparar disco."))
        }
        guard let s = model.exploitStatus else {
            return Look(symbol: "hourglass", color: .secondary, title: String(localized: "Conferindo…"), detail: "")
        }
        if s.isComplete {
            return Look(symbol: "checkmark.seal.fill", color: .green, title: String(localized: "Exploit instalado"),
                        detail: String(localized: "Os \(s.total) arquivos do pacote estão em \(v.name)."))
        }
        if !s.isInstalled {
            return Look(symbol: "circle.dashed", color: .secondary, title: String(localized: "Ainda não instalado"),
                        detail: String(localized: "Nenhum arquivo do pacote está em \(v.name)."))
        }
        var parts: [String] = []
        if !s.missing.isEmpty { parts.append(s.missing.count == 1 ? String(localized: "falta 1 arquivo") : String(localized: "faltam \(s.missing.count) arquivos")) }
        if !s.outdated.isEmpty { parts.append(String(localized: "\(s.outdated.count) de outra versão")) }
        return Look(symbol: "exclamationmark.circle.fill", color: .orange, title: String(localized: "Instalação incompleta"),
                    detail: parts.joined(separator: ", ").prefix(1).uppercased() + parts.joined(separator: ", ").dropFirst() + ".")
    }

    var body: some View {
        if let v = model.selectedVolume {
            let l = look(v)
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: l.symbol)
                        .font(.system(size: 34))
                        .foregroundStyle(l.color)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l.title).font(.title3.weight(.semibold))
                        if !l.detail.isEmpty {
                            Text(l.detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if let s = model.exploitStatus, v.isFAT32 {
                    if !s.isComplete, s.isInstalled {
                        let sample = (s.missing + s.outdated).prefix(4)
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(sample), id: \.self) { rel in
                                Text(rel).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            if s.toCopy > sample.count {
                                Text("e mais \(s.toCopy - sample.count)").font(.caption).foregroundStyle(.tertiary)
                            }
                        }
                    }
                    if s.keptUserData > 0 {
                        Label(s.keptUserData == 1 ? "1 arquivo do Aurora/perfil já no disco (lista de jogos e configurações) fica como está."
                                                  : "\(s.keptUserData) arquivos do Aurora/perfil já no disco (lista de jogos e configurações) ficam como estão.",
                              systemImage: "lock.shield")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if model.busy == .exploit {
                    VStack(alignment: .leading, spacing: 4) {
                        if let p = model.overallProgress { ProgressView(value: p) } else { ProgressView().progressViewStyle(.linear) }
                        Text(model.taskDetail.isEmpty ? model.statusText : model.taskDetail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }

                Spacer(minLength: 0)

                if model.exploitStepDone {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Próximos passos").font(.headline)
                        Text("1. Ejete o disco e conecte no Xbox 360.\n2. Rode o exploit no console.\n3. Na aba Jogos, mande os jogos para o disco.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack {
                    if !v.isFAT32 {
                        Button("Ir para Preparar disco") { model.tab = .disk }
                    } else {
                        Button { model.refreshExploitStatus() } label: { Image(systemName: "arrow.clockwise") }
                            .help("Conferir de novo")
                    }
                    Spacer()
                    if model.exploitStepDone {
                        Button("Ejetar") { model.ejectSelectedVolumeNow() }
                        Button { model.tab = .games } label: { Label("Ir para Jogos", systemImage: "arrow.right") }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                    } else {
                        Button { model.installExploit() } label: {
                            Label(model.exploitStatus?.isInstalled == true ? "Completar instalação" : "Instalar exploit",
                                  systemImage: "square.and.arrow.down.on.square.fill")
                                .padding(.horizontal, 4)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(model.exploit == nil || !v.isFAT32 || model.exploitStatus == nil)
                    }
                }
                .disabled(model.isRunning)
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "externaldrive.badge.questionmark")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(.secondary)
                Text("Conecte o disco externo (formatado em FAT32) e escolha ele no alto da janela.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
