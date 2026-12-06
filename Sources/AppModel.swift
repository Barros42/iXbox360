import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// O que o app sabe do Aurora no disco selecionado.
/// Versão do app, do Info.plist (CHANGELOG.md diz o que mudou em cada uma). Fora do .app, nos testes, não tem.
enum AppVersion {
    static let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    static let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
    static var full: String {
        let version = short ?? "?"
        return build.map { String(localized: "versão \(version) (build \($0))") } ?? String(localized: "versão \(version)")
    }
}

struct AuroraSummary: Equatable {
    let volumeID: String
    var games = 0
    var incomplete = 0      // sem capa ou sem descrição
    var problem: String?

    var title: String {
        if let problem { return String(localized: "Aurora: \(problem)") }
        if games == 0 { return String(localized: "Aurora: nenhum jogo na lista ainda") }
        if incomplete == 0 {
            return games == 1 ? String(localized: "Aurora: 1 jogo, todos prontos") : String(localized: "Aurora: \(games) jogos, todos prontos")
        }
        if games == 1 { return String(localized: "Aurora: 1 jogo, falta 1") }
        return incomplete == 1 ? String(localized: "Aurora: \(games) jogos, falta 1") : String(localized: "Aurora: \(games) jogos, faltam \(incomplete)")
    }
}

/// Um jogo de mais de um disco que já tem disco(s) no disco externo.
struct DriveGame: Equatable {
    let folder: URL         // <disco>/<Games>/<Nome do jogo>
    let discs: [Int]
    var folderName: String { folder.lastPathComponent }
}

struct VolumeInfo: Identifiable, Hashable {
    let url: URL
    let name: String
    let free: Int64
    let fsType: String
    var id: String { url.path }
    var isFAT32: Bool { fsType.lowercased() == "msdos" }
    var label: String { String(localized: "\(name) — \(formatBytes(free)) livres") }
}

enum MetadataState: Equatable {
    case idle, loading, loaded, notFound, offline
}

/// O que fazer com o item da lista.
enum JobFormat: Equatable {
    /// ISO (solto ou dentro de um compactado): converte para GOD com o iso2god.
    case iso
    /// Pacote pronto (GOD, XBLA, DLC, Title Update…): só copia para o lugar certo do disco.
    case package(XboxPackage)
    /// Jogo extraído (pasta com default.xex): copia a pasta para a pasta de jogos.
    case folder
}

enum JobStatus: Equatable {
    case reading
    case ready
    case invalid(String)
    case extracting(Double)
    case converting(Double)
    case copying(Double)
    case done
    case failed(String)
    case cancelled
}

@MainActor
final class Job: ObservableObject, Identifiable {
    nonisolated let id = UUID()
    let format: JobFormat
    /// O arquivo que a pessoa escolheu: o ISO ou o compactado (zip, 7z, rar…), o pacote ou a pasta do jogo.
    let sourceURL: URL
    /// O ISO dentro do compactado; nil quando é um ISO solto.
    let entry: ArchiveEntry?
    /// O ISO que o iso2god lê. No compactado, o extraído (temporário) depois da extração.
    var isoURL: URL
    /// Pasta temporária com o ISO extraído, apagada depois da conversão.
    var extractedFolder: URL?
    /// Pasta temporária de onde o item veio (o que estava num compactado sem ISO): apagada quando ninguém mais usa.
    var tempRoot: URL?
    let fileSize: Int64
    @Published var info: GameInfo?
    /// Media ID e "disco N de M", lidos do default.xex.
    @Published var disc: DiscInfo?
    @Published var name = ""
    @Published var status: JobStatus = .reading
    @Published var detail = ""
    @Published var remaining = ""
    @Published var outputFolder: URL?
    @Published var usbFolder: URL?
    /// Para onde foi no Xbox 360 pela rede ("/Hdd1/Put_Games_Here/Halo 3").
    @Published var xboxPath: String?
    /// Está indo pelo FTP (o progresso diz "Mandando", não "Copiando").
    @Published var sendingOverFTP = false
    /// Já foi preparado no Mac e espera o jogo anterior sair para o destino.
    var isWaiting = false
    @Published var metadata: GameMetadata?
    @Published var cover: NSImage?
    @Published var metadataState: MetadataState = .idle
    /// Disco de instalação (o disco 1 do GTA V): os pacotes que vão para Content, em vez de converter para GOD.
    @Published var installContent: InstallContent?

    init(isoURL: URL) {
        format = .iso
        sourceURL = isoURL
        entry = nil
        self.isoURL = isoURL
        fileSize = Int64((try? isoURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    init(entry: ArchiveEntry) {
        format = .iso
        sourceURL = entry.archive
        self.entry = entry
        isoURL = entry.archive.appendingPathComponent(entry.path)
        fileSize = entry.size
    }

    /// Pacote pronto: já sabe Title ID e nome pelo cabeçalho.
    init(package p: XboxPackage, size: Int64) {
        format = .package(p)
        sourceURL = p.url
        entry = nil
        isoURL = p.url
        fileSize = size
        info = GameInfo(titleID: p.titleID, name: p.isGame ? p.name : (p.titleName.isEmpty ? p.name : p.titleName), kind: p.typeName)
        disc = p.disc
        name = p.name
        status = .ready
        // a imagem do próprio pacote, até (ou em vez de) a capa do catálogo
        if let png = p.isGame ? (p.titleThumbnail ?? p.thumbnail) : (p.thumbnail ?? p.titleThumbnail) { cover = NSImage(data: png) }
    }

    /// Jogo extraído. O nome vem depois, pelo Title ID do default.xex.
    init(folder: URL, disc: DiscInfo?, size: Int64) {
        format = .folder
        sourceURL = folder
        entry = nil
        isoURL = folder
        fileSize = size
        self.disc = disc
    }

    var isISO: Bool { format == .iso }
    var package: XboxPackage? { if case .package(let p) = format { return p }; return nil }
    /// DLC, Title Update, tema… (e os dados de um disco de instalação): vai para Content/<perfil>/<TitleID>/<tipo>,
    /// não para a pasta de jogos.
    var isAddon: Bool { installContent != nil || (package.map { !$0.isGame } ?? false) }
    /// O nome vira o nome da pasta no disco (nos complementos não tem pasta com o nome).
    var canRename: Bool { !isAddon }

    /// Selo do formato na lista.
    var formatBadge: String {
        switch format {
        case .iso: return entry == nil ? "ISO" : "ISO ." + sourceURL.pathExtension.lowercased()
        case .package(let p): return p.shortType
        case .folder: return String(localized: "Pasta")
        }
    }

    var formatHelp: String {
        switch format {
        case .iso:
            if let c = installContent {
                return String(localized: "Disco de instalação: não vira GOD. Os dados dele vão para \(c.destinationText), onde o jogo procura")
            }
            return String(localized: "Imagem de disco: é convertida para Games on Demand (GOD) e depois vai para o disco externo")
        case .package(let p):
            return p.isGame ? String(localized: "\(p.typeName): já está pronto, só é copiado para a pasta de jogos")
                            : String(localized: "\(p.typeName): vai para Content/\(p.profileFolder)/\(p.titleID)/\(p.typeFolder), onde o jogo procura")
        case .folder: return String(localized: "Jogo extraído (pasta com default.xex): a pasta é copiada para a pasta de jogos")
        }
    }

    /// Identifica o jogo na lista: o arquivo e, no compactado, o caminho do ISO dentro dele.
    var key: String { sourceURL.standardizedFileURL.path + (entry.map { "#" + $0.path } ?? "") }
    var isoFileName: String { entry?.isoName ?? sourceURL.lastPathComponent }
    var needsExtraction: Bool { entry != nil && (extractedFolder == nil || !FileManager.default.fileExists(atPath: isoURL.path)) }

    var displayName: String {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { return n }
        if let info, !info.name.isEmpty, !Iso2God.isUnknownName(info.name) { return info.name }
        return isISO ? (isoFileName as NSString).deletingPathExtension : isoFileName
    }

    /// Nome oficial do catálogo, se for diferente do nome atual.
    var officialNameSuggestion: String? {
        guard canRename, let title = metadata?.title, !title.isEmpty,
              MetaText.normalized(title) != MetaText.normalized(displayName) else { return nil }
        return title
    }

    var subtitle: String {
        var parts: [String] = []
        if let info { parts.append(String(localized: "Title ID \(info.titleID)")) }
        parts.append(formatBytes(fileSize))
        if let p = package {
            if !p.isGame {
                let game = p.titleName.isEmpty ? nil : p.titleName
                parts.append(game.map { String(localized: "\(p.typeName) de \($0)") } ?? p.typeName)
            }
            parts.append(tempRoot == nil ? p.url.lastPathComponent : String(localized: "\(p.url.lastPathComponent) (de um compactado)"))
        } else if format == .folder {
            parts.append(tempRoot == nil ? (sourceURL.path as NSString).abbreviatingWithTildeInPath : String(localized: "\(sourceURL.lastPathComponent) (de um compactado)"))
        } else if let entry {
            // "Jogo.iso em Jogo.7z" repete o nome; aí basta o compactado
            let same = (entry.isoName as NSString).deletingPathExtension == entry.archive.deletingPathExtension().lastPathComponent
            parts.append(same ? entry.archive.lastPathComponent : String(localized: "\(entry.isoName) em \(entry.archive.lastPathComponent)"))
        } else {
            parts.append(sourceURL.lastPathComponent)
        }
        return parts.joined(separator: " · ")
    }

    var isRunnable: Bool {
        switch status {
        case .ready, .failed, .cancelled: return true
        default: return false
        }
    }

    /// Extraindo, convertendo ou copiando (ou já preparado, esperando a vez).
    var isActive: Bool {
        switch status {
        case .extracting, .converting, .copying: return true
        default: return false
        }
    }

    /// O que está fazendo, para a linha de status quando dois jogos andam ao mesmo tempo.
    var activityText: String {
        switch status {
        case .copying where isWaiting: return String(localized: "Convertido")
        case .converting where isWaiting: return entry != nil ? String(localized: "Extraído") : String(localized: "Esperando")
        case .extracting: return String(localized: "Extraindo")
        case .converting: return String(localized: "Convertendo")
        case .copying: return sendingOverFTP ? String(localized: "Mandando") : String(localized: "Copiando")
        default: return ""
        }
    }

    /// Onde o jogo foi parar: "XBOX/Games/Call of Duty Black Ops" ou "~/Desktop/GOD/41560855".
    var destinationText: String? {
        if let xbox = xboxPath { return String(localized: "Xbox 360: \(xbox)") }
        if let usb = usbFolder {
            // complementos: a pasta do tipo (Content/0000000000000000/<TitleID>/00000002); jogos: a pasta com o nome
            let shown = (isAddon || format == .folder ? usb : usb.deletingLastPathComponent()).path
            return shown.hasPrefix("/Volumes/") ? String(shown.dropFirst("/Volumes/".count)) : shown
        }
        if let out = outputFolder { return (out.path as NSString).abbreviatingWithTildeInPath }
        return nil
    }
}

/// As abas, na ordem em que a pessoa prepara o disco.
enum AppTab: String, CaseIterable, Identifiable {
    // a ordem é a dos atalhos ⌘1…⌘5 (a Biblioteca veio depois: ⌘5)
    case disk, exploit, games, ftp, library
    var id: String { rawValue }
    var title: String {
        switch self {
        case .disk: return String(localized: "Preparar disco")
        case .exploit: return String(localized: "Exploit")
        case .games: return String(localized: "Jogos")
        case .ftp: return "FTP"
        case .library: return String(localized: "Biblioteca")
        }
    }
    var symbol: String {
        switch self {
        case .disk: return "externaldrive.badge.plus"
        case .exploit: return "key.fill"
        case .games: return "gamecontroller.fill"
        case .ftp: return "network"
        case .library: return "books.vertical.fill"
        }
    }
    /// O que a aba faz, embaixo do nome dela no alto do conteúdo.
    var subtitle: String {
        switch self {
        case .disk: return String(localized: "Passo 1: formatar o disco externo em FAT32")
        case .exploit: return String(localized: "Passo 2: copiar o exploit para o disco externo")
        case .games: return String(localized: "Passo 3: converter e mandar os jogos")
        case .ftp: return String(localized: "Com o Xbox 360 ligado, pela rede")
        case .library: return String(localized: "Os jogos que já estão no disco externo")
        }
    }
    /// Número do passo na preparação do disco (o FTP não é um passo: é com o Xbox 360 ligado, pela rede).
    var step: Int? {
        switch self {
        case .disk: return 1
        case .exploit: return 2
        case .games: return 3
        case .ftp, .library: return nil
        }
    }
}

/// O que está rodando agora (uma coisa de cada vez: tudo mexe no mesmo disco).
enum BusyTask: Equatable {
    case games, format, exploit, aurora, clean, ftp
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var tab: AppTab { didSet { UserDefaults.standard.set(tab.rawValue, forKey: K.tab) } }
    @Published var jobs: [Job] = []
    @Published var isRunning = false {
        didSet {
            if !isRunning {
                busy = nil
                // formatar, instalar o exploit, copiar jogos, limpar: o que está no disco pode ter mudado
                if oldValue { libraryDiskChanged() }
            }
        }
    }
    @Published var busy: BusyTask?
    @Published var statusText = ""
    @Published var log = ""
    @Published var volumes: [VolumeInfo] = []
    @Published var iso2godVersion = ""
    /// A pasta protegida (Mesa…) onde o app está, quando o macOS não deixa o app ler o que vem dentro dele.
    @Published var bundleBlockedFolder: String?
    @Published var selectedVolumePath = "" {
        didSet {
            if let v = selectedVolume { UserDefaults.standard.set(v.name, forKey: K.volumeName) }
            if selectedVolumePath != oldValue {
                refreshAurora(); refreshDriveGames(); refreshExploitStatus(); libraryDiskChanged()
                if let disk = disks.first(where: { $0.contains(mountPoint: selectedVolumePath) }) { formatDiskID = disk.id }
            }
        }
    }

    // Preparar disco
    /// Discos físicos externos (com ou sem partição montada).
    @Published var disks: [ExternalDisk] = []
    @Published var formatDiskID = ""
    @Published var loadingDisks = false
    @Published var formatLabel: String { didSet { UserDefaults.standard.set(formatLabel, forKey: K.formatLabel) } }
    @Published var installExploitAfterFormat: Bool { didSet { UserDefaults.standard.set(installExploitAfterFormat, forKey: K.exploitAfter) } }
    @Published var createGamesFolder: Bool { didSet { UserDefaults.standard.set(createGamesFolder, forKey: K.createGames) } }

    // Exploit
    /// O pacote do exploit (carrega em segundo plano). A Biblioteca usa para deixar de fora o que é do exploit:
    /// quando ele chega ou muda, a lista é lida de novo.
    @Published var exploit: ExploitPackage? { didSet { libraryDiskChanged() } }
    @Published var exploitProblem: String?
    /// O exploit no disco selecionado (nil enquanto lê ou sem disco).
    @Published var exploitStatus: ExploitPackage.Status?
    @Published var customExploitPath: String {
        didSet { UserDefaults.standard.set(customExploitPath, forKey: K.exploitPath); if customExploitPath != oldValue { loadExploit() } }
    }
    /// Detalhe da etapa atual (formatação ou exploit): "12 MB de 196 MB · 20 MB/s".
    @Published var taskDetail = ""
    @Published var aurora: AuroraSummary?
    /// Jogos de mais de um disco da lista que já têm disco no disco externo, por Title ID.
    @Published private(set) var driveGames: [String: DriveGame] = [:]

    // Biblioteca: os jogos que já estão no disco externo
    @Published var libraryGames: [RemoteGame] = []
    @Published var libraryScanning = false
    /// O que a leitura está fazendo agora ("Procurando jogos em Games/Halo 3…").
    @Published var libraryProgress = ""
    /// O disco (o caminho dele em /Volumes) da lista que está na tela; nil: ainda não leu nenhum.
    @Published var libraryVolume: String?
    /// Por que a última leitura não deu certo.
    @Published var libraryError: String?
    /// A última leitura parou antes do fim (pastas demais).
    @Published var libraryTruncated = false
    /// Algo mexeu no disco depois da última leitura: lê de novo quando a aba abrir.
    var libraryStale = true
    var libraryCancel = CancelFlag()

    // FTP (o Xbox 360 ligado, pela rede)
    @Published var ftpHost: String { didSet { UserDefaults.standard.set(ftpHost, forKey: K.ftpHost) } }
    @Published var ftpPort: Int { didSet { UserDefaults.standard.set(ftpPort, forKey: K.ftpPort) } }
    @Published var ftpUser: String { didSet { UserDefaults.standard.set(ftpUser, forKey: K.ftpUser) } }
    @Published var ftpPassword: String { didSet { UserDefaults.standard.set(ftpPassword, forKey: K.ftpPassword) } }
    @Published var ftpState: FTPState = .disconnected
    /// A pasta aberta no Xbox 360 e o que tem nela.
    @Published var ftpPath: String { didSet { UserDefaults.standard.set(ftpPath, forKey: K.ftpPath) } }
    @Published var ftpEntries: [FTPEntry] = []
    @Published var ftpSelection = Set<FTPEntry.ID>()
    @Published var ftpLoading = false
    /// Servidores FTP achados na rede (o Xbox 360 primeiro).
    @Published var ftpHosts: [FTPDiscovery.Host] = []
    @Published var ftpSearching = false
    @Published var ftpSearched = false
    var ftpClient: FTPClient?
    /// Muda a cada conexão/desconexão: resposta de uma conexão antiga é ignorada.
    var ftpGeneration = 0
    /// Arquivos (navegar) ou Jogos (a biblioteca com capas).
    @Published var ftpMode: FTPMode = .files
    /// A pasta do Xbox 360 onde procurar os jogos.
    @Published var ftpGamesFolder: String { didSet { UserDefaults.standard.set(ftpGamesFolder, forKey: K.ftpGamesFolder) } }
    @Published var ftpGames: [RemoteGame] = []
    @Published var ftpGamesScanning = false
    /// O que o escaneamento está fazendo agora ("Lendo Halo 3…").
    @Published var ftpGamesProgress = ""
    /// A pasta do último escaneamento que terminou (nil: ainda não escaneou).
    @Published var ftpGamesScanned: String?
    /// Por que o último escaneamento não achou nada (a pasta não abriu, a conexão caiu…).
    @Published var ftpGamesError: String?
    @Published var ftpGamesSelection: RemoteGame.ID?
    /// Para onde a aba Jogos manda: o disco externo ou o Xbox 360 pela rede (FTP).
    @Published var gamesDestination: GamesDestination { didSet { UserDefaults.standard.set(gamesDestination.rawValue, forKey: K.gamesDestination) } }
    /// A fila está mandando jogos pelo FTP.
    @Published var sendingToXbox = false
    var ftpGamesCancel = CancelFlag()

    // Instalar Bad Avatar HDD (aba FTP)
    @Published var showBadAvatar = false
    /// Pasta escolhida pela pessoa ("": a que vem dentro do app).
    @Published var customBadAvatarPath: String {
        didSet { UserDefaults.standard.set(customBadAvatarPath, forKey: K.badAvatarPath); if customBadAvatarPath != oldValue { loadBadAvatar() } }
    }
    @Published var badAvatar: ExploitPackage?
    @Published var badAvatarProblem: String?
    /// Os discos do Xbox 360 (raiz do FTP) e o escolhido.
    @Published var badAvatarDrives: [String] = []
    @Published var badAvatarDrive = FTPPackageInstall.defaultDrive {
        didSet { if badAvatarDrive != oldValue { refreshBadAvatarStatus() } }
    }
    /// O que já está no disco escolhido (nil: ainda não conferiu).
    @Published var badAvatarStatus: ExploitPackage.Status?
    /// Pastas que a instalação cria e que ainda não estão no disco (a Put_Games_Here).
    @Published var badAvatarMissingFolders: [String] = []
    @Published var badAvatarChecking = false
    @Published var badAvatarCheckError: String?
    var badAvatarGeneration = 0

    // Capas e informações no Aurora do Xbox 360, pela rede (aba FTP)
    @Published var showAuroraFTP = false
    /// Os jogos do Aurora aberto no Xbox 360 e o que cada um já tem (nil: ainda não leu).
    @Published var auroraFTPGames: [AuroraFTP.Game]?
    @Published var auroraFTPLoading = false
    /// O que a leitura está fazendo ("Conferindo as imagens (12 de 40)…").
    @Published var auroraFTPProgress = ""
    @Published var auroraFTPError: String?
    /// Jogos que a pessoa desmarcou (Id no Content.db).
    @Published var auroraFTPExcluded = Set<Int64>()
    /// O que colocar nos jogos: capa, fundo, ícone e banner, screenshots, descrição.
    @Published var auroraFTPParts: Set<AuroraFTP.Part> {
        didSet { UserDefaults.standard.set(AuroraFTP.Part.allCases.filter { auroraFTPParts.contains($0) }.map(\.rawValue), forKey: K.auroraFTPParts) }
    }
    var auroraFTPGeneration = 0
    /// Onde guardar a cópia do banco do Aurora antes de mexer (nil: ~/Library/Application Support/iXbox360/Backups).
    var auroraBackupFolder: URL?

    // Configurações (lembradas entre aberturas do app)
    @Published var threads: Int { didSet { UserDefaults.standard.set(threads, forKey: K.threads) } }
    @Published var trim: Bool { didSet { UserDefaults.standard.set(trim, forKey: K.trim) } }
    @Published var customOutputPath: String { didSet { UserDefaults.standard.set(customOutputPath, forKey: K.output) } }
    @Published var copyToUSB: Bool {
        didSet {
            UserDefaults.standard.set(copyToUSB, forKey: K.copy)
            if copyToUSB != oldValue { refreshDriveGames() }
        }
    }
    @Published var gamesFolder: String {
        didSet {
            UserDefaults.standard.set(gamesFolder, forKey: K.games)
            if gamesFolder != oldValue { refreshDriveGames() }
        }
    }
    @Published var cleanJunk: Bool { didSet { UserDefaults.standard.set(cleanJunk, forKey: K.clean) } }
    @Published var ejectWhenDone: Bool { didSet { UserDefaults.standard.set(ejectWhenDone, forKey: K.eject) } }
    @Published var deleteLocalAfterCopy: Bool { didSet { UserDefaults.standard.set(deleteLocalAfterCopy, forKey: K.deleteLocal) } }
    /// O iso2god grava direto na pasta do disco externo, sem passar pelo Mac.
    @Published var convertDirect: Bool { didSet { UserDefaults.standard.set(convertDirect, forKey: K.direct) } }
    /// Deixa no Aurora do disco um script que cadastra a pasta dos jogos no primeiro boot.
    @Published var auroraScanPath: Bool { didSet { UserDefaults.standard.set(auroraScanPath, forKey: K.auroraScanPath) } }
    @Published var fetchMetadata: Bool {
        didSet {
            UserDefaults.standard.set(fetchMetadata, forKey: K.fetchMetadata)
            if fetchMetadata { for job in jobs where job.info != nil && job.metadata == nil { queueMetadata(job) } }
        }
    }

    /// Progresso da fila inteira (nil quando parado) e quanto falta.
    @Published var overallProgress: Double?
    @Published var overallRemaining = ""
    /// Arquivos compactados sendo abertos para achar o ISO.
    @Published var openingArchives = 0
    /// Pastas e arquivos arrastados sendo vasculhados atrás de jogos.
    @Published var scanning = 0

    var iso2god: URL? = Iso2God.locate()
    let maxThreads = max(1, ProcessInfo.processInfo.activeProcessorCount)

    /// Os processos rodando (tar, iso2god). Com a fila em dois passos podem ser dois: o próximo jogo no Mac
    /// e o atual indo direto para o disco externo.
    var runners: [ObjectIdentifier: ProcessRunner] = [:]
    var cancelFlag = CancelFlag()
    /// A fila que está rodando, para a linha de status.
    private var runningQueue: [Job] = []
    private var observers: [NSObjectProtocol] = []
    private var inspectChain: Task<Void, Never>?
    /// Pastas temporárias com o conteúdo de compactados sem ISO.
    private var contentRoots: Set<URL> = []
    /// Só a leitura mais recente da lista de discos vale.
    var diskListGeneration = 0
    private var metadataChain: Task<Void, Never>?
    var metadataFetcher = MetadataFetcher.shared

    private enum K {
        static let threads = "threads", trim = "trim", output = "outputPath", copy = "copyToUSB"
        static let games = "gamesFolder", clean = "cleanJunk", eject = "ejectWhenDone", volumeName = "volumeName"
        static let deleteLocal = "deleteLocalAfterCopy", fetchMetadata = "fetchMetadata", tempFolders = "tempFolders"
        static let direct = "convertDirect", tab = "tab", formatLabel = "formatLabel", exploitAfter = "installExploitAfterFormat"
        static let createGames = "createGamesFolder", exploitPath = "exploitFolder", migrated = "migratedFromISO2GOD"
        static let ftpHost = "ftpHost", ftpPort = "ftpPort", ftpUser = "ftpUser", ftpPassword = "ftpPassword", ftpPath = "ftpPath"
        static let ftpGamesFolder = "ftpGamesFolder", auroraScanPath = "auroraScanPath", gamesDestination = "gamesDestination"
        static let badAvatarPath = "badAvatarFolder", auroraFTPParts = "auroraFTPParts"
    }

    /// O app se chamava ISO2GOD (local.iso2god.gui): traz as configurações de lá na primeira vez.
    private static func migrateOldSettings() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: K.migrated) else { return }
        d.set(true, forKey: K.migrated)
        guard Bundle.main.bundleIdentifier != "local.iso2god.gui",
              let old = d.persistentDomain(forName: "local.iso2god.gui") else { return }
        for (key, value) in old where d.object(forKey: key) == nil && key != K.tempFolders { d.set(value, forKey: key) }
        // pastas temporárias anotadas pelo app antigo também são apagadas
        if let temps = old[K.tempFolders] as? [String] {
            d.set((d.stringArray(forKey: K.tempFolders) ?? []) + temps, forKey: K.tempFolders)
        }
    }

    init() {
        Self.migrateOldSettings()
        let d = UserDefaults.standard
        tab = d.string(forKey: K.tab).flatMap(AppTab.init(rawValue:)) ?? .disk
        formatLabel = d.string(forKey: K.formatLabel) ?? "XBOX360"
        installExploitAfterFormat = d.object(forKey: K.exploitAfter) as? Bool ?? true
        createGamesFolder = d.object(forKey: K.createGames) as? Bool ?? true
        customExploitPath = d.string(forKey: K.exploitPath) ?? ""
        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
        threads = min(d.object(forKey: K.threads) as? Int ?? min(8, cores), cores)
        trim = d.object(forKey: K.trim) as? Bool ?? true
        customOutputPath = d.string(forKey: K.output) ?? ""
        copyToUSB = d.object(forKey: K.copy) as? Bool ?? true
        gamesFolder = d.string(forKey: K.games) ?? "Games"
        cleanJunk = d.object(forKey: K.clean) as? Bool ?? true
        ejectWhenDone = d.object(forKey: K.eject) as? Bool ?? false
        deleteLocalAfterCopy = d.object(forKey: K.deleteLocal) as? Bool ?? false
        convertDirect = d.object(forKey: K.direct) as? Bool ?? false
        fetchMetadata = d.object(forKey: K.fetchMetadata) as? Bool ?? true
        ftpHost = d.string(forKey: K.ftpHost) ?? ""
        ftpPort = d.object(forKey: K.ftpPort) as? Int ?? 21
        ftpUser = d.string(forKey: K.ftpUser) ?? FTPClient.defaultLogins[0].0
        ftpPassword = d.string(forKey: K.ftpPassword) ?? FTPClient.defaultLogins[0].1
        ftpPath = d.string(forKey: K.ftpPath) ?? "/"
        ftpGamesFolder = d.string(forKey: K.ftpGamesFolder) ?? FTPGameScan.defaultFolder
        customBadAvatarPath = d.string(forKey: K.badAvatarPath) ?? ""
        auroraScanPath = d.object(forKey: K.auroraScanPath) as? Bool ?? true
        gamesDestination = d.string(forKey: K.gamesDestination).flatMap(GamesDestination.init(rawValue:)) ?? .disk
        auroraFTPParts = Set((d.stringArray(forKey: K.auroraFTPParts) ?? AuroraFTP.Part.allCases.map(\.rawValue)).compactMap(AuroraFTP.Part.init(rawValue:)))

        refreshVolumes()
        refreshAurora()
        removeLeftoverTempFolders()
        loadExploit()
        refreshDisks()
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshVolumes()
                    self?.refreshDisks()
                    self?.refreshExploitStatus()
                }
            })
        }
        // a pessoa pode ter liberado o acesso nos Ajustes: confere de novo quando o app volta para a frente
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.recheckBundleAccess() }
        })
        bundleBlockedFolder = BundleAccess.blockedFolder()
        if let folder = bundleBlockedFolder { appendLog(String(localized: "ATENÇÃO: o macOS não deixou o app ler a pasta \(folder), onde ele está (iso2god e exploit embutidos)")) }
        Task { await self.loadVersion() }
    }

    // MARK: - Estado derivado

    var selectedVolume: VolumeInfo? { volumes.first { $0.id == selectedVolumePath } }
    var convertsDirectly: Bool { copyToUSB && convertDirect && !sendsToXbox }
    var runnableJobs: [Job] { jobs.filter(\.isRunnable) }

    /// Pacotes e pastas vão para o disco externo (ou para o Xbox 360 pela rede). ISOs vão para ele se a opção estiver marcada.
    var needsDisk: Bool { !sendsToXbox && (copyToUSB || runnableJobs.contains { !$0.isISO }) }
    var hasISOsToConvert: Bool { runnableJobs.contains(where: \.isISO) }

    var canStart: Bool {
        !isRunning && !runnableJobs.isEmpty && !jobs.contains { $0.status == .reading } && openingArchives == 0 && scanning == 0
            && (iso2god != nil || !hasISOsToConvert)
            && (!needsDisk || selectedVolume != nil)
            && (!sendsToXbox || xboxTarget() != nil)
    }

    /// "Converter" quando tem ISO na fila; "Copiar para o disco" quando é só copiar.
    var startTitle: String {
        if sendsToXbox { return hasISOsToConvert ? String(localized: "Converter e mandar") : String(localized: "Mandar para o Xbox 360") }
        return hasISOsToConvert || runnableJobs.isEmpty ? String(localized: "Converter") : String(localized: "Copiar para o disco")
    }

    var startSymbol: String {
        if sendsToXbox { return "arrow.up.circle.fill" }
        return hasISOsToConvert || runnableJobs.isEmpty ? "play.fill" : "externaldrive.fill.badge.plus"
    }

    var footerText: String {
        if isRunning || !statusText.isEmpty { return statusText }
        switch tab {
        case .disk: return diskFooterText
        case .exploit: return exploitFooterText
        case .games: return gamesFooterText
        case .ftp: return ftpFooterText
        case .library: return libraryFooterText
        }
    }

    private var gamesFooterText: String {
        if jobs.isEmpty { return String(localized: "Arraste jogos para começar: ISO, .zip/.7z/.rar, GOD, XBLA, DLC, Title Update ou pasta com default.xex") }
        if scanning > 0 { return String(localized: "Procurando jogos…") }
        if openingArchives > 0 {
            return openingArchives == 1 ? String(localized: "Abrindo 1 arquivo compactado…") : String(localized: "Abrindo \(openingArchives) arquivos compactados…")
        }
        let reading = jobs.filter { $0.status == .reading }.count
        if reading > 0 { return reading == 1 ? String(localized: "Lendo 1 jogo…") : String(localized: "Lendo \(reading) jogos…") }
        let ready = runnableJobs
        if ready.isEmpty { return String(localized: "Nada para fazer") }
        if iso2god == nil && hasISOsToConvert {
            if let folder = bundleBlockedFolder { return String(localized: "O macOS bloqueou o acesso à pasta \(folder): veja o aviso no alto da janela") }
            return String(localized: "iso2god não encontrado: sem ele não dá para converter ISOs")
        }
        if sendsToXbox {
            if !ftpConnected { return String(localized: "Conecte no Xbox 360 na aba FTP para mandar os jogos pela rede") }
            if xboxGamesRoot == "/" { return String(localized: "Escolha a pasta dos jogos no Xbox 360 (por exemplo \(FTPGameScan.defaultFolder))") }
            let n = Self.gameCount(ready)
            let what = ready.allSatisfy(\.isISO) ? gamesText(n) : Self.itemsText(n.games)
            return n.games == 1 ? String(localized: "\(what) pronto para mandar para \(xboxGamesRoot) no Xbox 360")
                                : String(localized: "\(what) prontos para mandar para \(xboxGamesRoot) no Xbox 360")
        }
        if needsDisk && selectedVolume == nil {
            return copyToUSB ? String(localized: "Conecte um disco externo ou desmarque “Mandar os jogos para o disco externo”")
                             : String(localized: "Conecte um disco externo: GOD, XBLA, DLC e pastas vão direto para ele")
        }
        let n = Self.gameCount(ready)
        if ready.allSatisfy(\.isISO) {
            return n.games == 1 ? String(localized: "\(gamesText(n)) pronto para converter") : String(localized: "\(gamesText(n)) prontos para converter")
        }
        return n.games == 1 ? String(localized: "\(Self.itemsText(n.games)) pronto para o disco") : String(localized: "\(Self.itemsText(n.games)) prontos para o disco")
    }

    /// Quantos jogos (os discos de um mesmo jogo contam uma vez) e quantos discos.
    static func gameCount(_ list: [Job]) -> (games: Int, discs: Int) {
        let keys = Set(list.map { job in job.disc.flatMap { $0.isMultiDisc ? $0.titleID : nil } ?? job.id.uuidString })
        return (keys.count, list.count)
    }

    /// "1 jogo", "3 jogos", "1 jogo (2 discos)"
    func gamesText(_ n: (games: Int, discs: Int)) -> String {
        let games = n.games == 1 ? String(localized: "1 jogo") : String(localized: "\(n.games) jogos")
        return n.discs > n.games ? String(localized: "\(games) (\(n.discs) discos)") : games
    }

    /// "1 item", "3 itens"
    static func itemsText(_ n: Int) -> String { n == 1 ? String(localized: "1 item") : String(localized: "\(n) itens") }

    /// "1 e 3", "1, 2 e 3": os números dos discos, nas frases com mais de um disco ("os discos 1 e 3").
    private static func discNumbers(_ numbers: [Int]) -> String {
        guard let last = numbers.last else { return "" }
        let head = numbers.dropLast().map(String.init).joined(separator: ", ")
        return head.isEmpty ? String(last) : String(localized: "\(head) e \(last)")
    }

    // MARK: - Jogos de mais de um disco

    /// Os outros discos do mesmo jogo que estão na lista.
    func siblings(of job: Job) -> [Job] {
        guard let d = job.disc, d.isMultiDisc else { return [] }
        return jobs.filter { $0 !== job && $0.disc?.isMultiDisc == true && $0.disc?.titleID == d.titleID }
    }

    /// Os discos do jogo que não estão na lista nem (indo para o disco externo) já no disco externo.
    func missingDiscs(for job: Job) -> [Int] {
        guard let d = job.disc, d.isMultiDisc else { return [] }
        var have = Set(([job] + siblings(of: job)).compactMap { $0.disc?.number })
        if let there = discsAtDestination(d.titleID) { have.formUnion(there.discs) }
        return XboxDisc.missing(count: d.count, have: have)
    }

    /// Discos do jogo que já estão onde a fila vai pôr: no disco externo ou, mandando pela rede, no Xbox 360
    /// (pelo que a aba FTP achou na mesma pasta dos jogos).
    func discsAtDestination(_ titleID: String) -> (folder: String, discs: [Int])? {
        if sendsToXbox {
            guard ftpConnected, ftpGamesScanned == xboxGamesRoot,
                  let found = ftpGames.first(where: { $0.game.titleID == titleID && $0.game.kind != .extracted }) else { return nil }
            return (found.game.folderName, found.game.discNumbers)
        }
        guard copyToUSB, let game = driveGames[titleID] else { return nil }
        return (game.folderName, game.discs)
    }

    /// Aviso embaixo do nome de um disco: o que falta, ou para qual pasta do disco externo ele vai.
    func discNote(for job: Job) -> (text: String, warning: Bool)? {
        if job.installContent != nil {
            return (String(localized: "Disco de instalação: os dados vão para Content, onde o jogo procura. Não precisa virar GOD"), false)
        }
        guard let d = job.disc, d.isMultiDisc else { return nil }
        let missing = missingDiscs(for: job)
        if !missing.isEmpty {
            // mandando pela rede sem ter olhado o Xbox 360: o disco pode já estar lá
            if sendsToXbox, !(ftpConnected && ftpGamesScanned == xboxGamesRoot) {
                return (missing.count == 1
                        ? String(localized: "Sem o disco \(missing[0]) na fila — se não estiver no Xbox 360, adicione o ISO")
                        : String(localized: "Sem os discos \(Self.discNumbers(missing)) na fila — se não estiver no Xbox 360, adicione o ISO"), true)
            }
            return (missing.count == 1
                    ? String(localized: "Falta o disco \(missing[0]) — adicione o ISO para jogar até o fim")
                    : String(localized: "Faltam os discos \(Self.discNumbers(missing)) — adicione o ISO para jogar até o fim"), true)
        }
        if job.status != .done, let game = discsAtDestination(d.titleID) {
            let there = game.discs.filter { $0 != d.number }
            if !there.isEmpty {
                // "do disco 1" / "dos discos 1 e 3"
                return (there.count == 1
                        ? String(localized: "Vai junto do disco \(there[0]), que já está em “\(game.folder)”")
                        : String(localized: "Vai junto dos discos \(Self.discNumbers(there)), que já estão em “\(game.folder)”"), false)
            }
        }
        return nil
    }

    /// Muda o nome de um disco e dos outros discos do mesmo jogo: todos vão para a mesma pasta.
    func rename(_ job: Job, to name: String) {
        job.name = name
        for other in siblings(of: job) where other.name != name && other.isRunnable { other.name = name }
    }

    /// Depois de ler um disco: pega o nome que os outros discos já têm, evita o mesmo disco duas vezes
    /// e deixa os discos do jogo juntos e em ordem na lista.
    private func discIdentified(_ job: Job) {
        guard let d = job.disc else { return }
        if jobs.contains(where: { $0 !== job && $0.disc?.titleID == d.titleID && $0.disc?.mediaID == d.mediaID }) {
            job.status = .invalid(String(localized: "Esse disco já está na lista"))
            return
        }
        guard d.isMultiDisc else { return }
        if let named = siblings(of: job).first(where: { !$0.name.isEmpty }) { job.name = named.name }
        arrangeDiscs()
        refreshDriveGames()
    }

    private func arrangeDiscs() {
        var arranged: [Job] = []
        for job in jobs where !arranged.contains(where: { $0 === job }) {
            let set = [job] + siblings(of: job)
            arranged += set.count > 1 ? set.sorted { ($0.disc?.number ?? 0) < ($1.disc?.number ?? 0) } : set
        }
        if arranged.map(\.id) != jobs.map(\.id) { jobs = arranged }
    }

    /// Procura no disco externo os jogos de mais de um disco da lista (em segundo plano).
    func refreshDriveGames() {
        let ids = Set(jobs.compactMap(\.disc).filter(\.isMultiDisc).map(\.titleID))
        guard let volume = selectedVolume, !ids.isEmpty else {
            if !driveGames.isEmpty { driveGames = [:] }
            return
        }
        let games = gamesFolderURL(in: volume), id = volume.id, folder = gamesFolder
        Task {
            let found = await Task.detached { () -> [String: DriveGame] in
                var out: [String: DriveGame] = [:]
                for tid in ids {
                    if let g = XboxDisc.gameFolder(containing: tid, in: games) {
                        out[tid] = DriveGame(folder: g.folder, discs: g.discs.map(\.number))
                    }
                }
                return out
            }.value
            if selectedVolumePath == id, gamesFolder == folder, found != driveGames { driveGames = found }
        }
    }

    /// Nome da pasta do jogo no disco externo. Se for um jogo de mais de um disco e outro disco dele já estiver lá,
    /// usa a mesma pasta: o Xbox 360 só troca de disco se todos estiverem juntos em <TitleID>/00007000.
    private func gameFolderName(for job: Job, on volume: VolumeInfo) async -> String {
        let own = Naming.folderName(for: job.displayName)
        guard let d = job.disc, d.isMultiDisc else { return own }
        let games = gamesFolderURL(in: volume)
        let existing = await Task.detached { XboxDisc.gameFolder(containing: d.titleID, in: games) }.value
        guard let existing else { return own }
        let there = existing.discs.map(\.number).filter { $0 != d.number }
        if existing.folder.lastPathComponent != own, !there.isEmpty {
            appendLog("  " + (there.count == 1
                ? String(localized: "Já está em “\(existing.folder.lastPathComponent)” o disco \(there[0]) de \(job.displayName): o \(d.label.lowercased()) vai para a mesma pasta")
                : String(localized: "Já estão em “\(existing.folder.lastPathComponent)” os discos \(Self.discNumbers(there)) de \(job.displayName): o \(d.label.lowercased()) vai para a mesma pasta")))
        }
        return existing.folder.lastPathComponent
    }

    var outputDescription: String {
        if convertsDirectly {
            let place = ([selectedVolume?.name ?? String(localized: "disco externo")] + gamesFolderComponents).joined(separator: "/")
            return String(localized: "Direto no disco: \(place)")
        }
        return customOutputPath.isEmpty ? String(localized: "Pasta “GOD” ao lado de cada ISO")
                                        : (customOutputPath as NSString).abbreviatingWithTildeInPath
    }

    /// Onde o iso2god grava no Mac; ele cria <TitleID>/00007000 dentro. Direto no disco, é <disco>/<Games>/<Nome do jogo>.
    func outputDirectory(for job: Job) -> URL {
        if customOutputPath.isEmpty {
            return job.sourceURL.deletingLastPathComponent().appendingPathComponent("GOD", isDirectory: true)
        }
        return URL(fileURLWithPath: customOutputPath, isDirectory: true)
    }

    // MARK: - Discos externos

    func refreshVolumes() {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsInternalKey,
                                      .volumeAvailableCapacityKey, .volumeTypeNameKey, .volumeIsRootFileSystemKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        volumes = urls.compactMap { url in
            guard url.path.hasPrefix("/Volumes/"), let v = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            if v.volumeIsRootFileSystem == true { return nil }
            let external = (v.volumeIsRemovable ?? false) || (v.volumeIsEjectable ?? false) || !(v.volumeIsInternal ?? true)
            guard external else { return nil }
            return VolumeInfo(url: url, name: v.volumeName ?? url.lastPathComponent,
                              free: Int64(v.volumeAvailableCapacity ?? 0), fsType: v.volumeTypeName ?? "")
        }
        if selectedVolume == nil {
            let saved = UserDefaults.standard.string(forKey: K.volumeName)
            selectedVolumePath = volumes.first { $0.name == saved }?.id ?? volumes.first?.id ?? ""
        }
    }

    // MARK: - Fila

    func pickISOs() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Escolha jogos de Xbox 360")
        panel.message = String(localized: "ISO, .zip/.7z/.rar, pastas GOD, XBLA, DLC, Title Update ou a pasta de um jogo extraído (com default.xex)")
        panel.prompt = String(localized: "Adicionar")
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        // pacotes (XBLA, DLC, TU) não têm extensão: qualquer arquivo pode ser um
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func pickOutputFolder() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Onde salvar os jogos convertidos")
        panel.prompt = String(localized: "Usar esta pasta")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { customOutputPath = url.path }
    }

    /// Escolhe no Finder a pasta do disco externo onde os jogos vão ficar (em vez de digitar).
    func pickGamesFolder() {
        guard let volume = selectedVolume ?? volumes.first else { return }
        let panel = NSOpenPanel()
        panel.title = String(localized: "Pasta dos jogos no disco externo")
        panel.message = String(localized: "Escolha a pasta do disco externo onde os jogos vão ficar")
        panel.prompt = String(localized: "Usar esta pasta")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        // Abre dentro da pasta atual: clicar direto em "Usar esta pasta" mantém a escolha.
        let current = gamesFolderURL(in: volume)
        panel.directoryURL = FileManager.default.fileExists(atPath: current.path) ? current : volume.url
        guard panel.runModal() == .OK, let url = panel.url else { return }

        refreshVolumes()
        let match = volumes.lazy.compactMap { v in Naming.relativePath(of: url, inside: v.url).map { (v, $0) } }.first
        guard let (target, relative) = match else {
            statusText = String(localized: "Essa pasta não está em um disco externo — escolha uma pasta dentro do disco")
            return
        }
        selectedVolumePath = target.id
        gamesFolder = relative
        statusText = ""
    }

    /// <disco>/<Games>, a partir do que está em `gamesFolder`.
    func gamesFolderURL(in volume: VolumeInfo) -> URL {
        gamesFolderComponents.reduce(volume.url) { $0.appendingPathComponent($1, isDirectory: true) }
    }

    var gamesFolderComponents: [String] {
        gamesFolder.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    func add(_ urls: [URL], tempRoot: URL? = nil) {
        guard !urls.isEmpty else { return }
        if tab != .games { tab = .games }
        scanning += 1
        Task {
            let found = await Task.detached { GameScan.scan(urls) }.value
            scanning -= 1
            addFound(found, from: urls, tempRoot: tempRoot)
        }
    }

    /// Põe na lista o que a varredura achou. Devolve quantos itens entraram (compactados contam depois de abertos).
    @discardableResult
    func addFound(_ found: [FoundItem], from urls: [URL], tempRoot: URL? = nil) -> Int {
        var added = 0, archives = 0
        for item in found {
            switch item {
            case .iso(let url):
                guard !jobs.contains(where: { $0.key == url.standardizedFileURL.path }) else { continue }
                let job = Job(isoURL: url)
                job.tempRoot = tempRoot
                jobs.append(job)
                added += 1
                // Um iso2god por vez: soltar uma pasta com 30 ISOs não abre 30 processos.
                chainInspect { await self.inspect(job) }
            case .archive(let url):
                guard !jobs.contains(where: { $0.entry?.archive.standardizedFileURL == url.standardizedFileURL || $0.key == url.standardizedFileURL.path })
                else { continue }
                archives += 1
                openingArchives += 1
                chainInspect {
                    let added = await self.openArchive(url)
                    self.openingArchives -= 1
                    for job in added { await self.peekInfo(job) }
                }
            case .package(let p, let size):
                guard !jobs.contains(where: { $0.key == p.url.standardizedFileURL.path }) else { continue }
                let job = Job(package: p, size: size)
                job.tempRoot = tempRoot
                jobs.append(job)
                added += 1
                if job.disc != nil { discIdentified(job) }
                if job.status == .ready { queueMetadata(job) }
            case .folder(let url, let disc, let size):
                guard !jobs.contains(where: { $0.key == url.standardizedFileURL.path }) else { continue }
                let job = Job(folder: url, disc: disc, size: size)
                job.tempRoot = tempRoot
                jobs.append(job)
                added += 1
                chainInspect { await self.identifyFolder(job) }
            }
        }
        if !isRunning {
            if added > 0 || archives > 0 { statusText = "" }
            else if !found.isEmpty { statusText = String(localized: "Esses itens já estão na lista") }
            else if urls.contains(where: { Archive.splitPart($0) != nil }) { statusText = Archive.splitMessage }
            else if tempRoot == nil { statusText = String(localized: "Nada de Xbox 360 encontrado (ISO, compactado, GOD, XBLA, DLC, Title Update ou pasta com default.xex)") }
        }
        pruneTempRoots()
        return added
    }

    /// Uma leitura por vez (iso2god, tar): não abre dezenas de processos ao mesmo tempo.
    private func chainInspect(_ work: @escaping @MainActor () async -> Void) {
        let previous = inspectChain
        inspectChain = Task {
            await previous?.value
            await work()
        }
    }

    /// Jogo extraído: o nome vem da lista do iso2god pelo Title ID do default.xex; se não estiver lá, o nome da pasta.
    private func identifyFolder(_ job: Job) async {
        let folderName = job.sourceURL.lastPathComponent
        if let disc = job.disc {
            var name: String?
            if let exe = iso2god { name = await Iso2God.name(for: disc, exe: exe) }
            job.info = GameInfo(titleID: disc.titleID, name: name ?? folderName, kind: String(localized: "Jogo extraído"))
            if job.name.isEmpty { job.name = name ?? folderName }
        } else if job.name.isEmpty {
            job.name = folderName
        }
        guard jobs.contains(where: { $0 === job }) else { return }
        job.status = .ready
        if job.disc != nil { discIdentified(job) }
        queueMetadata(job)
    }

    /// Lista o compactado e põe na fila cada ISO de dentro. Só extrai na hora de converter,
    /// para não ocupar o disco com vários ISOs de uma vez; antes lê só o começo do ISO para mostrar nome e capa.
    /// Sem ISO dentro (XBLA, DLC, GOD ou pasta de jogo compactados), extrai tudo numa pasta temporária e procura lá.
    private func openArchive(_ archive: URL) async -> [Job] {
        let name = archive.lastPathComponent
        if Archive.splitPart(archive) != nil {
            statusText = "\(name): \(Archive.splitMessage)"
            appendLog(statusText)
            return []
        }
        let runner = ProcessRunner()
        var lines: [String] = []
        do {
            let stream = try runner.start(executable: Archive.tar, arguments: Archive.listArguments(archive), environment: Archive.environment)
            for await line in stream { lines.append(line) }
        } catch {
            lines.append(error.localizedDescription)
        }
        let files = Archive.fileEntries(fromListing: lines, archive: archive)
        let entries = files.filter { $0.isoName.lowercased().hasSuffix(".iso") }
        guard runner.exitCode == 0 || !files.isEmpty else {
            let msg = Archive.errorMessage(from: lines) ?? String(localized: "não foi possível abrir")
            statusText = "\(name): \(msg)"
            appendLog(String(localized: "ERRO ao abrir \(name): \(lines.suffix(3).joined(separator: " / "))"))
            return []
        }
        guard !entries.isEmpty else {
            if files.isEmpty {
                statusText = String(localized: "\(name) está vazio")
                appendLog(statusText)
            } else {
                await extractContents(of: archive, files: files)
            }
            return []
        }
        var added: [Job] = []
        for entry in entries {
            let job = Job(entry: entry)
            // o mesmo ISO já está na lista (solto, ao lado do compactado, ou de outro compactado)?
            let duplicate = jobs.contains { $0.key == job.key || ($0.isoFileName == entry.isoName && $0.fileSize == entry.size) }
            guard !duplicate else { continue }
            jobs.append(job)
            added.append(job)
        }
        appendLog((entries.count == 1 ? String(localized: "\(name): 1 ISO dentro") : String(localized: "\(name): \(entries.count) ISOs dentro"))
                  + (added.count < entries.count ? String(localized: " (\(entries.count - added.count) já na lista)") : ""))
        if added.isEmpty, !isRunning { statusText = String(localized: "O ISO de \(name) já está na lista") }
        return added
    }

    /// Extrai um compactado sem ISO (XBLA, DLC, Title Update, GOD, pasta com default.xex) numa pasta temporária do Mac
    /// e põe na lista o que achar lá. A pasta é apagada quando os itens saem da lista ou vão para o disco.
    private func extractContents(of archive: URL, files: [ArchiveEntry]) async {
        let name = archive.lastPathComponent
        let fm = FileManager.default
        let total = files.reduce(0) { $0 + $1.size }
        let home = fm.homeDirectoryForCurrentUser
        if let free = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
           free > 0, total > free {
            statusText = String(localized: "\(name): espaço insuficiente no Mac para extrair (precisa de \(formatBytes(total)))")
            appendLog(statusText)
            return
        }
        guard let folder = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: home, create: true) else { return }
        rememberTempFolder(folder)
        contentRoots.insert(folder)
        if !isRunning { statusText = String(localized: "Extraindo \(name) (\(formatBytes(total)))…") }
        appendLog("▶ " + String(localized: "Extraindo \(name) para procurar jogos e pacotes dentro"))
        let runner = ProcessRunner()
        var lines: [String] = []
        if let stream = try? runner.start(executable: Archive.tar, arguments: Archive.extractAllArguments(archive, into: folder),
                                          environment: Archive.environment) {
            for await line in stream { lines.append(line) }
        }
        guard runner.exitCode == 0 else {
            let msg = Archive.errorMessage(from: lines) ?? String(localized: "não foi possível extrair")
            statusText = "\(name): \(msg)"
            appendLog(String(localized: "ERRO ao extrair \(name): \(lines.suffix(3).joined(separator: " / "))"))
            discardTempRoot(folder)
            return
        }
        let found = await Task.detached { GameScan.scan([folder]) }.value.filter {
            if case .archive = $0 { return false } // compactado dentro de compactado: não
            return true
        }
        if !isRunning { statusText = "" }
        let added = addFound(found, from: [], tempRoot: folder)
        if added == 0 {
            if !isRunning { statusText = found.isEmpty ? String(localized: "Nada de Xbox 360 dentro de \(name)") : String(localized: "O que tem em \(name) já está na lista") }
            appendLog(found.isEmpty ? String(localized: "Nada de Xbox 360 dentro de \(name)") : String(localized: "\(name): já na lista"))
            discardTempRoot(folder)
        } else {
            appendLog(String(localized: "\(name): \(Self.itemsText(added)) dentro"))
        }
    }

    /// Apaga as pastas temporárias (de compactados sem ISO) que nenhum item por fazer usa mais:
    /// os itens saíram da lista, já foram para o disco ou não servem.
    func pruneTempRoots() {
        for root in contentRoots {
            let stillNeeded = jobs.contains { job in
                guard job.tempRoot == root else { return false }
                switch job.status {
                case .done, .invalid: return false
                default: return true
                }
            }
            if !stillNeeded { discardTempRoot(root) }
        }
    }

    private func discardTempRoot(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        forgetTempFolder(url)
        contentRoots.remove(url)
    }

    /// Lê Title ID e nome descompactando só o começo do ISO. Se não der, o jogo fica na fila mesmo assim
    /// e as informações são lidas depois de extrair.
    private func peekInfo(_ job: Job) async {
        guard let entry = job.entry, let exe = iso2god else { job.status = .ready; return }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("iso2god-espiar-\(UUID().uuidString).iso")
        let read = await ArchivePeek.peek(entry, into: file) { url in await Iso2God.identify(partialISO: url, exe: exe) }
        guard jobs.contains(where: { $0.id == job.id }), job.status == .reading else { return }
        job.status = .ready
        if let (info, disc) = read {
            job.info = info
            job.disc = disc
            if job.name.isEmpty { job.name = info.name }
            discIdentified(job)
            queueMetadata(job)
        }
    }

    func remove(_ job: Job) {
        guard !isRunning else { return }
        jobs.removeAll { $0.id == job.id }
        statusText = ""
        pruneTempRoots()
    }

    func clearList() {
        guard !isRunning else { return }
        jobs.removeAll()
        statusText = ""
        pruneTempRoots()
    }

    func reveal(_ job: Job) {
        // mandado pela rede: abre a pasta no Xbox 360, na aba FTP
        if let path = job.xboxPath {
            guard ftpConnected else { statusText = String(localized: "Conecte no Xbox 360 na aba FTP para abrir \(path)"); return }
            tab = .ftp
            ftpMode = .files
            ftpOpen(path)
            return
        }
        let target = [job.usbFolder, job.outputFolder].compactMap { $0 }
            .first { FileManager.default.fileExists(atPath: $0.path) }
        if let target { NSWorkspace.shared.activateFileViewerSelecting([target]) }
    }

    /// Lê Title ID e nome com `iso2god --dry-run`.
    private func inspect(_ job: Job) async {
        do {
            let info = try await readInfo(job.isoURL)
            job.info = info
            job.disc = await Self.readDisc(job.isoURL)
            job.installContent = await Self.readInstallContent(job.isoURL)
            if job.name.isEmpty { job.name = info.name }
            job.status = .ready
            discIdentified(job)
            queueMetadata(job)
        } catch {
            job.status = .invalid(error.localizedDescription)
        }
    }

    nonisolated private static func readDisc(_ iso: URL) async -> DiscInfo? {
        await Task.detached { XboxDisc.read(iso: iso) }.value
    }

    private func readInfo(_ iso: URL) async throws -> GameInfo {
        guard let exe = iso2god else { throw AppError(String(localized: "iso2god não encontrado")) }
        let runner = ProcessRunner()
        let stream = try runner.start(executable: exe, arguments: ["--dry-run", iso.path, NSTemporaryDirectory()])
        var lines: [String] = []
        for await line in stream { lines.append(line) }
        if runner.exitCode == 0, let info = Iso2God.parseInfo(lines) { return info }
        // O iso2god para de ler a raiz do disco num arquivo vazio (o disc1.rsn do disco 1 do GTA V) e não acha o
        // default.xex. O app lê o default.xex sozinho, e o nome vem da lista do iso2god pelo Title ID.
        if let disc = await Self.readDisc(iso) {
            let name = await Iso2God.name(for: disc, exe: exe)
            return GameInfo(titleID: disc.titleID, name: name ?? "", kind: "")
        }
        throw AppError(Iso2God.errorMessage(from: lines) ?? String(localized: "Não parece um ISO de Xbox 360"))
    }

    // MARK: - Capa e informações

    /// Um jogo por vez, para não sobrecarregar os servidores (o Wikidata recusa pedidos rápidos demais).
    func queueMetadata(_ job: Job) {
        guard job.info != nil, job.metadataState != .loading else { return }
        job.metadataState = .loading
        let previous = metadataChain
        metadataChain = Task {
            await previous?.value
            await loadMetadata(job)
        }
    }

    private func loadMetadata(_ job: Job) async {
        guard let info = job.info else { job.metadataState = .idle; return }
        let r = await metadataFetcher.lookup(titleID: info.titleID, name: info.name, allowNetwork: fetchMetadata)
        job.metadata = r.metadata
        // complemento (DLC, TU…): a imagem do próprio pacote diz mais que a capa do jogo
        if let cover = r.cover.flatMap({ NSImage(data: $0) }), !(job.isAddon && job.cover != nil) { job.cover = cover }
        if r.metadata != nil || r.cover != nil { job.metadataState = .loaded }
        else { job.metadataState = r.networkFailed ? .offline : (fetchMetadata ? .notFound : .idle) }
    }

    func useOfficialName(_ job: Job) {
        guard let name = job.officialNameSuggestion, job.isRunnable, !isRunning else { return }
        rename(job, to: name)
    }

    /// Procura de novo o iso2god e o exploit embutidos (depois de a pessoa liberar o acesso nos Ajustes).
    func recheckBundleAccess() {
        bundleBlockedFolder = BundleAccess.blockedFolder()
        guard bundleBlockedFolder == nil else { return }
        if iso2god == nil, let exe = Iso2God.locate() {
            iso2god = exe
            appendLog(String(localized: "iso2god encontrado: \(exe.path)"))
            Task { await loadVersion() }
        }
        if exploit == nil, customExploitPath.isEmpty { loadExploit() }
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
            NSWorkspace.shared.open(url)
        }
    }

    private func loadVersion() async {
        guard let exe = iso2god, let stream = try? ProcessRunner().start(executable: exe, arguments: ["--version"]) else { return }
        var lines: [String] = []
        for await line in stream { lines.append(line) }
        iso2godVersion = lines.first?.replacingOccurrences(of: "iso2god", with: "").trimmingCharacters(in: .whitespaces) ?? ""
    }

    // MARK: - Execução

    func start() {
        guard canStart else { return }
        let queue = runnableJobs
        let xbox = sendsToXbox ? xboxTarget() : nil
        let volume = needsDisk ? selectedVolume : nil
        let direct = convertsDirectly ? volume : nil
        for job in queue { job.status = .ready; job.detail = ""; job.remaining = ""; job.xboxPath = nil }
        cancelFlag = CancelFlag()
        isRunning = true
        busy = .games
        sendingToXbox = xbox != nil
        Task {
            await runAll(queue, volume: volume, copyISOs: copyToUSB, direct: direct, xbox: xbox)
            isRunning = false
            sendingToXbox = false
        }
    }

    func cancel() {
        cancelFlag.cancel()
        for runner in runners.values { runner.terminate() }
        statusText = String(localized: "Cancelando…")
    }

    /// `volume`: o disco externo (nil se nada vai para ele). `copyISOs`: os ISOs convertidos vão para o disco.
    /// `direct`: o disco onde converter direto (sem a cópia depois), ou nil para converter no Mac.
    /// `xbox`: manda tudo para o Xbox 360 pela rede, em vez do disco externo.
    private func runAll(_ queue: [Job], volume: VolumeInfo?, copyISOs: Bool, direct: VolumeInfo?, xbox: FTPTarget? = nil) async {
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                             reason: "Preparando jogos de Xbox 360")
        let monitor = Task { [weak self] in
            var clock = ProgressClock()
            while !Task.isCancelled {
                self?.updateOverall(queue, copying: (copyISOs && volume != nil && direct == nil) || xbox != nil, clock: &clock)
                self?.refreshQueueStatus()
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        defer {
            monitor.cancel()
            overallProgress = nil
            overallRemaining = ""
            NSApp.dockTile.badgeLabel = nil
            ProcessInfo.processInfo.endActivity(activity)
        }

        // A fila anda em dois passos ao mesmo tempo: enquanto um jogo vai para o destino (disco externo ou Xbox 360,
        // os lentos), o próximo já é extraído e convertido no Mac. Mais de um jogo por passo não adianta: os que vão
        // para o destino disputariam o mesmo disco (ou a mesma rede), e os do Mac o mesmo SSD e espaço livre.
        var converted: [Job] = [], copied: [Job] = [], failed = 0
        let delivers = direct != nil || xbox != nil || (copyISOs && volume != nil)
        let waiting: JobStatus? = !delivers ? nil : direct != nil ? .converting(0) : .copying(0)
        runningQueue = queue
        var next: Task<Prepared, Never>?
        for (i, job) in queue.enumerated() {
            let prepared: Prepared
            if let next { prepared = await next.value } else { prepared = await prepare(job, direct: direct, after: nil, waiting: nil) }
            let delivering = Task { await self.deliver(job, prepared, volume: volume, copyISOs: copyISOs, direct: direct, xbox: xbox) }
            next = nil
            if i + 1 < queue.count {
                let following = queue[i + 1]
                next = Task { await self.prepare(following, direct: direct, after: (job, delivering), waiting: waiting) }
            }
            switch await delivering.value {
            case .converted: converted.append(job)
            case .copied: copied.append(job)
            case .failed: failed += 1
            case .cancelled: break
            }
        }
        runningQueue = []
        pruneTempRoots()

        let cancelled = cancelFlag.isCancelled
        let n = Self.gameCount(converted), ok = n.games
        // os discos de um mesmo jogo contam uma vez, como na fila
        let onDisk = Self.gameCount((copyISOs && volume != nil ? converted : []) + copied).games
        var summary: String
        // "Concluído: …" ou "Cancelado: …"
        let outcome = { (body: String) -> String in cancelled ? String(localized: "Cancelado: \(body)") : String(localized: "Concluído: \(body)") }
        if copied.isEmpty {
            let games = gamesText(n)
            if let volume, copyISOs, ok > 0 {
                summary = outcome(direct != nil
                    ? (ok == 1 ? String(localized: "\(games) convertido direto em \(volume.name)") : String(localized: "\(games) convertidos direto em \(volume.name)"))
                    : (ok == 1 ? String(localized: "\(games) convertido e copiado para \(volume.name)") : String(localized: "\(games) convertidos e copiados para \(volume.name)")))
            } else {
                summary = outcome(ok == 1 ? String(localized: "\(games) convertido") : String(localized: "\(games) convertidos"))
            }
        } else {
            let place = volume?.name ?? String(localized: "disco externo")
            summary = outcome(String(localized: "\(Self.itemsText(onDisk)) em \(place)"))
            if ok > 0 { summary += ok == 1 ? String(localized: " (\(gamesText(n)) convertido)") : String(localized: " (\(gamesText(n)) convertidos)") }
        }
        if let xbox {
            let sent = Self.gameCount(converted + copied).games
            summary = outcome(sent == 1 ? String(localized: "1 item mandado para \(xbox.root) no Xbox 360")
                                        : String(localized: "\(sent) itens mandados para \(xbox.root) no Xbox 360"))
            if ok > 0 { summary += ok == 1 ? String(localized: " (\(gamesText(n)) convertido)") : String(localized: " (\(gamesText(n)) convertidos)") }
            if sent > 0 {
                appendLog(String(localized: "Aurora: os jogos novos aparecem depois que o Aurora escanear \(xbox.root) de novo (se a pasta não estiver em Settings › Content › Scan Paths, cadastre lá)"))
                ftpGamesSent(to: xbox.root)
            }
        }
        if failed > 0 { summary += String(localized: ", \(failed) com erro") }
        if let volume, onDisk > 0 {
            await syncAuroraScanScript(on: volume)
            if cleanJunk {
                statusText = String(localized: "Limpando arquivos do macOS no disco externo…")
                _ = await cleanVolume(volume)
            }
            if AuroraLibrary.find(onVolume: volume.url) != nil, (converted + copied).contains(where: { !$0.isAddon }) {
                appendLog(String(localized: "Aurora: para o jogo novo ter capa e descrição, conecte o disco no Xbox 360 e abra o Aurora uma vez (ele encontra o jogo). Depois volte aqui e clique em “Preparar no Aurora”."))
            }
            if ejectWhenDone && failed == 0 && !cancelled && ejectVolume(volume) {
                summary += " · " + String(localized: "disco ejetado, pode desconectar")
            }
        }
        refreshAurora()
        refreshDriveGames()
        // Converteu só parte dos discos de um jogo? Avisa qual falta.
        let finished = converted + copied
        for job in finished where job.disc?.isMultiDisc == true {
            let missing = missingDiscs(for: job)
            guard !missing.isEmpty, finished.first(where: { $0.disc?.titleID == job.disc?.titleID }) === job else { continue }
            appendLog(volume != nil
                ? (missing.count == 1
                   ? String(localized: "Atenção: falta o disco \(missing[0]) de \(job.displayName). Quando adicionar, ele vai para a mesma pasta no disco externo")
                   : String(localized: "Atenção: faltam os discos \(Self.discNumbers(missing)) de \(job.displayName). Quando adicionar, ele vai para a mesma pasta no disco externo"))
                : (missing.count == 1
                   ? String(localized: "Atenção: falta o disco \(missing[0]) de \(job.displayName)")
                   : String(localized: "Atenção: faltam os discos \(Self.discNumbers(missing)) de \(job.displayName)")))
        }
        statusText = summary
        appendLog(summary)
        NSSound(named: NSSound.Name("Glass"))?.play()
        NSApp.requestUserAttention(.informationalRequest)
    }

    /// O que o passo do Mac deixou para o passo do destino.
    private enum Prepared {
        /// Pronto: a pasta convertida no Mac (nil quando não há o que converter no Mac: pacote, pasta ou conversão direta no disco).
        case ready(URL?)
        case failed(Error)
        /// Cancelado antes de começar.
        case skipped
    }

    private enum Delivered { case converted, copied, failed, cancelled }

    /// Passo do Mac: extrai o ISO do compactado e converte (convertendo direto no disco, só extrai).
    /// `previous`: o jogo anterior, que pode estar indo para o destino agora. `waiting`: o status de quem já está pronto e espera a vez.
    private func prepare(_ job: Job, direct: VolumeInfo?, after previous: (job: Job, done: Task<Delivered, Never>)?,
                         waiting: JobStatus?) async -> Prepared {
        if cancelFlag.isCancelled { return .skipped }
        guard job.isISO else { return .ready(nil) }
        var folder: URL?
        do {
            if job.needsExtraction { try await extract(job, direct: direct) }
            if await detectInstallDisc(job) {
                // disco de instalação: não tem o que converter; os pacotes vão direto do ISO para o destino
            } else if direct == nil {
                // Os discos de um mesmo jogo são convertidos na mesma pasta <TitleID> do Mac, de onde o anterior
                // ainda pode estar sendo copiado (e apagado): espera ele sair antes de converter.
                // (O disco de instalação não usa essa pasta: os pacotes dele vão para Content.)
                if let previous, previous.job.isISO, previous.job.installContent == nil, previous.job.info?.titleID == job.info?.titleID {
                    job.status = .converting(0)
                    job.detail = String(localized: "Esperando o disco anterior")
                    job.remaining = ""
                    job.isWaiting = true
                    _ = await previous.done.value
                    job.isWaiting = false
                }
                if cancelFlag.isCancelled { throw CancellationError() }
                folder = try await convert(job, direct: nil)
                discardExtracted(job) // o ISO temporário não é mais preciso: libera o espaço antes de copiar
            } else if job.entry == nil {
                return .ready(nil) // ISO solto, direto no disco: não tem nada a fazer no Mac
            }
        } catch {
            return .failed(error)
        }
        if previous != nil, let waiting {
            job.status = waiting
            job.sendingOverFTP = sendingToXbox && direct == nil
            job.detail = String(localized: "Esperando o jogo anterior")
            job.remaining = ""
            job.isWaiting = true
        }
        return .ready(folder)
    }

    /// Passo do destino: copia para o disco externo, manda para o Xbox 360 ou converte direto no disco.
    private func deliver(_ job: Job, _ prepared: Prepared, volume: VolumeInfo?, copyISOs: Bool, direct: VolumeInfo?,
                         xbox: FTPTarget?) async -> Delivered {
        job.isWaiting = false
        defer {
            discardExtracted(job)
            job.isWaiting = false
            job.sendingOverFTP = false
            job.detail = ""
            job.remaining = ""
        }
        do {
            let made: URL?
            switch prepared {
            case .skipped:
                job.status = .cancelled
                return .cancelled
            case .failed(let error): throw error
            case .ready(let folder): made = folder
            }
            if cancelFlag.isCancelled { throw CancellationError() }
            switch job.format {
            case .iso:
                if let content = job.installContent {
                    try await deliverInstallContent(job, content, volume: volume, copyISOs: copyISOs, xbox: xbox)
                    job.status = .done
                    // sem disco externo nem Xbox 360, ficou no Mac, como os ISOs convertidos
                    return xbox != nil || (copyISOs && volume != nil) ? .copied : .converted
                }
                if let direct {
                    let folder = try await convert(job, direct: direct)
                    discardExtracted(job)
                    job.usbFolder = folder // já está no lugar certo do disco: não tem cópia
                    job.outputFolder = nil
                    let game = folder.deletingLastPathComponent()
                    _ = await Task.detached { MacJunk.clean(folder: game, upTo: direct.url) }.value
                } else {
                    var folder: URL
                    if let made { folder = made } else {
                        folder = try await convert(job, direct: nil)
                        discardExtracted(job)
                    }
                    if let xbox {
                        try await send(job, folder: folder, to: xbox)
                        if deleteLocalAfterCopy { deleteLocal(job, folder: folder) }
                    } else if copyISOs, let volume, try await copy(job, folder: folder, to: volume), deleteLocalAfterCopy {
                        deleteLocal(job, folder: folder)
                    }
                }
                job.status = .done
                return .converted
            case .package(let p):
                if let xbox {
                    try await sendPackage(job, p, to: xbox)
                } else {
                    guard let volume else { throw AppError(String(localized: "Sem disco externo")) }
                    try await copyPackage(job, p, to: volume)
                }
            case .folder:
                if let xbox {
                    try await sendFolder(job, to: xbox)
                } else {
                    guard let volume else { throw AppError(String(localized: "Sem disco externo")) }
                    try await copyFolder(job, to: volume)
                }
            }
            job.status = .done
            return .copied
        } catch is CancellationError {
            job.status = .cancelled
            appendLog(String(localized: "Cancelado: \(job.displayName)"))
            return .cancelled
        } catch {
            job.status = .failed(error.localizedDescription)
            appendLog(String(localized: "ERRO em \(job.displayName): \(error.localizedDescription)"))
            return .failed
        }
    }

    /// "2 de 10: Halo 3". Com dois jogos andando (um indo para o destino e o próximo sendo preparado no Mac),
    /// mostra os dois: "Copiando 2 de 10: Halo 3 · Convertendo 3 de 10: Forza".
    private func refreshQueueStatus() {
        guard !runningQueue.isEmpty, !cancelFlag.isCancelled else { return }
        let count = runningQueue.count
        let active = runningQueue.enumerated().filter { $0.element.isActive }
        guard !active.isEmpty else { return }
        func label(_ i: Int, _ job: Job) -> String {
            let name = job.displayName + (job.disc.flatMap { $0.isMultiDisc ? " (\($0.label.lowercased()))" : nil } ?? "")
            return count == 1 ? name : String(localized: "\(i + 1) de \(count): \(name)")
        }
        let text = active.count == 1 ? label(active[0].offset, active[0].element)
            : active.map { $0.element.activityText + " " + label($0.offset, $0.element) }.joined(separator: " · ")
        if statusText != text { statusText = text }
    }

    /// Progresso da fila, ponderado pelo tamanho de cada item. A cópia pesa mais que a conversão (disco externo USB é lento).
    private func updateOverall(_ queue: [Job], copying: Bool, clock: inout ProgressClock) {
        var total = 0.0, done = 0.0
        for job in queue {
            // Etapas: extrair (só compactados), converter, copiar (disco externo é lento: pesa mais). Pacotes e pastas só copiam.
            let e = job.entry != nil ? 0.3 : 0
            let c = !job.isISO ? 0 : copying ? 0.35 : 1.0
            let k = !job.isISO ? 1 : copying ? 0.65 : 0
            let weight = Double(max(job.fileSize, 1)) / (e + c + k)
            total += weight * (e + c + k)
            switch job.status {
            case .extracting(let p): done += weight * e * p
            case .converting(let p): done += weight * (e + c * p)
            case .copying(let p): done += weight * (e + c + k * p)
            case .done, .failed, .cancelled, .invalid: done += weight * (e + c + k)
            case .ready, .reading: break
            }
        }
        let fraction = total > 0 ? min(done / total, 1) : 0
        overallProgress = fraction
        overallRemaining = clock.remaining(at: fraction).map(remainingText) ?? ""
        NSApp.dockTile.badgeLabel = "\(Int(fraction * 100))%"
    }

    // MARK: - Extração

    /// Extrai o ISO do compactado para uma pasta temporária no mesmo disco da saída.
    /// Convertendo direto no disco externo, extrai no Mac (no disco externo USB seria lento).
    private func extract(_ job: Job, direct: VolumeInfo?) async throws {
        guard let entry = job.entry else { return }
        let fm = FileManager.default
        var anchor = direct != nil ? fm.temporaryDirectory : outputDirectory(for: job)
        while !fm.fileExists(atPath: anchor.path), anchor.pathComponents.count > 1 { anchor.deleteLastPathComponent() }

        // O ISO extraído + o jogo convertido (no pior caso, do mesmo tamanho); direto no disco, só o ISO fica no Mac
        let needed = direct != nil ? entry.size : entry.size * 2
        if let free = try? anchor.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
           free > 0, needed > free {
            throw AppError(direct != nil
                ? String(localized: "Espaço insuficiente no Mac para extrair o ISO (precisa de \(formatBytes(needed)), tem \(formatBytes(free)))")
                : String(localized: "Espaço insuficiente para extrair e converter (precisa de \(formatBytes(needed)), tem \(formatBytes(free)))"))
        }

        let folder = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: anchor, create: true)
        job.extractedFolder = folder
        rememberTempFolder(folder)
        let target = folder.appendingPathComponent(entry.path)

        job.status = .extracting(0)
        job.detail = String(localized: "Iniciando…")
        job.remaining = ""
        appendLog("▶ " + String(localized: "Extraindo \(entry.isoName) de \(entry.archive.lastPathComponent)"))

        let runner = ProcessRunner()
        runners[ObjectIdentifier(runner)] = runner
        defer { runners[ObjectIdentifier(runner)] = nil }
        let stream = try runner.start(executable: Archive.tar, arguments: Archive.extractArguments(entry, into: folder),
                                      environment: Archive.environment)
        if cancelFlag.isCancelled { runner.terminate() }

        // O tar não mostra progresso: acompanha o tamanho do arquivo sendo criado.
        let started = Date()
        let watcher = Task { [weak job] in
            var clock = ProgressClock()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                let size = (try? fm.attributesOfItem(atPath: target.path)[.size] as? Int64) ?? 0
                let fraction = entry.size > 0 ? min(Double(size) / Double(entry.size), 1) : 0
                let elapsed = Date().timeIntervalSince(started)
                guard let job, case .extracting = job.status else { continue }
                job.status = .extracting(fraction)
                var detail = String(localized: "\(formatBytes(size)) de \(formatBytes(entry.size))")
                if elapsed > 1 { detail += " · " + String(localized: "\(formatBytes(Int64(Double(size) / elapsed)))/s") }
                job.detail = detail
                if let r = clock.remaining(at: fraction) { job.remaining = remainingText(r) }
            }
        }
        var lines: [String] = []
        for await line in stream { lines.append(line) }
        watcher.cancel()

        if cancelFlag.isCancelled { throw CancellationError() }
        let size = (try? fm.attributesOfItem(atPath: target.path)[.size] as? Int64) ?? -1
        guard runner.exitCode == 0, size == entry.size else {
            if !lines.isEmpty { appendLog("  " + lines.suffix(3).joined(separator: " / ")) }
            let msg = (Archive.splitPart(entry.archive) != nil ? Archive.splitMessage : nil)
                ?? Archive.errorMessage(from: lines)
                ?? (size >= 0 ? String(localized: "O ISO extraído ficou incompleto (\(formatBytes(size)) de \(formatBytes(entry.size)))")
                              : String(localized: "Não foi possível extrair o ISO"))
            throw AppError(msg)
        }
        job.isoURL = target
        appendLog("  " + String(localized: "\(formatBytes(size)) extraídos em \(Int(Date().timeIntervalSince(started)))s"))

        // Não deu para ler só o começo? Lê agora, com o ISO inteiro.
        if job.info == nil {
            job.status = .extracting(1)
            job.detail = String(localized: "Lendo ISO…")
            let info = try await readInfo(target)
            job.info = info
            job.disc = await Self.readDisc(target)
            if job.name.isEmpty { job.name = info.name }
            if let d = job.disc, d.isMultiDisc, let named = siblings(of: job).first(where: { !$0.name.isEmpty }) {
                job.name = named.name
            }
            queueMetadata(job)
        } else if job.disc == nil {
            job.disc = await Self.readDisc(target)
        }
    }

    /// Apaga o ISO extraído (temporário).
    private func discardExtracted(_ job: Job) {
        guard let folder = job.extractedFolder, let entry = job.entry else { return }
        try? FileManager.default.removeItem(at: folder)
        forgetTempFolder(folder)
        job.extractedFolder = nil
        job.isoURL = entry.archive.appendingPathComponent(entry.path)
    }

    /// As pastas temporárias ficam anotadas: se o app fechar no meio de uma extração, são apagadas ao abrir de novo.
    private func rememberTempFolder(_ folder: URL) {
        let d = UserDefaults.standard
        d.set((d.stringArray(forKey: K.tempFolders) ?? []) + [folder.path], forKey: K.tempFolders)
    }

    private func forgetTempFolder(_ folder: URL) {
        let d = UserDefaults.standard
        d.set((d.stringArray(forKey: K.tempFolders) ?? []).filter { $0 != folder.path }, forKey: K.tempFolders)
    }

    private func removeLeftoverTempFolders() {
        let d = UserDefaults.standard
        guard let paths = d.stringArray(forKey: K.tempFolders), !paths.isEmpty else { return }
        d.removeObject(forKey: K.tempFolders)
        Task.detached {
            for p in paths { try? FileManager.default.removeItem(atPath: p) }
        }
    }

    private func convert(_ job: Job, direct: VolumeInfo?) async throws -> URL {
        guard let exe = iso2god else { throw AppError(String(localized: "iso2god não encontrado")) }
        guard let info = job.info else { throw AppError(String(localized: "O ISO ainda não foi lido")) }
        var outDir = outputDirectory(for: job)
        if let direct {
            outDir = gamesFolderURL(in: direct).appendingPathComponent(await gameFolderName(for: job, on: direct), isDirectory: true)
        }
        let titleDir = Iso2God.titleFolder(in: outDir, titleID: info.titleID) ?? outDir.appendingPathComponent(info.titleID)
        let contentDir = titleDir.appendingPathComponent("00007000")
        // Cada disco é um arquivo <MediaID> (+ <MediaID>.data) em 00007000: num jogo de mais de um disco,
        // o que conta é se este disco já estava lá. Os outros discos ficam onde estão.
        let disc = job.disc
        let discFile = disc.map { contentDir.appendingPathComponent($0.mediaID) }
        let existed = FileManager.default.fileExists(atPath: (discFile ?? titleDir).path)
        let multi = disc?.isMultiDisc == true
        var others: [Int] = []
        if let disc, multi {
            others = await Task.detached { XboxDisc.discs(inTitleFolder: titleDir) }.value
                .filter { $0.mediaID != disc.mediaID }.map(\.number)
        }
        // Direto no disco, guarda também <Games> e <Nome do jogo> para poder desfazer tudo que esta conversão criou.
        var chain = [outDir, titleDir, contentDir]
        if let direct {
            var cursor = direct.url
            chain = (gamesFolderComponents + [outDir.lastPathComponent]).map { cursor.appendPathComponent($0, isDirectory: true); return cursor }
                + chain.dropFirst()
            // Conta pelo tamanho do ISO (o jogo convertido não passa disso); se for substituir, não dá para saber.
            if !existed, let free = try? direct.url.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
               Int64(free) < job.fileSize {
                throw AppError(String(localized: "Espaço insuficiente no disco externo para converter direto (precisa de até \(formatBytes(job.fileSize)), tem \(formatBytes(Int64(free)))). Desmarque “Converter direto no disco”: sem o espaço vazio, o jogo pode caber"))
            }
        }
        let partial = PartialOutput.snapshot(chain)

        var args = [job.isoURL.path, outDir.path, "-j", String(threads)]
        if !trim { args.append("--trim=none") }
        let title = job.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty && title != info.name { args += ["--game-title", title] }

        job.status = .converting(0)
        job.detail = String(localized: "Iniciando…")
        appendLog("▶ " + (multi ? String(localized: "Convertendo \(job.isoFileName) (\(disc!.label.lowercased())) → \(outDir.path)")
                                : String(localized: "Convertendo \(job.isoFileName) → \(outDir.path)")))
        if !others.isEmpty {
            appendLog("  " + (others.count == 1 ? String(localized: "Junto com o disco \(others[0]) que já está em \(titleDir.path)")
                                                : String(localized: "Junto com os discos \(Self.discNumbers(others)) que já estão em \(titleDir.path)")))
        }
        if existed && direct != nil {
            appendLog("  " + (multi ? String(localized: "Substituindo o disco que já estava em \(titleDir.path)")
                                    : String(localized: "Substituindo o jogo que já estava em \(titleDir.path)")))
        }

        do {
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
            let runner = ProcessRunner()
            runners[ObjectIdentifier(runner)] = runner
            defer { runners[ObjectIdentifier(runner)] = nil }
            let stream = try runner.start(executable: exe, arguments: args)
            if cancelFlag.isCancelled { runner.terminate() }

            var lines: [String] = []
            var clock = ProgressClock()
            for await line in stream {
                if let p = Iso2God.progress(from: line) { job.status = .converting(p) }
                if let parts = Iso2God.partProgress(line) {
                    let (n, m) = parts
                    job.detail = String(localized: "Parte \(n) de \(m)")
                    job.remaining = clock.remaining(at: Double(n) / Double(m)).map(remainingText) ?? job.remaining
                } else if let d = Iso2God.stageDescription(line) {
                    job.detail = d
                    job.remaining = ""
                }
                if Iso2God.isNoise(line) { continue }
                lines.append(line)
                if let p = Iso2God.partProgress(line), p.0 != p.1 { continue } // não encher o log
                appendLog("  " + line)
            }
            if cancelFlag.isCancelled { throw CancellationError() }
            guard runner.exitCode == 0 else {
                throw AppError(Iso2God.errorMessage(from: lines) ?? String(localized: "iso2god falhou (código \(runner.exitCode))"))
            }
        } catch {
            if partial.rollback() > 0 {
                appendLog("  " + String(localized: "Apagados os arquivos incompletos em \(outDir.path)"))
            } else if existed && direct != nil {
                appendLog("  " + (multi ? String(localized: "Atenção: o disco que já existia em \(titleDir.path) pode ter ficado incompleto")
                                        : String(localized: "Atenção: o jogo que já existia em \(titleDir.path) pode ter ficado incompleto")))
            }
            throw error
        }

        let folder = Iso2God.titleFolder(in: outDir, titleID: info.titleID) ?? titleDir
        guard FileManager.default.fileExists(atPath: folder.path) else {
            throw AppError(String(localized: "A pasta \(info.titleID) não foi criada"))
        }
        job.outputFolder = folder
        return folder
    }

    /// Copia a pasta do jogo para o disco externo. Devolve false se não precisou copiar (já estava lá).
    /// Num jogo de mais de um disco, copia só este disco: o outro pode já estar lá, ou ser copiado depois.
    private func copy(_ job: Job, folder: URL, to volume: VolumeInfo) async throws -> Bool {
        var items = try await Task.detached { try FileCopier.scan(folder) }.value
        if let disc = job.disc { items = FileCopier.only(disc: disc.mediaID, in: items) }
        // a pasta de conteúdo (00007000 nos jogos de Xbox 360, 00005000 nos de Xbox original)
        let content = items.first { $0.isDir && !$0.rel.contains("/") }?.rel ?? "00007000"
        // <disco>/<Games>/<Nome do jogo>/<TitleID>
        let components = gamesFolderComponents + [await gameFolderName(for: job, on: volume), folder.lastPathComponent]
        let what = job.disc?.isMultiDisc == true ? job.disc!.label.lowercased() : nil
        return try await copyItems(job, items: items, from: folder, to: volume, components: components, inner: content, what: what) != nil
    }

    /// Pacote pronto: jogo (GOD, XBLA, demo…) em <Games>/<Nome>/<TitleID>/<tipo>/<arquivo>, onde o Aurora procura jogos;
    /// complemento (DLC, Title Update, tema…) em Content/<perfil>/<TitleID>/<tipo>/<arquivo>, onde o jogo procura.
    private func copyPackage(_ job: Job, _ p: XboxPackage, to volume: VolumeInfo) async throws {
        let file = p.fileNameOnDrive
        var items = [FileCopier.Item(rel: p.typeFolder + "/" + file, isDir: false, size: GameScan.fileSize(p.url), src: p.url)]
        if let data = p.dataFolder {
            let inside = try await Task.detached { try FileCopier.scan(data) }.value
            let base = p.typeFolder + "/" + file + ".data"
            items.append(FileCopier.Item(rel: base, isDir: true, size: 0))
            items += inside.map { FileCopier.Item(rel: base + "/" + $0.rel, isDir: $0.isDir, size: $0.size,
                                                  src: $0.isDir ? nil : data.appendingPathComponent($0.rel)) }
        }
        items.insert(FileCopier.Item(rel: p.typeFolder, isDir: true, size: 0), at: 0)
        let components = p.isGame ? gamesFolderComponents + [await gameFolderName(for: job, on: volume), p.titleID]
                                  : ["Content", p.profileFolder, p.titleID]
        let what = job.disc?.isMultiDisc == true ? job.disc!.label.lowercased() : nil
        guard let dest = try await copyItems(job, items: items, from: p.url.deletingLastPathComponent(), to: volume,
                                             components: components, inner: p.typeFolder, what: what) else { return }
        job.usbFolder = p.isGame ? dest : dest.appendingPathComponent(p.typeFolder, isDirectory: true)
    }

    /// Jogo extraído: a pasta inteira vai para <Games>/<Nome>.
    private func copyFolder(_ job: Job, to volume: VolumeInfo) async throws {
        let folder = job.sourceURL
        let items = try await Task.detached { try FileCopier.scan(folder) }.value
        let name = await extractedGameFolderName(for: job, on: volume)
        guard let dest = try await copyItems(job, items: items, from: folder, to: volume,
                                             components: gamesFolderComponents + [name], inner: nil, what: nil) else { return }
        job.usbFolder = dest
    }

    /// Nome da pasta de um jogo extraído. Se já existir uma pasta com esse nome com outro jogo dentro, põe o Title ID junto.
    private func extractedGameFolderName(for job: Job, on volume: VolumeInfo) async -> String {
        let own = Naming.folderName(for: job.displayName)
        let candidate = gamesFolderURL(in: volume).appendingPathComponent(own, isDirectory: true)
        let tid = job.disc?.titleID
        let clash = await Task.detached { () -> Bool in
            let fm = FileManager.default
            guard let names = try? fm.contentsOfDirectory(atPath: candidate.path), names.contains(where: { !MacJunk.isJunkName($0) }) else { return false }
            guard let xex = names.first(where: { $0.lowercased() == "default.xex" }) else { return true }
            return XboxDisc.read(xex: candidate.appendingPathComponent(xex))?.titleID != tid
        }.value
        guard clash else { return own }
        let alt = Naming.folderName(for: own + " " + (tid ?? "2"))
        appendLog("  " + String(localized: "Já existe outro jogo em “\(own)”: este vai para “\(alt)”"))
        return alt
    }

    /// Copia `items` (caminhos relativos a `base`, ou com `src` próprio) para <disco>/<components…>, conferindo
    /// o tamanho de cada arquivo. `inner`: a subpasta que recebe os arquivos, para desfazer só o que foi criado agora.
    /// Devolve a pasta de destino, ou nil se os arquivos já estavam lá (é a própria origem).
    /// `what`: o disco ("disco 2 de 3"), num jogo de mais de um disco.
    func copyItems(_ job: Job, items: [FileCopier.Item], from base: URL, to volume: VolumeInfo,
                           components: [String], inner: String?, what: String?) async throws -> URL? {
        var chain: [URL] = []
        var cursor = volume.url
        for c in components + (inner.map { [$0] } ?? []) { cursor.appendPathComponent(c, isDirectory: true); chain.append(cursor) }
        let dest = chain[components.count - 1]

        // os arquivos já estão nesse lugar do disco (a pessoa arrastou a pasta do próprio disco)
        let files = items.filter { !$0.isDir }
        if !files.isEmpty, files.allSatisfy({ ($0.src ?? base.appendingPathComponent($0.rel)).standardizedFileURL.path
                                                == dest.appendingPathComponent($0.rel).standardizedFileURL.path }) {
            job.usbFolder = dest
            appendLog("  " + String(localized: "\(job.displayName) já está em \(dest.path)"))
            return nil
        }

        job.status = .copying(0)
        job.detail = String(localized: "Preparando…")
        job.remaining = ""
        appendLog("▶ " + (what.map { String(localized: "Copiando o \($0) para \(dest.path)") } ?? String(localized: "Copiando para \(dest.path)")))

        let total = FileCopier.totalSize(items)
        // o que já está lá com o mesmo nome vai ser regravado: só o resto precisa de espaço livre
        let needed = total - (await Task.detached { FileCopier.existingSize(items, at: dest) }.value)
        if let free = try? volume.url.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
           needed > Int64(free) {
            throw AppError(String(localized: "Espaço insuficiente no disco externo (precisa de \(formatBytes(needed)), tem \(formatBytes(Int64(free))))"))
        }
        if let big = files.first(where: { $0.size >= 4 << 30 }), volume.isFAT32 {
            throw AppError(String(localized: "\((big.rel as NSString).lastPathComponent) tem mais de 4 GB: não cabe num disco FAT32"))
        }

        let partial = PartialOutput.snapshot(chain)
        let counter = ByteCounter()
        let flag = cancelFlag
        let started = Date()
        var clock = ProgressClock()
        let task = Task.detached(priority: .userInitiated) {
            defer { counter.finish() }
            try FileCopier.copy(items: items, from: base, to: dest, counter: counter, cancel: flag)
        }
        while !counter.isFinished {
            try? await Task.sleep(nanoseconds: 250_000_000)
            let done = counter.bytes
            let fraction = total > 0 ? Double(done) / Double(total) : 1
            let elapsed = Date().timeIntervalSince(started)
            job.status = .copying(fraction)
            var detail = String(localized: "\(formatBytes(done)) de \(formatBytes(total))")
            if elapsed > 1 { detail += " · " + String(localized: "\(formatBytes(Int64(Double(done) / elapsed)))/s") }
            job.detail = detail
            if let r = clock.remaining(at: fraction) { job.remaining = remainingText(r) }
        }
        do {
            try await task.value
            job.detail = String(localized: "Conferindo…")
            job.remaining = ""
            if let bad = await Task.detached(operation: { FileCopier.firstMismatch(items, at: dest) }).value {
                throw AppError(String(localized: "A cópia de \(bad) ficou incompleta no disco externo"))
            }
        } catch {
            if partial.rollback() > 0 {
                appendLog("  " + String(localized: "Apagada a cópia incompleta em \(dest.path)"))
            } else if partial.createdRoot == nil {
                appendLog("  " + (what.map { String(localized: "Atenção: o \($0) em \(dest.path) pode ter ficado incompleto") }
                                  ?? String(localized: "Atenção: o que já existia em \(dest.path) pode ter ficado incompleto")))
            }
            throw error
        }
        job.usbFolder = dest
        appendLog("  " + String(localized: "\(formatBytes(total)) copiados e conferidos em \(Int(Date().timeIntervalSince(started)))s"))
        return dest
    }

    /// Depois de copiado e conferido no disco externo, apaga a pasta do jogo no Mac (e a pasta GOD padrão, se ficar vazia).
    /// Num jogo de mais de um disco, apaga só este disco: outro disco convertido na mesma pasta e ainda não copiado fica.
    private func deleteLocal(_ job: Job, folder: URL) {
        let fm = FileManager.default
        do {
            if let disc = job.disc, disc.isMultiDisc {
                let content = folder.appendingPathComponent("00007000")
                for name in [disc.mediaID, disc.mediaID + ".data"] where fm.fileExists(atPath: content.appendingPathComponent(name).path) {
                    try fm.removeItem(at: content.appendingPathComponent(name))
                }
                appendLog("  " + String(localized: "Apagado do Mac: \(disc.label.lowercased()) em \(folder.path)"))
                job.outputFolder = nil
                if isEffectivelyEmpty(content) { try? fm.removeItem(at: content) }
                guard isEffectivelyEmpty(folder) else { return }
                try fm.removeItem(at: folder)
            } else {
                try fm.removeItem(at: folder)
                appendLog("  " + String(localized: "Apagado do Mac: \(folder.path)"))
            }
            job.outputFolder = nil
            let parent = folder.deletingLastPathComponent()
            if customOutputPath.isEmpty, parent.lastPathComponent == "GOD", isEffectivelyEmpty(parent) {
                try? fm.removeItem(at: parent)
            }
        } catch {
            appendLog("  " + String(localized: "Não foi possível apagar \(folder.path): \(error.localizedDescription)"))
        }
    }

    // MARK: - Aurora

    /// Lê (numa cópia) o banco do Aurora do disco selecionado, para mostrar quantos jogos faltam.
    func refreshAurora() {
        guard let volume = selectedVolume else { aurora = nil; return }
        let id = volume.id, url = volume.url
        Task {
            let summary = await Task.detached { () -> AuroraSummary? in
                guard let lib = AuroraLibrary.find(onVolume: url) else { return nil }
                do {
                    let games = try lib.items().filter(\.isGame)
                    let incomplete = games.filter { !lib.hasAsset(.cover, for: $0) || $0.text(.description).isEmpty }.count
                    return AuroraSummary(volumeID: id, games: games.count, incomplete: incomplete)
                } catch {
                    return AuroraSummary(volumeID: id, problem: error.localizedDescription)
                }
            }.value
            if selectedVolumePath == id { aurora = summary }
        }
    }

    /// Coloca capa, fundo, ícone, banner, screenshots e descrição em todos os jogos do Aurora que ainda não têm.
    func prepareAurora() {
        guard !isRunning, let volume = selectedVolume else { return }
        guard let lib = AuroraLibrary.find(onVolume: volume.url) else {
            statusText = String(localized: "Aurora não encontrado em \(volume.name)")
            return
        }
        cancelFlag = CancelFlag()
        isRunning = true
        busy = .aurora
        statusText = String(localized: "Aurora: lendo a lista de jogos…")
        Task {
            await runAurora(lib, volume: volume)
            overallProgress = nil
            NSApp.dockTile.badgeLabel = nil
            isRunning = false
            refreshAurora()
        }
    }

    private struct AuroraPlan: Sendable {
        let item: AuroraLibrary.Item
        let missing: Set<AuroraLibrary.AssetKind>
        let needsText: Bool
    }

    private func runAurora(_ lib: AuroraLibrary, volume: VolumeInfo) async {
        appendLog("▶ " + String(localized: "Preparando o Aurora em \(lib.root.path)"))
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated], reason: "Preparando os jogos no Aurora")
        defer { ProcessInfo.processInfo.endActivity(activity) }

        let items: [AuroraLibrary.Item]
        do {
            items = try await Task.detached { try lib.items() }.value
        } catch {
            statusText = String(localized: "Aurora: \(error.localizedDescription)")
            appendLog(String(localized: "ERRO: \(error.localizedDescription)"))
            return
        }
        let games = items.filter(\.isGame)
        let plans = await Task.detached { () -> [AuroraPlan] in
            games.compactMap { item in
                let missing = Set(AuroraLibrary.AssetKind.allCases.filter { !lib.hasAsset($0, for: item) })
                let needsText = AuroraLibrary.Field.allCases.contains { item.text($0).isEmpty }
                return missing.isEmpty && !needsText ? nil : AuroraPlan(item: item, missing: missing, needsText: needsText)
            }
        }.value
        guard !plans.isEmpty else {
            statusText = games.isEmpty
                ? String(localized: "Aurora: nenhum jogo na lista ainda — conecte o disco no Xbox 360 e abra o Aurora uma vez")
                : games.count == 1 ? String(localized: "Aurora: o jogo já tem tudo") : String(localized: "Aurora: os \(games.count) jogos já têm tudo")
            appendLog(statusText)
            return
        }

        let dateStyle = AuroraDate.style(from: items.map { $0.text(.releaseDate) })
        if dateStyle == nil { appendLog("  " + String(localized: "(nenhum jogo do banco tem data de lançamento para copiar o formato; a data fica em branco)")) }
        var updates: [AuroraLibrary.Update] = []
        var ready = 0, nothing = 0, offline = false

        for (i, plan) in plans.enumerated() {
            if cancelFlag.isCancelled { break }
            let item = plan.item
            statusText = String(localized: "Aurora: jogo \(i + 1) de \(plans.count) — \(item.name)")
            overallProgress = Double(i) / Double(plans.count)
            NSApp.dockTile.badgeLabel = "\(Int(Double(i) / Double(plans.count) * 100))%"
            var done: [String] = []

            if plan.needsText {
                let r = await metadataFetcher.lookup(titleID: item.titleID, name: item.name, allowNetwork: true)
                if r.networkFailed { offline = true; break }
                if let m = r.metadata {
                    let new = AuroraLibrary.updates(for: item, from: m, dateStyle: dateStyle)
                    updates += new
                    if let label = AuroraLibrary.updatesLabel(new) { done.append(label) }
                }
            }

            if !plan.missing.isEmpty {
                do {
                    let art = try await metadataFetcher.auroraArt(
                        titleID: item.titleID, cover: plan.missing.contains(.cover), background: plan.missing.contains(.background),
                        iconBanner: plan.missing.contains(.iconBanner), screenshots: plan.missing.contains(.screenshots) ? AuroraArt.maxScreenshots : 0)
                    if cancelFlag.isCancelled { break }
                    done += try await Task.detached { try lib.write(art, for: item, missing: plan.missing) }.value
                } catch let e as URLError where Self.isOffline(e) {
                    offline = true
                    break
                } catch {
                    appendLog("  \(item.name): \(error.localizedDescription)")
                }
            }
            // "sem nada na internet" só quando faltava o principal (capa ou descrição) e nada veio
            let lackedMain = plan.missing.contains(.cover) || item.text(.description).isEmpty
            if !done.isEmpty { ready += 1 } else if lackedMain { nothing += 1 }
            appendLog("  \(item.name) [\(item.titleID)]: " + (!done.isEmpty ? done.joined(separator: ", ")
                                                              : lackedMain ? String(localized: "nada encontrado na internet") : String(localized: "nada novo")))
        }

        var problem: String?
        if !updates.isEmpty {
            do {
                let backup = try lib.backupDatabase(volumeName: volume.name)
                appendLog("  " + String(localized: "Cópia de segurança do banco do Aurora: \(backup.path)"))
                let n = try await Task.detached { try AuroraLibrary.apply(updates, database: lib.database) }.value
                appendLog("  " + (n == 1 ? String(localized: "1 informação gravada no Content.db") : String(localized: "\(n) informações gravadas no Content.db")))
            } catch {
                problem = String(localized: "não foi possível gravar as descrições (\(error.localizedDescription))")
                appendLog(String(localized: "ERRO: \(problem!)"))
            }
        }
        if cleanJunk { _ = await cleanVolume(volume) }

        var summary = cancelFlag.isCancelled ? String(localized: "Aurora: cancelado")
            : ready == 0 && nothing == 0 ? String(localized: "Aurora: nada novo para colocar")
            : ready == 1 ? String(localized: "Aurora: 1 jogo preparado") : String(localized: "Aurora: \(ready) jogos preparados")
        if nothing > 0 { summary += String(localized: ", \(nothing) sem nada na internet") }
        if offline { summary += " · " + String(localized: "sem internet, tente de novo") }
        if let problem { summary += " · \(problem)" }
        statusText = summary
        appendLog(summary)
        NSSound(named: NSSound.Name("Glass"))?.play()
    }

    nonisolated static func isOffline(_ e: URLError) -> Bool {
        [.notConnectedToInternet, .timedOut, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost,
         .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed].contains(e.code)
    }

    // MARK: - Ferramentas do disco externo

    func cleanSelectedVolumeNow() {
        guard let volume = selectedVolume, !isRunning else { return }
        isRunning = true
        busy = .clean
        statusText = String(localized: "Limpando \(volume.name)…")
        Task {
            let r = await cleanVolume(volume)
            statusText = r.removed == 0 ? String(localized: "\(volume.name) já estava limpo")
                : r.removed == 1 ? String(localized: "1 arquivo do macOS removido de \(volume.name)")
                : String(localized: "\(r.removed) arquivos do macOS removidos de \(volume.name)")
            isRunning = false
        }
    }

    func ejectSelectedVolumeNow() {
        guard let volume = selectedVolume, !isRunning else { return }
        if ejectVolume(volume) { statusText = String(localized: "\(volume.name) ejetado — pode desconectar o disco") }
    }

    func cleanVolume(_ volume: VolumeInfo) async -> MacJunk.Result {
        let url = volume.url
        let r = await Task.detached { MacJunk.clean(volume: url) }.value
        var msg = String(localized: "Limpeza: \(r.removed) arquivo(s) ._ / .DS_Store removido(s) de \(volume.name)")
        if r.failed > 0 { msg += String(localized: " (\(r.failed) não puderam ser removidos)") }
        appendLog(msg)
        return r
    }

    func ejectVolume(_ volume: VolumeInfo) -> Bool {
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: volume.url)
            appendLog(String(localized: "Disco \(volume.name) ejetado"))
            return true
        } catch {
            appendLog(String(localized: "Não foi possível ejetar \(volume.name): \(error.localizedDescription)"))
            statusText = String(localized: "Não foi possível ejetar \(volume.name) — feche o que estiver usando o disco")
            return false
        }
    }

    func appendLog(_ line: String) {
        // o log começa com a versão: quem copia o log para pedir ajuda já manda junto
        if log.isEmpty, AppVersion.short != nil { log = "iXbox360 \(AppVersion.full)" }
        log += (log.isEmpty ? "" : "\n") + line
        if log.utf8.count > 200_000 { log = String(log.suffix(150_000)) }
    }
}
