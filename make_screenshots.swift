// Tira as capturas de tela de docs/ (README e site) com o app de verdade: a mesma janela, em português e no modo
// escuro, com dados de demonstração. Os discos são imagens de disco criadas aqui (nenhum disco seu é tocado),
// os jogos são pacotes de teste e o Xbox 360 é o servidor FTP de mentira dos testes (Tests/ftp_server.py).
// Roda pelo screenshots.sh, que monta uma cópia do app com este programa no lugar do executável.
import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers

@main
struct Capturas {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.appearance = NSAppearance(named: .darkAqua)
        Task { @MainActor in
            let roteiro = Roteiro()
            var code: Int32 = 0
            do { try await roteiro.rodar() } catch {
                print("ERRO: \(error)")
                code = 1
            }
            roteiro.limpar()
            exit(code)
        }
        app.run()
    }
}

struct Falha: Error, CustomStringConvertible {
    let description: String
    init(_ d: String) { description = d }
}

@MainActor
final class Roteiro {
    static let bundleID = "local.ixbox360.capturas"
    /// Tamanho da janela, em pontos; a captura sai com o dobro e é reduzida para `largura`.
    let tamanho = CGSize(width: 1200, height: 800)
    let largura = 1400
    /// O IP que aparece na aba FTP (a conexão de verdade é com o servidor de mentira, em 127.0.0.1).
    let ipDeMentira = "192.168.1.42"

    let fm = FileManager.default
    let saida: URL
    let servidorFTP: URL
    let trabalho = FileManager.default.temporaryDirectory.appendingPathComponent("ixbox360-capturas-\(UUID().uuidString.prefix(8))")
    var montados: [String] = []
    var servidor: Process?

    init() {
        let env = ProcessInfo.processInfo.environment
        saida = URL(fileURLWithPath: env["CAPTURAS_SAIDA"] ?? "docs")
        servidorFTP = URL(fileURLWithPath: env["CAPTURAS_FTP_SERVER"] ?? "Tests/ftp_server.py")
    }

    func rodar() async throws {
        guard Bundle.main.bundleIdentifier == Self.bundleID else { throw Falha("rode pelo screenshots.sh") }
        // as preferências deste programa (não as do app): começa sempre do zero
        UserDefaults.standard.removePersistentDomain(forName: Self.bundleID)
        // sem trazer os ajustes do app antigo (ISO2GOD) de quem roda: as capturas saem sempre iguais
        UserDefaults.standard.set(true, forKey: "migratedFromISO2GOD")
        for nome in ["XBOX360", "SANDISK"] where fm.fileExists(atPath: "/Volumes/\(nome)") {
            throw Falha("já tem um disco chamado \(nome) ligado no Mac: ejete antes")
        }
        try fm.createDirectory(at: trabalho, withIntermediateDirectories: true)

        print("→ Criando os discos de mentira…")
        try criarDisco("XBOX360", formato: "MS-DOS FAT32", tabela: "MBRSPUD", tamanho: "64g")
        try criarDisco("SANDISK", formato: "ExFAT", tabela: "GPTSPUD", tamanho: "32g")

        let model = AppModel.shared
        model.fetchMetadata = true
        model.convertDirect = true      // "Salvar em" mostra o disco, não uma pasta do Mac
        model.ejectWhenDone = false     // o disco fica ligado para as outras capturas
        model.threads = min(4, model.threads)
        model.bundleBlockedFolder = nil
        let janela = abrirJanela(model)

        // 1. Preparar disco: o pendrive em exFAT, que precisa ser formatado
        print("→ Preparar disco")
        model.refreshVolumes()
        model.refreshDisks()
        try await esperar("os discos") { model.disks.count >= 2 && model.volumes.count >= 2 }
        guard let sandisk = model.disks.first(where: { $0.partitions.contains { $0.mountPoint == "/Volumes/SANDISK" } }) else {
            throw Falha("o disco SANDISK não apareceu na lista")
        }
        model.tab = .disk
        model.selectDisk(sandisk)
        try await capturar(janela, "preparar-disco", aba: .disk)

        // 2. Exploit: instalado no XBOX360
        print("→ Exploit")
        model.selectedVolumePath = "/Volumes/XBOX360"
        if let xbox = model.disks.first(where: { $0.partitions.contains { $0.mountPoint == "/Volumes/XBOX360" } }) { model.selectDisk(xbox) }
        model.tab = .exploit
        try await esperar("o pacote do exploit") { model.exploit != nil }
        model.installExploit()
        try await esperar("a instalação do exploit", segundos: 600) { !model.isRunning && model.exploitStatus?.isComplete == true }
        try await capturar(janela, "exploit", aba: .exploit)

        // 3. Jogos: um ISO convertido e pacotes copiados para o disco
        print("→ Jogos")
        model.gamesDestination = .disk
        model.copyToUSB = true
        model.add(try criarFila())
        try await esperar("a leitura da fila") {
            model.jobs.count >= 5 && !model.jobs.contains { $0.status == .reading } && model.scanning == 0 && model.openingArchives == 0
        }
        model.tab = .games
        model.start()
        try await esperar("a conversão e a cópia", segundos: 900) { !model.isRunning && model.jobs.allSatisfy { $0.status == .done } }
        await esperarSemErro(segundos: 30) { model.jobs.allSatisfy { $0.metadataState != .loading } }
        try await capturar(janela, "jogos", aba: .games)

        // 4. Biblioteca: o que ficou no XBOX360 depois da fila (o exploit fica de fora)
        print("→ Biblioteca")
        model.tab = .library
        model.libraryScanIfNeeded()
        try await esperar("a leitura do disco") { model.libraryIsCurrent && !model.libraryScanning && model.libraryGames.count >= 3 }
        await esperarSemErro(segundos: 30) { model.libraryGames.allSatisfy { !$0.hasTitleID || $0.lookedUp } }
        try await capturar(janela, "biblioteca", aba: .library)

        // 5. FTP: o Xbox 360 de mentira
        print("→ FTP")
        let porta = try iniciarServidor(criarXbox())
        model.tab = .ftp
        model.ftpMode = .files
        model.ftpConnect(to: "127.0.0.1:\(porta)")
        try await esperar("a conexão FTP") { model.ftpState.isConnected && !model.ftpLoading }
        model.ftpOpen("/Hdd1/Put_Games_Here")
        try await esperar("a pasta dos jogos") { model.ftpPath == "/Hdd1/Put_Games_Here" && !model.ftpLoading && !model.ftpEntries.isEmpty }
        model.ftpHost = ipDeMentira   // só o rótulo: a conexão já está feita
        try await capturar(janela, "ftp", aba: .ftp)

        print("→ FTP, jogos")
        model.ftpMode = .games
        try await esperar("os jogos do Xbox 360") { !model.ftpGamesScanning && model.ftpGames.count >= 6 }
        await esperarSemErro(segundos: 45) {
            model.ftpGames.filter(\.hasTitleID).allSatisfy { !$0.loadingMetadata && ($0.metadata != nil || $0.cover != nil) }
        }
        try await capturar(janela, "ftp-jogos", aba: .ftp)
        model.ftpDisconnect()
        print("✓ Capturas em \(saida.path)")
    }

    // MARK: - Janela e captura

    func abrirJanela(_ model: AppModel) -> NSWindow {
        let raiz = ContentView()
            .environmentObject(model)
            .frame(width: tamanho.width, height: tamanho.height)
            .tint(.green)
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: tamanho),
                         styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        w.title = "iXbox360"
        w.contentView = NSHostingView(rootView: raiz)
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return w
    }

    /// Captura a janela (sem sombra), tira a barra de título e reduz para `largura`.
    /// Volta para `aba` (se alguém clicou na janela no meio do caminho) e espera a janela ficar em primeiro plano:
    /// fora dele, o macOS desenha os botões verdes em cinza.
    func capturar(_ w: NSWindow, _ nome: String, aba: AppTab) async throws {
        let model = AppModel.shared
        if model.tab != aba { print("  (alguém trocou de aba: voltando para \(aba.title))"); model.tab = aba }
        // o macOS só deixa o app vir para a frente quando ninguém está usando outro app
        var tentativas = 0
        repeat {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            try await Task.sleep(for: .milliseconds(500))
            tentativas += 1
            if tentativas == 6 { print("  esperando a janela vir para a frente: não use o Mac até terminar…") }
        } while !(NSApp.isActive && w.isKeyWindow) && tentativas < 180
        guard NSApp.isActive && w.isKeyWindow else {
            throw Falha("a janela não veio para a frente em 90 s (outro app em uso): \(nome).png sairia com os botões cinza")
        }
        try await Task.sleep(for: .seconds(2))
        guard model.tab == aba else { throw Falha("a aba mudou durante a captura de \(nome): não clique na janela até terminar") }
        let bruta = trabalho.appendingPathComponent("\(nome)-bruta.png")
        try await rodar("/usr/sbin/screencapture", ["-x", "-o", "-l\(w.windowNumber)", bruta.path])
        let barra = (w.frame.height - w.contentLayoutRect.height) * w.backingScaleFactor
        let destino = saida.appendingPathComponent("\(nome).png")
        try recortar(bruta, tirandoDoTopo: Int(barra.rounded()), para: destino)
        print("  \(destino.lastPathComponent)")
    }

    func recortar(_ origem: URL, tirandoDoTopo topo: Int, para destino: URL) throws {
        guard let fonte = CGImageSourceCreateWithURL(origem as CFURL, nil),
              let imagem = CGImageSourceCreateImageAtIndex(fonte, 0, nil),
              let sem = imagem.cropping(to: CGRect(x: 0, y: topo, width: imagem.width, height: imagem.height - topo))
        else { throw Falha("não deu para ler a captura \(origem.lastPathComponent)") }
        let altura = Int((Double(sem.height) * Double(largura) / Double(sem.width)).rounded())
        guard let ctx = CGContext(data: nil, width: largura, height: altura, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Falha("contexto") }
        ctx.interpolationQuality = .high
        ctx.draw(sem, in: CGRect(x: 0, y: 0, width: largura, height: altura))
        guard let final = ctx.makeImage(),
              let saida = CGImageDestinationCreateWithURL(destino as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw Falha("não deu para gravar \(destino.lastPathComponent)") }
        CGImageDestinationAddImage(saida, final, nil)
        guard CGImageDestinationFinalize(saida) else { throw Falha("não deu para gravar \(destino.lastPathComponent)") }
    }

    // MARK: - Espera

    func esperar(_ oQue: String, segundos: Double = 60, _ pronto: () -> Bool) async throws {
        let fim = Date().addingTimeInterval(segundos)
        while !pronto() {
            if Date() > fim { throw Falha("demorou demais esperando \(oQue)") }
            try await Task.sleep(for: .milliseconds(250))
        }
    }

    /// Capas e informações vêm da internet: sem internet, a captura sai sem elas.
    func esperarSemErro(segundos: Double, _ pronto: () -> Bool) async {
        let fim = Date().addingTimeInterval(segundos)
        while !pronto(), Date() < fim { try? await Task.sleep(for: .milliseconds(250)) }
    }

    // MARK: - Discos de mentira

    func criarDisco(_ nome: String, formato: String, tabela: String, tamanho: String) throws {
        let imagem = trabalho.appendingPathComponent("\(nome).sparseimage")
        try rodarAgora("/usr/bin/hdiutil", ["create", "-quiet", "-size", tamanho, "-type", "SPARSE", "-fs", formato,
                                            "-layout", tabela, "-volname", nome, imagem.path])
        try rodarAgora("/usr/bin/hdiutil", ["attach", "-quiet", imagem.path])
        montados.append("/Volumes/\(nome)")
    }

    // MARK: - Jogos de mentira

    /// Um pacote do Xbox 360 com o cabeçalho de verdade; `dados` cria a pasta .data de um GOD.
    func pacote(_ arquivo: URL, tipo: UInt32, titleID: UInt32, nome: String, jogo: String, disco: UInt8 = 1, de total: UInt8 = 1,
                tamanho: Int64, dados: Bool = false) throws {
        try fm.createDirectory(at: arquivo.deletingLastPathComponent(), withIntermediateDirectories: true)
        let cabecalho = XboxPackage.makeHeader(type: tipo, titleID: titleID, mediaID: titleID &+ UInt32(disco),
                                               disc: disco, of: total, displayName: nome, titleName: jogo)
        try cabecalho.write(to: arquivo)
        if dados {
            let pasta = URL(fileURLWithPath: arquivo.path + ".data")
            try fm.createDirectory(at: pasta, withIntermediateDirectories: true)
            try esparso(pasta.appendingPathComponent("Data0000"), tamanho: tamanho)
        } else {
            let h = try FileHandle(forWritingTo: arquivo)
            try h.truncate(atOffset: UInt64(tamanho))
            try h.close()
        }
    }

    /// Arquivo com o tamanho certo sem ocupar espaço (os zeros não são gravados).
    func esparso(_ url: URL, tamanho: Int64) throws {
        fm.createFile(atPath: url.path, contents: nil)
        let h = try FileHandle(forWritingTo: url)
        try h.truncate(atOffset: UInt64(tamanho))
        try h.close()
    }

    /// O que vai para a fila da aba Jogos (é copiado de verdade para o XBOX360, então os tamanhos são modestos).
    func criarFila() throws -> [URL] {
        let fila = trabalho.appendingPathComponent("fila")
        let mb: Int64 = 1_048_576
        let xbla = fila.appendingPathComponent("58410A0E00000001")
        try pacote(xbla, tipo: 0xD_0000, titleID: 0x5841_0A0E, nome: "Castle Crashers", jogo: "Castle Crashers", tamanho: 152 * mb)
        let dlc = fila.appendingPathComponent("4D53091000B3C2A1")
        try pacote(dlc, tipo: 0x2, titleID: 0x4D53_0910, nome: "Pacote de Carros", jogo: "Forza Motorsport 4", tamanho: 96 * mb)
        let iso = fila.appendingPathComponent("Forza Motorsport 4.iso")
        try XboxDisc.stubISO(titleID: 0x4D53_0910, mediaID: 0x1A2B_3C4D, disc: 1, of: 1).write(to: iso)
        let halo1 = fila.appendingPathComponent("Halo 3/5FB8D7D1")
        try pacote(halo1, tipo: 0x7000, titleID: 0x4D53_07E6, nome: "Halo 3", jogo: "Halo 3", disco: 1, de: 2, tamanho: 210 * mb, dados: true)
        let halo2 = fila.appendingPathComponent("Halo 3/5FB8D7D2")
        try pacote(halo2, tipo: 0x7000, titleID: 0x4D53_07E6, nome: "Halo 3", jogo: "Halo 3", disco: 2, de: 2, tamanho: 180 * mb, dados: true)
        return [xbla, dlc, iso, halo1, halo2]
    }

    /// O HD do Xbox 360 de mentira, servido pelo FTP. Os tamanhos são de verdade, mas os arquivos são esparsos.
    func criarXbox() throws -> URL {
        let raiz = trabalho.appendingPathComponent("xbox")
        let jogos = raiz.appendingPathComponent("Hdd1/Put_Games_Here")
        let gb: Int64 = 1_073_741_824
        typealias Jogo = (pasta: String, titleID: UInt32, tipo: UInt32, discos: [Double])
        let lista: [Jogo] = [
            ("Castle Crashers", 0x5841_0A0E, 0xD_0000, [0.15]),
            ("Forza Motorsport 4", 0x4D53_0910, 0x7000, [6.9, 6.4]),
            ("Gears of War 3", 0x4D53_08AB, 0x7000, [7.3]),
            ("Halo 3", 0x4D53_07E6, 0x7000, [6.8, 6.6]),
            ("Minecraft Xbox 360 Edition", 0x5841_11F7, 0xD_0000, [0.4]),
            ("Red Dead Redemption", 0x5454_082B, 0x7000, [6.7, 6.5]),
        ]
        for j in lista {
            let pasta = jogos.appendingPathComponent("\(j.pasta)/\(String(format: "%08X", j.titleID))/\(String(format: "%08X", j.tipo))")
            for (i, tamanho) in j.discos.enumerated() {
                let arquivo = pasta.appendingPathComponent(String(format: "%08X%08X", j.titleID, 0xA1B2_0000 + UInt32(i)))
                try pacote(arquivo, tipo: j.tipo, titleID: j.titleID, nome: j.pasta, jogo: j.pasta,
                           disco: UInt8(i + 1), de: UInt8(j.discos.count), tamanho: Int64(tamanho * Double(gb)), dados: j.tipo == 0x7000)
            }
        }
        try Data("Os jogos ficam nesta pasta: Hdd1:\\Put_Games_Here\r\n".utf8).write(to: jogos.appendingPathComponent("leia-me.txt"))
        for pasta in ["Hdd1/Content/0000000000000000", "Hdd1/Aurora", "Usb0/Games", "Game/Data"] {
            try fm.createDirectory(at: raiz.appendingPathComponent(pasta), withIntermediateDirectories: true)
        }
        // datas iguais em tudo, para a lista não mostrar a hora em que as capturas foram tiradas
        let data = DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: .current, year: 2026, month: 11, day: 28, hour: 21, minute: 14).date!
        if let todos = fm.enumerator(at: raiz, includingPropertiesForKeys: nil) {
            for case let url as URL in todos { try? fm.setAttributes([.modificationDate: data], ofItemAtPath: url.path) }
        }
        return raiz
    }

    // MARK: - Servidor FTP de mentira

    func iniciarServidor(_ raiz: URL) throws -> Int {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = [servidorFTP.path, raiz.path, "unix"]
        let saida = Pipe()
        p.standardOutput = saida
        try p.run()
        servidor = p
        guard let linha = String(data: saida.fileHandleForReading.availableDataLine(), encoding: .utf8),
              let porta = Int(linha.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw Falha("o servidor FTP não disse a porta") }
        return porta
    }

    // MARK: - Processos

    func rodarAgora(_ exe: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw Falha("\(exe) \(args.joined(separator: " ")) saiu com \(p.terminationStatus)") }
    }

    func rodar(_ exe: String, _ args: [String]) async throws {
        try await Task.detached { try Roteiro.rodarFora(exe, args) }.value
    }

    nonisolated static func rodarFora(_ exe: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw Falha("\(exe) saiu com \(p.terminationStatus)") }
    }

    /// Desmonta os discos, para o servidor e apaga o que foi criado. Roda também quando algo dá errado.
    func limpar() {
        servidor?.terminate()
        for ponto in montados.reversed() {
            try? rodarAgora("/usr/bin/hdiutil", ["detach", "-quiet", "-force", ponto])
        }
        montados = []
        try? fm.removeItem(at: trabalho)
        UserDefaults.standard.removePersistentDomain(forName: Self.bundleID)
    }
}

extension FileHandle {
    /// Lê até o fim da primeira linha.
    func availableDataLine() -> Data {
        var linha = Data()
        while true {
            let byte = readData(ofLength: 1)
            if byte.isEmpty || byte == Data([0x0A]) { return linha }
            linha.append(byte)
        }
    }
}
