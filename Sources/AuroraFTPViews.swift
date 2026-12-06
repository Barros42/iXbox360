// Aba FTP › Capas no Aurora: a lista de jogos do Aurora aberto no Xbox 360, o que cada um já tem e o que vai receber.

import SwiftUI

extension AuroraFTP.Part {
    var title: String {
        switch self {
        case .cover: return String(localized: "Capa")
        case .background: return String(localized: "Fundo")
        case .iconBanner: return String(localized: "Ícone e banner")
        case .screenshots: return String(localized: "Screenshots")
        case .info: return String(localized: "Descrição e informações")
        }
    }

    /// Cabeçalho curto da coluna.
    var shortTitle: String {
        switch self {
        case .cover: return String(localized: "Capa")
        case .background: return String(localized: "Fundo")
        case .iconBanner: return String(localized: "Ícone")
        case .screenshots: return String(localized: "Screens")
        case .info: return String(localized: "Descrição")
        }
    }

    var help: String {
        switch self {
        case .cover: return String(localized: "A caixa do jogo (frente, lombada e verso), como aparece na lista do Aurora")
        case .background: return String(localized: "A imagem de fundo que aparece com o jogo selecionado")
        case .iconBanner: return String(localized: "O ícone pequeno e o banner do jogo")
        case .screenshots: return String(localized: "Fotos do jogo, na ficha dele no Aurora")
        case .info: return String(localized: "Descrição, desenvolvedora, publisher e data de lançamento, só onde estão vazias")
        }
    }
}

struct AuroraFTPSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var onlyMissing = true

    private let columnWidth: CGFloat = 62
    private var games: [AuroraFTP.Game] { model.auroraFTPGames ?? [] }
    private var shown: [AuroraFTP.Game] {
        onlyMissing ? games.filter { !$0.missing(Set(AuroraFTP.Part.allCases)).isEmpty } : games
    }
    private var planCount: Int { model.auroraFTPPlan.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 30))
                    .foregroundStyle(Color.app)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Capas no Aurora").font(.title3.weight(.semibold))
                    Text("Lê a lista de jogos do Aurora aberto no Xbox 360 e coloca o que falta em cada jogo, buscando na internet pelo Title ID (Xbox Live e Xbox Unity). Tudo vai direto para o Aurora, pela rede.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("Colocar").foregroundStyle(.secondary)
                ForEach(AuroraFTP.Part.allCases, id: \.self) { part in
                    Toggle(part.title, isOn: Binding(get: { model.auroraFTPParts.contains(part) },
                                                     set: { model.setAuroraFTPPart(part, $0) }))
                        .toggleStyle(.checkbox)
                        .help(part.help)
                }
            }
            .disabled(model.isRunning)

            listArea
                .frame(height: 300)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.06)))

            Text("As imagens vão para \(AuroraFTP.gameDataDir). A descrição, a desenvolvedora, a publisher e a data entram no banco do Aurora (\(AuroraFTP.databaseName)) só onde estão vazias, e o app guarda uma cópia do banco no Mac antes. Depois, reinicie o Aurora para ver.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button { model.loadAuroraFTP() } label: { Label("Ler de novo", systemImage: "arrow.clockwise") }
                    .disabled(model.auroraFTPLoading || model.isRunning)
                Spacer()
                Button("Cancelar") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(sendTitle) { model.sendAuroraFTP() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(planCount == 0 || model.isRunning || model.auroraFTPLoading)
            }
        }
        .padding(20)
        .frame(width: 720)
    }

    private var sendTitle: String {
        switch planCount {
        case 0: return String(localized: "Colocar")
        case 1: return String(localized: "Colocar em 1 jogo")
        default: return String(localized: "Colocar em \(planCount) jogos")
        }
    }

    @ViewBuilder private var listArea: some View {
        if model.auroraFTPLoading {
            VStack(spacing: 10) {
                ProgressView()
                Text(model.auroraFTPProgress).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = model.auroraFTPError {
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 30, weight: .light)).foregroundStyle(.orange)
                Text(error).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                Button { model.loadAuroraFTP() } label: { Label("Tentar de novo", systemImage: "arrow.clockwise") }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.auroraFTPGames == nil {
            Color.clear
        } else if games.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "gamecontroller").font(.system(size: 30, weight: .light)).foregroundStyle(.secondary)
                Text("O Aurora ainda não tem jogos na lista").font(.headline)
                Text("Os jogos entram na lista quando o Aurora escaneia as pastas (Settings › Content › Scan Paths).")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                summaryBar
                Divider()
                headerRow
                Divider()
                if shown.isEmpty {
                    Label("Todos os jogos já têm tudo", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.app)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(shown) { game in
                                row(game)
                                Divider().opacity(0.5)
                            }
                        }
                    }
                }
            }
        }
    }

    private var summaryBar: some View {
        let noCover = games.filter { !$0.has(.cover) }.count, noInfo = games.filter { !$0.hasInfo }.count
        return HStack(spacing: 10) {
            Text(games.count == 1 ? String(localized: "1 jogo no Aurora") : String(localized: "\(games.count) jogos no Aurora"))
                .fontWeight(.medium)
            Text(String(localized: "\(noCover) sem capa · \(noInfo) sem descrição")).foregroundStyle(.secondary)
            Spacer()
            Toggle("Só os incompletos", isOn: $onlyMissing).toggleStyle(.checkbox)
            Button("Marcar todos") { model.setAllAuroraFTPGames(true) }
            Button("Nenhum") { model.setAllAuroraFTPGames(false) }
        }
        .font(.callout)
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .disabled(model.isRunning)
    }

    private var headerRow: some View {
        HStack(spacing: 0) {
            Text("Jogo").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 34)
            ForEach(AuroraFTP.Part.allCases, id: \.self) { part in
                Text(part.shortTitle).frame(width: columnWidth).help(part.title)
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
    }

    private func row(_ game: AuroraFTP.Game) -> some View {
        let missing = game.missing(model.auroraFTPParts)
        let included = !model.auroraFTPExcluded.contains(game.id)
        return HStack(spacing: 0) {
            Toggle("", isOn: Binding(get: { included && !missing.isEmpty },
                                     set: { on in if on { model.auroraFTPExcluded.remove(game.id) } else { model.auroraFTPExcluded.insert(game.id) } }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(missing.isEmpty || model.isRunning)
                .frame(width: 24, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(game.item.name.isEmpty ? game.item.titleID : game.item.name).lineLimit(1).truncationMode(.tail)
                Text(game.item.titleID).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 10)
            ForEach(AuroraFTP.Part.allCases, id: \.self) { part in
                status(game, part, willAdd: included && missing.contains(part))
                    .frame(width: columnWidth)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .help("\(game.item.name) · \(AuroraFTP.folder(for: game.item))")
    }

    /// ✓ já tem · ↓ vai receber · – falta, mas não foi pedido (ou o jogo está desmarcado).
    @ViewBuilder private func status(_ game: AuroraFTP.Game, _ part: AuroraFTP.Part, willAdd: Bool) -> some View {
        if game.has(part) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.app).help(String(localized: "\(part.title): já tem"))
        } else if willAdd {
            Image(systemName: "arrow.down.circle").foregroundStyle(Color.accentColor).help(String(localized: "\(part.title): vai ser colocado"))
        } else {
            Image(systemName: "minus").foregroundStyle(.tertiary).help(String(localized: "\(part.title): não tem"))
        }
    }
}
