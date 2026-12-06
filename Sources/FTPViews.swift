import SwiftUI
import AppKit

// MARK: - Aba FTP

struct FTPTab: View {
    @EnvironmentObject var model: AppModel
    var dropTargeted: Bool

    var body: some View {
        Group {
            if model.ftpConnected {
                VStack(spacing: 10) {
                    FTPConnectionBar()
                    switch model.ftpMode {
                    case .files: FTPBrowser(dropTargeted: dropTargeted)
                    case .games: FTPLibraryView(dropTargeted: dropTargeted)
                    }
                }
                .sheet(isPresented: Binding(get: { model.showBadAvatar && model.ftpConnected }, set: { model.showBadAvatar = $0 })) {
                    BadAvatarSheet()
                }
                .background {
                    // num view à parte: dois .sheet no mesmo view atrapalham um ao outro
                    Color.clear
                        .sheet(isPresented: Binding(get: { model.showAuroraFTP && model.ftpConnected }, set: { model.showAuroraFTP = $0 })) {
                            AuroraFTPSheet()
                        }
                }
            } else {
                FTPConnectView()
            }
        }
        .padding(14)
    }
}

// MARK: - Conectar

struct FTPConnectView: View {
    @EnvironmentObject var model: AppModel

    private var connecting: Bool { model.ftpState == .connecting }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            GroupBox {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        Image(systemName: "network")
                            .font(.system(size: 34))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(Color.app)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Xbox 360 ligado, pela rede").font(.title3.weight(.semibold))
                            Text("Mande e baixe arquivos sem tirar o disco do Xbox 360")
                                .foregroundStyle(.secondary)
                        }
                    }

                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                        GridRow {
                            Text("IP do Xbox 360").gridColumnAlignment(.trailing)
                            HStack(spacing: 8) {
                                TextField("192.168.0.23", text: $model.ftpHost)
                                    .textFieldStyle(.roundedBorder)
                                    .onSubmit { model.ftpConnect() }
                                Text("Porta").foregroundStyle(.secondary)
                                TextField("21", value: $model.ftpPort, format: .number.grouping(.never))
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 56)
                            }
                        }
                        GridRow {
                            Text("Usuário")
                            TextField("xboxftp", text: $model.ftpUser)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { model.ftpConnect() }
                        }
                        GridRow {
                            Text("Senha")
                            SecureField("xboxftp", text: $model.ftpPassword)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { model.ftpConnect() }
                        }
                    }
                    .disabled(connecting)

                    HStack(spacing: 10) {
                        Button { model.ftpConnect() } label: {
                            Label("Conectar", systemImage: "bolt.horizontal.fill").padding(.horizontal, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)
                        .disabled(connecting || model.ftpHost.trimmingCharacters(in: .whitespaces).isEmpty)
                        if connecting {
                            ProgressView().controlSize(.small)
                            Text("Conectando…").foregroundStyle(.secondary)
                        }
                    }

                    if case .failed(let message) = model.ftpState {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }

                    Text("Se o usuário e a senha não servirem, o iXbox360 tenta também os de fábrica: xboxftp/xboxftp (Aurora) e xbox/xbox (Freestyle).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(10)
            } label: {
                Label("Conectar no FTP do Xbox 360", systemImage: "bolt.horizontal")
            }
            .frame(minWidth: 360, idealWidth: 420, maxWidth: 480)

            GroupBox {
                FTPDiscoveryPanel()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(10)
            } label: {
                Label("Achar o Xbox 360", systemImage: "magnifyingglass")
            }
        }
    }
}

struct FTPDiscoveryPanel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                step(1, String(localized: "Ligue o Xbox 360 e abra o Aurora: o FTP dele já vem ligado."))
                step(2, String(localized: "O Xbox 360 tem que estar na mesma rede do Mac (cabo ou Wi‑Fi)."))
                step(3, String(localized: "No Aurora, aperte Back no controle: o IP aparece na tela."))
                step(4, String(localized: "Se o macOS perguntar se o iXbox360 pode acessar a rede local, permita."))
            }

            Divider()

            HStack(spacing: 10) {
                Button { model.ftpSearch() } label: {
                    Label("Procurar na rede", systemImage: "dot.radiowaves.left.and.right")
                }
                .disabled(model.ftpSearching || model.ftpState == .connecting)
                if model.ftpSearching {
                    ProgressView().controlSize(.small)
                    Text("Procurando…").foregroundStyle(.secondary)
                }
            }

            if !model.ftpHosts.isEmpty {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(model.ftpHosts) { host in hostRow(host) }
                    }
                }
            } else if model.ftpSearched && !model.ftpSearching {
                Text("Nenhum FTP achado na rede. Confira se o Xbox 360 está ligado, com o Aurora aberto, e se o Mac pode acessar a rede local (Ajustes do Sistema › Privacidade e Segurança › Rede Local).")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n)")
                .font(.caption.weight(.bold)).monospacedDigit()
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color.app.opacity(0.18)))
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func hostRow(_ host: FTPDiscovery.Host) -> some View {
        HStack(spacing: 10) {
            Image(systemName: host.looksLikeXbox ? "gamecontroller.fill" : "server.rack")
                .foregroundStyle(host.looksLikeXbox ? Color.app : .secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(host.address).font(.body.monospacedDigit().weight(.medium))
                    if host.looksLikeXbox {
                        Text("Xbox 360")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Capsule().fill(Color.app.opacity(0.18)))
                            .foregroundStyle(Color.app)
                    }
                }
                Text(host.banner.isEmpty ? String(localized: "Servidor FTP") : host.banner)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button("Conectar") { model.ftpConnect(to: host.address) }
                .disabled(model.ftpState == .connecting)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
    }
}

// MARK: - Navegar no Xbox 360

struct FTPBrowser: View {
    @EnvironmentObject var model: AppModel
    var dropTargeted: Bool

    @State private var askNewFolder = false
    @State private var newFolderName = ""
    @State private var renaming: FTPEntry?
    @State private var renameText = ""

    /// Mandando, baixando ou apagando: a lista fica parada até terminar.
    private var transferring: Bool { model.isRunning && model.busy == .ftp }
    private var locked: Bool { transferring || model.ftpLoading }
    private var selected: [FTPEntry] { model.ftpSelectedEntries }

    var body: some View {
        VStack(spacing: 10) {
            pathBar
            table
            actionBar
        }
        .alert("Nova pasta", isPresented: $askNewFolder) {
            TextField("Nome", text: $newFolderName)
            Button("Criar") { model.ftpCreateFolder(newFolderName) }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Em \(model.ftpPath)")
        }
        .alert("Renomear", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Nome", text: $renameText)
            Button("Renomear") { if let e = renaming { model.ftpRename(e, to: renameText) } }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(renaming.map { String(localized: "Novo nome para “\($0.name)”") } ?? "")
        }
    }

    private var pathBar: some View {
        HStack(spacing: 6) {
            Button { model.ftpGoUp() } label: { Image(systemName: "chevron.up") }
                .help("Pasta de cima (⌘↑)")
                .keyboardShortcut(.upArrow, modifiers: .command)
                .disabled(model.ftpAtRoot || locked)
            breadcrumbs
            Spacer(minLength: 8)
            if model.ftpLoading { ProgressView().controlSize(.small) }
            Menu {
                ForEach(model.ftpShortcuts, id: \.path) { s in
                    Button { model.ftpOpen(s.path) } label: { Label(s.title + "  " + s.path, systemImage: s.symbol) }
                }
            } label: {
                Label("Atalhos", systemImage: "star")
            }
            .fixedSize()
            .disabled(locked)
            Button { model.ftpRefresh() } label: { Image(systemName: "arrow.clockwise") }
                .help("Listar de novo")
                .keyboardShortcut("r", modifiers: .command)
                .disabled(locked)
        }
    }

    /// Xbox 360 › Hdd1 › Games › Halo 3: cada parte abre aquela pasta. Caminho comprido rola, mostrando o fim.
    private var breadcrumbs: some View {
        ViewThatFits(in: .horizontal) {
            crumbRow
            ScrollView(.horizontal, showsIndicators: false) { crumbRow }
                .defaultScrollAnchor(.trailing)
        }
    }

    private var crumbRow: some View {
        let parts = model.ftpPath.split(separator: "/").map(String.init)
        return HStack(spacing: 2) {
            crumb("Xbox 360", path: "/", symbol: "gamecontroller", last: parts.isEmpty)
            ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                crumb(part, path: "/" + parts[0...i].joined(separator: "/"), symbol: nil, last: i == parts.count - 1)
            }
        }
        .fixedSize()
    }

    /// A pasta aberta é só texto; as de cima são botões.
    @ViewBuilder
    private func crumb(_ title: String, path: String, symbol: String?, last: Bool) -> some View {
        let label = HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol) }
            Text(title).fontWeight(last ? .semibold : .regular)
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        if last {
            label.background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.12)))
        } else {
            Button { model.ftpOpen(path) } label: { label.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(locked)
                .help("Abrir \(path)")
        }
    }

    private var table: some View {
        Table(model.ftpEntries, selection: $model.ftpSelection) {
            TableColumn("Nome") { e in
                HStack(spacing: 7) {
                    Image(systemName: icon(for: e))
                        .foregroundStyle(e.isDir ? Color.app : Color.secondary)
                        .frame(width: 18)
                    Text(e.name).lineLimit(1).truncationMode(.middle)
                }
            }
            TableColumn("Tamanho") { e in
                Text(e.isDir ? "—" : formatBytes(e.size))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .width(min: 70, ideal: 90, max: 120)
            TableColumn("Data") { e in
                Text(e.date).foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 120, max: 170)
        }
        .contextMenu(forSelectionType: FTPEntry.ID.self) { ids in
            contextMenu(ids)
        } primaryAction: { ids in
            if ids.count == 1, let e = model.ftpEntries.first(where: { $0.id == ids.first }), e.isDir, !locked { model.ftpOpen(e) }
        }
        .onDeleteCommand { if !locked && !model.ftpAtRoot { model.ftpDeleteSelected() } }
        .disabled(transferring)
        .overlay {
            if model.ftpEntries.isEmpty && !model.ftpLoading {
                VStack(spacing: 8) {
                    Image(systemName: "folder").font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
                    Text("Pasta vazia").font(.headline)
                    Text("Arraste arquivos ou pastas do Finder para mandar para cá.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.app, style: StrokeStyle(lineWidth: 3, dash: [8, 5]))
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.app.opacity(0.10)))
                    .overlay {
                        Label(model.ftpAtRoot ? "Abra um disco do Xbox 360 antes (Hdd1, Usb0…)" : "Soltar para mandar para \(model.ftpPath)",
                              systemImage: model.ftpAtRoot ? "exclamationmark.triangle" : "arrow.up.doc.fill")
                            .font(.title3.weight(.semibold))
                            .padding(12)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private func contextMenu(_ ids: Set<FTPEntry.ID>) -> some View {
        let entries = model.ftpEntries.filter { ids.contains($0.id) }
        if entries.count == 1, let e = entries.first, e.isDir {
            Button("Abrir") { model.ftpOpen(e) }
            if !model.ftpAtRoot {
                Button("Ver os jogos desta pasta") { model.ftpScanGames(FTPListing.join(model.ftpPath, e.name)) }
            }
        }
        if !entries.isEmpty && !model.ftpAtRoot {
            Button("Baixar para o Mac…") { model.ftpSelection = ids; model.ftpPickDownload() }
            if entries.count == 1, let e = entries.first {
                Button("Renomear…") { startRename(e) }
            }
            Divider()
            Button("Apagar…", role: .destructive) { model.ftpSelection = ids; model.ftpDeleteSelected() }
        }
        if entries.isEmpty && !model.ftpAtRoot {
            Button("Nova pasta…") { startNewFolder() }
            Button("Mandar arquivos para cá…") { model.ftpPickUpload() }
            Divider()
            Button("Ver os jogos desta pasta") { model.ftpScanGames(model.ftpPath) }
        }
    }

    private var actionBar: some View {
        HStack(spacing: 8) {
            Button { startNewFolder() } label: { Label("Nova pasta", systemImage: "folder.badge.plus") }
                .disabled(locked || model.ftpAtRoot)
            Button { if let e = selected.first { startRename(e) } } label: { Label("Renomear", systemImage: "pencil") }
                .disabled(locked || model.ftpAtRoot || selected.count != 1)
            Button { model.ftpDeleteSelected() } label: { Label("Apagar", systemImage: "trash") }
                .disabled(locked || model.ftpAtRoot || selected.isEmpty)
            Spacer()
            Button { model.ftpPickDownload() } label: { Label("Baixar para o Mac…", systemImage: "arrow.down.circle") }
                .disabled(locked || model.ftpAtRoot || selected.isEmpty)
            Button { model.ftpPickUpload() } label: {
                Label("Mandar para o Xbox 360…", systemImage: "arrow.up.circle.fill").padding(.horizontal, 4)
            }
            .buttonStyle(.borderedProminent)
            .disabled(locked || model.ftpAtRoot)
            .help(model.ftpAtRoot ? "Abra um disco do Xbox 360 (Hdd1, Usb0…) antes" : "Mandar arquivos ou pastas do Mac para \(model.ftpPath)")
        }
    }

    private func startNewFolder() {
        newFolderName = ""
        askNewFolder = true
    }

    private func startRename(_ e: FTPEntry) {
        renameText = e.name
        renaming = e
    }

    private func icon(for e: FTPEntry) -> String {
        let name = e.name.lowercased()
        if e.isDir {
            if model.ftpAtRoot {
                if name.hasPrefix("hdd") { return "internaldrive.fill" }
                if name.hasPrefix("usb") { return "externaldrive.fill" }
                if name.hasPrefix("flash") { return "memorychip.fill" }
                if name == "game" { return "gamecontroller.fill" }
                if name.hasPrefix("dvd") || name.hasPrefix("cdrom") { return "opticaldisc.fill" }
            }
            return "folder.fill"
        }
        if name == "default.xex" { return "gamecontroller" }
        switch (name as NSString).pathExtension {
        case "xex", "xexp": return "app"
        case "ini", "txt", "json", "xml", "cfg", "log", "lua": return "doc.text"
        case "png", "jpg", "jpeg", "bmp", "dds": return "photo"
        case "zip", "7z", "rar": return "doc.zipper"
        case "iso": return "opticaldisc"
        case "": return name.count >= 16 ? "shippingbox" : "doc"   // pacotes do Xbox 360 (CON/LIVE) não têm extensão
        default: return "doc"
        }
    }
}

// MARK: - Conectado

struct FTPConnectionBar: View {
    @EnvironmentObject var model: AppModel

    private var transferring: Bool { model.ftpBusy }

    /// "Jogos…" enquanto procura, "Jogos (12)" depois.
    private var gamesTitle: String {
        if model.ftpGamesScanning { return String(localized: "Jogos…") }
        return model.ftpGames.isEmpty ? String(localized: "Jogos") : String(localized: "Jogos (\(model.ftpGames.count))")
    }

    var body: some View {
        // janela estreita: "Desconectar" vira só o ícone, para os outros botões caberem inteiros
        ViewThatFits(in: .horizontal) {
            bar(compact: false)
            bar(compact: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.app.opacity(0.08)))
    }

    private func bar(compact: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.app)
            VStack(alignment: .leading, spacing: 1) {
                Text("Conectado ao Xbox 360 em \(model.ftpHost)").fontWeight(.medium).lineLimit(2)
                if case .connected(let banner) = model.ftpState, !banner.isEmpty {
                    Text(banner).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .layoutPriority(-1)
            Spacer(minLength: 0)
            Picker("Mostrar", selection: $model.ftpMode) {
                Label("Arquivos", systemImage: "folder").tag(FTPMode.files)
                Label(gamesTitle, systemImage: "square.grid.2x2").tag(FTPMode.games)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Arquivos: navegar, mandar e baixar. Jogos: os jogos instalados, com capa e informações.")
            Spacer(minLength: 0)
            Button { model.openAuroraFTP() } label: {
                Label("Capas no Aurora…", systemImage: "photo.on.rectangle.angled")
            }
            .fixedSize()
            .disabled(transferring)
            .help("Coloca capa, fundo, ícone, screenshots e descrição nos jogos do Aurora que estão sem, buscando na internet")
            Button { model.openBadAvatar() } label: {
                Label("Instalar Bad Avatar HDD…", systemImage: "externaldrive.badge.plus")
            }
            .fixedSize()
            .disabled(transferring)
            .help("Copia a pasta Bad Avatar HDD para a raiz do HD do Xbox 360 (Hdd1 ou outro disco)")
            Button { model.ftpDisconnect() } label: {
                Label("Desconectar", systemImage: "xmark.circle")
                    .labelStyle(compact ? AnyLabelStyle(.iconOnly) : AnyLabelStyle(.titleAndIcon))
            }
            .fixedSize()
            .disabled(transferring)
            .help(transferring ? String(localized: "Espere terminar o envio") : compact ? String(localized: "Desconectar") : "")
        }
    }
}

/// Para trocar o estilo do Label conforme o espaço.
struct AnyLabelStyle: LabelStyle {
    private let make: (Configuration) -> AnyView
    init<S: LabelStyle>(_ style: S) { make = { AnyView(Label($0).labelStyle(style)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

// MARK: - Jogos instalados

struct FTPLibraryView: View {
    @EnvironmentObject var model: AppModel
    var dropTargeted = false
    @State private var filter = ""
    @State private var shown: RemoteGame?

    private var scanning: Bool { model.ftpGamesScanning }

    private var visible: [RemoteGame] {
        let f = MetaText.normalized(filter.trimmingCharacters(in: .whitespaces))
        guard !f.isEmpty else { return model.ftpGames }
        return model.ftpGames.filter {
            MetaText.normalized($0.title).contains(f) || MetaText.normalized($0.game.name).contains(f)
                || $0.game.titleID.lowercased().contains(f) || MetaText.normalized($0.game.folderName).contains(f)
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            folderBar
            content
                .overlay {
                    if dropTargeted {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(Color.app, style: StrokeStyle(lineWidth: 3, dash: [8, 5]))
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color.app.opacity(0.10)))
                            .overlay {
                                Label("Soltar para mandar para \(model.xboxGamesRoot)", systemImage: "arrow.up.circle.fill")
                                    .font(.title3.weight(.semibold))
                                    .padding(12)
                                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                            }
                            .allowsHitTesting(false)
                    }
                }
            actionBar
        }
        .sheet(item: $shown) { game in
            RemoteGameSheet(game: game)
        }
    }

    private var actionBar: some View {
        HStack(spacing: 8) {
            Text("Arraste jogos para cá (ISO, GOD, XBLA, DLC, pasta com default.xex) para mandar para \(model.xboxGamesRoot)")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button { model.pickGamesToSend() } label: {
                Label("Mandar jogos para o Xbox 360…", systemImage: "arrow.up.circle.fill").padding(.horizontal, 4)
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isRunning || model.xboxGamesRoot == "/")
            .help("Os jogos vão para a fila da aba Jogos: ISOs são convertidos no Mac e tudo vai pela rede para \(model.xboxGamesRoot)")
        }
    }

    private var folderBar: some View {
        HStack(spacing: 8) {
            Text("Pasta dos jogos").foregroundStyle(.secondary)
            TextField(FTPGameScan.defaultFolder, text: $model.ftpGamesFolder)
                .textFieldStyle(.roundedBorder)
                .font(.body.monospaced())
                .onSubmit { model.ftpScanGames() }
                .disabled(scanning)
            Menu {
                ForEach(model.ftpGameFolderShortcuts, id: \.path) { s in
                    Button(s.title + "  " + s.path) { model.ftpScanGames(s.path) }
                }
            } label: {
                Label("Escolher", systemImage: "folder")
            }
            .fixedSize()
            .disabled(scanning)
            .help("Pastas comuns no Xbox 360. Para outra, abra a pasta em Arquivos e use “Ver os jogos desta pasta”.")
            if scanning {
                Button { model.ftpStopGameScan() } label: { Label("Parar", systemImage: "stop.fill") }
            } else {
                Button { model.ftpScanGames() } label: {
                    Label("Escanear", systemImage: "magnifyingglass").padding(.horizontal, 4)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("r", modifiers: .command)
                .disabled(model.ftpGamesFolder.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.ftpGames.isEmpty {
            emptyState
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.06)))
        } else {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    if scanning {
                        ProgressView().controlSize(.small)
                        Text(model.ftpGamesProgress).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    } else {
                        Text(model.ftpGamesFooterText).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    TextField("Filtrar por nome ou Title ID", text: $filter)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 230)
                }
                .font(.callout)
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 132, maximum: 170), spacing: 14, alignment: .top)],
                              alignment: .leading, spacing: 18) {
                        ForEach(visible) { game in
                            Button { shown = game } label: { RemoteGameCard(game: game) }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button("Ver detalhes") { shown = game }
                                    Button("Abrir a pasta em Arquivos") { model.ftpShowInFiles(game) }
                                    Button("Baixar para o Mac…") { model.ftpPickDownload(game) }
                                        .disabled(model.isRunning)
                                    Divider()
                                    Button("Desinstalar do Xbox 360…", role: .destructive) { model.ftpConfirmUninstall(game) }
                                        .disabled(model.isRunning)
                                }
                        }
                    }
                    .padding(12)
                }
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.06)))
                .overlay {
                    if visible.isEmpty {
                        Text("Nenhum jogo com “\(filter)”").foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: 10) {
            if scanning {
                ProgressView()
                Text(model.ftpGamesProgress)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .truncationMode(.middle)
            } else if let error = model.ftpGamesError {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
                Text(error).font(.headline).multilineTextAlignment(.center)
                Text("Escolha outra pasta em cima ou abra a pasta certa em Arquivos.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button { model.ftpScanGames() } label: {
                    Label("Escanear de novo", systemImage: "arrow.clockwise")
                }
                .padding(.top, 4)
            } else if let folder = model.ftpGamesScanned {
                Image(systemName: "gamecontroller").font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
                Text("Nenhum jogo em \(folder)").font(.headline)
                Text("O iXbox360 procura jogos GOD, XBLA e pastas com default.xex até \(FTPGameScan.maxDepth) pastas para dentro.\nEscolha outra pasta em cima ou abra a pasta certa em Arquivos.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            } else {
                Image(systemName: "square.grid.2x2").font(.system(size: 34, weight: .light)).foregroundStyle(Color.app)
                Text("Os jogos instalados no Xbox 360").font(.headline)
                Text("Escolha a pasta e clique em Escanear: aparecem os jogos com capa e informações.\nSó o começo de cada jogo é lido, nada é baixado.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button { model.ftpScanGames() } label: {
                    Label("Escanear \(FTPGameScan.normalizedFolder(model.ftpGamesFolder))", systemImage: "magnifyingglass")
                }
                .controlSize(.large)
                .padding(.top, 4)
            }
        }
        .padding(24)
    }
}

/// Capa, nome e Title ID de um jogo do Xbox 360.
struct RemoteGameCard: View {
    @ObservedObject var game: RemoteGame
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RemoteGameArtwork(game: game)
                .aspectRatio(0.72, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(hovering ? 0.35 : 0.12), lineWidth: hovering ? 1.5 : 0.5))
                .shadow(color: .black.opacity(0.22), radius: hovering ? 5 : 2, y: 1.5)
                .overlay(alignment: .topLeading) {
                    badge(game.game.shortType)
                        .padding(5)
                }
                .overlay(alignment: .topTrailing) {
                    if game.game.files.count > 1 {
                        badge(String(localized: "\(game.game.files.count) discos")).padding(5)
                    }
                }
            Text(game.title)
                .font(.callout.weight(.semibold))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text(game.subtitle.isEmpty ? game.game.folderName : game.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(game.game.folder)
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(.black.opacity(0.62)))
            .foregroundStyle(.white)
    }
}

/// A capa do jogo; sem capa, o ícone que vem no pacote (ou um controle) sobre um fundo verde.
struct RemoteGameArtwork: View {
    @ObservedObject var game: RemoteGame
    var iconSize: CGFloat = 64

    var body: some View {
        if let cover = game.cover {
            Color.clear.overlay {
                Image(nsImage: cover).resizable().aspectRatio(contentMode: .fill)
            }
        } else {
            ZStack {
                LinearGradient(colors: [Color.app.opacity(0.28), Color.app.opacity(0.10)], startPoint: .top, endPoint: .bottom)
                if let icon = game.icon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: iconSize, height: iconSize)
                        .clipShape(RoundedRectangle(cornerRadius: iconSize / 8))
                        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                } else {
                    Image(systemName: game.game.problem == nil ? "gamecontroller.fill" : "questionmark.folder.fill")
                        .font(.system(size: iconSize * 0.53))
                        .foregroundStyle(Color.app.opacity(0.8))
                }
                if game.loadingMetadata {
                    ProgressView().controlSize(.small).frame(maxHeight: .infinity, alignment: .bottom).padding(8)
                }
            }
        }
    }
}

/// Ficha de um jogo instalado no Xbox 360.
struct RemoteGameSheet: View {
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
                (String(localized: "No Xbox 360"), g.folder),
                (String(localized: "Atenção"), g.problem),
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
                Button("Abrir a pasta em Arquivos") {
                    dismiss()
                    model.ftpShowInFiles(game)
                }
                Button("Baixar para o Mac…") {
                    dismiss()
                    model.ftpPickDownload(game)
                }
                .disabled(model.isRunning)
                Button("Desinstalar…", role: .destructive) {
                    dismiss()
                    model.ftpConfirmUninstall(game)
                }
                .disabled(model.isRunning)
                .help("Apaga o jogo do Xbox 360. DLC, Title Updates e saves ficam.")
                Spacer()
                Button("Fechar") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
    }

    private func discsText(_ g: XboxGame) -> String {
        g.discCount > g.files.count ? String(localized: "\(g.files.count) de \(g.discCount) no Xbox 360") : "\(g.files.count)"
    }
}
