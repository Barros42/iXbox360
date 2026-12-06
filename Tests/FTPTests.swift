// Testes do FTP: leitura das respostas, plano de envio e um servidor FTP local (Tests/ftp_server.py).
import Foundation

func ftpTests(tmp: URL) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmp) }

    ftpParseTests()
    ftpLibraryTests()
    auroraFTPUnitTests()
    try ftpPlanTests(tmp: tmp.appendingPathComponent("plano"))
    if CommandLine.arguments.contains("--sem-ftp") { return }
    guard fm.isExecutableFile(atPath: "/usr/bin/python3") else { print("PULADO ftp: sem python3"); return }
    try ftpServerTests(tmp: tmp.appendingPathComponent("servidor"))
    do {
        try auroraFTPServerTests(tmp: tmp.appendingPathComponent("aurora")) { try startServer(root: $0) }
    } catch {
        check(false, "aurora ftp: \(error.localizedDescription)")
    }
}

// MARK: - Respostas do servidor

private func ftpParseTests() {
    let unix = """
    total 3\r
    drwxr-xr-x   1 root  root           0 Jan 01  2000 Hdd1\r
    drwxr-xr-x   1 root  root           0 Jan 01  2000 Usb0\r
    -rw-r--r--   1 root  root    12345678 Dec 24 13:05 Halo 3 - Disco 1.iso\r
    drwxr-xr-x   1 root  root           0 Jan 01  2000 .\r
    drwxr-xr-x   1 root  root           0 Jan 01  2000 ..\r
    lrwxrwxrwx   1 root  root           4 Jan 01  2000 atalho -> Hdd1\r
    -rw-r--r--   1 ftp       1048576 Mar  3  2021 sem-grupo.bin\r

    """
    let e = FTPListing.parse(unix)
    check(e.map(\.name) == ["Hdd1", "Usb0", "atalho", "Halo 3 - Disco 1.iso", "sem-grupo.bin"],
          "ftp: listagem Unix (pastas primeiro, sem . e .., link sem o alvo): \(e.map(\.name))")
    check(e.first?.isDir == true && e.first(where: { $0.name == "Halo 3 - Disco 1.iso" })?.size == 12_345_678,
          "ftp: listagem Unix: tipo e tamanho")
    check(e.first(where: { $0.name == "sem-grupo.bin" })?.size == 1_048_576, "ftp: listagem Unix sem grupo")
    check(e.first(where: { $0.name == "Halo 3 - Disco 1.iso" })?.date == "Dec 24 13:05" && e.first?.date == "Jan 01 2000",
          "ftp: listagem Unix: data sem espaços repetidos")

    let dos = """
    01-15-24  03:04PM       <DIR>          Games\r
    01-15-24  03:04PM              4096 launch.ini\r
    12-31-2023  11:59          123456789 Data0000\r
    """
    let d = FTPListing.parse(dos)
    check(d.map(\.name) == ["Games", "Data0000", "launch.ini"], "ftp: listagem DOS: \(d.map(\.name))")
    check(d.first?.isDir == true && d.first(where: { $0.name == "Data0000" })?.size == 123_456_789, "ftp: listagem DOS: tipo e tamanho")
    check(FTPListing.parse("-rw-r--r-- 1 root root 5 Jan 01 2000 ../../fora\r\n").isEmpty, "ftp: nome com / é ignorado")
    check(FTPListing.parse("lixo que não é listagem\r\n").isEmpty, "ftp: linha estranha é ignorada")

    check(FTPListing.passivePort("Entering Passive Mode (192,168,0,23,195,80)") == 50000, "ftp: PASV")
    check(FTPListing.passivePort("Entering Passive Mode 192,168,0,23,4,1") == 1025, "ftp: PASV sem parênteses")
    check(FTPListing.passivePort("Entering Passive Mode") == nil, "ftp: PASV sem porta")

    check(FTPListing.join("/", "Hdd1") == "/Hdd1" && FTPListing.join("/Hdd1", "Games") == "/Hdd1/Games", "ftp: join")
    check(FTPListing.parent("/Hdd1/Games/Halo 3") == "/Hdd1/Games" && FTPListing.parent("/Hdd1") == "/", "ftp: pasta de cima")
    check(FTPListing.name("/Hdd1/Games/Halo 3") == "Halo 3" && FTPListing.name("/") == "/", "ftp: nome")
    check(FTPListing.address("ftp://192.168.0.23:2121/Hdd1") == ("192.168.0.23", 2121), "ftp: endereço com ftp:// e porta")
    check(FTPListing.address(" 192.168.0.23 ") == ("192.168.0.23", nil), "ftp: endereço só com IP")
    check(FTPListing.address("xboxftp@10.0.0.5") == ("10.0.0.5", nil), "ftp: endereço com usuário")
    check(FTPListing.isValidName("Halo 3") && !FTPListing.isValidName("a/b") && !FTPListing.isValidName("..")
          && !FTPListing.isValidName("x:y") && !FTPListing.isValidName(""), "ftp: nomes válidos")

    check(FTPDiscovery.isPrivate(0xC0A8_0017) && FTPDiscovery.isPrivate(0x0A00_0001) && FTPDiscovery.isPrivate(0xAC10_0001)
          && !FTPDiscovery.isPrivate(0x0808_0808) && !FTPDiscovery.isPrivate(0xAC20_0001), "ftp: IPs da rede local")
    check(FTPDiscovery.dotted(0xC0A8_0017) == "192.168.0.23", "ftp: IP em texto")
    check(FTPDiscovery.bannerText("220-Bem-vindo\r\n220-\r\n220 Aurora FTP\r\n") == "Bem-vindo · Aurora FTP", "ftp: banner de várias linhas na busca")
    check(FTPDiscovery.Host(address: "1.2.3.4", banner: "Aurora FTP").looksLikeXbox
          && !FTPDiscovery.Host(address: "1.2.3.4", banner: "vsFTPd 3.0.3").looksLikeXbox, "ftp: banner do Xbox")
    for net in FTPDiscovery.localSubnets() {
        check(net.candidates.count == 253 && !net.candidates.contains(net.own), "ftp: rede local \(net.own) (/24 sem o próprio Mac)")
    }

    check(FTPTransfer.canSkip(size: 5_000_000, expected: 5_000_000) && !FTPTransfer.canSkip(size: 4096, expected: 4096)
          && !FTPTransfer.canSkip(size: 5_000_000, expected: 5_000_001), "ftp: só pula arquivo grande com o mesmo tamanho")
}

// MARK: - Plano de envio

private func ftpPlanTests(tmp: URL) throws {
    let fm = FileManager.default
    let game = tmp.appendingPathComponent("Halo 3")
    let content = game.appendingPathComponent("4D5307E6/00007000")
    try fm.createDirectory(at: content, withIntermediateDirectories: true)
    try Data(count: 10).write(to: game.appendingPathComponent("default.xex"))
    try Data(count: 2_000_000).write(to: content.appendingPathComponent("ABCDEF0123456789ABCD"))
    try Data(count: 1).write(to: game.appendingPathComponent(".DS_Store"))
    try Data(count: 1).write(to: content.appendingPathComponent("._ABCDEF0123456789ABCD"))
    try fm.createDirectory(at: game.appendingPathComponent("__MACOSX/x"), withIntermediateDirectories: true)
    let solo = tmp.appendingPathComponent("launch.ini")
    try Data("[Paths]\n".utf8).write(to: solo)

    let plan = try FTPTransfer.uploadPlan([game, solo, tmp.appendingPathComponent(".DS_Store")], to: "/Hdd1/Games")
    let remotes = plan.map(\.remote)
    check(Set(remotes) == ["/Hdd1/Games/Halo 3", "/Hdd1/Games/Halo 3/default.xex", "/Hdd1/Games/Halo 3/4D5307E6",
                           "/Hdd1/Games/Halo 3/4D5307E6/00007000", "/Hdd1/Games/Halo 3/4D5307E6/00007000/ABCDEF0123456789ABCD",
                           "/Hdd1/Games/launch.ini"], "ftp: plano sem o lixo do macOS: \(remotes)")
    let order = { (path: String) in remotes.firstIndex(of: path) ?? -1 }
    check(order("/Hdd1/Games/Halo 3") < order("/Hdd1/Games/Halo 3/4D5307E6")
          && order("/Hdd1/Games/Halo 3/4D5307E6/00007000") < order("/Hdd1/Games/Halo 3/4D5307E6/00007000/ABCDEF0123456789ABCD"),
          "ftp: plano com a pasta antes do que tem dentro")
    check(plan.first(where: { $0.remote.hasSuffix("ABCD") })?.size == 2_000_000, "ftp: plano com o tamanho dos arquivos")
    check(FTPTransfer.uploadProblem(plan) == nil, "ftp: plano normal não tem problema")

    let url = URL(fileURLWithPath: "/tmp/x")
    let big = FTPTransferItem(local: url.appendingPathComponent("Jogo.iso"), remote: "/Usb0/Games/Jogo.iso", isDir: false, size: 7_000_000_000)
    check(FTPTransfer.uploadProblem([big])?.contains("4 GB") == true && FTPTransfer.uploadProblem([big])?.contains("aba Jogos") == true,
          "ftp: arquivo de 4 GB ou mais é recusado")
    let longName = String(repeating: "a", count: 43)
    let long = FTPTransferItem(local: url, remote: "/Hdd1/Games/" + longName, isDir: true, size: 0)
    check(FTPTransfer.uploadProblem([long])?.contains("42") == true, "ftp: nome com mais de 42 letras no HD é recusado")
    check(FTPTransfer.uploadProblem([FTPTransferItem(local: url, remote: "/Usb0/Games/" + longName, isDir: true, size: 0)]) == nil,
          "ftp: nome longo no disco externo (FAT32) passa")
    check(FTPTransfer.uploadProblem([FTPTransferItem(local: url, remote: "/Usb0/a:b", isDir: false, size: 1)]) != nil,
          "ftp: nome com caractere proibido é recusado")
}

// MARK: - Servidor de verdade (local)

/// Liga o ftp_server.py e devolve o processo e a porta.
private func startServer(root: URL, args: [String] = []) throws -> (Process, UInt16) {
    let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ftp_server.py")
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    p.arguments = ["-I", script.path, root.path] + args
    let out = Pipe()
    p.standardOutput = out
    try p.run()
    var text = ""
    while !text.contains("\n") {
        let d = out.fileHandleForReading.availableData
        if d.isEmpty { break }
        text += String(decoding: d, as: UTF8.self)
    }
    guard let port = UInt16(text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
        p.terminate()
        throw AppError("o servidor FTP de teste não ligou")
    }
    return (p, port)
}

private func ftpServerTests(tmp: URL) throws {
    let fm = FileManager.default
    let root = tmp.appendingPathComponent("xbox")
    for d in ["Hdd1/Games", "Usb0"] { try fm.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true) }
    let (server, port) = try startServer(root: root)
    defer { server.terminate() }

    // login: o errado não serve, mas com tryDefaults entra com o de fábrica do Aurora
    let wrong = FTPClient(host: "127.0.0.1", port: port, user: "admin", password: "123")
    wrong.timeout = 5
    var refused = ""
    do { try wrong.connect(tryDefaults: false) } catch { refused = error.localizedDescription }
    check(refused.contains("Usuário ou senha"), "ftp: senha errada é recusada (\(refused))")
    let client = FTPClient(host: "127.0.0.1", port: port, user: "admin", password: "123")
    client.timeout = 5
    try client.connect()
    check(client.isConnected && client.user == "xboxftp" && client.password == "xboxftp", "ftp: entra com o usuário de fábrica")
    check(client.banner == "Bem-vindo · Aurora FTP pronto", "ftp: banner de várias linhas (\(client.banner))")
    check(try client.pwd() == "/", "ftp: PWD")

    // PASV com IP errado: o cliente usa o do controle
    let rootList = try client.list("/")
    check(rootList.map(\.name) == ["Hdd1", "Usb0"] && rootList.allSatisfy(\.isDir), "ftp: lista a raiz (\(rootList.map(\.name)))")

    var closed = ""
    do { _ = try TCPSocket(host: "127.0.0.1", port: 1, timeout: 2) } catch { closed = error.localizedDescription }
    check(closed.contains("recusou"), "ftp: porta fechada dá mensagem clara (\(closed))")

    // enviar uma pasta de jogo
    let game = tmp.appendingPathComponent("mac/Halo 3")
    let content = game.appendingPathComponent("4D5307E6/00007000")
    try fm.createDirectory(at: content, withIntermediateDirectories: true)
    let xex = Data((0..<5000).map { UInt8($0 % 251) })
    let part = Data((0..<3_000_000).map { UInt8(($0 * 7) % 253) })
    try xex.write(to: game.appendingPathComponent("default.xex"))
    try part.write(to: content.appendingPathComponent("ABCDEF0123456789ABCD"))
    try Data(count: 3).write(to: game.appendingPathComponent(".DS_Store"))
    let plan = try FTPTransfer.uploadPlan([game], to: "/Hdd1/Games")
    let progress = FTPProgress()
    let sent = try client.upload(plan, progress: progress, cancel: CancelFlag())
    check(sent.sent == 2 && sent.skipped == 0, "ftp: enviou 2 arquivos (\(sent))")
    check(progress.bytes.bytes == Int64(xex.count + part.count) && progress.total == Int64(xex.count + part.count) && progress.count == 2,
          "ftp: progresso do envio (\(progress.bytes.bytes))")
    let onXbox = root.appendingPathComponent("Hdd1/Games/Halo 3")
    check((try? Data(contentsOf: onXbox.appendingPathComponent("default.xex"))) == xex
          && (try? Data(contentsOf: onXbox.appendingPathComponent("4D5307E6/00007000/ABCDEF0123456789ABCD"))) == part,
          "ftp: os arquivos chegaram iguais")
    check(!fm.fileExists(atPath: onXbox.appendingPathComponent(".DS_Store").path), "ftp: .DS_Store não foi para o Xbox")

    // mandar de novo: o arquivo grande que já está lá é pulado, o pequeno vai de novo
    let again = try client.upload(plan, progress: FTPProgress(), cancel: CancelFlag())
    check(again.sent == 1 && again.skipped == 1, "ftp: mandar de novo continua de onde parou (\(again))")

    // um arquivo pela metade no Xbox é mandado de novo
    try part.prefix(1_500_000).write(to: onXbox.appendingPathComponent("4D5307E6/00007000/ABCDEF0123456789ABCD"))
    let resumed = try client.upload(plan, progress: FTPProgress(), cancel: CancelFlag())
    check(resumed.sent == 2 && (try? Data(contentsOf: onXbox.appendingPathComponent("4D5307E6/00007000/ABCDEF0123456789ABCD"))) == part,
          "ftp: arquivo incompleto no Xbox é mandado de novo")

    // um arquivo com o nome de uma pasta que já existe
    let clash = tmp.appendingPathComponent("mac/Usb0")
    try Data(count: 1).write(to: clash)
    var clashError = ""
    do { try client.upload(try FTPTransfer.uploadPlan([clash], to: "/"), progress: FTPProgress(), cancel: CancelFlag()) }
    catch { clashError = error.localizedDescription }
    check(clashError.contains("pasta chamada Usb0"), "ftp: não sobrescreve pasta com arquivo (\(clashError))")

    // baixar a pasta de volta
    let listing = try client.list("/Hdd1/Games")
    check(listing.map(\.name) == ["Halo 3"], "ftp: lista a pasta de jogos")
    let dest = tmp.appendingPathComponent("baixado")
    try fm.createDirectory(at: dest, withIntermediateDirectories: true)
    let dplan = try client.downloadPlan(listing, in: "/Hdd1/Games", to: dest, cancel: CancelFlag())
    check(dplan.filter { !$0.isDir }.count == 2 && dplan.first?.isDir == true, "ftp: plano de download (\(dplan.map(\.remote)))")
    let dprog = FTPProgress()
    let got = try client.download(dplan, progress: dprog, cancel: CancelFlag())
    check(got.received == 2 && dprog.bytes.bytes == Int64(xex.count + part.count), "ftp: baixou 2 arquivos (\(got))")
    check((try? Data(contentsOf: dest.appendingPathComponent("Halo 3/default.xex"))) == xex
          && (try? Data(contentsOf: dest.appendingPathComponent("Halo 3/4D5307E6/00007000/ABCDEF0123456789ABCD"))) == part,
          "ftp: os arquivos baixados são iguais")
    let gotAgain = try client.download(dplan, progress: FTPProgress(), cancel: CancelFlag())
    check(gotAgain.received == 1 && gotAgain.skipped == 1, "ftp: baixar de novo pula o arquivo grande (\(gotAgain))")

    // pastas, renomear e apagar
    try client.makeDirectories("/Usb0/Games/Novo/Sub")
    check(fm.fileExists(atPath: root.appendingPathComponent("Usb0/Games/Novo/Sub").path), "ftp: cria as pastas que faltam")
    try client.makeDirectories("/Usb0/Games/Novo/Sub")
    check(true, "ftp: criar pastas que já existem não dá erro")
    try client.rename("/Hdd1/Games/Halo 3/default.xex", to: "/Hdd1/Games/Halo 3/renomeado.xex")
    check(try client.list("/Hdd1/Games/Halo 3").contains { $0.name == "renomeado.xex" }, "ftp: renomeia")
    var renameError = ""
    do { try client.rename("/Hdd1/nao-existe", to: "/Hdd1/x") } catch { renameError = error.localizedDescription }
    check(renameError.contains("Não foi possível renomear"), "ftp: renomear o que não existe dá erro")
    try client.deleteRecursively("/Hdd1/Games/Halo 3", isDir: true)
    let afterDelete = try client.list("/Hdd1/Games")
    check(!fm.fileExists(atPath: onXbox.path) && afterDelete.isEmpty, "ftp: apaga a pasta com tudo dentro")
    var cwdError = ""
    do { _ = try client.list("/Hdd1/nao-existe") } catch { cwdError = error.localizedDescription }
    check(cwdError.contains("Não foi possível abrir /Hdd1/nao-existe"), "ftp: abrir pasta que não existe dá erro (\(cwdError))")

    // o Xbox derrubou a conexão parada: ensureConnected conecta de novo
    _ = try? client.command("XDRP")
    try client.ensureConnected()
    check(try client.list("/").count == 2, "ftp: reconecta depois que a conexão caiu")

    // busca na rede: acha o servidor local pelo banner
    let found = FTPDiscovery.scan(["127.0.0.1"], port: port, timeout: 1)
    check(found.count == 1 && found.first?.looksLikeXbox == true, "ftp: a busca acha o FTP e lê o banner (\(found))")
    check(FTPDiscovery.scan(["127.0.0.1"], port: 1, timeout: 0.5).isEmpty, "ftp: a busca ignora porta fechada")
    client.disconnect()
    check(!client.isConnected, "ftp: desconecta")

    try ftpCancelTest(tmp: tmp)
    try ftpDOSTest(tmp: tmp)
    for style in ["unix", "dos"] { try ftpLibraryServerTest(tmp: tmp, style: style) }
    try ftpPackageInstallTest(tmp: tmp)
}

/// Cancelar no meio do envio apaga o pedaço que ficou no Xbox.
private func ftpCancelTest(tmp: URL) throws {
    let fm = FileManager.default
    let root = tmp.appendingPathComponent("xbox-lento")
    try fm.createDirectory(at: root.appendingPathComponent("Usb0"), withIntermediateDirectories: true)
    let (server, port) = try startServer(root: root, args: ["unix", "slow"])
    defer { server.terminate() }
    let client = FTPClient(host: "127.0.0.1", port: port, user: "xboxftp", password: "xboxftp")
    client.timeout = 5
    try client.connect()
    let big = tmp.appendingPathComponent("grande.bin")
    try Data(count: 24_000_000).write(to: big)
    let plan = try FTPTransfer.uploadPlan([big], to: "/Usb0")
    let progress = FTPProgress()
    let flag = CancelFlag()
    var outcome: Error?
    let done = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        do { try client.upload(plan, progress: progress, cancel: flag) } catch { outcome = error }
        done.signal()
    }
    let deadline = Date().addingTimeInterval(20)
    while progress.bytes.bytes < 2_000_000 && Date() < deadline { usleep(20_000) }
    flag.cancel()
    _ = done.wait(timeout: .now() + 20)
    check(outcome is CancellationError, "ftp: cancelar no meio para o envio (\(String(describing: outcome)))")
    usleep(300_000)
    check(!fm.fileExists(atPath: root.appendingPathComponent("Usb0/grande.bin").path), "ftp: o pedaço enviado é apagado do Xbox")
    check(client.isConnected && (try? client.list("/Usb0")) != nil, "ftp: continua conectado depois de cancelar")
    client.disconnect()
}

/// Servidor com listagem no formato DOS (alguns dashboards usam).
private func ftpDOSTest(tmp: URL) throws {
    let fm = FileManager.default
    let root = tmp.appendingPathComponent("xbox-dos")
    try fm.createDirectory(at: root.appendingPathComponent("Hdd1/Games"), withIntermediateDirectories: true)
    try Data(count: 1234).write(to: root.appendingPathComponent("Hdd1/launch.ini"))
    let (server, port) = try startServer(root: root, args: ["dos"])
    defer { server.terminate() }
    let client = FTPClient(host: "127.0.0.1", port: port, user: "xboxftp", password: "xboxftp")
    client.timeout = 5
    try client.connect()
    let list = try client.list("/Hdd1")
    check(list.map(\.name) == ["Games", "launch.ini"] && list[0].isDir && list[1].size == 1234, "ftp: servidor DOS (\(list))")
    client.disconnect()
}

// MARK: - Jogos instalados (biblioteca)

/// O começo de um default.xex: cabeçalho XEX2 com o campo de execução (Title ID, Media ID, disco).
func testXEX(titleID: UInt32, mediaID: UInt32, disc: UInt8 = 1, of count: UInt8 = 1, executionAt: UInt32 = 0x20, size: Int = 0x3000) -> Data {
    func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
    var b = [UInt8](repeating: 0, count: max(size, Int(executionAt) + 24))
    let head = Array("XEX2".utf8) + be32(1) + be32(UInt32(b.count)) + be32(0) + be32(0) + be32(1) + be32(0x0004_0006) + be32(executionAt)
    b.replaceSubrange(0..<head.count, with: head)
    let exec = be32(mediaID) + be32(0x2000) + be32(0) + be32(titleID) + [0, 0, disc, count] + be32(0)
    b.replaceSubrange(Int(executionAt)..<(Int(executionAt) + exec.count), with: exec)
    return Data(b)
}

private func ftpLibraryTests() {
    check(FTPGameScan.normalizedFolder("Hdd1:\\Put_Games_Here\\") == "/Hdd1/Put_Games_Here", "biblioteca: caminho do jeito do Xbox 360")
    check(FTPGameScan.normalizedFolder(" Hdd1/Games/ ") == "/Hdd1/Games" && FTPGameScan.normalizedFolder("/Usb0//Jogos") == "/Usb0/Jogos",
          "biblioteca: caminho com / a mais")
    check(FTPGameScan.normalizedFolder("") == "/" && FTPGameScan.normalizedFolder("Hdd1:") == "/Hdd1", "biblioteca: raiz e disco")

    // árvore falsa: GOD de 2 discos, XBLA, jogo extraído, DLC (não é jogo), pasta .data e pasta funda demais
    let dir = { (name: String) in FTPEntry(name: name, isDir: true, size: 0, date: "") }
    let file = { (name: String, size: Int64) in FTPEntry(name: name, isDir: false, size: size, date: "") }
    var deep = "/Hdd1/Put_Games_Here/Fundo"
    var tree: [String: [FTPEntry]] = [
        "/Hdd1/Put_Games_Here": [dir("Halo 3"), dir("Castle Crashers"), dir("Forza (extraído)"), dir("DLC"), dir("Fundo"), file("leia.txt", 10)],
        "/Hdd1/Put_Games_Here/Halo 3": [dir("4D5307E6")],
        "/Hdd1/Put_Games_Here/Halo 3/4D5307E6": [dir("00007000")],
        "/Hdd1/Put_Games_Here/Halo 3/4D5307E6/00007000": [dir("AAAA.data"), dir("BBBB.data"), file("AAAA", 0xB000), file("BBBB", 0xB000)],
        "/Hdd1/Put_Games_Here/Castle Crashers": [dir("58410A0E")],
        "/Hdd1/Put_Games_Here/Castle Crashers/58410A0E": [dir("000D0000")],
        "/Hdd1/Put_Games_Here/Castle Crashers/58410A0E/000D0000": [file("CCCC", 50_000_000)],
        "/Hdd1/Put_Games_Here/Forza (extraído)": [dir("media"), file("default.xex", 9_000_000)],
        "/Hdd1/Put_Games_Here/DLC": [dir("4D530910")],
        "/Hdd1/Put_Games_Here/DLC/4D530910": [dir("00000002")],
        "/Hdd1/Put_Games_Here/DLC/4D530910/00000002": [file("DDDD", 0xB000)],
    ]
    for level in 0..<8 {
        tree[deep] = [dir("n\(level)")] + (level == 7 ? [file("default.xex", 100)] : [])
        deep += "/n\(level)"
    }
    var listed: [String] = []
    let list: (String) throws -> [FTPEntry] = { path in
        listed.append(path)
        guard let e = tree[path] else { throw AppError("Não foi possível abrir \(path)") }
        return e
    }
    guard let r = try? FTPGameScan.find(in: "/Hdd1/Put_Games_Here", list: list) else { check(false, "biblioteca: a busca falhou"); return }
    let byName = Dictionary(r.games.map { ($0.folderName, $0) }, uniquingKeysWith: { a, _ in a })
    check(r.games.count == 3 && !r.truncated, "biblioteca: acha GOD, XBLA e extraído; DLC e pasta funda demais ficam de fora (\(r.games.map(\.folderName)))")
    let halo = byName["Halo 3"]
    check(halo?.kind == .package(0x7000) && halo?.titleID == "4D5307E6" && halo?.files.count == 2 && halo?.discCount == 2
          && halo?.dataFolders == ["/Hdd1/Put_Games_Here/Halo 3/4D5307E6/00007000/AAAA.data", "/Hdd1/Put_Games_Here/Halo 3/4D5307E6/00007000/BBBB.data"],
          "biblioteca: GOD de dois discos com as pastas .data (\(String(describing: halo)))")
    check(byName["Castle Crashers"]?.kind == .package(0xD_0000) && byName["Castle Crashers"]?.size == 50_000_000, "biblioteca: XBLA")
    check(byName["Forza (extraído)"]?.kind == .extracted && byName["Forza (extraído)"]?.files == ["/Hdd1/Put_Games_Here/Forza (extraído)/default.xex"],
          "biblioteca: jogo extraído")
    check(!listed.contains("/Hdd1/Put_Games_Here/Forza (extraído)/media") && !listed.contains { $0.hasSuffix(".data") },
          "biblioteca: não entra no jogo extraído nem nas pastas .data")
    var stopped = false
    let flag = CancelFlag()
    flag.cancel()
    do { _ = try FTPGameScan.find(in: "/Hdd1/Put_Games_Here", list: list, cancel: flag) } catch is CancellationError { stopped = true } catch {}
    check(stopped, "biblioteca: dá para parar a busca")

    // cabeçalhos: nome e ícone do pacote, Title ID do default.xex (também quando o campo está depois dos primeiros 64 KB)
    let icon = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + Array(repeating: 7, count: 40))
    let god = XboxPackage.makeHeader(magic: "CON ", type: 0x7000, titleID: 0x4D5307E6, mediaID: 0x1234ABCD, disc: 1, of: 2,
                                     displayName: "Halo 3", titleName: "Halo 3", thumbnail: icon)
    let files: [String: Data] = [
        "/Hdd1/Put_Games_Here/Halo 3/4D5307E6/00007000/AAAA": god,
        "/Hdd1/Put_Games_Here/Halo 3/4D5307E6/00007000/BBBB": XboxPackage.makeHeader(magic: "CON ", type: 0x7000, titleID: 0x4D5307E6,
                                                                                    mediaID: 0x1234ABCE, disc: 2, of: 2, displayName: "Halo 3",
                                                                                    titleName: "Halo 3", thumbnail: nil),
        "/Hdd1/Put_Games_Here/Forza (extraído)/default.xex": testXEX(titleID: 0x4D53_0910, mediaID: 0x0BAD_F00D, executionAt: 0x12000, size: 0x13000),
    ]
    var reads: [Int] = []
    let head: (String, Int) throws -> Data = { path, n in
        reads.append(n)
        guard let d = files[path] else { throw AppError("sem \(path)") }
        return d.prefix(n)
    }
    tree["/Hdd1/Put_Games_Here/Halo 3/4D5307E6/00007000/AAAA.data"] = [file("Data0000", 100), file("Data0001", 50)]
    tree["/Hdd1/Put_Games_Here/Halo 3/4D5307E6/00007000/BBBB.data"] = [file("Data0000", 25)]
    if let halo {
        let h = FTPGameScan.readDetails(halo, head: head, list: list)
        check(h.name == "Halo 3" && h.mediaID == "1234ABCD" && h.discCount == 2 && h.icon == icon && h.problem == nil,
              "biblioteca: cabeçalho do GOD (\(h.name), \(h.mediaID), \(h.discCount))")
        check(h.size == 0xB000 * 2 + 175, "biblioteca: tamanho soma as pastas .data (\(String(describing: h.size)))")
        check(h.discNumbers == [1, 2], "biblioteca: discos que estão no Xbox 360 (\(h.discNumbers))")
    }
    if let forza = byName["Forza (extraído)"] {
        reads = []
        let f = FTPGameScan.readDetails(forza, head: head, list: list)
        check(f.titleID == "4D530910" && f.mediaID == "0BADF00D" && reads == [64 * 1024, 0x13000],
              "biblioteca: Title ID do default.xex, lendo mais quando o campo está longe (\(f.titleID), \(reads))")
    }
    // desinstalar: o que sai e até onde as pastas vazias saem
    let games = "/Hdd1/Put_Games_Here"
    if let halo {
        let p = FTPGameScan.uninstallPlan(halo, root: games)
        let god = games + "/Halo 3/4D5307E6/00007000"
        check(p?.items == [.init(path: god + "/AAAA", isDir: false), .init(path: god + "/BBBB", isDir: false),
                           .init(path: god + "/AAAA.data", isDir: true), .init(path: god + "/BBBB.data", isDir: true)]
              && p?.emptyFolders == [god, games + "/Halo 3/4D5307E6", games + "/Halo 3"],
              "desinstalar: os dois discos, as pastas .data e as pastas vazias até a pasta dos jogos (\(String(describing: p)))")
        check(FTPGameScan.uninstallPlan(halo, root: god)?.emptyFolders == [], "desinstalar: a pasta escaneada nunca sai")
        check(FTPGameScan.uninstallPlan(halo, root: "/")?.emptyFolders.last == games, "desinstalar: o disco (/Hdd1) nunca sai")
        check(FTPGameScan.uninstallPlan(halo, root: "/Usb0/Games") == nil, "desinstalar: jogo fora da pasta escaneada, nada")
    }
    if let forza = byName["Forza (extraído)"] {
        let p = FTPGameScan.uninstallPlan(forza, root: games)
        check(p?.items == [.init(path: games + "/Forza (extraído)", isDir: true)] && p?.emptyFolders == [],
              "desinstalar: jogo extraído sai com a pasta (\(String(describing: p)))")
        check(FTPGameScan.uninstallPlan(forza, root: forza.folder) == nil, "desinstalar: a pasta escaneada é a do jogo, nada")
    }

    // mandar jogos: caminhos no Xbox 360 e o plano com as pastas que levam até lá
    let dummy = FTPClient(host: "127.0.0.1", user: "x", password: "x")
    let target = FTPTarget(client: dummy, root: "/Hdd1/Put_Games_Here")
    check(target.drive == "/Hdd1" && target.gameDir("Halo 3", titleID: "4D5307E6") == "/Hdd1/Put_Games_Here/Halo 3/4D5307E6"
          && target.contentDir(profile: "0000000000000000", titleID: "4D530910") == "/Hdd1/Content/0000000000000000/4D530910",
          "mandar: pasta do jogo e Content no mesmo disco do Xbox 360")
    let base = URL(fileURLWithPath: "/tmp/GOD/4D5307E6")
    let send = FTPTransfer.sendPlan([FileCopier.Item(rel: "00007000", isDir: true, size: 0),
                                     FileCopier.Item(rel: "00007000/ABCD", isDir: false, size: 10),
                                     FileCopier.Item(rel: "00007000/ABCD.data", isDir: true, size: 0),
                                     FileCopier.Item(rel: "00007000/ABCD.data/Data0000", isDir: false, size: 99,
                                                     src: URL(fileURLWithPath: "/outro/Data0000"))],
                                    from: base, to: "/Hdd1/Put_Games_Here/Halo 3/4D5307E6")
    check(send.filter(\.isDir).map(\.remote) == ["/Hdd1/Put_Games_Here", "/Hdd1/Put_Games_Here/Halo 3", "/Hdd1/Put_Games_Here/Halo 3/4D5307E6",
                                                 "/Hdd1/Put_Games_Here/Halo 3/4D5307E6/00007000", "/Hdd1/Put_Games_Here/Halo 3/4D5307E6/00007000/ABCD.data"],
          "mandar: cria as pastas de cima para baixo, sem o disco (\(send.filter(\.isDir).map(\.remote)))")
    check(send.first { $0.remote.hasSuffix("/ABCD") }?.local.path == "/tmp/GOD/4D5307E6/00007000/ABCD"
          && send.first { $0.remote.hasSuffix("Data0000") }?.local.path == "/outro/Data0000" && send.first { $0.remote.hasSuffix("Data0000") }?.size == 99,
          "mandar: cada arquivo sai do lugar certo no Mac")
    check(FTPTransfer.uploadProblem(send) == nil, "mandar: o plano de um jogo GOD passa nas regras do Xbox 360")

    let broken = XboxGame(id: "x", folder: "/Hdd1/Put_Games_Here/Quebrado/4D530000", kind: .package(0x7000), titleID: "4D530000",
                          name: "", files: ["/nao/existe"])
    let b = FTPGameScan.readDetails(broken, head: head, list: list)
    check(b.problem != nil && b.name == "Quebrado", "biblioteca: pacote que não abre fica com o nome da pasta e o aviso")
}

/// A busca de jogos de ponta a ponta no servidor local, lendo só o começo dos arquivos.
private func ftpLibraryServerTest(tmp: URL, style: String) throws {
    let fm = FileManager.default
    let root = tmp.appendingPathComponent("xbox-jogos-\(style)")
    let games = root.appendingPathComponent("Hdd1/Put_Games_Here")
    let god = games.appendingPathComponent("Halo 3/4D5307E6/00007000")
    try fm.createDirectory(at: god.appendingPathComponent("ABCDEF0123.data"), withIntermediateDirectories: true)
    try XboxPackage.makeHeader(magic: "CON ", type: 0x7000, titleID: 0x4D5307E6, mediaID: 0x1234ABCD, displayName: "Halo 3", titleName: "Halo 3")
        .write(to: god.appendingPathComponent("ABCDEF0123"))
    try Data(count: 3_000_000).write(to: god.appendingPathComponent("ABCDEF0123.data/Data0000"))
    // XBLA de 6 MB: só o cabeçalho é lido, o resto fica no Xbox 360
    var xbla = XboxPackage.makeHeader(type: 0xD_0000, titleID: 0x58410A0E, displayName: "Castle Crashers", titleName: "Castle Crashers")
    xbla.append(Data(count: 6_000_000))
    let xblaDir = games.appendingPathComponent("Castle Crashers/58410A0E/000D0000")
    try fm.createDirectory(at: xblaDir, withIntermediateDirectories: true)
    try xbla.write(to: xblaDir.appendingPathComponent("0123456789ABCDEF"))
    let extracted = games.appendingPathComponent("Forza 2")
    try fm.createDirectory(at: extracted, withIntermediateDirectories: true)
    var xex = testXEX(titleID: 0x4D53_0910, mediaID: 0x0BAD_F00D)
    xex.append(Data(count: 5_000_000))
    try xex.write(to: extracted.appendingPathComponent("default.xex"))

    let (server, port) = try startServer(root: root, args: [style])
    defer { server.terminate() }
    let client = FTPClient(host: "127.0.0.1", port: port, user: "xboxftp", password: "xboxftp")
    client.timeout = 5
    try client.connect()
    defer { client.disconnect() }

    let started = Date()
    let found = try FTPGameScan.find(in: FTPGameScan.defaultFolder, list: { try client.list($0) })
    let details = found.games.map { FTPGameScan.readDetails($0, head: { try client.head($0, maxBytes: $1) }, list: { try client.list($0) }) }
    let names = details.map(\.name).sorted()
    check(names == ["Castle Crashers", "Forza 2", "Halo 3"] && details.allSatisfy { $0.problem == nil },
          "biblioteca (\(style)): acha os três jogos no servidor (\(names), \(details.compactMap(\.problem)))")
    let halo = details.first { $0.name == "Halo 3" }
    check(halo?.titleID == "4D5307E6" && halo?.size == Int64(0xA000 + 3_000_000), "biblioteca (\(style)): GOD com tamanho (\(String(describing: halo?.size)))")
    check(details.first { $0.name == "Forza 2" }?.titleID == "4D530910", "biblioteca (\(style)): Title ID do jogo extraído")
    check(Date().timeIntervalSince(started) < 4, "biblioteca (\(style)): lê só o começo dos arquivos grandes, sem esperar (\(Date().timeIntervalSince(started)) s)")
    // a conexão continua boa depois das leituras interrompidas
    check(try client.list("/Hdd1").map(\.name) == ["Put_Games_Here"], "biblioteca (\(style)): a conexão segue boa depois de ler só o começo")
    let small = try client.head("/Hdd1/Put_Games_Here/Halo 3/4D5307E6/00007000/ABCDEF0123", maxBytes: 1 << 20)
    check(small.count == 0xA000, "biblioteca (\(style)): arquivo menor que o pedido vem inteiro (\(small.count))")
    check(try client.list("/").count == 1, "biblioteca (\(style)): e a conexão segue boa")

    // desinstalar: o GOD sai com as pastas; o XBLA deixa a pasta do nome, que tem outra coisa; o extraído sai inteiro
    try Data("capa".utf8).write(to: games.appendingPathComponent("Castle Crashers/capa.jpg"))
    for name in ["Halo 3", "Castle Crashers", "Forza 2"] {
        guard let game = details.first(where: { $0.name == name }), let plan = FTPGameScan.uninstallPlan(game, root: FTPGameScan.defaultFolder) else {
            check(false, "desinstalar (\(style)): sem plano para \(name)"); continue
        }
        try client.uninstall(plan)
    }
    let left = (try? fm.contentsOfDirectory(atPath: games.path))?.sorted()
    check(left == ["Castle Crashers"] && (try? fm.contentsOfDirectory(atPath: games.appendingPathComponent("Castle Crashers").path)) == ["capa.jpg"],
          "desinstalar (\(style)): só ficou a pasta com outra coisa dentro (\(String(describing: left)))")
    // de novo (desinstalação interrompida antes): o que já saiu é pulado
    if let halo, let plan = FTPGameScan.uninstallPlan(halo, root: FTPGameScan.defaultFolder) {
        var failed: Error?
        do { try client.uninstall(plan) } catch { failed = error }
        check(failed == nil, "desinstalar (\(style)): de novo não dá erro (\(String(describing: failed)))")
    }
    check(try client.list(FTPGameScan.defaultFolder).map(\.name) == ["Castle Crashers"], "desinstalar (\(style)): a conexão segue boa")
}

/// Instalar um pacote (o Bad Avatar HDD) na raiz de um disco do Xbox 360.
private func ftpPackageInstallTest(tmp: URL) throws {
    let dir = { (name: String) in FTPEntry(name: name, isDir: true, size: 0, date: "") }
    let file = { (name: String) in FTPEntry(name: name, isDir: false, size: 1, date: "") }
    check(FTPPackageInstall.drives([dir("Flash"), dir("Game"), dir("Usb1"), dir("HddX"), dir("Usb0"), dir("SysExt"), dir("Mu0"), dir("Hdd1"), file("Hdd2")])
          == ["Hdd1", "Mu0", "Usb0", "Usb1"], "bad avatar: discos sem Flash, Game e partições do sistema, com o Hdd1 primeiro")
    check(FTPPackageInstall.preferredDrive(["Usb0", "HDD1"]) == "HDD1" && FTPPackageInstall.preferredDrive(["Usb0"]) == "Usb0"
          && FTPPackageInstall.preferredDrive([]) == "Hdd1", "bad avatar: o Hdd1 vem escolhido")

    let fm = FileManager.default
    // o pacote, com lixo do macOS
    let pkgDir = tmp.appendingPathComponent("Bad Avatar HDD")
    func put(_ rel: String, _ size: Int, in base: URL) throws {
        let url = base.appendingPathComponent(rel)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: size).write(to: url)
    }
    try put("launch.ini", 300, in: pkgDir)
    try put("Aurora/Aurora.xex", 2_000_000, in: pkgDir)
    try put("Aurora/User/Data/settings.db", 4000, in: pkgDir)
    try put("BU/default.xex", 50_000, in: pkgDir)
    try put("Content/E0002FF78DFBDE7B/FFFE07D1/00010000/E0002FF78DFBDE7B", 9000, in: pkgDir)
    try put(".DS_Store", 10, in: pkgDir)
    try put("Aurora/._Aurora.xex", 10, in: pkgDir)
    let pkg = try ExploitPackage.load(pkgDir)
    check(pkg.files.count == 5, "bad avatar: o pacote sem o lixo do macOS (\(pkg.files.map(\.rel)))")

    // o Xbox 360: Hdd1 com um Aurora antigo em "aurora" (minúsculas) e as configurações de quem usa
    let root = tmp.appendingPathComponent("xbox-bad-avatar")
    try put("Hdd1/aurora/Aurora.xex", 1_500_000, in: root)
    try put("Hdd1/aurora/User/Data/settings.db", 7777, in: root)
    try put("Hdd1/Games/leia.txt", 5, in: root)
    try fm.createDirectory(at: root.appendingPathComponent("Usb0"), withIntermediateDirectories: true)
    try fm.createDirectory(at: root.appendingPathComponent("Flash"), withIntermediateDirectories: true)

    let (server, port) = try startServer(root: root)
    defer { server.terminate() }
    let client = FTPClient(host: "127.0.0.1", port: port, user: "xboxftp", password: "xboxftp")
    client.timeout = 5
    try client.connect()
    defer { client.disconnect() }

    check(FTPPackageInstall.drives(try client.list("/")) == ["Hdd1", "Usb0"], "bad avatar: discos do servidor")
    var listed: [String] = []
    let list: (String) throws -> [FTPEntry] = { listed.append($0); return try client.list($0) }
    let state = try FTPPackageInstall.remoteState(pkg, on: "/Hdd1", list: list)
    var status = FTPPackageInstall.status(pkg, state)
    check(state.folders.contains("games") && state.folders.contains("aurora/user/data")
          && FTPPackageInstall.missingFolders(["Put_Games_Here", "GAMES"], in: state) == ["Put_Games_Here"],
          "bad avatar: sabe quais pastas existem (\(state.folders.sorted()))")
    check(Set(status.missing) == ["launch.ini", "BU/default.xex", "Content/E0002FF78DFBDE7B/FFFE07D1/00010000/E0002FF78DFBDE7B"]
          && status.outdated == ["Aurora/Aurora.xex"] && status.keptUserData == 1,
          "bad avatar: falta o resto, o Aurora.xex mudou, as configurações ficam (\(status))")
    check(!listed.contains("/Hdd1/BU") && !listed.contains { $0.hasPrefix("/Hdd1/Content") },
          "bad avatar: não lista pastas que não existem no Xbox 360 (\(listed))")

    let plan = FTPPackageInstall.plan(pkg, status: status, drive: "Hdd1", folders: ["Put_Games_Here"])
    check(plan.first?.remote == "/Hdd1/Put_Games_Here" && plan.first?.isDir == true, "bad avatar: a pasta dos jogos vai primeiro no plano")
    check(FTPTransfer.uploadProblem(plan) == nil && !plan.contains { $0.remote.contains("DS_Store") || $0.remote.contains("._") }
          && !plan.contains { $0.remote.hasSuffix("settings.db") }, "bad avatar: o plano não leva lixo nem as configurações")
    _ = try client.upload(plan, progress: FTPProgress(), cancel: CancelFlag())
    let hdd = root.appendingPathComponent("Hdd1")
    func size(_ rel: String) -> Int? { (try? fm.attributesOfItem(atPath: hdd.appendingPathComponent(rel).path))?[.size] as? Int }
    check(size("aurora/Aurora.xex") == 2_000_000 && size("aurora/User/Data/settings.db") == 7777 && size("launch.ini") == 300
          && size("Content/E0002FF78DFBDE7B/FFFE07D1/00010000/E0002FF78DFBDE7B") == 9000 && size("Games/leia.txt") == 5
          && fm.fileExists(atPath: hdd.appendingPathComponent("Put_Games_Here").path),
          "bad avatar: instalou na raiz do Hdd1, na pasta aurora que já existia, sem mexer nas configurações nem no resto")
    let after = try FTPPackageInstall.remoteState(pkg, on: "/Hdd1", list: { try client.list($0) })
    status = FTPPackageInstall.status(pkg, after)
    check(status.isComplete && status.toCopy == 0 && status.keptUserData == 1 && FTPPackageInstall.missingFolders(["Put_Games_Here"], in: after).isEmpty,
          "bad avatar: depois de instalar, nada para mandar e a pasta dos jogos existe (\(status))")

    // outro disco
    status = FTPPackageInstall.status(pkg, try FTPPackageInstall.remoteState(pkg, on: "/Usb0", list: { try client.list($0) }))
    check(!status.isInstalled && status.toCopy == 5, "bad avatar: no Usb0 vai tudo")
    _ = try client.upload(FTPPackageInstall.plan(pkg, status: status, drive: "Usb0"), progress: FTPProgress(), cancel: CancelFlag())
    check((try? fm.attributesOfItem(atPath: root.appendingPathComponent("Usb0/Aurora/User/Data/settings.db").path))?[.size] as? Int == 4000,
          "bad avatar: instalou no Usb0, com as configurações do pacote (não tinha nenhuma lá)")
}
