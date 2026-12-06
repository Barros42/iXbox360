// Cliente FTP para o servidor do Aurora/Freestyle no Xbox 360, e a busca do Xbox 360 na rede local.
// Uma conexão só (o FTP do Xbox 360 aguenta pouco ao mesmo tempo), modo passivo, binário.
// Só depende do Foundation, para poder ser testado fora do app.

import Foundation

// MARK: - Socket TCP

/// Socket TCP bloqueante com tempo limite para conectar, ler e gravar.
final class TCPSocket: @unchecked Sendable {
    private(set) var fd: Int32 = -1

    init(host: String, port: UInt16, timeout: TimeInterval) throws {
        var hints = addrinfo(ai_flags: 0, ai_family: AF_INET, ai_socktype: SOCK_STREAM, ai_protocol: IPPROTO_TCP,
                             ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &res) == 0, let info = res else {
            throw AppError(String(localized: "Endereço inválido: \(host)"))
        }
        defer { freeaddrinfo(res) }
        fd = socket(info.pointee.ai_family, info.pointee.ai_socktype, info.pointee.ai_protocol)
        guard fd >= 0 else { throw AppError(String(localized: "Não foi possível abrir a conexão")) }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))

        // conecta sem bloquear, esperando no máximo `timeout`
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        let r = connect(fd, info.pointee.ai_addr, info.pointee.ai_addrlen)
        if r != 0 && errno != EINPROGRESS { let e = errno; close(); throw Self.connectError(e, host) }
        if r != 0 {
            var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let n = poll(&p, 1, Int32(timeout * 1000))
            if n <= 0 { close(); throw AppError(String(localized: "O Xbox 360 (\(host)) não respondeu")) }
            var err: Int32 = 0
            var len = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len)
            if err != 0 { close(); throw Self.connectError(err, host) }
        }
        _ = fcntl(fd, F_SETFL, flags & ~O_NONBLOCK)
        setTimeout(timeout)
    }

    private static func connectError(_ e: Int32, _ host: String) -> AppError {
        switch e {
        case ECONNREFUSED: return AppError(String(localized: "\(host) recusou a conexão: o FTP do Aurora está ligado?"))
        case EHOSTUNREACH, ENETUNREACH: return AppError(String(localized: "\(host) não está na rede (ou o macOS bloqueou o acesso à rede local)"))
        case ETIMEDOUT: return AppError(String(localized: "O Xbox 360 (\(host)) não respondeu"))
        default: return AppError(String(localized: "Não foi possível conectar em \(host): \(String(cString: strerror(e)))"))
        }
    }

    func setTimeout(_ seconds: TimeInterval) {
        var tv = timeval(tv_sec: Int(seconds), tv_usec: Int32((seconds - Double(Int(seconds))) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    func send(_ data: Data) throws {
        try data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            var sent = 0
            while sent < buf.count {
                let n = Darwin.send(fd, buf.baseAddress! + sent, buf.count - sent, 0)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw errno == EAGAIN ? AppError(String(localized: "O Xbox 360 parou de responder")) : AppError(String(localized: "A conexão caiu: \(String(cString: strerror(errno)))"))
                }
                sent += n
            }
        }
    }

    /// Até `max` bytes; vazio quando o outro lado fechou.
    func receive(max: Int = 64 * 1024) throws -> Data {
        var buf = [UInt8](repeating: 0, count: max)
        while true {
            let n = recv(fd, &buf, max, 0)
            if n >= 0 { return Data(buf[0..<n]) }
            if errno == EINTR { continue }
            throw errno == EAGAIN ? AppError(String(localized: "O Xbox 360 parou de responder")) : AppError(String(localized: "A conexão caiu: \(String(cString: strerror(errno)))"))
        }
    }

    func close() {
        if fd >= 0 { Darwin.close(fd); fd = -1 }
    }

    deinit { close() }
}

// MARK: - Listagem

struct FTPEntry: Equatable, Hashable, Sendable, Identifiable {
    let name: String
    let isDir: Bool
    let size: Int64
    let date: String
    var id: String { name }
}

enum FTPListing {
    /// Lê a resposta do LIST nos dois formatos que os servidores usam: Unix ("drwxr-xr-x 1 root root 0 Jan 01 2000 Games")
    /// e DOS ("12-04-26  05:30PM  <DIR>  Games"). Ignora "." e "..".
    static func parse(_ text: String) -> [FTPEntry] {
        let unix = try! NSRegularExpression(pattern: #"^([dl-])[rwxsStT-]{9}\S*\s+\d+\s+\S+\s+\S+\s+(\d+)\s+(\w{3}\s+\d{1,2}\s+(?:\d{4}|\d{1,2}:\d{2}))\s(.+)$"#)
        // alguns servidores não mandam o grupo
        let unixShort = try! NSRegularExpression(pattern: #"^([dl-])[rwxsStT-]{9}\S*\s+\d+\s+\S+\s+(\d+)\s+(\w{3}\s+\d{1,2}\s+(?:\d{4}|\d{1,2}:\d{2}))\s(.+)$"#)
        let dos = try! NSRegularExpression(pattern: #"^(\d{2}-\d{2}-\d{2,4}\s+\d{1,2}:\d{2}(?:[AP]M)?)\s+(<DIR>|\d+)\s+(.+)$"#, options: [.caseInsensitive])
        var out: [FTPEntry] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            guard !line.isEmpty, !line.lowercased().hasPrefix("total ") else { continue }
            let ns = line as NSString
            let range = NSRange(location: 0, length: ns.length)
            var entry: FTPEntry?
            if let m = unix.firstMatch(in: line, range: range) ?? unixShort.firstMatch(in: line, range: range) {
                var name = ns.substring(with: m.range(at: 4))
                let kind = ns.substring(with: m.range(at: 1))
                if kind == "l", let arrow = name.range(of: " -> ") { name = String(name[..<arrow.lowerBound]) }
                entry = FTPEntry(name: name, isDir: kind == "d", size: Int64(ns.substring(with: m.range(at: 2))) ?? 0,
                                 date: collapseSpaces(ns.substring(with: m.range(at: 3))))
            } else if let m = dos.firstMatch(in: line, range: range) {
                let sizeText = ns.substring(with: m.range(at: 2))
                entry = FTPEntry(name: ns.substring(with: m.range(at: 3)), isDir: sizeText.uppercased() == "<DIR>",
                                 size: Int64(sizeText) ?? 0, date: collapseSpaces(ns.substring(with: m.range(at: 1))))
            }
            // nome com "/" não existe de verdade: seria um jeito de gravar fora da pasta ao baixar
            if let e = entry, e.name != ".", e.name != "..", !e.name.contains("/") { out.append(e) }
        }
        return out.sorted { a, b in
            a.isDir != b.isDir ? a.isDir : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// "Jan  1  2000" → "Jan 1 2000"
    private static func collapseSpaces(_ s: String) -> String {
        s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// "/Hdd1/Games" + "Halo 3" → "/Hdd1/Games/Halo 3"
    static func join(_ dir: String, _ name: String) -> String {
        dir.hasSuffix("/") ? dir + name : dir + "/" + name
    }

    /// "/Hdd1/Games/Halo 3" → "/Hdd1/Games"
    static func parent(_ path: String) -> String {
        let parts = path.split(separator: "/")
        return parts.count <= 1 ? "/" : "/" + parts.dropLast().joined(separator: "/")
    }

    /// O que a pessoa digitou no campo do endereço: "ftp://192.168.0.23:21/" → ("192.168.0.23", 21).
    static func address(_ text: String) -> (host: String, port: Int?) {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = t.range(of: "://") { t = String(t[r.upperBound...]) }
        if let at = t.lastIndex(of: "@") { t = String(t[t.index(after: at)...]) }
        if let slash = t.firstIndex(of: "/") { t = String(t[..<slash]) }
        if t.filter({ $0 == ":" }).count == 1, let colon = t.firstIndex(of: ":") {
            return (String(t[..<colon]), Int(t[t.index(after: colon)...]))
        }
        return (t, nil)
    }

    /// "/Hdd1/Games/Halo 3" → "Halo 3"
    static func name(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? "/"
    }

    /// Nome que dá para criar no Xbox 360: sem barra, sem ser "." ou "..", e sem caracteres que o FATX/FAT32 recusam.
    static func isValidName(_ name: String) -> Bool {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        return !name.isEmpty && name != "." && name != ".." && name.rangeOfCharacter(from: bad) == nil
    }

    /// Resposta do PASV: "227 Entering Passive Mode (192,168,0,23,195,80)" → porta 50000.
    static func passivePort(_ reply: String) -> UInt16? {
        guard let open = reply.firstIndex(of: "("), let close = reply[open...].firstIndex(of: ")") else {
            // alguns servidores mandam sem parênteses
            let nums = reply.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            guard nums.count >= 6 else { return nil }
            return UInt16(clamping: nums[nums.count - 2] * 256 + nums[nums.count - 1])
        }
        let nums = reply[reply.index(after: open)..<close].split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard nums.count == 6 else { return nil }
        return UInt16(clamping: nums[4] * 256 + nums[5])
    }
}

// MARK: - Cliente

struct FTPReply: Sendable {
    let code: Int
    let text: String
    var isOK: Bool { code >= 200 && code < 400 }
}

/// Uma sessão FTP. Os métodos bloqueiam: chame fora da thread principal, um de cada vez (há uma trava).
final class FTPClient: @unchecked Sendable {
    let host: String
    let port: UInt16
    private(set) var user: String
    private(set) var password: String
    private(set) var banner = ""
    var timeout: TimeInterval = 15
    private var control: TCPSocket?
    private var buffer = Data()
    private let lock = NSRecursiveLock()

    /// Usuário/senha de fábrica: Aurora (xboxftp) e Freestyle/XeXDash (xbox).
    static let defaultLogins = [("xboxftp", "xboxftp"), ("xbox", "xbox")]

    init(host: String, port: UInt16 = 21, user: String, password: String) {
        self.host = host
        self.port = port
        self.user = user
        self.password = password
    }

    var isConnected: Bool { lock.lock(); defer { lock.unlock() }; return control != nil }

    /// Conecta e entra. Se o usuário/senha não servir e `tryDefaults`, tenta os de fábrica do Aurora e do Freestyle.
    func connect(tryDefaults: Bool = true) throws {
        lock.lock(); defer { lock.unlock() }
        var logins = [(user, password)]
        if tryDefaults { logins += Self.defaultLogins.filter { $0 != (user, password) } }
        var lastError: Error = AppError(String(localized: "Usuário ou senha do FTP errados"))
        for (u, p) in logins {
            do {
                try open()
                try login(u, p)
                user = u
                password = p
                _ = try command("TYPE I")
                return
            } catch let e as LoginError {
                lastError = AppError(e.message)
                disconnectNow()
            } catch {
                disconnectNow()
                throw error
            }
        }
        throw lastError
    }

    private struct LoginError: Error { let message: String }

    private func open() throws {
        let s = try TCPSocket(host: host, port: port, timeout: min(timeout, 6))
        s.setTimeout(timeout)
        control = s
        buffer = Data()
        let hello = try readReply()
        guard hello.code == 220 else { throw AppError(String(localized: "Não é um servidor FTP (\(hello.text))")) }
        banner = hello.text.replacingOccurrences(of: "\n", with: " · ")
    }

    private func login(_ u: String, _ p: String) throws {
        var r = try command("USER " + u)
        if r.code == 331 || r.code == 332 { r = try command("PASS " + p) }
        guard r.code == 230 || r.code == 202 else { throw LoginError(message: String(localized: "Usuário ou senha do FTP errados (\(r.text))")) }
    }

    func disconnect() {
        lock.lock(); defer { lock.unlock() }
        if control != nil { _ = try? send("QUIT") }
        disconnectNow()
    }

    private func disconnectNow() {
        control?.close()
        control = nil
        buffer = Data()
    }

    /// Se a conexão caiu (o Xbox 360 fecha depois de um tempo parado), conecta de novo.
    func ensureConnected() throws {
        lock.lock(); defer { lock.unlock() }
        if control != nil, (try? command("NOOP"))?.isOK == true { return }
        disconnectNow()
        try connect(tryDefaults: false)
    }

    // MARK: Comandos

    @discardableResult
    func command(_ line: String) throws -> FTPReply {
        lock.lock(); defer { lock.unlock() }
        try send(line)
        return try readReply()
    }

    private func send(_ line: String) throws {
        guard let control else { throw AppError(String(localized: "Sem conexão com o Xbox 360")) }
        try control.send(Data((line + "\r\n").utf8))
    }

    private func readLine() throws -> String {
        guard let control else { throw AppError(String(localized: "Sem conexão com o Xbox 360")) }
        while true {
            if let nl = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[buffer.startIndex..<nl]
                buffer.removeSubrange(buffer.startIndex...nl)
                // o Xbox 360 às vezes manda Latin-1; UTF-8 inválido não pode virar lixo
                let s = String(data: lineData, encoding: .utf8) ?? String(data: lineData, encoding: .isoLatin1) ?? ""
                return s.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            }
            let chunk = try control.receive()
            if chunk.isEmpty { disconnectNow(); throw AppError(String(localized: "O Xbox 360 fechou a conexão")) }
            buffer.append(chunk)
        }
    }

    /// Resposta de uma ou mais linhas ("220-Bem-vindo" … "220 pronto").
    private func readReply() throws -> FTPReply {
        let first = try readLine()
        guard first.count >= 3, let code = Int(first.prefix(3)) else { throw AppError(String(localized: "Resposta estranha do FTP: \(first)")) }
        var text = String(first.dropFirst(4))
        if first.count > 3, first[first.index(first.startIndex, offsetBy: 3)] == "-" {
            while true {
                let line = try readLine()
                if line.hasPrefix("\(code) ") { text += "\n" + line.dropFirst(4); break }
                text += "\n" + (line.hasPrefix("\(code)-") ? String(line.dropFirst(4)) : line)
            }
        }
        return FTPReply(code: code, text: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func expect(_ r: FTPReply, _ what: String) throws {
        guard r.isOK else { throw AppError("\(what): \(r.text.isEmpty ? String(localized: "erro \(r.code)") : r.text)") }
    }

    /// Abre a conexão de dados (modo passivo). Usa o IP do controle: o PASV de alguns servidores dá um IP errado.
    private func openData() throws -> TCPSocket {
        let r = try command("PASV")
        guard r.code == 227, let p = FTPListing.passivePort(r.text) else { throw AppError(String(localized: "O Xbox 360 não aceitou o modo passivo (\(r.text))")) }
        let s = try TCPSocket(host: host, port: p, timeout: 6)
        s.setTimeout(timeout)
        return s
    }

    func pwd() throws -> String {
        let r = try command("PWD")
        try expect(r, "PWD")
        if let a = r.text.firstIndex(of: "\""), let b = r.text[r.text.index(after: a)...].firstIndex(of: "\"") {
            return String(r.text[r.text.index(after: a)..<b])
        }
        return "/"
    }

    /// Lista uma pasta (entra nela antes: o FTP do Xbox 360 nem sempre aceita caminho no LIST).
    func list(_ path: String) throws -> [FTPEntry] {
        lock.lock(); defer { lock.unlock() }
        try expect(try command("CWD " + path), String(localized: "Não foi possível abrir \(path)"))
        let data = try openData()
        defer { data.close() }
        let r = try command("LIST")
        guard r.code == 150 || r.code == 125 else { throw AppError(String(localized: "Não foi possível listar \(path) (\(r.text))")) }
        var bytes = Data()
        while true {
            let chunk = try data.receive()
            if chunk.isEmpty { break }
            bytes.append(chunk)
        }
        data.close()
        try expect(try readReply(), String(localized: "Listagem de \(path)"))
        let text = String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .isoLatin1) ?? ""
        return FTPListing.parse(text)
    }

    func makeDirectory(_ path: String) throws {
        try expect(try command("MKD " + path), String(localized: "Não foi possível criar \(path)"))
    }

    /// Cria a pasta e as de cima que faltarem (sem erro se já existirem).
    func makeDirectories(_ path: String) throws {
        lock.lock(); defer { lock.unlock() }
        var cursor = ""
        for part in path.split(separator: "/") {
            cursor += "/" + part
            if (try? command("CWD " + cursor))?.isOK == true { continue }
            try makeDirectory(cursor)
        }
    }

    func deleteFile(_ path: String) throws {
        try expect(try command("DELE " + path), String(localized: "Não foi possível apagar \(path)"))
    }

    func removeDirectory(_ path: String) throws {
        try expect(try command("RMD " + path), String(localized: "Não foi possível apagar a pasta \(path)"))
    }

    /// Apaga a pasta só se ela estiver vazia. false: tem alguma coisa dentro.
    func removeIfEmpty(_ path: String) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard try list(path).isEmpty else { return false }
        try removeDirectory(path)
        return true
    }

    /// Apaga um arquivo ou uma pasta com tudo dentro.
    func deleteRecursively(_ path: String, isDir: Bool, cancel: CancelFlag? = nil) throws {
        lock.lock(); defer { lock.unlock() }
        guard isDir else { return try deleteFile(path) }
        for e in try list(path) {
            if cancel?.isCancelled == true { throw CancellationError() }
            try deleteRecursively(FTPListing.join(path, e.name), isDir: e.isDir, cancel: cancel)
        }
        try removeDirectory(path)
    }

    func rename(_ from: String, to: String) throws {
        lock.lock(); defer { lock.unlock() }
        let r = try command("RNFR " + from)
        guard r.code == 350 else { throw AppError(String(localized: "Não foi possível renomear \(from) (\(r.text))")) }
        try expect(try command("RNTO " + to), String(localized: "Não foi possível renomear para \(to)"))
    }

    /// Grava um arquivo do Mac no Xbox 360. Se cancelar ou der erro, apaga o pedaço que ficou lá.
    func upload(_ file: URL, offset: UInt64? = nil, size: Int64 = 0, to path: String, counter: ByteCounter, cancel: CancelFlag) throws {
        lock.lock(); defer { lock.unlock() }
        let input = try SourceReader(file, offset: offset, length: size)
        defer { input.close() }
        let data = try openData()
        var finished = false
        defer {
            data.close()
            if !finished { cleanupAfterFailedTransfer(deleting: path) }
        }
        let r = try command("STOR " + path)
        guard r.code == 150 || r.code == 125 else { throw AppError(String(localized: "O Xbox 360 não aceitou gravar \(path) (\(r.text))")) }
        while true {
            if cancel.isCancelled { throw CancellationError() }
            guard let chunk = try input.read(upToCount: 256 * 1024), !chunk.isEmpty else { break }
            try data.send(chunk)
            counter.add(Int64(chunk.count))
        }
        data.close()
        try expect(try readReply(), String(localized: "Gravação de \(path)"))
        finished = true
    }

    /// Grava bytes que estão na memória num arquivo do Xbox 360 (substitui o que houver lá).
    /// `deleteOnFailure`: se der erro no meio, apaga o pedaço que ficou. Desligue para um arquivo que não pode sumir
    /// (o banco do Aurora): aí quem chamou põe o original de volta.
    func store(_ bytes: Data, to path: String, counter: ByteCounter? = nil, cancel: CancelFlag? = nil, deleteOnFailure: Bool = true) throws {
        lock.lock(); defer { lock.unlock() }
        let data = try openData()
        var finished = false
        defer {
            data.close()
            if !finished { cleanupAfterFailedTransfer(deleting: deleteOnFailure ? path : nil) }
        }
        let r = try command("STOR " + path)
        guard r.code == 150 || r.code == 125 else { throw AppError(String(localized: "O Xbox 360 não aceitou gravar \(path) (\(r.text))")) }
        var offset = 0
        while offset < bytes.count {
            if cancel?.isCancelled == true { throw CancellationError() }
            let end = min(offset + 256 * 1024, bytes.count)
            try data.send(bytes.subdata(in: offset..<end))
            counter?.add(Int64(end - offset))
            offset = end
        }
        data.close()
        try expect(try readReply(), String(localized: "Gravação de \(path)"))
        finished = true
    }

    /// Copia um arquivo do Xbox 360 para o Mac.
    func download(_ path: String, to file: URL, counter: ByteCounter, cancel: CancelFlag) throws {
        lock.lock(); defer { lock.unlock() }
        let data = try openData()
        var finished = false
        defer {
            data.close()
            if !finished {
                cleanupAfterFailedTransfer(deleting: nil)
                try? FileManager.default.removeItem(at: file)
            }
        }
        let r = try command("RETR " + path)
        guard r.code == 150 || r.code == 125 else { throw AppError(String(localized: "Não foi possível baixar \(path) (\(r.text))")) }
        guard FileManager.default.createFile(atPath: file.path, contents: nil) else { throw AppError(String(localized: "Não foi possível gravar \(file.path)")) }
        let output = try FileHandle(forWritingTo: file)
        defer { try? output.close() }
        while true {
            if cancel.isCancelled { throw CancellationError() }
            let chunk = try data.receive(max: 256 * 1024)
            if chunk.isEmpty { break }
            try output.write(contentsOf: chunk)
            counter.add(Int64(chunk.count))
        }
        data.close()
        try expect(try readReply(), String(localized: "Download de \(path)"))
        finished = true
    }

    /// Só o começo de um arquivo (o cabeçalho de um jogo), sem baixar o resto.
    func head(_ path: String, maxBytes: Int) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        let data = try openData()
        defer { data.close() }
        let r = try command("RETR " + path)
        guard r.code == 150 || r.code == 125 else { throw AppError(String(localized: "Não foi possível ler \(path) (\(r.text))")) }
        var bytes = Data()
        var reachedEnd = false
        while bytes.count < maxBytes {
            let chunk = try data.receive(max: min(64 * 1024, maxBytes - bytes.count))
            if chunk.isEmpty { reachedEnd = true; break }
            bytes.append(chunk)
        }
        data.close()
        if reachedEnd {
            try expect(try readReply(), String(localized: "Leitura de \(path)"))
        } else {
            resyncAfterAbort()
        }
        return bytes
    }

    /// A conexão de dados foi fechada antes do fim: o servidor responde 426 ou 226 (alguns, as duas).
    /// Um NOOP marca o fim dessas respostas; se não vier, reconecta.
    private func resyncAfterAbort() {
        control?.setTimeout(5)
        defer { control?.setTimeout(timeout) }
        do {
            try send("NOOP")
            for _ in 0..<4 { if try readReply().code == 200 { return } }
        } catch {}
        disconnectNow()
        try? connect(tryDefaults: false)
    }

    /// Depois de uma transferência interrompida, a conexão de controle pode ter uma resposta pendente (426/226):
    /// o jeito seguro é reconectar. Apaga o arquivo pela metade no Xbox 360.
    private func cleanupAfterFailedTransfer(deleting path: String?) {
        disconnectNow()
        guard (try? connect(tryDefaults: false)) != nil else { return }
        if let path { _ = try? command("DELE " + path) }
    }
}

// MARK: - Enviar e baixar vários arquivos

/// Um arquivo ou pasta a transferir: `local` no Mac, `remote` no Xbox 360.
struct FTPTransferItem: Equatable, Sendable {
    var local: URL
    var remote: String
    var isDir: Bool
    var size: Int64
    /// O arquivo é um pedaço de `local`, de `size` bytes a partir daí (um arquivo dentro de um ISO).
    var offset: UInt64? = nil
}

/// Em que arquivo a transferência está (lido pela tela enquanto roda).
final class FTPProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var _name = ""
    private var _index = 0
    private var _count = 0
    private var _total: Int64 = 0
    let bytes = ByteCounter()

    var name: String { lock.lock(); defer { lock.unlock() }; return _name }
    var index: Int { lock.lock(); defer { lock.unlock() }; return _index }
    var count: Int { lock.lock(); defer { lock.unlock() }; return _count }
    var total: Int64 { lock.lock(); defer { lock.unlock() }; return _total }

    private var _skipped: Int64 = 0
    /// Bytes de arquivos que já estavam lá (não contam na velocidade).
    var skipped: Int64 { lock.lock(); defer { lock.unlock() }; return _skipped }

    func plan(files: Int, bytes: Int64) { lock.lock(); _count = files; _total = bytes; lock.unlock() }
    func skip(_ n: Int64) { lock.lock(); _skipped += n; lock.unlock(); bytes.add(n) }
    func file(_ name: String, index: Int) { lock.lock(); _name = name; _index = index; lock.unlock() }
}

enum FTPTransfer {
    /// O HD interno do Xbox 360 (FATX) não aceita nomes com mais de 42 letras.
    static let fatxNameLimit = 42
    /// Nem o FATX nem o FAT32 guardam arquivos de 4 GB ou mais.
    static let maxFileSize: Int64 = 4 * 1024 * 1024 * 1024 - 1

    /// Os arquivos e pastas do Mac, com tudo o que tem dentro (sem o lixo do macOS), indo para dentro de `remoteDir`.
    /// A pasta vem sempre antes do que tem dentro.
    static func uploadPlan(_ urls: [URL], to remoteDir: String) throws -> [FTPTransferItem] {
        let fm = FileManager.default
        var out: [FTPTransferItem] = []
        for url in urls {
            let name = url.lastPathComponent
            if MacJunk.isJunkName(name) { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { throw AppError(String(localized: "\(name) não existe mais")) }
            let base = FTPListing.join(remoteDir, name)
            guard isDir.boolValue else {
                let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
                out.append(FTPTransferItem(local: url, remote: base, isDir: false, size: size))
                continue
            }
            out.append(FTPTransferItem(local: url, remote: base, isDir: true, size: 0))
            guard let e = fm.enumerator(atPath: url.path) else { continue }
            while let rel = e.nextObject() as? String {
                let type = e.fileAttributes?[.type] as? FileAttributeType
                let leaf = (rel as NSString).lastPathComponent
                if MacJunk.isJunkName(leaf) || leaf == "__MACOSX" {
                    if type == .typeDirectory { e.skipDescendants() }
                    continue
                }
                let remote = FTPListing.join(base, rel)
                if type == .typeDirectory {
                    out.append(FTPTransferItem(local: url.appendingPathComponent(rel), remote: remote, isDir: true, size: 0))
                } else if type == .typeRegular {
                    let size = (e.fileAttributes?[.size] as? NSNumber)?.int64Value ?? 0
                    out.append(FTPTransferItem(local: url.appendingPathComponent(rel), remote: remote, isDir: false, size: size))
                }
            }
        }
        return out
    }

    /// Por que o Xbox 360 não vai aceitar o envio (nil se está tudo certo).
    static func uploadProblem(_ plan: [FTPTransferItem]) -> String? {
        if let big = plan.first(where: { !$0.isDir && $0.size > maxFileSize }) {
            let iso = big.local.pathExtension.lowercased() == "iso"
            return iso
                ? String(localized: "\(big.local.lastPathComponent) tem \(formatBytes(big.size)): o Xbox 360 não grava arquivos de 4 GB ou mais. Converta o ISO na aba Jogos antes")
                : String(localized: "\(big.local.lastPathComponent) tem \(formatBytes(big.size)): o Xbox 360 não grava arquivos de 4 GB ou mais")
        }
        if let long = plan.first(where: { isOnHDD($0.remote) && FTPListing.name($0.remote).count > fatxNameLimit }) {
            return String(localized: "“\(FTPListing.name(long.remote))” tem mais de \(fatxNameLimit) letras: o HD do Xbox 360 não aceita nomes tão longos")
        }
        if let bad = plan.first(where: { !FTPListing.isValidName(FTPListing.name($0.remote)) }) {
            return String(localized: "“\(FTPListing.name(bad.remote))” tem caracteres que o Xbox 360 não aceita em nomes (\\ : * ? \" < > |)")
        }
        return nil
    }

    /// Arquivo que já está no destino com o mesmo tamanho não precisa ir de novo (continua um envio interrompido).
    /// Os pequenos vão sempre: um launch.ini editado pode ter o mesmo tamanho.
    static func canSkip(size: Int64, expected: Int64) -> Bool {
        size == expected && expected >= 1024 * 1024
    }

    /// Caminho no HD interno (Hdd1…), que é FATX.
    static func isOnHDD(_ path: String) -> Bool {
        path.split(separator: "/").first?.lowercased().hasPrefix("hdd") == true
    }
}

extension FTPClient {
    /// Manda tudo do plano. Pula os arquivos grandes que já estão no Xbox 360 com o mesmo tamanho (assim um envio
    /// interrompido continua de onde parou) e no fim confere o tamanho de cada um pela listagem.
    @discardableResult
    func upload(_ plan: [FTPTransferItem], progress: FTPProgress, cancel: CancelFlag) throws -> (sent: Int, skipped: Int) {
        let files = plan.filter { !$0.isDir }
        progress.plan(files: files.count, bytes: files.reduce(0) { $0 + $1.size })
        // pelo nome em minúsculas: o FATX e o FAT32 não diferenciam "Aurora" de "aurora"
        var listings: [String: [String: FTPEntry]] = [:]
        func contents(_ dir: String) -> [String: FTPEntry] {
            if let c = listings[dir] { return c }
            let c = Dictionary(((try? list(dir)) ?? []).map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
            listings[dir] = c
            return c
        }

        for item in plan where item.isDir {
            if cancel.isCancelled { throw CancellationError() }
            let parent = FTPListing.parent(item.remote), name = FTPListing.name(item.remote)
            if let e = contents(parent)[name.lowercased()] {
                guard e.isDir else { throw AppError(String(localized: "Já existe um arquivo chamado \(name) em \(parent)")) }
                continue
            }
            try makeDirectory(item.remote)
            listings[parent]?[name.lowercased()] = FTPEntry(name: name, isDir: true, size: 0, date: "")
            listings[item.remote] = [:]
        }

        var sent = 0, skipped = 0
        for (i, item) in files.enumerated() {
            if cancel.isCancelled { throw CancellationError() }
            let parent = FTPListing.parent(item.remote), name = FTPListing.name(item.remote)
            progress.file(name, index: i + 1)
            if let e = contents(parent)[name.lowercased()] {
                if e.isDir { throw AppError(String(localized: "Já existe uma pasta chamada \(name) em \(parent)")) }
                if FTPTransfer.canSkip(size: e.size, expected: item.size) { progress.skip(item.size); skipped += 1; continue }
            }
            try upload(item.local, offset: item.offset, size: item.size, to: item.remote, counter: progress.bytes, cancel: cancel)
            sent += 1
        }

        // confere: o Xbox 360 lista o tamanho de cada arquivo
        listings = [:]
        for item in files {
            let parent = FTPListing.parent(item.remote), name = FTPListing.name(item.remote)
            let got = contents(parent)[name.lowercased()]?.size
            guard got == item.size else {
                if let got {
                    throw AppError(String(localized: "\(name) chegou incompleto no Xbox 360 (\(formatBytes(got)) de \(formatBytes(item.size)))"))
                }
                throw AppError(String(localized: "\(name) chegou incompleto no Xbox 360 (não está lá de \(formatBytes(item.size)))"))
            }
        }
        return (sent, skipped)
    }

    /// O que baixar: as entradas escolhidas de `dir` (as pastas com tudo o que tem dentro), para dentro de `localDir`.
    func downloadPlan(_ entries: [FTPEntry], in dir: String, to localDir: URL, cancel: CancelFlag) throws -> [FTPTransferItem] {
        var out: [FTPTransferItem] = []
        func walk(_ e: FTPEntry, remoteParent: String, localParent: URL) throws {
            if cancel.isCancelled { throw CancellationError() }
            let remote = FTPListing.join(remoteParent, e.name)
            let local = localParent.appendingPathComponent(e.name, isDirectory: e.isDir)
            out.append(FTPTransferItem(local: local, remote: remote, isDir: e.isDir, size: e.isDir ? 0 : e.size))
            if e.isDir { for child in try list(remote) { try walk(child, remoteParent: remote, localParent: local) } }
        }
        for e in entries { try walk(e, remoteParent: dir, localParent: localDir) }
        return out
    }

    /// Baixa tudo do plano. Pula os arquivos grandes que já estão no Mac com o mesmo tamanho.
    @discardableResult
    func download(_ plan: [FTPTransferItem], progress: FTPProgress, cancel: CancelFlag) throws -> (received: Int, skipped: Int) {
        let fm = FileManager.default
        let files = plan.filter { !$0.isDir }
        progress.plan(files: files.count, bytes: files.reduce(0) { $0 + $1.size })
        for item in plan where item.isDir {
            try fm.createDirectory(at: item.local, withIntermediateDirectories: true)
        }
        var received = 0, skipped = 0
        for (i, item) in files.enumerated() {
            if cancel.isCancelled { throw CancellationError() }
            progress.file(item.local.lastPathComponent, index: i + 1)
            if let size = (try? fm.attributesOfItem(atPath: item.local.path)[.size] as? NSNumber)?.int64Value,
               FTPTransfer.canSkip(size: size, expected: item.size) {
                progress.skip(item.size)
                skipped += 1
                continue
            }
            try fm.createDirectory(at: item.local.deletingLastPathComponent(), withIntermediateDirectories: true)
            try download(item.remote, to: item.local, counter: progress.bytes, cancel: cancel)
            received += 1
        }
        return (received, skipped)
    }
}

// MARK: - Busca do Xbox 360 na rede

enum FTPDiscovery {
    struct Host: Equatable, Hashable, Sendable, Identifiable {
        let address: String
        let banner: String
        var id: String { address }
        /// O banner diz que é um Xbox 360 (Aurora, Freestyle, XeXDash, DashLaunch…).
        var looksLikeXbox: Bool {
            let b = banner.lowercased()
            return ["aurora", "freestyle", "fsd", "xbox", "xex", "dashlaunch", "nova"].contains { b.contains($0) }
        }
    }

    /// "220-Bem-vindo\r\n220 Aurora FTP\r\n" → "Bem-vindo · Aurora FTP"
    static func bannerText(_ raw: String) -> String {
        raw.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { $0.hasPrefix("220-") || $0.hasPrefix("220 ") ? String($0.dropFirst(4)) : $0 }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    /// Endereços IPv4 da rede local deste Mac (Wi‑Fi/Ethernet), um /24 em volta de cada um.
    static func localSubnets() -> [(own: String, candidates: [String])] {
        var out: [(String, [String])] = []
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return [] }
        defer { freeifaddrs(ifap) }
        var seen = Set<String>()
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = p.pointee
            guard let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  ifa.ifa_flags & UInt32(IFF_UP) != 0, ifa.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            let name = String(cString: ifa.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge") else { continue } // fora VPN (utun) e afins
            let ip = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            guard isPrivate(ip) else { continue }
            let base = ip & 0xFFFF_FF00
            let own = dotted(ip)
            guard seen.insert(dotted(base)).inserted else { continue }
            out.append((own, (1...254).map { dotted(base | UInt32($0)) }.filter { $0 != own }))
        }
        return out
    }

    static func isPrivate(_ ip: UInt32) -> Bool {
        let a = ip >> 24, b = (ip >> 16) & 0xFF
        return a == 10 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168)
    }

    static func dotted(_ ip: UInt32) -> String {
        "\(ip >> 24).\((ip >> 16) & 0xFF).\((ip >> 8) & 0xFF).\(ip & 0xFF)"
    }

    /// Tenta a porta do FTP em todos os endereços (vários de uma vez) e lê o banner de quem respondeu.
    static func scan(_ addresses: [String], port: UInt16 = 21, timeout: TimeInterval = 1.2) -> [Host] {
        // cada tentativa é um arquivo aberto; o limite padrão de um app é 256
        var rl = rlimit()
        if getrlimit(RLIMIT_NOFILE, &rl) == 0, rl.rlim_cur < 1024 {
            rl.rlim_cur = min(1024, rl.rlim_max)
            setrlimit(RLIMIT_NOFILE, &rl)
            getrlimit(RLIMIT_NOFILE, &rl)
        }
        let batch = max(16, min(512, Int(rl.rlim_cur) - 160))
        var out: [Host] = []
        var start = 0
        while start < addresses.count {
            out += scanBatch(Array(addresses[start..<min(start + batch, addresses.count)]), port: port, timeout: timeout)
            start += batch
        }
        return out.sorted { ($0.looksLikeXbox ? 0 : 1, $0.address.count, $0.address) < ($1.looksLikeXbox ? 0 : 1, $1.address.count, $1.address) }
    }

    /// Um lote: sockets sem bloqueio + poll.
    private static func scanBatch(_ addresses: [String], port: UInt16, timeout: TimeInterval) -> [Host] {
        var socks: [(String, Int32)] = []
        for a in addresses {
            var sin = sockaddr_in()
            sin.sin_family = sa_family_t(AF_INET)
            sin.sin_port = port.bigEndian
            guard inet_pton(AF_INET, a, &sin.sin_addr) == 1 else { continue }
            let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
            guard fd >= 0 else { continue }
            var one: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK)
            let r = withUnsafePointer(to: &sin) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            if r == 0 || errno == EINPROGRESS { socks.append((a, fd)) } else { close(fd) }
        }
        defer { for (_, fd) in socks { close(fd) } }

        // espera as conexões e depois o banner (220 …)
        var connected: [String: Int32] = [:]
        var banners: [String: String] = [:]
        var received: [String: Data] = [:]
        let deadline = Date().addingTimeInterval(timeout + 1.5)
        var pending = socks
        while !pending.isEmpty, Date() < deadline {
            var fds = pending.map { pollfd(fd: $0.1, events: Int16(connected[$0.0] == nil ? POLLOUT : POLLIN), revents: 0) }
            let n = poll(&fds, nfds_t(fds.count), 200)
            if n < 0 { break }
            var still: [(String, Int32)] = []
            for (i, (addr, fd)) in pending.enumerated() {
                let rev = fds[i].revents
                if rev == 0 { still.append((addr, fd)); continue }
                if connected[addr] == nil {
                    var err: Int32 = 0
                    var len = socklen_t(MemoryLayout<Int32>.size)
                    getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len)
                    if err == 0, rev & Int16(POLLOUT) != 0 { connected[addr] = fd; still.append((addr, fd)) }
                } else {
                    // o banner pode ter várias linhas ("220-Bem-vindo" … "220 Aurora"): lê até a última
                    var buf = [UInt8](repeating: 0, count: 1024)
                    let got = recv(fd, &buf, 1024, 0)
                    if got > 0 { received[addr, default: Data()].append(contentsOf: buf[0..<got]) }
                    let text = String(decoding: received[addr] ?? Data(), as: UTF8.self)
                    banners[addr] = text
                    let lines = text.components(separatedBy: "\n")
                    let finished = got <= 0 || received[addr]!.count > 4096
                        || lines.dropLast().contains { !$0.hasPrefix("220-") }
                    if !finished { still.append((addr, fd)) }
                }
            }
            pending = still
            // depois do tempo de conexão, só espera o banner de quem já conectou
            if Date() > deadline.addingTimeInterval(-1.5) { pending = pending.filter { connected[$0.0] != nil } }
        }
        return connected.keys.compactMap { addr -> Host? in
            let b = banners[addr] ?? ""
            guard b.hasPrefix("220") || b.isEmpty else { return nil }
            return Host(address: addr, banner: bannerText(b))
        }
    }
}
