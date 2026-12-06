import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var dropTargeted = false
    @State private var showLog = false

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
                .frame(width: Sidebar.width)
            Divider()
            VStack(spacing: 0) {
                HeaderView()
                Divider()
                if let folder = model.bundleBlockedFolder {
                    PrivacyBanner(folder: folder)
                    Divider()
                }
                Group {
                    switch model.tab {
                    case .disk: DiskTab()
                    case .exploit: ExploitTab()
                    case .games: GamesTab(dropTargeted: dropTargeted)
                    case .ftp: FTPTab(dropTargeted: dropTargeted)
                    case .library: LibraryTab()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if showLog {
                    Divider()
                    LogView().frame(height: 170)
                }
                Divider()
                FooterBar(showLog: $showLog)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
            }
        }
        // na aba FTP, o que for solto vai para o Xbox 360; nas outras, vira jogo na aba Jogos
        .dropDestination(for: URL.self) { urls, _ in
            if model.tab == .ftp, model.ftpConnected, model.ftpMode == .games {
                model.sendGamesToXbox(urls)
                return !urls.isEmpty
            }
            if model.tab == .ftp {
                model.ftpUpload(urls)
                return model.ftpConnected && !model.ftpAtRoot && !urls.isEmpty
            }
            model.add(urls)
            // na Biblioteca, mostra a fila, que é de onde os jogos vão para o disco
            if model.tab == .library, !urls.isEmpty { model.tab = .games }
            return !urls.isEmpty
        } isTargeted: { dropTargeted = $0 }
        .onChange(of: model.tab) { _, _ in
            if !model.isRunning { model.statusText = "" }
        }
    }
}

/// O macOS não deixa o app ler o que vem dentro dele (ele está na Mesa e o acesso foi negado).
struct PrivacyBanner: View {
    @EnvironmentObject var model: AppModel
    let folder: String

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "lock.trianglebadge.exclamationmark.fill")
                .font(.title)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text("O macOS não deixou o iXbox360 abrir a pasta \(folder), onde ele está")
                    .fontWeight(.semibold)
                Text("Por isso o app não acha o iso2god nem o exploit que vêm dentro dele. Em Ajustes do Sistema › Privacidade e Segurança › Arquivos e Pastas, ligue “Pasta \(folder)” no iXbox360. Ou mova o app para a pasta Aplicativos.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Tentar de novo") { model.recheckBundleAccess() }
            Button("Abrir Ajustes") { model.openPrivacySettings() }
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.12))
    }
}

/// O alto do conteúdo: a aba aberta (o que ela faz) e o disco externo em que as abas trabalham.
struct HeaderView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: model.tab.symbol)
                .font(.system(size: 22))
                .foregroundStyle(Color.app)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.tab.title).font(.title2.weight(.bold))
                Text(model.tab.subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 16)
            VolumeBar()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// O disco externo em que as abas Exploit e Jogos trabalham.
struct VolumeBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "externaldrive.fill")
                .foregroundStyle(.secondary)
            Picker("Disco", selection: $model.selectedVolumePath) {
                if model.volumes.isEmpty {
                    Text("Nenhum disco externo").tag("")
                }
                ForEach(model.volumes) { v in Text(v.label).tag(v.id) }
            }
            .labelsHidden()
            .frame(maxWidth: 250)
            .disabled(model.isRunning)
            if let v = model.selectedVolume {
                Text(v.isFAT32 ? "FAT32" : v.fsType.uppercased())
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill((v.isFAT32 ? Color.green : Color.orange).opacity(0.18)))
                    .foregroundStyle(v.isFAT32 ? Color.green : Color.orange)
                    .help(v.isFAT32 ? "Formato que o Xbox 360 lê" : "O Xbox 360 só lê FAT32: formate na aba Preparar disco")
            }
            Group {
                Button { model.refreshVolumes(); model.refreshDisks(); model.refreshExploitStatus() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Atualizar a lista de discos externos")
                Button { model.revealSelectedVolume() } label: { Image(systemName: "folder") }
                    .help("Mostrar o disco no Finder")
                    .disabled(model.selectedVolume == nil)
                Button { model.cleanSelectedVolumeNow() } label: { Image(systemName: "wand.and.stars") }
                    .help("Apagar agora os arquivos ._ e .DS_Store que o macOS deixa no disco")
                    .disabled(model.selectedVolume == nil || model.isRunning)
                Button { model.ejectSelectedVolumeNow() } label: { Image(systemName: "eject") }
                    .help("Ejetar o disco externo")
                    .disabled(model.selectedVolume == nil || model.isRunning)
            }
            .buttonStyle(.borderless)
        }
    }
}

/// A barra lateral: o app, os três passos, numerados na ordem em que se prepara o disco (o número vira ✓ quando o
/// passo está feito), a Biblioteca (o que já está no disco), o FTP (com o Xbox 360 ligado), e embaixo o manual e os ajustes.
struct Sidebar: View {
    static let width: CGFloat = 220
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text("iXbox360").font(.title3.weight(.bold))
                        if let version = AppVersion.short {
                            Text("v\(version)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .help(AppVersion.full)
                        }
                    }
                    Text("Prepara o disco externo para o Xbox 360")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 18)

            sectionTitle("Passos")
            ForEach(AppTab.allCases.filter { $0.step != nil }) { tab in row(tab) }
            sectionTitle("No disco externo").padding(.top, 14)
            row(.library)
            sectionTitle("Pela rede").padding(.top, 14)
            row(.ftp)

            Spacer(minLength: 12)
            Divider().padding(.horizontal, 10)
            VStack(alignment: .leading, spacing: 8) {
                Button { openWindow(id: "manual") } label: {
                    Label("Manual", systemImage: "book").frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .help("Passo a passo: do disco externo ao Bad Avatar HDD no Xbox 360 (⌘?)")
                SettingsLink {
                    Label("Ajustes", systemImage: "gearshape").frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .help("Idioma do app (⌘,)")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.primary.opacity(0.035))
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
            .padding(.bottom, 4)
    }

    private func done(_ tab: AppTab) -> Bool {
        switch tab {
        case .disk: return model.diskStepDone
        case .exploit: return model.exploitStepDone
        case .games, .ftp, .library: return false
        }
    }

    private func row(_ tab: AppTab) -> some View {
        let selected = model.tab == tab
        let index = (AppTab.allCases.firstIndex(of: tab) ?? 0) + 1
        return Button { model.tab = tab } label: {
            HStack(spacing: 9) {
                ZStack {
                    if let step = tab.step {
                        Circle().fill(selected ? Color.white.opacity(0.25) : done(tab) ? Color.green : Color.secondary.opacity(0.18))
                        if done(tab) {
                            Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy))
                                .foregroundStyle(Color.white)
                        } else {
                            Text("\(step)").font(.system(size: 11, weight: .bold)).monospacedDigit()
                        }
                    } else {
                        Image(systemName: tab.symbol).font(.system(size: 14))
                    }
                }
                .frame(width: 22, height: 22)
                Text(tab.title).fontWeight(.medium).lineLimit(1)
                Spacer(minLength: 4)
                if model.busy != nil, busyTab == tab {
                    ProgressView().controlSize(.mini)
                } else if tab == .library, model.libraryScanning {
                    ProgressView().controlSize(.mini)
                }
                if tab == .ftp, model.ftpConnected {
                    Circle().fill(selected ? Color.white : Color.green).frame(width: 7, height: 7).help("Conectado ao Xbox 360")
                }
                if tab == .library, model.libraryIsCurrent, !model.libraryScanning, !model.libraryGames.isEmpty {
                    Text("\(model.libraryGames.count)")
                        .font(.caption.weight(.semibold)).monospacedDigit()
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(selected ? Color.white.opacity(0.25) : Color.secondary.opacity(0.18)))
                        .help("Jogos no disco externo")
                }
                if tab == .games, !model.jobs.isEmpty {
                    Text("\(model.jobs.count)")
                        .font(.caption.weight(.semibold)).monospacedDigit()
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(selected ? Color.white.opacity(0.25) : Color.secondary.opacity(0.18)))
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Color.appStrong : Color.clear))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .keyboardShortcut(KeyEquivalent(Character("\(index)")), modifiers: .command)
        .help("\(tab.title) (⌘\(index))")
    }

    private var busyTab: AppTab? {
        switch model.busy {
        case .format: return .disk
        case .exploit: return model.tab == .disk ? .disk : .exploit
        case .games, .aurora: return .games
        case .ftp: return .ftp
        case .clean, nil: return nil
        }
    }
}

/// Aba Jogos: a lista (ou a área para soltar) e as opções.
struct GamesTab: View {
    @EnvironmentObject var model: AppModel
    var dropTargeted: Bool

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if model.jobs.isEmpty {
                    DropZone(targeted: dropTargeted, busy: model.scanning > 0 || model.openingArchives > 0) { model.pickISOs() }
                } else {
                    List {
                        ForEach(model.jobs) { job in JobRow(job: job) }
                    }
                    .listStyle(.inset(alternatesRowBackgrounds: true))
                    .overlay {
                        if dropTargeted {
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color.green, lineWidth: 3)
                                .padding(4)
                                .allowsHitTesting(false)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            SettingsPanel().padding(14)
        }
    }
}

struct DropZone: View {
    @EnvironmentObject var model: AppModel
    var targeted: Bool
    var busy = false
    var onPick: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "square.and.arrow.down.on.square")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(targeted ? Color.green : Color.secondary)
            Text("Arraste os jogos de Xbox 360 aqui")
                .font(.title3.weight(.semibold))
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    ForEach(["ISO", ".zip .7z .rar", "GOD", "XBLA", "DLC", "Title Update", String(localized: "Pasta com default.xex")], id: \.self) { f in
                        Text(f)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().fill(Color.secondary.opacity(0.14)))
                    }
                }
                Text(model.sendsToXbox
                     ? "Pode soltar vários de uma vez ou uma pasta inteira. ISOs são convertidos para GOD; o resto vai direto para o lugar certo no Xbox 360, pela rede."
                     : "Pode soltar vários de uma vez ou uma pasta inteira. ISOs são convertidos para GOD; o resto vai direto para o lugar certo do disco.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 520)
            }
            if busy {
                ProgressView().controlSize(.small).padding(.top, 4)
            } else {
                Button("Escolher arquivos…", action: onPick)
                    .controlSize(.large)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(targeted ? Color.green.opacity(0.08) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .foregroundStyle(targeted ? Color.green : Color.secondary.opacity(0.4))
        )
        .padding(20)
    }
}

/// Selo do formato ao lado do nome: ISO, GOD, XBLA, DLC…
struct FormatBadge: View {
    @ObservedObject var job: Job

    var body: some View {
        Text(job.formatBadge)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.secondary.opacity(0.5), lineWidth: 0.8))
            .foregroundStyle(.secondary)
            .fixedSize()
            .help(job.formatHelp)
    }
}

struct JobRow: View {
    @ObservedObject var job: Job
    @EnvironmentObject var model: AppModel
    @State private var showInfo = false

    private var iconColor: Color {
        switch job.status {
        case .done: return .green
        case .failed, .invalid: return .orange
        case .reading: return .secondary
        default: return .accentColor
        }
    }

    private var hasInfo: Bool { job.metadata != nil || job.cover != nil }

    var body: some View {
        HStack(spacing: 12) {
            Button { if hasInfo { showInfo = true } } label: {
                CoverThumb(job: job, iconColor: iconColor)
            }
            .buttonStyle(.plain)
            .help(hasInfo ? "Ver capa e informações do jogo" : "")
            .popover(isPresented: $showInfo, arrowEdge: .trailing) {
                GameInfoView(job: job).environmentObject(model)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    FormatBadge(job: job)
                    if job.isRunnable && !model.isRunning && job.canRename {
                        TextField("Nome do jogo", text: Binding(get: { job.name }, set: { model.rename(job, to: $0) }))
                            .textFieldStyle(.plain)
                            .font(.headline)
                            .help(job.disc?.isMultiDisc == true
                                  ? "Nome da pasta do jogo no disco externo. Vale para todos os discos do jogo. Clique para editar."
                                  : job.isISO ? "Nome que aparece no Xbox 360 e na pasta do disco externo. Clique para editar."
                                              : "Nome da pasta do jogo no disco externo. Clique para editar.")
                    } else {
                        Text(job.displayName).font(.headline).lineLimit(1)
                    }
                }
                if let disc = job.disc, disc.isMultiDisc {
                    HStack(spacing: 6) {
                        DiscBadge(disc: disc)
                        if let note = model.discNote(for: job) {
                            Label(note.text, systemImage: note.warning ? "exclamationmark.triangle.fill" : "folder.fill")
                                .font(.caption)
                                .foregroundStyle(note.warning ? Color.orange : Color.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(note.text)
                        }
                    }
                }
                if let line = job.metadata?.shortLine, !line.isEmpty {
                    Text(line)
                        .font(.caption)
                        .lineLimit(1)
                } else if job.metadataState == .loading {
                    Text("Buscando capa e informações…")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Text(job.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 12)
            JobStatusView(job: job)
                .frame(width: 280, alignment: .trailing)
            HStack(spacing: 6) {
                if hasInfo {
                    Button { showInfo = true } label: { Image(systemName: "info.circle") }
                        .help("Capa e informações do jogo")
                }
                if job.status == .done {
                    Button { model.reveal(job) } label: { Image(systemName: "folder") }
                        .help(job.xboxPath == nil ? "Mostrar no Finder" : "Abrir a pasta no Xbox 360 (aba FTP)")
                }
                Button { model.remove(job) } label: { Image(systemName: "xmark.circle.fill") }
                    .help("Remover da lista")
                    .disabled(model.isRunning)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .frame(width: 66, alignment: .trailing)
        }
        .padding(.vertical, 5)
    }
}

/// "Disco 1 de 2", ao lado do nome de um jogo de mais de um disco.
struct DiscBadge: View {
    let disc: DiscInfo

    var body: some View {
        Text(disc.label)
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(Color.app.opacity(0.15)))
            .foregroundStyle(Color.app)
            .fixedSize()
            .help("Este jogo tem \(disc.count) discos. Todos vão para a mesma pasta (\(disc.titleID)/00007000), e o Xbox 360 troca de disco sozinho quando o jogo pedir.")
    }
}

/// Capa pequena do jogo (ou o disco, enquanto não tem capa), com um selo de status no canto.
struct CoverThumb: View {
    @ObservedObject var job: Job
    var iconColor: Color
    var width: CGFloat = 40

    private var height: CGFloat { (width * 1.37).rounded() }

    private var placeholderSymbol: String {
        switch job.format {
        case .iso: return "opticaldisc.fill"
        case .folder: return "folder.fill"
        case .package(let p): return p.isGame ? "gamecontroller.fill" : "shippingbox.fill"
        }
    }

    private var badge: (String, Color)? {
        switch job.status {
        case .done: return ("checkmark.circle.fill", .green)
        case .failed, .invalid: return ("exclamationmark.circle.fill", .orange)
        default: return nil
        }
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let cover = job.cover {
                Image(nsImage: cover)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: width, height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                if let (symbol, color) = badge {
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, color)
                        .background(Circle().fill(.white).padding(1))
                        .offset(x: 5, y: 5)
                }
            } else {
                Image(systemName: placeholderSymbol)
                    .font(.system(size: 26))
                    .foregroundStyle(iconColor)
                    .frame(width: width, height: height)
                if job.metadataState == .loading {
                    ProgressView().controlSize(.mini).offset(x: 4, y: 2)
                }
            }
        }
        .frame(width: width, height: height)
    }
}

/// Ficha de um jogo da fila.
struct GameInfoView: View {
    @ObservedObject var job: Job
    @EnvironmentObject var model: AppModel

    var body: some View {
        GameDetails(title: job.metadata?.title ?? job.displayName, cover: job.cover, metadata: job.metadata, facts: [
            (String(localized: "Formato"), job.package?.typeName ?? (job.format == .folder ? String(localized: "Jogo extraído (pasta com default.xex)") : "ISO")),
            (String(localized: "Title ID"), job.info?.titleID),
            (String(localized: "Disco (do jogo)", defaultValue: "Disco", comment: "Disco de um jogo de vários discos: Disco 1 de 2"), job.disc.flatMap { $0.isMultiDisc ? String(localized: "\($0.number) de \($0.count)") : nil }),
        ]) {
            if let suggestion = job.officialNameSuggestion, job.isRunnable, !model.isRunning {
                Button("Usar “\(suggestion)” como nome") { model.useOfficialName(job) }
                    .controlSize(.small)
                    .help("Muda o nome que vai para o Xbox 360 e para a pasta do disco externo")
            }
        }
    }
}

/// Ficha do jogo: capa grande (ou o ícone do pacote), dados, descrição e screenshots.
struct GameDetails<Accessory: View>: View {
    let title: String
    let cover: NSImage?
    var icon: NSImage? = nil
    let metadata: GameMetadata?
    /// Linhas depois das que vêm da internet (formato, Title ID…). Sem valor, não aparece.
    var facts: [(String, String?)] = []
    @ViewBuilder var accessory: () -> Accessory

    private var ratingText: String? {
        guard let r = metadata?.rating, r > 0 else { return nil }
        let f = NumberFormatter()
        f.locale = AppLanguage.locale
        f.numberStyle = .decimal
        f.maximumFractionDigits = 1
        f.minimumFractionDigits = 1
        var s = "★ \(f.string(from: NSNumber(value: r)) ?? "\(r)")"
        if let n = metadata?.ratingCount, n == 1 {
            s = String(localized: "\(s) (1 avaliação)")
        } else if let n = metadata?.ratingCount, n > 0 {
            f.maximumFractionDigits = 0; f.minimumFractionDigits = 0
            s = String(localized: "\(s) (\(f.string(from: NSNumber(value: n)) ?? "\(n)") avaliações)")
        }
        return s
    }

    private var sources: String {
        let m = metadata
        var parts: [String] = []
        if m?.developer != nil || m?.publisher != nil || m?.coverSource == "Xbox Live" { parts.append(String(localized: "catálogo da Xbox Live")) }
        if m?.releaseSource == "Wikidata" { parts.append(String(localized: "Wikidata (data de lançamento)")) }
        if m?.coverSource == "Xbox Unity" { parts.append(String(localized: "Xbox Unity (capa)")) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let m = metadata
        let rows: [(String, String?)] = [
            (String(localized: "Lançamento"), m?.releaseText),
            (String(localized: "Desenvolvedora"), m?.developer),
            (String(localized: "Publisher"), m?.publisher),
            (String(localized: "Gênero"), m.flatMap { $0.genres.isEmpty ? nil : $0.genres.joined(separator: ", ") }),
            (String(localized: "Jogadores"), m?.playersText),
            (String(localized: "Avaliação"), ratingText),
        ] + facts
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 16) {
                if let cover {
                    Image(nsImage: cover)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                        .frame(width: 150, height: 206, alignment: .top)
                } else if let icon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 96, height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .frame(width: 150, height: 150)
                } else {
                    Image(systemName: "opticaldisc.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(.secondary)
                        .frame(width: 150, height: 150)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text(title)
                        .font(.title2.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 5) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                            infoRow(row.0, row.1)
                        }
                    }
                    .font(.callout)
                    accessory()
                }
            }
            if let summary = m?.summary {
                ScrollView {
                    Text(summary)
                        .font(.callout)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
            }
            if let shots = m?.screenshotURLs, !shots.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Array(shots.prefix(10)), id: \.self) { url in
                            RemoteImage(url: url)
                                .frame(width: 160, height: 90)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                    }
                    .padding(.bottom, 6)
                }
            }
            if !sources.isEmpty {
                Text("Fontes: \(sources)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(18)
        .frame(width: 540)
    }

    @ViewBuilder
    private func infoRow(_ label: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            GridRow {
                Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                Text(value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct JobStatusView: View {
    @ObservedObject var job: Job

    var body: some View {
        Group {
            switch job.status {
            case .reading:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(job.format == .folder ? "Lendo default.xex…"
                         : job.entry == nil ? "Lendo ISO…" : "Lendo dentro do .\(job.sourceURL.pathExtension.lowercased())…")
                        .foregroundStyle(.secondary)
                }
            case .ready:
                if job.isISO && job.installContent == nil {
                    Text(job.entry == nil ? "Na fila" : "Na fila · extrai do .\(job.sourceURL.pathExtension.lowercased())")
                        .foregroundStyle(.secondary)
                        .help(job.entry == nil ? "Vai ser convertido para GOD"
                              : job.info == nil ? "O Title ID e a capa aparecem depois de extrair o ISO" : "O ISO é extraído na hora de converter e apagado depois")
                } else {
                    Text(job.isAddon ? "Na fila · vai para Content" : "Na fila · só copiar")
                        .foregroundStyle(.secondary)
                        .help(job.formatHelp)
                }
            case .extracting(let p):
                progress(p, title: String(localized: "Extraindo"))
            case .invalid(let msg):
                Label(msg, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).lineLimit(2).help(msg)
            case .converting(let p):
                progress(p, title: String(localized: "Convertendo"))
            case .copying(let p):
                progress(p, title: job.sendingOverFTP ? String(localized: "Mandando p/ Xbox 360") : String(localized: "Copiando p/ disco externo"))
            case .done:
                VStack(alignment: .trailing, spacing: 2) {
                    Label("Concluído", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    if let dest = job.destinationText {
                        Text(dest)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(dest)
                    }
                }
            case .failed(let msg):
                Label(msg, systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red).lineLimit(2).help(msg)
            case .cancelled:
                Label("Cancelado", systemImage: "stop.circle").foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }

    private func progress(_ p: Double, title: String) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            ProgressView(value: min(max(p, 0), 1))
            HStack(spacing: 4) {
                Text(title)
                Spacer(minLength: 6)
                if !job.remaining.isEmpty {
                    Text(job.remaining + " ·").foregroundStyle(.secondary)
                }
                Text("\(Int(p * 100))%").monospacedDigit()
            }
            .font(.caption)
            .lineLimit(1)
            if !job.detail.isEmpty {
                Text(job.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct SettingsPanel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    LabeledContent("Salvar em") {
                        HStack(spacing: 6) {
                            Text(model.outputDescription)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .foregroundStyle(.secondary)
                                .help(model.convertsDirectly ? String(localized: "O jogo é gravado direto no disco externo, sem passar pelo Mac")
                                      : model.customOutputPath.isEmpty ? String(localized: "Cria uma pasta GOD na mesma pasta do ISO") : model.customOutputPath)
                            Spacer(minLength: 4)
                            if !model.customOutputPath.isEmpty && !model.convertsDirectly {
                                Button { model.customOutputPath = "" } label: { Image(systemName: "arrow.uturn.backward") }
                                    .buttonStyle(.borderless)
                                    .help("Voltar ao padrão")
                            }
                            Button("Escolher…") { model.pickOutputFolder() }
                                .disabled(model.convertsDirectly)
                        }
                    }
                    Stepper(value: $model.threads, in: 1...model.maxThreads) {
                        Text("Threads: \(model.threads)")
                    }
                    .help("Mais threads = conversão mais rápida em SSD")
                    Toggle("Remover espaço vazio do ISO (trim)", isOn: $model.trim)
                        .help("Deixa o jogo menor. Desmarque só se algum jogo der problema.")
                    Toggle("Buscar capa e informações do jogo na internet", isOn: $model.fetchMetadata)
                        .help("Usa o Title ID para buscar no catálogo da Xbox Live, no Xbox Unity e no Wikidata. Fica guardado no Mac.")
                    Toggle(model.sendsToXbox ? "Apagar do Mac depois de mandar para o Xbox 360" : "Apagar do Mac depois de copiar para o disco externo",
                           isOn: $model.deleteLocalAfterCopy)
                        .disabled(!model.sendsToXbox && (!model.copyToUSB || model.convertDirect))
                        .help("Libera espaço no Mac. A pasta convertida só é apagada depois de copiada e conferida no disco externo. Os arquivos que você arrastou nunca são apagados.")
                    if model.iso2god == nil {
                        Label(model.bundleBlockedFolder.map { String(localized: "O macOS bloqueou a pasta \($0): ISOs não podem ser convertidos (veja o aviso no alto)") }
                              ?? String(localized: "iso2god não encontrado: ISOs não podem ser convertidos"), systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                    } else if !model.iso2godVersion.isEmpty {
                        Text("iso2god \(model.iso2godVersion)")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
            } label: {
                Label("Conversão de ISO", systemImage: "gearshape.2")
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 9) {
                    Picker("Mandar para", selection: $model.gamesDestination) {
                        Text("Disco externo").tag(GamesDestination.disk)
                        Text("Xbox 360 pela rede").tag(GamesDestination.xbox)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .help("Disco externo: o disco conectado no Mac. Xbox 360 pela rede: pelo FTP do Aurora, com o console ligado.")
                    if model.sendsToXbox {
                        XboxDestinationPanel()
                    } else {
                        diskOptions
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
            } label: {
                Label(model.sendsToXbox ? "Destino: Xbox 360" : "Destino: disco externo", systemImage: model.sendsToXbox ? "network" : "externaldrive")
            }
        }
        .disabled(model.isRunning)
    }

    @ViewBuilder
    private var diskOptions: some View {
                    Toggle("Mandar os ISOs convertidos para o disco externo", isOn: $model.copyToUSB)
                        .help("GOD, XBLA, DLC, Title Updates e pastas de jogo vão sempre para o disco externo")
                    Toggle("Converter direto no disco, sem ocupar espaço no Mac", isOn: $model.convertDirect)
                        .padding(.leading, 20)
                        .disabled(!model.copyToUSB)
                        .help("O jogo é gravado direto na pasta do disco externo, sem passar pelo Mac e sem a cópia depois. Desmarcado, converte no Mac e depois copia.")
                    if let v = model.selectedVolume {
                        if !v.isFAT32 {
                            Label("\(v.name) não está em FAT32: o Xbox 360 não vai ler.", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    } else {
                        Label("Nenhum disco externo escolhido (no alto da janela)", systemImage: "externaldrive.badge.questionmark")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("Pasta dos jogos") {
                        HStack(spacing: 6) {
                            TextField("Raiz do disco", text: $model.gamesFolder)
                                .frame(maxWidth: 160)
                                .help("Pasta dentro do disco externo onde os jogos ficam (o Aurora procura jogos nela). Vazio = raiz do disco. DLC e Title Updates vão para Content, onde o jogo procura.")
                            Button("Escolher…") { model.pickGamesFolder() }
                                .help("Escolher a pasta no disco externo")
                                .disabled(model.volumes.isEmpty)
                        }
                    }
                    Toggle("Cadastrar a pasta dos jogos no Aurora", isOn: $model.auroraScanPath)
                        .disabled(model.gamesFolderComponents.isEmpty)
                        .help("Deixa no Aurora do disco um script que, na primeira vez que o Aurora abrir no Xbox 360, cadastra esta pasta em Settings › Content › Scan Paths e reinicia o Aurora uma vez. Vale na próxima instalação do exploit ou cópia de jogos. Desmarcado, o script sai do disco.")
                    Toggle("Apagar arquivos ._ e .DS_Store do macOS", isOn: $model.cleanJunk)
                    Toggle("Ejetar o disco ao terminar", isOn: $model.ejectWhenDone)
                    if let aurora = model.aurora {
                        Divider()
                        AuroraRow(aurora: aurora)
                    }
    }
}

/// Destino "Xbox 360 pela rede": a conexão do FTP e a pasta dos jogos no console.
struct XboxDestinationPanel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if model.ftpConnected {
            Label("Conectado ao Xbox 360 em \(model.ftpHost)", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Color.app)
        } else {
            HStack(spacing: 8) {
                Label("Xbox 360 não conectado", systemImage: "bolt.horizontal.circle")
                    .foregroundStyle(.orange)
                Button("Conectar na aba FTP") { model.tab = .ftp }
                    .controlSize(.small)
            }
        }
        LabeledContent("Pasta dos jogos") {
            TextField(FTPGameScan.defaultFolder, text: $model.ftpGamesFolder)
                .font(.body.monospaced())
                .frame(maxWidth: 230)
                .help("Pasta no Xbox 360 onde os jogos ficam. Também aceita Hdd1:\\Pasta. É a mesma da biblioteca na aba FTP.")
        }
        Text("ISOs são convertidos no Mac (em “Salvar em”) e depois vão pela rede. Jogos vão para \(model.xboxGamesRoot)/<Nome>; DLC e Title Updates, para Content no mesmo disco do Xbox 360. Mandando de novo, continua de onde parou.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// O Aurora do disco: quantos jogos faltam e o botão que coloca capa e descrição neles.
struct AuroraRow: View {
    @EnvironmentObject var model: AppModel
    let aurora: AuroraSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Label(aurora.title, systemImage: "photo.on.rectangle.angled")
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(aurora.title)
                Spacer(minLength: 6)
                Button("Preparar no Aurora") { model.prepareAurora() }
                    .disabled(aurora.games == 0 || aurora.problem != nil)
                    .help("Coloca capa, fundo, ícone, screenshots e descrição dos jogos no Aurora deste disco, sem precisar de internet no Xbox 360. Só preenche o que está faltando.")
            }
            Text("Jogo novo só aparece aqui depois de abrir o Aurora no Xbox 360 uma vez.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct LogView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.log.isEmpty ? String(localized: "Nada por aqui ainda.") : model.log)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                    Color.clear.frame(height: 1).id("end")
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            .onChange(of: model.log) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
    }
}

struct FooterBar: View {
    @EnvironmentObject var model: AppModel
    @Binding var showLog: Bool

    private var footerLine: String {
        var line = model.footerText
        if model.isRunning, model.busy == .games, !model.overallRemaining.isEmpty { line += " · " + model.overallRemaining }
        if model.isRunning, model.busy != .games, !model.taskDetail.isEmpty { line += " · " + model.taskDetail }
        return line
    }

    var body: some View {
        HStack(spacing: 10) {
            if model.isRunning {
                if let p = model.overallProgress {
                    ProgressView(value: p).frame(width: 110)
                    Text("\(Int(p * 100))%").monospacedDigit()
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            Text(footerLine)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(footerLine)
            Spacer()
            Button { showLog.toggle() } label: {
                Label(showLog ? "Ocultar log" : "Log", systemImage: "text.alignleft")
            }
            if model.tab == .games {
                Button("Adicionar jogos…") { model.pickISOs() }
                    .help("ISO, .zip/.7z/.rar, GOD, XBLA, DLC, Title Update ou pasta de jogo extraído")
                Button("Limpar lista") { model.clearList() }
                    .disabled(model.isRunning || model.jobs.isEmpty)
            }
            if model.isRunning {
                // formatar não dá para interromper no meio
                if model.busy != .format {
                    Button("Cancelar", role: .cancel) { model.cancel() }
                        .keyboardShortcut(.cancelAction)
                        .controlSize(.large)
                }
            } else if model.tab == .games {
                Button { model.start() } label: {
                    Label(model.startTitle, systemImage: model.startSymbol)
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canStart)
            }
        }
    }
}

/// Imagem da internet (screenshots). O URLSession guarda em cache, então abrir a ficha de novo é instantâneo.
struct RemoteImage: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .task(id: url) {
            guard image == nil, let (data, _) = try? await URLSession.shared.data(from: url) else { return }
            image = NSImage(data: data)
        }
    }
}
