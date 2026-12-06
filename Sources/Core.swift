// Lógica sem interface: rodar o iso2god, copiar para o disco externo e limpar o lixo do macOS.
// Este arquivo só depende do Foundation, para poder ser testado fora do app.

import Foundation

struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

// MARK: - Tempo restante

/// Estima quanto falta a partir do progresso (0 a 1). O relógio começa no primeiro progresso visto.
struct ProgressClock {
    private var start: Date?
    private var startFraction = 0.0

    mutating func reset() { start = nil; startFraction = 0 }

    mutating func remaining(at fraction: Double, now: Date = Date()) -> TimeInterval? {
        guard fraction > 0, fraction < 1 else { return nil }
        guard let start else { self.start = now; startFraction = fraction; return nil }
        let elapsed = now.timeIntervalSince(start)
        let advanced = fraction - startFraction
        guard elapsed >= 3, advanced > 0.005 else { return nil }
        return elapsed / advanced * (1 - fraction)
    }
}

/// "falta menos de 1 min", "faltam ~4 min", "faltam ~1 h 05 min"
func remainingText(_ seconds: TimeInterval) -> String {
    if seconds < 60 { return String(localized: "falta menos de 1 min") }
    let mins = Int((seconds / 60).rounded())
    if mins < 60 { return mins == 1 ? String(localized: "falta ~1 min") : String(localized: "faltam ~\(mins) min") }
    return String(localized: "faltam ~\(mins / 60) h \(String(format: "%02d", mins % 60)) min")
}

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func cancel() { lock.lock(); value = true; lock.unlock() }
}

final class ByteCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var _bytes: Int64 = 0
    private var _finished = false
    var bytes: Int64 { lock.lock(); defer { lock.unlock() }; return _bytes }
    var isFinished: Bool { lock.lock(); defer { lock.unlock() }; return _finished }
    func add(_ n: Int64) { lock.lock(); _bytes += n; lock.unlock() }
    func finish() { lock.lock(); _finished = true; lock.unlock() }
}

struct GameInfo: Equatable {
    var titleID: String
    var name: String
    var kind: String
}

// MARK: - iso2god

enum Iso2God {
    /// Onde o app procura o iso2god: dentro dele (Contents/Helpers), ao lado dele, ou no Homebrew.
    static func locate() -> URL? {
        let bundle = Bundle.main.bundleURL
        let embutido = bundle.appendingPathComponent("Contents/Helpers/iso2god")
        let candidates: [URL] = [
            embutido,
            bundle.deletingLastPathComponent().appendingPathComponent("iso2god"),
            URL(fileURLWithPath: "/opt/homebrew/bin/iso2god"),
            URL(fileURLWithPath: "/usr/local/bin/iso2god"),
        ]
        // O app baixado do GitHub vem com a marca de quarentena em todos os arquivos, e o macOS segura o iso2god
        // antes de ele começar a rodar. Se o app está aberto, a pessoa já liberou o app: o iso2god que vem dentro
        // dele vale o mesmo. Só o de dentro do app; os outros são de quem os instalou.
        removexattr(embutido.path, "com.apple.quarantine", 0)
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Lê a saída do `--dry-run` (Title ID, Name, Type).
    static func parseInfo(_ lines: [String]) -> GameInfo? {
        var id: String?, name: String?, kind: String?
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let v = value(of: line, prefix: "Title ID:") { id = v }
            else if let v = value(of: line, prefix: "Name:") { name = v }
            else if let v = value(of: line, prefix: "Type:") { kind = v }
        }
        guard let id, !id.isEmpty else { return nil }
        return GameInfo(titleID: id, name: name ?? "", kind: kind ?? "")
    }

    private static func value(of line: String, prefix: String) -> String? {
        guard line.hasPrefix(prefix) else { return nil }
        return String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
    }

    /// "writing part files: 28/44" → (28, 44)
    static func partProgress(_ line: String) -> (Int, Int)? {
        guard let r = line.range(of: "writing part files:") else { return nil }
        let parts = line[r.upperBound...].split(separator: "/")
        guard parts.count == 2,
              let n = Int(parts[0].trimmingCharacters(in: .whitespaces)),
              let m = Int(parts[1].trimmingCharacters(in: .whitespaces)), m > 0 else { return nil }
        return (n, m)
    }

    /// Converte uma linha de saída em progresso de 0 a 1.
    static func progress(from line: String) -> Double? {
        if line.contains("extracting ISO metadata") { return 0.01 }
        if let p = partProgress(line) { return 0.02 + 0.88 * Double(p.0) / Double(p.1) }
        if line.contains("calculating MHT") { return 0.92 }
        if line.contains("writing con header") { return 0.97 }
        if line.trimmingCharacters(in: .whitespaces) == "done" { return 1 }
        return nil
    }

    static func stageDescription(_ line: String) -> String? {
        if line.contains("extracting ISO metadata") { return String(localized: "Lendo o ISO…") }
        if let p = partProgress(line) { return String(localized: "Parte \(p.0) de \(p.1)") }
        if line.contains("calculating MHT") { return String(localized: "Calculando hashes…") }
        if line.contains("writing con header") { return String(localized: "Gravando cabeçalho…") }
        return nil
    }

    /// Avisos que o iso2god sempre imprime e não interessam.
    static func isNoise(_ line: String) -> Bool {
        line.hasPrefix("The default number of threads") || line.hasPrefix("If you don't use Windows")
    }

    static func errorMessage(from lines: [String]) -> String? {
        guard let last = lines.last(where: { !isNoise($0) && !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return nil }
        var msg = last.trimmingCharacters(in: .whitespaces)
        if msg.hasPrefix("Error: ") { msg.removeFirst("Error: ".count) }
        return friendly(msg)
    }

    /// Traduz os erros mais comuns do iso2god.
    static func friendly(_ msg: String) -> String {
        let m = msg.lowercased()
        if m.contains("no space left") { return String(localized: "Sem espaço no disco de destino") }
        if m.contains("invalid iso format") { return String(localized: "Não é um ISO de Xbox 360") }
        if m.contains("permission denied") || m.contains("operation not permitted") {
            return String(localized: "Sem permissão para ler o ISO ou gravar no destino")
        }
        if m.contains("no such file") { return String(localized: "Arquivo não encontrado") }
        if m.contains("no executable found") { return String(localized: "O iso2god não achou o executável do jogo (default.xex) neste disco") }
        return msg
    }

    /// `iso2god --dry-run`: Title ID, nome e tipo (nil se falhar) e as linhas que ele imprimiu.
    static func dryRun(_ exe: URL, iso: URL) async -> (info: GameInfo?, lines: [String]) {
        let runner = ProcessRunner()
        guard let stream = try? runner.start(executable: exe, arguments: ["--dry-run", iso.path, NSTemporaryDirectory()]) else {
            return (nil, [])
        }
        var lines: [String] = []
        for await line in stream { lines.append(line) }
        return (runner.exitCode == 0 ? parseInfo(lines) : nil, lines)
    }

    /// Identifica o jogo pelo começo de um ISO (o que o app descompacta de um .7z/.zip/.rar para não extrair tudo).
    /// O iso2god lê a árvore de pastas inteira, e alguns discos (o 3 do L.A. Noire) têm pastas perto do fim:
    /// com só o começo, ele falha. O default.xex costuma estar no começo, então o Title ID e o disco saem dele,
    /// e o nome vem do iso2god com um ISO mínimo de mesmo Title ID (o nome vem da lista dele, pelo Title ID).
    static func identify(partialISO url: URL, exe: URL) async -> (GameInfo, DiscInfo?)? {
        if let info = await dryRun(exe, iso: url).info { return (info, XboxDisc.read(iso: url)) }
        guard let disc = XboxDisc.read(iso: url), let stub = XboxDisc.stubISO(for: disc) else { return nil }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("iso2god-nome-\(UUID().uuidString).iso")
        guard (try? stub.write(to: file)) != nil else { return nil }
        defer { try? FileManager.default.removeItem(at: file) }
        guard let info = await dryRun(exe, iso: file).info, info.titleID.caseInsensitiveCompare(disc.titleID) == .orderedSame else {
            return nil
        }
        return (info, disc)
    }

    /// O iso2god diz "(unknown)" quando o Title ID não está na lista dele.
    static func isUnknownName(_ name: String) -> Bool {
        let n = name.trimmingCharacters(in: .whitespaces).lowercased()
        return n.isEmpty || n == "(unknown)" || n == "unknown"
    }

    /// Nome do jogo pelo Title ID: pergunta ao iso2god com um ISO mínimo (o nome vem da lista dele).
    static func name(for disc: DiscInfo, exe: URL) async -> String? {
        guard let stub = XboxDisc.stubISO(for: disc) else { return nil }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("iso2god-nome-\(UUID().uuidString).iso")
        guard (try? stub.write(to: file)) != nil else { return nil }
        defer { try? FileManager.default.removeItem(at: file) }
        guard let info = await dryRun(exe, iso: file).info, !isUnknownName(info.name) else { return nil }
        return info.name
    }

    /// Pasta <TitleID> criada pelo iso2god dentro do destino (sem depender de maiúsculas/minúsculas).
    static func titleFolder(in dir: URL, titleID: String) -> URL? {
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return items.first { $0.lastPathComponent.caseInsensitiveCompare(titleID) == .orderedSame }
    }
}

// MARK: - Jogos de mais de um disco

/// O que o próprio disco diz de si: o Media ID (nome do arquivo que o iso2god grava) e "disco N de M".
/// Os discos de um jogo têm o mesmo Title ID e Media IDs diferentes: no formato GOD eles ficam lado a lado
/// em <TitleID>/00007000/, e o Xbox 360 (ou o Aurora) troca de disco sozinho quando o jogo pede.
struct DiscInfo: Equatable, Hashable, Sendable {
    var titleID: String
    var mediaID: String
    var number: Int
    var count: Int

    init(titleID: String, mediaID: String, number: Int, count: Int) {
        self.titleID = titleID
        self.mediaID = mediaID
        // alguns executáveis trazem 0/0: é um jogo de um disco só
        self.count = max(count, 1)
        self.number = min(max(number, 1), self.count)
    }

    var isMultiDisc: Bool { count > 1 }
    var label: String { String(localized: "Disco \(number) de \(count)") }
}

/// Lê o disco sem depender do iso2god: o sistema de arquivos do Xbox 360 (XDVDFS) e o cabeçalho do default.xex,
/// do mesmo jeito que o iso2god lê. Funciona também com o começo de um ISO (o que sai de um compactado).
enum XboxDisc {
    static let sectorSize: UInt64 = 0x800
    /// Onde começa a partição do jogo: ISO "limpo" (XSF), XGD2, XGD1 e XGD3, na ordem em que o iso2god tenta.
    static let partitionOffsets: [UInt64] = [0, 0xFD9_0000, 0x1830_0000, 0x208_0000]
    private static let magic = Array("MICROSOFT*XBOX*MEDIA".utf8)

    static func read(iso url: URL) -> DiscInfo? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let bytes = reader(h)
        guard let volume = volume(bytes), let table = table(sector: volume.rootSector, size: volume.rootSize, base: volume.base, bytes),
              let xex = entry(named: "default.xex", inRootTable: table) else { return nil }
        return executionInfo(at: volume.base + UInt64(xex.sector) * sectorSize, bytes)
    }

    /// A partição do jogo: onde ela começa no ISO e onde está a tabela da raiz.
    struct Volume: Equatable, Sendable { let base: UInt64; let rootSector: UInt32; let rootSize: UInt32 }

    /// O iso2god fica com a primeira partição que tem a assinatura, mesmo se o default.xex não estiver lá.
    static func volume(_ bytes: (UInt64, Int) -> [UInt8]?) -> Volume? {
        for base in partitionOffsets {
            guard let vd = bytes(base + 0x20 * sectorSize, 28), Array(vd[0..<20]) == magic else { continue }
            return Volume(base: base, rootSector: le32(vd, 20), rootSize: le32(vd, 24))
        }
        return nil
    }

    /// Os bytes da tabela de uma pasta (até 512 setores, 1 MB).
    static func table(sector: UInt32, size: UInt32, base: UInt64, _ bytes: (UInt64, Int) -> [UInt8]?) -> [UInt8]? {
        let sectors = min((Int(size) + 0x7FF) / 0x800, 512)
        guard sectors > 0 else { return nil }
        return bytes(base + UInt64(sector) * sectorSize, sectors * 0x800)
    }

    /// Uma entrada da tabela de uma pasta. No XDVDFS cada arquivo ocupa setores seguidos, a partir de `sector`.
    struct Entry: Equatable, Sendable {
        let name: String
        let sector: UInt32
        let size: UInt32
        let isDir: Bool
    }

    /// As entradas de uma tabela de pasta. A tabela é uma árvore binária: cada entrada aponta para a da esquerda e a da
    /// direita (em múltiplos de 4 bytes). O iso2god lê as entradas em sequência e para na primeira de tamanho zero;
    /// num disco com um arquivo vazio na raiz (o disc1.rsn do disco 1 do GTA V), ele para antes do default.xex.
    /// Aqui segue a árvore e também lê em sequência, pulando os arquivos vazios.
    static func entries(inTable table: [UInt8]) -> [Entry] {
        func entry(at p: Int) -> (entry: Entry, left: Int, right: Int, next: Int)? {
            guard p >= 0, p + 14 <= table.count else { return nil }
            let left = Int(table[p]) | Int(table[p + 1]) << 8
            let right = Int(table[p + 2]) | Int(table[p + 3]) << 8
            if left == 0xFFFF || right == 0xFFFF { return nil } // o resto do setor
            let length = Int(table[p + 13])
            // sem nome: entrada vazia; uma entrada nunca passa para o setor seguinte
            guard length > 0, p + 14 + length <= table.count, p / 0x800 == (p + 13 + length) / 0x800 else { return nil }
            let name = String(decoding: table[(p + 14)..<(p + 14 + length)], as: UTF8.self)
            let e = Entry(name: name, sector: le32(table, p + 4), size: le32(table, p + 8), isDir: table[p + 12] & 0x10 != 0)
            return (e, left * 4, right * 4, (p + 14 + length + 3) & ~3)
        }
        var found: [Int: Entry] = [:]
        var stack = [0], visited = Set<Int>()
        while let p = stack.popLast() {
            guard visited.insert(p).inserted, let e = entry(at: p) else { continue }
            found[p] = e.entry
            if e.left > 0 { stack.append(e.left) }
            if e.right > 0 { stack.append(e.right) }
        }
        var sectorStart = 0
        while sectorStart < table.count {
            var p = sectorStart
            while p < sectorStart + 0x800, let e = entry(at: p) {
                found[p] = e.entry
                p = e.next
            }
            sectorStart += 0x800
        }
        return found.keys.sorted().compactMap { found[$0] }
    }

    /// O default.xex de um jogo extraído (pasta com os arquivos do disco).
    static func read(xex url: URL) -> DiscInfo? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        return executionInfo(at: 0, reader(h))
    }

    /// O arquivo começa com a assinatura XEX2 (executável do Xbox 360).
    static func isXEX(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        return (try? h.read(upToCount: 4)) == Data("XEX2".utf8)
    }

    /// Media ID, Title ID e "disco N de M": o campo de execução (0x00040006) do cabeçalho de um XEX que começa em `start`.
    static func executionInfo(at start: UInt64, _ bytes: (UInt64, Int) -> [UInt8]?) -> DiscInfo? {
        guard let head = bytes(start, 24), Array(head[0..<4]) == Array("XEX2".utf8) else { return nil }
        let fields = Int(be32(head, 20))
        guard fields > 0, fields < 4096, let list = bytes(start + 24, fields * 8) else { return nil }
        for i in 0..<fields where be32(list, i * 8) == 0x0004_0006 {
            guard let e = bytes(start + UInt64(be32(list, i * 8 + 4)), 24) else { return nil }
            return DiscInfo(titleID: String(format: "%08X", be32(e, 12)), mediaID: String(format: "%08X", be32(e, 0)),
                            number: Int(e[18]), count: Int(e[19]))
        }
        return nil
    }

    static func reader(_ h: FileHandle) -> (UInt64, Int) -> [UInt8]? {
        { offset, count in
            guard count > 0, (try? h.seek(toOffset: offset)) != nil,
                  let d = try? h.read(upToCount: count), d.count == count else { return nil }
            return [UInt8](d)
        }
    }

    /// Procura um arquivo (não vazio) na tabela da raiz.
    static func entry(named name: String, inRootTable table: [UInt8]) -> (sector: UInt32, size: UInt32)? {
        entries(inTable: table)
            .first { !$0.isDir && $0.size > 0 && $0.name.caseInsensitiveCompare(name) == .orderedSame }
            .map { ($0.sector, $0.size) }
    }

    /// Um ISO de 74 KB, mas válido: assinatura XDVDFS, tabela da raiz e um default.xex só com o cabeçalho de execução
    /// (Media ID, Title ID, disco N de M). O iso2god aceita, e o `--dry-run` dele dá o mesmo nome e tipo que daria
    /// com o disco inteiro, porque o nome vem da lista de jogos dele, pelo Title ID.
    static func stubISO(titleID: UInt32, mediaID: UInt32, disc: UInt8, of count: UInt8,
                        partition: Int = 0, extraFiles: [String] = []) -> Data {
        let sector = 0x800
        var img = [UInt8](repeating: 0, count: partition + 0x24 * sector)
        func put(_ bytes: [UInt8], at offset: Int) { img.replaceSubrange((partition + offset)..<(partition + offset + bytes.count), with: bytes) }
        func le32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24)] }
        func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }

        // volume: raiz no setor 0x21, um setor de tabela
        put(Array("MICROSOFT*XBOX*MEDIA".utf8) + le32(0x21) + le32(UInt32(sector)), at: 0x20 * sector)
        // tabela da raiz: os outros arquivos antes e o default.xex no setor 0x22
        var table: [UInt8] = []
        for name in extraFiles + ["default.xex"] {
            let isXex = name == "default.xex"
            var e: [UInt8] = [0, 0, 0, 0] + le32(isXex ? 0x22 : 0x23) + le32(isXex ? UInt32(sector) : 16) + [0x20, UInt8(name.utf8.count)]
            e += Array(name.utf8)
            while e.count % 4 != 0 { e.append(0xFF) }
            table += e
        }
        table += [UInt8](repeating: 0xFF, count: sector - table.count)
        put(table, at: 0x21 * sector)
        // default.xex: cabeçalho XEX2 com um campo (0x00040006, informações de execução no deslocamento 0x20)
        var xex: [UInt8] = Array("XEX2".utf8) + be32(1) + be32(0x800) + be32(0) + be32(0) + be32(1)
        xex += be32(0x0004_0006) + be32(0x20)
        xex += be32(mediaID) + be32(0x2000) + be32(0) + be32(titleID) + [0, 0, disc, count] + be32(0)
        put(xex, at: 0x22 * sector)
        put(Array("dados do disco \(disc)".utf8), at: 0x23 * sector)
        return Data(img)
    }

    /// O ISO mínimo de um disco já lido (para perguntar o nome ao iso2god).
    static func stubISO(for disc: DiscInfo) -> Data? {
        guard let tid = UInt32(disc.titleID, radix: 16), let media = UInt32(disc.mediaID, radix: 16) else { return nil }
        return stubISO(titleID: tid, mediaID: media, disc: UInt8(clamping: disc.number), of: UInt8(clamping: disc.count))
    }

    /// Lê o cabeçalho que o iso2god grava para cada disco (<TitleID>/00007000/<MediaID>).
    static func readHeader(_ url: URL) -> DiscInfo? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        guard let d = try? h.read(upToCount: 0x368), d.count == 0x368 else { return nil }
        let b = [UInt8](d)
        guard ["LIVE", "CON ", "PIRS"].contains(String(decoding: b[0..<4], as: UTF8.self)) else { return nil }
        return DiscInfo(titleID: String(format: "%08X", be32(b, 0x360)), mediaID: String(format: "%08X", be32(b, 0x354)),
                        number: Int(b[0x366]), count: Int(b[0x367]))
    }

    /// Os discos que já estão numa pasta <TitleID> (convertida no Mac ou no disco externo).
    static func discs(inTitleFolder folder: URL) -> [DiscInfo] {
        let fm = FileManager.default
        var out: [DiscInfo] = []
        for content in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [] {
            for file in (try? fm.contentsOfDirectory(at: content, includingPropertiesForKeys: [.isRegularFileKey],
                                                     options: [.skipsHiddenFiles])) ?? [] {
                guard file.pathExtension.isEmpty, (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                      let disc = readHeader(file) else { continue }
                out.append(disc)
            }
        }
        return out.sorted { $0.number < $1.number }
    }

    /// Procura, dentro da pasta dos jogos, a pasta de jogo que já tem esse Title ID ("Games/Forza 4" para Games/Forza 4/4D530910).
    static func gameFolder(containing titleID: String, in gamesFolder: URL) -> (folder: URL, discs: [DiscInfo])? {
        let fm = FileManager.default
        let games = (try? fm.contentsOfDirectory(at: gamesFolder, includingPropertiesForKeys: [.isDirectoryKey],
                                                 options: [.skipsHiddenFiles])) ?? []
        for game in games.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where (try? game.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            guard let tid = Iso2God.titleFolder(in: game, titleID: titleID) else { continue }
            let discs = discs(inTitleFolder: tid).filter { $0.titleID.caseInsensitiveCompare(titleID) == .orderedSame }
            if !discs.isEmpty { return (game, discs) }
        }
        return nil
    }

    /// Os números que faltam num jogo de `count` discos.
    static func missing(count: Int, have: Set<Int>) -> [Int] {
        count > 1 ? (1...count).filter { !have.contains($0) } : []
    }

    /// "o disco 2", "os discos 2 e 3"
    static func describe(_ numbers: [Int]) -> String {
        guard let last = numbers.last else { return "" }
        if numbers.count == 1 { return String(localized: "o disco \(last)") }
        let list = numbers.dropLast().map(String.init).joined(separator: ", ")
        return String(localized: "os discos \(list) e \(last)")
    }

    private static func le32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
    }

    private static func be32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3])
    }
}

// MARK: - Processo

/// Roda um executável e entrega cada linha de saída (stdout + stderr) num AsyncStream.
final class ProcessRunner: @unchecked Sendable {
    private let process = Process()
    private(set) var exitCode: Int32 = -1

    func start(executable: URL, arguments: [String], environment: [String: String]? = nil) throws -> AsyncStream<String> {
        process.executableURL = executable
        process.arguments = arguments
        if let environment {
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        var continuation: AsyncStream<String>.Continuation!
        let stream = AsyncStream<String> { continuation = $0 }
        do {
            try process.run()
        } catch {
            continuation.finish()
            throw AppError(String(localized: "Não foi possível iniciar o \(executable.lastPathComponent): \(error.localizedDescription)"))
        }

        let handle = pipe.fileHandleForReading
        let cont = continuation!
        Thread.detachNewThread { [self] in
            var buffer = Data()
            func emit(_ data: Data) {
                guard let s = String(data: data, encoding: .utf8) else { return }
                if !s.trimmingCharacters(in: .whitespaces).isEmpty { cont.yield(s) }
            }
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let idx = buffer.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                    emit(buffer[buffer.startIndex..<idx])
                    buffer.removeSubrange(buffer.startIndex...idx)
                }
            }
            if !buffer.isEmpty { emit(buffer) }
            self.process.waitUntilExit()
            self.exitCode = self.process.terminationStatus
            cont.finish()
        }
        return stream
    }

    func terminate() {
        if process.isRunning { process.terminate() }
    }
}

// MARK: - Arquivos compactados (zip, 7z, rar, tar…)

/// Um ISO dentro de um arquivo compactado.
struct ArchiveEntry: Hashable, Sendable {
    let archive: URL
    let path: String    // caminho dentro do arquivo, exatamente como o tar lista
    let size: Int64
    var isoName: String { (path as NSString).lastPathComponent }
}

/// Usa o tar do macOS (bsdtar/libarchive), que lê zip, 7z, rar (4 e 5) e tar/gz/xz/bz2 sem instalar nada.
enum Archive {
    static let tar = URL(fileURLWithPath: "/usr/bin/tar")
    /// Sem isso o tar troca acentos por códigos (\303\247).
    static let environment = ["LC_ALL": "en_US.UTF-8", "LANG": "en_US.UTF-8"]
    static let extensions = ["zip", "7z", "rar", "tar", "tgz", "txz", "tbz", "tbz2"]
    private static let compressedTar = ["gz", "xz", "bz2"]

    static func isArchive(_ url: URL) -> Bool {
        if let part = splitPart(url), part != 1 { return false } // só a primeira parte representa o arquivo
        let ext = url.pathExtension.lowercased()
        if extensions.contains(ext) { return true }
        return compressedTar.contains(ext) && url.deletingPathExtension().pathExtension.lowercased() == "tar"
    }

    static let splitMessage = String(localized: "Arquivo dividido em partes: o macOS não junta as partes. Extraia o ISO com o Keka ou o The Unarchiver e adicione o ISO")

    /// Número da parte de um arquivo dividido ("Jogo.part2.rar" → 2, "Jogo.7z.001" → 1, "Jogo.z01"/"Jogo.r00" → 2), ou nil.
    static func splitPart(_ url: URL) -> Int? {
        let name = url.lastPathComponent.lowercased() as NSString
        func number(_ pattern: String) -> Int? {
            let re = try! NSRegularExpression(pattern: pattern)
            guard let m = re.firstMatch(in: name as String, range: NSRange(location: 0, length: name.length)) else { return nil }
            return Int(name.substring(with: m.range(at: 1)))
        }
        if let n = number(#"\.part0*(\d+)\.rar$"#) { return n }
        if let n = number(#"\.(?:7z|zip|rar|iso|tar)\.0*(\d+)$"#) { return n }
        if number(#"\.[zr](\d\d)$"#) != nil { return 2 } // continuação do zip/rar antigo
        return nil
    }

    /// Sem uma senha qualquer, o tar pede a senha ~10 mil vezes antes de desistir de um arquivo protegido.
    static let noPassword = ["--passphrase", "iso2god-sem-senha"]

    static func listArguments(_ archive: URL) -> [String] { noPassword + ["-t", "-v", "-f", archive.path] }

    /// Extrai só esse ISO para dentro de `folder` (recriando as pastas do caminho).
    static func extractArguments(_ entry: ArchiveEntry, into folder: URL) -> [String] {
        noPassword + ["-x", "-f", entry.archive.path, "-C", folder.path, "--", pattern(for: entry.path)]
    }

    /// Manda o ISO para a saída padrão (para ler só o começo).
    static func streamArguments(_ entry: ArchiveEntry) -> [String] {
        noPassword + ["-x", "-O", "-f", entry.archive.path, "--", pattern(for: entry.path)]
    }

    /// O tar trata o nome como padrão (fnmatch): [ ] * ? e \ precisam de escape. "Jogo [!].iso" é comum.
    static func pattern(for path: String) -> String {
        var out = ""
        for ch in path {
            if "[]*?\\".contains(ch) { out.append("\\") }
            out.append(ch)
        }
        return out
    }

    /// Lê a listagem do `tar -tv` e devolve os ISOs.
    static func isoEntries(fromListing lines: [String], archive: URL) -> [ArchiveEntry] {
        fileEntries(fromListing: lines, archive: archive).filter { $0.isoName.lowercased().hasSuffix(".iso") }
    }

    /// Todos os arquivos da listagem do `tar -tv` (sem pastas, atalhos nem o lixo __MACOSX/._ do macOS).
    /// Linha: "-rw-r--r--  0 0      0  7838695424 Jun 26  2011 Pasta/Jogo.iso"
    static func fileEntries(fromListing lines: [String], archive: URL) -> [ArchiveEntry] {
        let regex = try! NSRegularExpression(pattern: #"^-\S{9}\S?\s+\d+\s+\S+\s+\S+\s+(\d+)\s+\S+\s+\d{1,2}\s+(?:\d{4}|\d{1,2}:\d{2})\s(.+)$"#)
        return lines.compactMap { line in
            let ns = line as NSString
            guard let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
                  let size = Int64(ns.substring(with: m.range(at: 1))) else { return nil }
            let path = unescape(ns.substring(with: m.range(at: 2)))
            let name = (path as NSString).lastPathComponent
            guard !MacJunk.isJunkName(name), !path.components(separatedBy: "/").contains("__MACOSX") else { return nil }
            return ArchiveEntry(archive: archive, path: path, size: size)
        }
    }

    /// Extrai o compactado inteiro para dentro de `folder`.
    static func extractAllArguments(_ archive: URL, into folder: URL) -> [String] {
        noPassword + ["-x", "-f", archive.path, "-C", folder.path]
    }

    /// O tar escreve "\\" para uma barra invertida e "\ooo" (octal) para bytes que não sabe mostrar.
    static func unescape(_ s: String) -> String {
        guard s.contains("\\") else { return s }
        var bytes: [UInt8] = []
        let u = Array(s.utf8)
        var i = 0
        while i < u.count {
            if u[i] == 0x5C, i + 1 < u.count {
                if u[i + 1] == 0x5C { bytes.append(0x5C); i += 2; continue }
                if i + 3 < u.count, let v = UInt8(String(decoding: u[i + 1...i + 3], as: UTF8.self), radix: 8) {
                    bytes.append(v); i += 4; continue
                }
            }
            bytes.append(u[i]); i += 1
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Mensagem em português para os erros mais comuns do tar.
    static func errorMessage(from lines: [String]) -> String? {
        let text = lines.joined(separator: "\n")
        let lower = text.lowercased()
        if lower.contains("encrypt") || lower.contains("passphrase") || lower.contains("password") {
            return String(localized: "Arquivo compactado com senha: extraia o ISO antes")
        }
        if lower.contains("no space left") { return String(localized: "Sem espaço no disco para extrair o ISO") }
        if lower.contains("unsupported") || lower.contains("not supported") || lower.contains("unrecognized archive format") {
            return String(localized: "O macOS não consegue abrir esse arquivo compactado (formato não suportado)")
        }
        // "tar: (null)" é o que ele diz de um .7z cortado no meio
        if lower.contains("truncated") || lower.contains("damaged") || lower.contains("corrupt") || lower.contains("crc")
            || lower.contains("(null)") || lower.contains("premature end") || lower.contains("unexpected end") {
            return String(localized: "O arquivo compactado está incompleto ou danificado")
        }
        if lower.contains("multi-volume") || lower.contains("multivolume") { return splitMessage }
        if lower.contains("bad ") { return String(localized: "O arquivo compactado está incompleto ou danificado") }
        let last = lines.last { $0.hasPrefix("tar: ") && !$0.contains("Error exit delayed") }
        return last.map { String($0.dropFirst("tar: ".count)) }
    }
}

/// Descompacta só o começo de um ISO para um arquivo, para ler o Title ID sem extrair o jogo inteiro.
/// O iso2god precisa achar o default.xex: em ISOs XGD2 ele fica depois de ~265 MB, então tenta em etapas.
enum ArchivePeek {
    static let checkpoints: [Int64] = [512 << 20, 1 << 30, 2 << 30]

    /// Chama `check` com o arquivo parcial a cada etapa e para no primeiro resultado. Apaga o arquivo no fim.
    static func peek<T: Sendable>(_ entry: ArchiveEntry, into file: URL, checkpoints: [Int64] = checkpoints,
                                  check: @Sendable (URL) async -> T?) async -> T? {
        let process = Process()
        process.executableURL = Archive.tar
        process.arguments = Archive.streamArguments(entry)
        process.environment = ProcessInfo.processInfo.environment.merging(Archive.environment) { $1 }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let fm = FileManager.default
        guard fm.createFile(atPath: file.path, contents: nil), let out = try? FileHandle(forWritingTo: file) else { return nil }
        defer {
            try? out.close()
            if process.isRunning { process.terminate() }
            try? pipe.fileHandleForReading.close()
            try? fm.removeItem(at: file)
        }
        do { try process.run() } catch { return nil }

        let input = pipe.fileHandleForReading
        var written: Int64 = 0
        var ended = false
        for mark in checkpoints.sorted() {
            while written < mark {
                let chunk = await read(input, upTo: Int(min(mark - written, 8 << 20)))
                if chunk.isEmpty { ended = true; break }
                out.write(chunk)
                written += Int64(chunk.count)
            }
            if written == 0 { return nil }
            if let r = await check(file) { return r }
            if ended { return nil }
        }
        return nil
    }

    /// Leitura bloqueante fora da thread do Swift Concurrency.
    private static func read(_ handle: FileHandle, upTo count: Int) async -> Data {
        await withCheckedContinuation { c in
            DispatchQueue.global(qos: .userInitiated).async { c.resume(returning: handle.readData(ofLength: count)) }
        }
    }
}

// MARK: - Nome da pasta

enum Naming {
    /// Nome seguro para FAT32 e para o Xbox 360: sem acentos, sem : * ? " < > | / \, até 42 caracteres.
    static func folderName(for title: String, maxLength: Int = 42) -> String {
        let folded = title.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
        let forbidden = Set("\\/:*?\"<>|")
        var out = ""
        for ch in folded {
            if forbidden.contains(ch) { out.append(" "); continue }
            guard let a = ch.asciiValue, a >= 32, a < 127 else { continue }
            out.append(ch)
        }
        var s = out.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        if s.count > maxLength { s = String(s.prefix(maxLength)) }
        while let last = s.last, last == " " || last == "." { s.removeLast() }
        return s.isEmpty ? "Jogo" : s
    }

    /// Caminho de `folder` dentro de `root` ("Games" ou "Jogos/360"; "" se for a própria raiz).
    /// Devolve nil se a pasta não estiver dentro de `root`.
    static func relativePath(of folder: URL, inside root: URL) -> String? {
        let f = folder.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let r = root.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        guard f.count >= r.count, Array(f.prefix(r.count)) == r else { return nil }
        return f.dropFirst(r.count).joined(separator: "/")
    }
}

// MARK: - Cópia para o disco externo

enum FileCopier {
    /// `rel`: caminho no destino (e na origem, a não ser que `src` diga outro lugar).
    /// `offset`: o arquivo é um pedaço de `src`, de `size` bytes a partir daí (um arquivo dentro de um ISO).
    struct Item: Sendable { let rel: String; let isDir: Bool; let size: Int64; var src: URL? = nil; var offset: UInt64? = nil }

    /// Lista o que vai ser copiado, ignorando o lixo do macOS.
    static func scan(_ src: URL) throws -> [Item] {
        guard let en = FileManager.default.enumerator(atPath: src.path) else {
            throw AppError(String(localized: "Não foi possível ler \(src.path)"))
        }
        var items: [Item] = []
        while let rel = en.nextObject() as? String {
            let attrs = en.fileAttributes ?? [:]
            let type = attrs[.type] as? FileAttributeType
            if MacJunk.isJunkName((rel as NSString).lastPathComponent) {
                if type == .typeDirectory { en.skipDescendants() }
                continue
            }
            if type == .typeDirectory {
                items.append(Item(rel: rel, isDir: true, size: 0))
            } else if type == .typeRegular {
                items.append(Item(rel: rel, isDir: false, size: (attrs[.size] as? NSNumber)?.int64Value ?? 0))
            }
        }
        return items
    }

    static func totalSize(_ items: [Item]) -> Int64 { items.reduce(0) { $0 + $1.size } }

    /// Só os arquivos de um disco dentro da pasta <TitleID>: <pasta de conteúdo>/<nome> e <nome>.data.
    /// Assim o disco 2 não copia de novo o disco 1 que já está ao lado. Se o disco não estiver lá, devolve tudo.
    static func only(disc name: String, in items: [Item]) -> [Item] {
        func parts(_ rel: String) -> [String] { rel.split(separator: "/").map(String.init) }
        guard let header = items.first(where: { !$0.isDir && parts($0.rel).count == 2 && parts($0.rel)[1] == name }) else { return items }
        let content = parts(header.rel)[0]
        return items.filter { item in
            let p = parts(item.rel)
            return p.first == content && (p.count == 1 || p[1] == name || p[1] == name + ".data")
        }
    }

    /// Quanto desses arquivos já existe no destino (vai ser regravado, então não precisa de espaço novo).
    static func existingSize(_ items: [Item], at dst: URL) -> Int64 {
        items.reduce(0) { sum, item in
            guard !item.isDir else { return sum }
            let attrs = try? FileManager.default.attributesOfItem(atPath: dst.appendingPathComponent(item.rel).path)
            return sum + min(((attrs?[.size] as? NSNumber)?.int64Value ?? 0), item.size)
        }
    }

    /// Copia só os bytes, sem atributos estendidos: assim o macOS não cria arquivos ._ no FAT32.
    static func copy(items: [Item], from src: URL, to dst: URL, counter: ByteCounter, cancel: CancelFlag) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
        for item in items where item.isDir {
            try fm.createDirectory(at: dst.appendingPathComponent(item.rel), withIntermediateDirectories: true)
        }
        for item in items where !item.isDir {
            if cancel.isCancelled { throw CancellationError() }
            try copyFile(item.src ?? src.appendingPathComponent(item.rel), offset: item.offset, size: item.size,
                         to: dst.appendingPathComponent(item.rel), counter: counter, cancel: cancel)
        }
    }

    /// Confere se cada arquivo chegou com o tamanho certo. Devolve o primeiro que não bate.
    static func firstMismatch(_ items: [Item], at dst: URL) -> String? {
        for item in items where !item.isDir {
            let path = dst.appendingPathComponent(item.rel).path
            let size = ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value
            if size != item.size { return item.rel }
        }
        return nil
    }

    private static func copyFile(_ src: URL, offset: UInt64?, size: Int64, to dst: URL, counter: ByteCounter, cancel: CancelFlag) throws {
        let input = try SourceReader(src, offset: offset, length: size)
        defer { input.close() }
        let fd = open(dst.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else {
            throw AppError(String(localized: "Não foi possível gravar \(dst.lastPathComponent): \(String(cString: strerror(errno)))"))
        }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? output.close() }
        while true {
            if cancel.isCancelled { throw CancellationError() }
            guard let chunk = try input.read(upToCount: 4 << 20), !chunk.isEmpty else { break }
            try output.write(contentsOf: chunk)
            counter.add(Int64(chunk.count))
        }
    }
}

/// Lê um arquivo inteiro ou, com `offset`, só `length` bytes a partir dele: um arquivo dentro de um ISO,
/// copiado direto do ISO sem ser extraído antes.
final class SourceReader {
    private let handle: FileHandle
    private var remaining: Int64?

    init(_ url: URL, offset: UInt64? = nil, length: Int64 = 0) throws {
        handle = try FileHandle(forReadingFrom: url)
        if let offset {
            try handle.seek(toOffset: offset)
            remaining = length
        }
    }

    func read(upToCount n: Int) throws -> Data? {
        guard let left = remaining else { return try handle.read(upToCount: n) }
        guard left > 0 else { return nil }
        let chunk = try handle.read(upToCount: Int(min(Int64(n), left)))
        remaining = left - Int64(chunk?.count ?? 0)
        return chunk
    }

    func close() { try? handle.close() }
}

// MARK: - Desfazer o que ficou pela metade

/// Anota o que já existia antes de gravar, para apagar só o que foi criado agora se der erro ou cancelar.
struct PartialOutput {
    /// Primeira pasta da cadeia que ainda não existia: apagar ela apaga tudo que esta gravação criou.
    let createdRoot: URL?
    /// Se todas as pastas já existiam: a mais interna e o que havia nela.
    let watched: URL?
    let before: Set<String>

    /// `chain` vai da pasta mais externa para a mais interna, ex.: [GOD, GOD/41560855, GOD/41560855/00007000].
    static func snapshot(_ chain: [URL]) -> PartialOutput {
        let fm = FileManager.default
        for dir in chain where !fm.fileExists(atPath: dir.path) {
            return PartialOutput(createdRoot: dir, watched: nil, before: [])
        }
        guard let inner = chain.last else { return PartialOutput(createdRoot: nil, watched: nil, before: []) }
        return PartialOutput(createdRoot: nil, watched: inner,
                             before: Set((try? fm.contentsOfDirectory(atPath: inner.path)) ?? []))
    }

    /// Apaga o que apareceu depois do snapshot. Devolve quantos itens foram apagados.
    @discardableResult
    func rollback() -> Int {
        let fm = FileManager.default
        if let root = createdRoot {
            guard fm.fileExists(atPath: root.path) else { return 0 }
            return (try? fm.removeItem(at: root)) != nil ? 1 : 0
        }
        guard let watched else { return 0 }
        var removed = 0
        for name in (try? fm.contentsOfDirectory(atPath: watched.path)) ?? [] where !before.contains(name) {
            if (try? fm.removeItem(at: watched.appendingPathComponent(name))) != nil { removed += 1 }
        }
        return removed
    }
}

/// Pasta vazia ou só com .DS_Store.
func isEffectivelyEmpty(_ dir: URL) -> Bool {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? ["?"]
    return names.allSatisfy { $0 == ".DS_Store" }
}

// MARK: - Privacidade do macOS

/// O macOS protege a Mesa, os Documentos e os Downloads: um app que está numa dessas pastas precisa de permissão
/// até para ler o que vem dentro dele mesmo (o iso2god e o exploit). App assinado só localmente perde a
/// permissão a cada versão nova, e o macOS pergunta de novo; se a pessoa negar, o app fica sem os dois.
enum BundleAccess {
    /// A pasta protegida (nome como aparece no Finder em português) em que `path` está, ou nil.
    static func protectedFolder(of path: String, home: String = NSHomeDirectory()) -> String? {
        let folders = [("Desktop", String(localized: "Mesa", comment: "Nome da pasta Desktop no Finder")),
                       ("Documents", String(localized: "Documentos", comment: "Nome da pasta Documents no Finder")),
                       ("Downloads", String(localized: "Downloads", comment: "Nome da pasta Downloads no Finder"))]
        let base = (home as NSString).standardizingPath
        return folders.first { path.hasPrefix(base + "/" + $0.0 + "/") }?.1
    }

    /// A pasta protegida onde o app está, se o macOS está bloqueando a leitura do próprio app (nil se está tudo certo).
    static func blockedFolder(bundle: URL = Bundle.main.bundleURL) -> String? {
        let path = (bundle.path as NSString).standardizingPath
        guard let folder = protectedFolder(of: path) else { return nil }
        guard let dir = opendir(path + "/Contents") else { return errno == EPERM || errno == EACCES ? folder : nil }
        closedir(dir)
        return nil
    }
}

// MARK: - Lixo do macOS

enum MacJunk {
    /// Pastas de sistema que o macOS cria na raiz de discos externos.
    static let systemFolders: Set<String> = [".Spotlight-V100", ".Trashes", ".fseventsd", ".TemporaryItems", ".DocumentRevisions-V100"]

    static func isJunkName(_ name: String) -> Bool {
        name == ".DS_Store" || name.hasPrefix("._") || systemFolders.contains(name)
    }

    /// Só apaga um ._ se for mesmo um arquivo AppleDouble do macOS (assinatura 00 05 16 07).
    static func isAppleDouble(_ path: String) -> Bool {
        guard let h = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? h.close() }
        guard let d = try? h.read(upToCount: 4), d.count == 4 else { return false }
        return d == Data([0x00, 0x05, 0x16, 0x07])
    }

    /// Lista um diretório com readdir. O FileManager esconde arquivos ._, então não serve aqui.
    static func rawEntries(_ dir: String) -> [(name: String, isDir: Bool)] {
        guard let d = opendir(dir) else { return [] }
        defer { closedir(d) }
        var out: [(name: String, isDir: Bool)] = []
        while let e = readdir(d) {
            let len = Int(e.pointee.d_namlen)
            let name = withUnsafeBytes(of: e.pointee.d_name) { String(decoding: $0.prefix(len), as: UTF8.self) }
            if name == "." || name == ".." { continue }
            var isDir = e.pointee.d_type == UInt8(DT_DIR)
            if e.pointee.d_type == UInt8(DT_UNKNOWN) {
                var st = stat()
                if lstat(dir + "/" + name, &st) == 0 { isDir = (st.st_mode & S_IFMT) == S_IFDIR }
            }
            out.append((name, isDir))
        }
        return out
    }

    struct Result { var removed = 0; var failed = 0 }

    /// Apaga ._* (AppleDouble) e .DS_Store do volume inteiro, e a pasta .fseventsd.
    static func clean(volume root: URL) -> Result {
        let result = unlinkAll(junk(in: root.path))
        for folder in [".fseventsd", ".TemporaryItems"] {
            try? FileManager.default.removeItem(at: root.appendingPathComponent(folder))
        }
        return result
    }

    /// Só a pasta de um jogo: o macOS cria um ._ para cada arquivo que o iso2god grava num disco FAT32.
    /// Apaga também o ._ de cada pasta acima dela, até `root` (ex.: Games/._Red Dead Redemption).
    static func clean(folder: URL, upTo root: URL) -> Result {
        var victims = junk(in: folder.path)
        let rootPath = root.standardizedFileURL.path
        var cursor = folder.standardizedFileURL
        while cursor.path.hasPrefix(rootPath + "/") {
            let ad = cursor.deletingLastPathComponent().appendingPathComponent("._" + cursor.lastPathComponent).path
            if isAppleDouble(ad) { victims.append(ad) }
            cursor.deleteLastPathComponent()
        }
        return unlinkAll(victims)
    }

    private static func junk(in root: String) -> [String] {
        var victims: [String] = []
        func walk(_ dir: String, depth: Int) {
            guard depth < 64 else { return }
            for (name, isDir) in rawEntries(dir) {
                let path = dir + "/" + name
                if isDir {
                    if !systemFolders.contains(name) { walk(path, depth: depth + 1) }
                } else if name == ".DS_Store" || (name.hasPrefix("._") && isAppleDouble(path)) {
                    victims.append(path)
                }
            }
        }
        walk(root, depth: 0)
        return victims
    }

    private static func unlinkAll(_ paths: [String]) -> Result {
        var result = Result()
        for path in paths {
            if unlink(path) == 0 { result.removed += 1 } else { result.failed += 1 }
        }
        return result
    }
}
