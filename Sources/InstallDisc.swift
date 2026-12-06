// Discos de instalação: o disco 1 do GTA V (e outros jogos que vêm com um disco "Install") não tem o jogo,
// só os dados que o console copia para o HD antes de jogar. Esses dados são pacotes do Xbox 360 na pasta
// content/<perfil>/<TitleID>/<tipo>/ do disco. No Xbox 360 desbloqueado esse disco não vira GOD: os pacotes vão para
// Content/<perfil>/<TitleID>/<tipo>/ do disco externo (como uma DLC), e o disco de jogar é convertido como sempre.
// Os pacotes são copiados direto do ISO, sem extrair antes.
// Só depende do Foundation, para poder ser testado fora do app.

import Foundation

struct InstallContent: Sendable {
    /// O que vai para uma pasta Content/<perfil>/<TitleID>/ (normalmente o disco inteiro é uma só).
    struct Group: Sendable {
        let profile: String
        let titleID: String
        /// Caminhos a partir de Content/<perfil>/<TitleID>: "00000002" e "00000002/545408A700000000".
        /// Os arquivos apontam para o ISO (`src` + `offset`).
        let items: [FileCopier.Item]

        /// As pastas de tipo (00000002…): a que recebe os arquivos, para desfazer só o que esta cópia criou.
        var typeFolders: [String] { items.filter { $0.isDir && !$0.rel.contains("/") }.map(\.rel) }
        var size: Int64 { FileCopier.totalSize(items) }
        /// Content/0000000000000000/545408A7/00000002
        var path: String { (["Content", profile, titleID] + (typeFolders.count == 1 ? typeFolders : [])).joined(separator: "/") }
    }

    let groups: [Group]
    /// Os pacotes (o que tem cabeçalho CON/LIVE/PIRS) entre os arquivos.
    let packages: [XboxPackage]

    var size: Int64 { groups.reduce(0) { $0 + $1.size } }
    var fileCount: Int { groups.reduce(0) { $0 + $1.items.filter { !$0.isDir }.count } }
    /// Onde vai parar no disco externo: "Content/0000000000000000/545408A7/00000002".
    var destinationText: String { groups.map(\.path).joined(separator: ", ") }
}

enum InstallDisc {
    /// Lê as pastas do ISO. Devolve o conteúdo de instalação se o disco for de instalação: tem pacotes em
    /// content/<perfil>/<TitleID>/ e eles são a maior parte do disco. Um disco de jogar com algum extra em content
    /// (um tema, um vídeo) não conta: o jogo é a maior parte dele, e ele é convertido para GOD.
    static func read(iso url: URL) -> InstallContent? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let bytes = XboxDisc.reader(h)
        guard let volume = XboxDisc.volume(bytes),
              let rootTable = XboxDisc.table(sector: volume.rootSector, size: volume.rootSize, base: volume.base, bytes) else { return nil }
        let root = XboxDisc.entries(inTable: rootTable)
        guard let content = root.first(where: { $0.isDir && $0.name.lowercased() == "content" }) else { return nil }

        var budget = 20_000 // tabelas de pasta lidas no máximo (um disco tem algumas centenas)
        func list(_ dir: XboxDisc.Entry) -> [XboxDisc.Entry] {
            guard budget > 0, dir.isDir, dir.size > 0,
                  let table = XboxDisc.table(sector: dir.sector, size: dir.size, base: volume.base, bytes) else { return [] }
            budget -= 1
            return XboxDisc.entries(inTable: table)
        }
        func offset(_ e: XboxDisc.Entry) -> UInt64 { volume.base + UInt64(e.sector) * XboxDisc.sectorSize }

        var groups: [InstallContent.Group] = []
        var packages: [XboxPackage] = []
        for profile in list(content) where profile.isDir && isHex(profile.name, length: 16) {
            for title in list(profile) where title.isDir && isHex(title.name, length: 8) {
                var items: [FileCopier.Item] = []
                func walk(_ dir: XboxDisc.Entry, rel: String, depth: Int) {
                    guard depth < 4 else { return }
                    for e in list(dir) {
                        let path = rel.isEmpty ? e.name : rel + "/" + e.name
                        if e.isDir {
                            items.append(FileCopier.Item(rel: path, isDir: true, size: 0))
                            walk(e, rel: path, depth: depth + 1)
                        } else {
                            items.append(FileCopier.Item(rel: path, isDir: false, size: Int64(e.size), src: url, offset: offset(e)))
                            // pacotes ficam numa pasta de tipo: <tipo>/<arquivo>
                            if depth == 1, e.size >= 0x171A, let head = bytes(offset(e), min(XboxPackage.headerSize, Int(e.size))),
                               let p = XboxPackage.parse(Data(head), url: url.appendingPathComponent(path)) {
                                packages.append(p)
                            }
                        }
                    }
                }
                walk(title, rel: "", depth: 0)
                // só o que está nas pastas de tipo (00000002…): arquivo solto em content/<perfil>/<TitleID> não vai
                let kept = items.filter { item in
                    let parts = item.rel.split(separator: "/").map(String.init)
                    guard let top = parts.first, parts.count > 1 || item.isDir else { return false }
                    return isHex(top, length: 8)
                }
                if kept.contains(where: { !$0.isDir }) {
                    groups.append(InstallContent.Group(profile: profile.name.uppercased(), titleID: title.name.uppercased(),
                                                       items: kept.sorted { $0.rel < $1.rel }))
                }
            }
        }
        guard !packages.isEmpty else { return nil }
        let install = InstallContent(groups: groups, packages: packages)

        // o resto do disco (default.xex, $SystemUpdate, arquivos do jogo)
        var others: Int64 = 0
        func add(_ entries: [XboxDisc.Entry], depth: Int) {
            for e in entries {
                if e.isDir { if depth < 32 { add(list(e), depth: depth + 1) } } else { others += Int64(e.size) }
            }
        }
        add(root.filter { $0 != content }, depth: 0)
        return install.size >= others ? install : nil
    }

    static func isHex(_ s: String, length: Int) -> Bool {
        s.count == length && s.allSatisfy(\.isHexDigit)
    }
}
