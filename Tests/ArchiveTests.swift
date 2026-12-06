import Foundation

/// Testes dos arquivos compactados: nomes, listagem do tar e extração de verdade (zip, 7z, tar.gz).
func archiveTests(tmp: URL) async throws {
    let fm = FileManager.default
    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmp) }
    func u(_ s: String) -> URL { URL(fileURLWithPath: "/x/" + s) }

    // Quais arquivos o app abre
    let yes = ["a.zip", "a.7z", "A.RAR", "a.tar", "a.tar.gz", "a.tgz", "a.tar.xz", "a.tar.bz2", "Jogo.part1.rar", "Jogo.part01.rar"]
    let no = ["a.iso", "a.gz", "a.xz", "a.txt", "Jogo.part2.rar", "Jogo.part02.rar", "a.7z.001", "a.7z.002", "a.zip.001", "a.z01", "a.r00"]
    check(yes.allSatisfy { Archive.isArchive(u($0)) }, "compactado: reconhece zip/7z/rar/tar e a parte 1")
    check(!no.contains { Archive.isArchive(u($0)) }, "compactado: ignora ISO, .gz solto e as outras partes")
    check(Archive.splitPart(u("Jogo.part2.rar")) == 2 && Archive.splitPart(u("a.7z.001")) == 1
          && Archive.splitPart(u("a.z01")) == 2 && Archive.splitPart(u("Gears.rar")) == nil
          && Archive.splitPart(u("Halo 3.7z")) == nil, "compactado: número da parte")

    // Escape do padrão e dos nomes da listagem
    check(Archive.pattern(for: "Jogo [!] *?.iso") == #"Jogo \[!\] \*\?.iso"#, "compactado: escape de [ ] * ? no nome")
    check(Archive.pattern(for: #"a\b"#) == #"a\\b"#, "compactado: escape da barra invertida")
    check(Archive.unescape(#"Jogo (C\314\247)"#) == "Jogo (Ç)", "compactado: octal da listagem vira acento")
    check(Archive.unescape(#"a\\b"#) == #"a\b"#, "compactado: barra invertida da listagem")

    let a = u("t.7z")
    let listing = [
        "drwxr-xr-x  0 0      0           0 Dec  4 10:12 Jogo [!] (Ç)/",
        "-rw-r--r--  0 0      0     3000000 Dec  4 10:12 Jogo [!] (Ç)/Gears of War (World) [!].iso",
        "-rw-r--r--  0 0      0  7838695424 Dec 25  1996 Red Dead Redemption (World) (En,Fr,De,Es,It).ISO",
        "-rw-r--r--  0 501    20       272 Jan 28  2023 Vimm's Lair.txt",
        "-rw-r--r--  0 501    20      4096 Jan 28  2023 __MACOSX/Jogo/._Gears.iso",
        "-rw-r--r--  0 501    20      4096 Jan 28  2023 Jogo/._Gears.iso",
        "lrwxrwxrwx  0 0      0           0 Jun 24  2011 atalho.iso -> Jogo/Gears.iso",
        "-rw-r--r--@ 0 501    20        10 Jun 24  2011 com espaço  duplo.iso",
        "Enter passphrase:",
    ]
    let entries = Archive.isoEntries(fromListing: listing, archive: a)
    check(entries.map(\.path) == ["Jogo [!] (Ç)/Gears of War (World) [!].iso",
                                  "Red Dead Redemption (World) (En,Fr,De,Es,It).ISO", "com espaço  duplo.iso"],
          "compactado: só os ISOs da listagem (sem pastas, lixo do macOS e atalhos)")
    check(entries.first?.size == 3_000_000 && entries.dropFirst().first?.size == 7_838_695_424, "compactado: tamanho dos ISOs")
    check(entries.first?.isoName == "Gears of War (World) [!].iso", "compactado: nome do ISO sem a pasta")

    // Mensagens de erro
    check(Archive.errorMessage(from: ["x.iso: Incorrect passphrase: Unknown error: -1"])?.contains("senha") == true, "compactado: erro de senha")
    check(Archive.errorMessage(from: ["tar: (null)", "tar: Error exit delayed from previous errors."])?.contains("danificado") == true,
          "compactado: 7z cortado")
    check(Archive.errorMessage(from: ["tar: Error opening archive: Unrecognized archive format"])?.contains("não suportado") == true,
          "compactado: formato desconhecido")
    check(Archive.errorMessage(from: ["x: Bad RAR file data: Inappropriate file type or format"])?.contains("danificado") == true,
          "compactado: rar ruim")

    // Arquivos de verdade, criados com o próprio tar do macOS
    let src = tmp.appendingPathComponent("src")
    let game = src.appendingPathComponent("Jogo [!] (Ç)")
    try fm.createDirectory(at: game, withIntermediateDirectories: true)
    var bytes = [UInt8](repeating: 0, count: 3_000_000)
    var seed: UInt64 = 0x9E3779B97F4A7C15
    for i in bytes.indices { seed = seed &* 6364136223846793005 &+ 1442695040888963407; bytes[i] = UInt8(truncatingIfNeeded: seed >> 33) }
    let payload = Data(bytes)
    let iso = game.appendingPathComponent("Gears of War (World) [!].iso")
    try payload.write(to: iso)
    try Data("oi".utf8).write(to: game.appendingPathComponent("leia.txt"))

    func run(_ exe: URL, _ args: [String], in dir: URL? = nil) async -> (Int32, [String]) {
        let r = ProcessRunner()
        var lines: [String] = []
        do {
            let s: AsyncStream<String>
            if let dir {
                s = try r.start(executable: URL(fileURLWithPath: "/bin/sh"),
                                arguments: ["-c", "cd \"$0\" && exec \"$@\"", dir.path, exe.path] + args, environment: Archive.environment)
            } else {
                s = try r.start(executable: exe, arguments: args, environment: Archive.environment)
            }
            for await l in s { lines.append(l) }
        } catch { return (-1, [error.localizedDescription]) }
        return (r.exitCode, lines)
    }

    for (fmtName, args) in [("zip", ["--format", "zip"]), ("7z", ["--format", "7zip"]), ("tar.gz", ["-z"])] {
        let archive = tmp.appendingPathComponent("jogo.\(fmtName)")
        let (code, out) = await run(Archive.tar, ["-c"] + args + ["-f", archive.path, "Jogo [!] (Ç)"], in: src)
        guard code == 0 else { check(false, "compactado \(fmtName): criar (\(out))"); continue }
        check(Archive.isArchive(archive), "compactado \(fmtName): reconhecido")

        let (lc, ll) = await run(Archive.tar, Archive.listArguments(archive))
        let found = Archive.isoEntries(fromListing: ll, archive: archive)
        check(lc == 0 && found.count == 1 && found.first?.path == "Jogo [!] (Ç)/Gears of War (World) [!].iso"
              && found.first?.size == Int64(payload.count), "compactado \(fmtName): lista o ISO com acento e colchetes (\(found.map(\.path)))")
        guard let entry = found.first else { continue }

        let dest = tmp.appendingPathComponent("out-\(fmtName)")
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        let (xc, xl) = await run(Archive.tar, Archive.extractArguments(entry, into: dest))
        let extracted = dest.appendingPathComponent(entry.path)
        check(xc == 0 && (try? Data(contentsOf: extracted)) == payload, "compactado \(fmtName): extrai o ISO igual ao original (\(xl))")
        check(!fm.fileExists(atPath: dest.appendingPathComponent("Jogo [!] (Ç)/leia.txt").path), "compactado \(fmtName): extrai só o ISO")

        // Ler só o começo: para na etapa em que o "iso2god" reconhece
        let probe = tmp.appendingPathComponent("espiar-\(fmtName).iso")
        let seen = SizesSeen()
        let r = await ArchivePeek.peek(entry, into: probe, checkpoints: [1_000_000, 2_000_000, 8_000_000]) { url -> String? in
            let d = (try? Data(contentsOf: url)) ?? Data()
            seen.add(d.count, prefixOK: d == payload.prefix(d.count))
            return d.count >= 2_000_000 ? "achou" : nil
        }
        check(r == "achou" && seen.sizes == [1_000_000, 2_000_000] && seen.allPrefixOK, "compactado \(fmtName): lê só o começo do ISO (\(seen.sizes))")
        check(!fm.fileExists(atPath: probe.path), "compactado \(fmtName): apaga o começo lido")

        let seen2 = SizesSeen()
        let none = await ArchivePeek.peek(entry, into: probe, checkpoints: [1_000_000, 8_000_000]) { url -> String? in
            seen2.add((try? Data(contentsOf: url))?.count ?? 0, prefixOK: true)
            return nil
        }
        check(none == nil && seen2.sizes == [1_000_000, payload.count], "compactado \(fmtName): ISO menor que a etapa termina no fim (\(seen2.sizes))")
    }

    // Protegido por senha: falha na hora (sem pedir a senha 10 mil vezes) e com a mensagem certa
    let enc = tmp.appendingPathComponent("senha.zip")
    let (zc, _) = await run(URL(fileURLWithPath: "/usr/bin/zip"), ["-q", "-P", "segredo", enc.path, "Gears of War (World) [!].iso"], in: game)
    if zc == 0 {
        let (_, ll) = await run(Archive.tar, Archive.listArguments(enc))
        if let e = Archive.isoEntries(fromListing: ll, archive: enc).first {
            let t0 = Date()
            let (xc, xl) = await run(Archive.tar, Archive.extractArguments(e, into: tmp))
            check(xc != 0 && Date().timeIntervalSince(t0) < 5 && Archive.errorMessage(from: xl)?.contains("senha") == true,
                  "compactado com senha: erro rápido e claro (\(xl.prefix(2)))")
        } else { check(false, "compactado com senha: listar") }
    }

    // Cortado no meio (download incompleto)
    let whole = try Data(contentsOf: tmp.appendingPathComponent("jogo.7z"))
    let cut = tmp.appendingPathComponent("cortado.7z")
    try whole.prefix(whole.count / 2).write(to: cut)
    let (cc, cl) = await run(Archive.tar, Archive.listArguments(cut))
    let cutEntries = Archive.isoEntries(fromListing: cl, archive: cut)
    if cc == 0, let e = cutEntries.first {
        let (xc, xl) = await run(Archive.tar, Archive.extractArguments(e, into: tmp.appendingPathComponent("cut-out")))
        check(xc != 0, "compactado cortado: a extração falha (\(xl.suffix(1)))")
    } else {
        check(cc != 0 && Archive.errorMessage(from: cl)?.contains("danificado") == true, "compactado cortado: listar falha com mensagem (\(cl))")
    }
}

final class SizesSeen: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var sizes: [Int] = []
    private(set) var allPrefixOK = true
    func add(_ n: Int, prefixOK: Bool) { lock.lock(); sizes.append(n); allPrefixOK = allPrefixOK && prefixOK; lock.unlock() }
}
