// Aba Biblioteca: os jogos que já estão no disco externo, em lista (capa, informações e descrição) ou só as capas.

import SwiftUI
import AppKit

enum LibraryLayout: String {
    case list, grid
}

struct LibraryTab: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("libraryLayout") private var layout: LibraryLayout = .list
    @State private var filter = ""
    @State private var shown: RemoteGame?

    private var visible: [RemoteGame] {
        let f = MetaText.normalized(filter.trimmingCharacters(in: .whitespaces))
        guard !f.isEmpty else { return model.libraryGames }
        return model.libraryGames.filter {
            MetaText.normalized($0.title).contains(f) || MetaText.normalized($0.game.name).contains(f)
                || $0.game.titleID.lowercased().contains(f) || MetaText.normalized($0.game.folderName).contains(f)
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            if let volume = model.selectedVolume {
                if model.libraryGames.isEmpty {
                    emptyState(volume)
                } else {
                    toolbar
                    content
                }
            } else {
                message(symbol: "externaldrive.badge.questionmark", title: String(localized: "Nenhum disco externo"),
                        text: String(localized: "Conecte o disco do Xbox 360 no Mac: os jogos que estão nele aparecem aqui, com capa e descrição."))
            }
        }
        .padding(14)
        .onAppear { model.libraryScanIfNeeded() }
        .sheet(item: $shown) { game in
            LibraryGameSheet(game: game)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            if model.libraryScanning { ProgressView().controlSize(.small) }
            Text(model.librarySummaryText)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            TextField("Filtrar por nome ou Title ID", text: $filter)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 230)
            Picker("Mostrar", selection: $layout) {
                Image(systemName: "list.bullet").help("Lista, com a descrição").tag(LibraryLayout.list)
                Image(systemName: "square.grid.2x2").help("Só as capas").tag(LibraryLayout.grid)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Button { model.libraryScan() } label: { Image(systemName: "arrow.clockwise") }
                .help("Ler o disco de novo (⌘R)")
                .keyboardShortcut("r", modifiers: .command)
        }
        .font(.callout)
    }

    private var content: some View {
        ScrollView {
            if layout == .grid {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 132, maximum: 170), spacing: 14, alignment: .top)],
                          alignment: .leading, spacing: 18) {
                    ForEach(visible) { game in
                        Button { shown = game } label: { RemoteGameCard(game: game) }
                            .buttonStyle(.plain)
                            .contextMenu { menu(game) }
                    }
                }
                .padding(12)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(visible) { game in
                        Button { shown = game } label: { LibraryGameRow(game: game) }
                            .buttonStyle(.plain)
                            .contextMenu { menu(game) }
                        if game.id != visible.last?.id {
                            Divider().padding(.leading, 98)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.06)))
        .overlay {
            if visible.isEmpty {
                Text("Nenhum jogo com “\(filter)”").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func menu(_ game: RemoteGame) -> some View {
        Button("Ver detalhes") { shown = game }
        Button("Mostrar no Finder") { model.libraryReveal(game) }
    }

    @ViewBuilder
    private func emptyState(_ volume: VolumeInfo) -> some View {
        if model.libraryScanning || !model.libraryIsCurrent {
            VStack(spacing: 10) {
                ProgressView()
                Text(model.libraryProgress)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.06)))
        } else if let error = model.libraryError {
            message(symbol: "exclamationmark.triangle", title: error,
                    text: String(localized: "Confira se o disco ainda está conectado e tente de novo.")) {
                Button { model.libraryScan() } label: { Label("Ler de novo", systemImage: "arrow.clockwise") }
            }
        } else {
            message(symbol: "gamecontroller", title: String(localized: "Nenhum jogo em \(volume.name)"),
                    text: String(localized: "O iXbox360 procura jogos GOD, XBLA e pastas com default.xex no disco inteiro, até \(FTPGameScan.maxDepth) pastas para dentro. O que vem com o exploit (Aurora, Freestyle…) fica de fora.")) {
                HStack {
                    Button { model.libraryScan() } label: { Label("Ler de novo", systemImage: "arrow.clockwise") }
                    Button { model.tab = .games } label: { Label("Mandar jogos", systemImage: "arrow.right") }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private func message(symbol: String, title: String, text: String) -> some View {
        message(symbol: symbol, title: title, text: text) { EmptyView() }
    }

    private func message<Actions: View>(symbol: String, title: String, text: String, @ViewBuilder actions: () -> Actions) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
            Text(title).font(.headline).multilineTextAlignment(.center)
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            actions().padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.06)))
    }
}

/// Uma linha da lista: capa, nome, informações, descrição, tamanho e onde está no disco.
struct LibraryGameRow: View {
    @ObservedObject var game: RemoteGame
    @EnvironmentObject var model: AppModel
    @State private var hovering = false

    /// "4D5307E6 · 2007 · Bungie · Tiro"
    private var facts: String {
        var parts: [String] = []
        if !game.game.titleID.isEmpty { parts.append(game.game.titleID) }
        if let m = game.metadata {
            if let year = m.year { parts.append(year) }
            if let company = m.developer ?? m.publisher { parts.append(company) }
            if !m.genres.isEmpty { parts.append(m.genres.prefix(2).joined(separator: ", ")) }
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            RemoteGameArtwork(game: game, iconSize: 44)
                .frame(width: 72, height: 100)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    LibraryBadge(text: game.game.shortType)
                    Text(game.title).font(.headline).lineLimit(1)
                    if game.game.files.count > 1 {
                        LibraryBadge(text: String(localized: "\(game.game.files.count) discos"), color: .app)
                    }
                    if let missing = game.game.missingDiscsText {
                        Label(missing, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                            .help("O jogo só abre no Xbox 360 com todos os discos na mesma pasta")
                    }
                }
                if !facts.isEmpty {
                    Text(facts).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                description
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 3) {
                if let size = game.game.size {
                    Text(formatBytes(size)).font(.callout).monospacedDigit()
                }
                Text(model.libraryLocation(game.game, withDisk: false))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .help(game.game.folder)
            }
            .frame(width: 210, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(hovering ? 0.05 : 0)).padding(.horizontal, 4))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    @ViewBuilder
    private var description: some View {
        if let problem = game.game.problem {
            Text(problem).font(.callout).foregroundStyle(.orange).lineLimit(2)
        } else if let summary = game.metadata?.summary, !summary.isEmpty {
            // os parágrafos viram uma linha só: a lista mostra o começo, a ficha mostra tudo
            Text(summary.replacingOccurrences(of: "\\s*\\n\\s*", with: " ", options: .regularExpression))
                .font(.callout)
                .foregroundStyle(.primary.opacity(0.85))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(note).font(.callout).foregroundStyle(.tertiary).lineLimit(1)
        }
    }

    private var note: String {
        if !game.hasTitleID { return String(localized: "Sem Title ID: não dá para buscar a capa e a descrição") }
        if game.loadingMetadata || !game.lookedUp { return String(localized: "Buscando capa e descrição…") }
        if game.metadata == nil {
            return model.fetchMetadata ? String(localized: "Nada encontrado na internet para este Title ID")
                                       : String(localized: "A busca de capas na internet está desligada (aba Jogos)")
        }
        return String(localized: "Sem descrição")
    }
}

/// O formato (GOD, XBLA…) ou os discos, ao lado do nome.
struct LibraryBadge: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(RoundedRectangle(cornerRadius: 4).strokeBorder(color.opacity(0.6), lineWidth: 0.8))
            .foregroundStyle(color)
            .fixedSize()
    }
}

/// Ficha de um jogo do disco externo.
struct LibraryGameSheet: View {
    @ObservedObject var game: RemoteGame
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let g = game.game
        VStack(spacing: 0) {
            GameDetails(title: game.title, cover: game.cover, icon: game.icon, metadata: game.metadata, facts: [
                (String(localized: "Formato"), g.typeName),
                (String(localized: "Title ID"), g.titleID.isEmpty ? nil : g.titleID),
                (String(localized: "Media ID"), g.mediaID.isEmpty || g.mediaID == "00000000" ? nil : g.mediaID),
                (String(localized: "Discos"), g.files.count > 1 || g.discCount > 1 ? discsText(g) : nil),
                (String(localized: "Tamanho"), g.size.map { formatBytes($0) }),
                (String(localized: "No disco"), model.libraryLocation(g)),
                (String(localized: "Atenção"), g.problem ?? g.missingDiscsText),
            ]) {
                if game.metadata == nil && !game.loadingMetadata && game.hasTitleID {
                    Text(model.fetchMetadata ? "Nada encontrado na internet para este Title ID."
                                             : "Ligue “Buscar capa e informações do jogo na internet” nos ajustes para ver a capa.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Divider()
            HStack {
                Button("Mostrar no Finder") { model.libraryReveal(game) }
                Spacer()
                Button("Fechar") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
    }

    private func discsText(_ g: XboxGame) -> String {
        g.discCount > g.files.count ? String(localized: "\(g.files.count) de \(g.discCount) no disco") : "\(g.files.count)"
    }
}

extension XboxGame {
    /// "Falta o disco 2" / "Faltam os discos 2 e 3"
    var missingDiscsText: String? {
        let missing = missingDiscs
        guard let last = missing.last else { return nil }
        if missing.count == 1 { return String(localized: "Falta o disco \(last)") }
        let list = missing.dropLast().map(String.init).joined(separator: ", ")
        return String(localized: "Faltam os discos \(list) e \(last)")
    }
}
