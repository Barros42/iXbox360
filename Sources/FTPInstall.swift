// Instalar um pacote na raiz de um disco do Xbox 360 pelo FTP (o Bad Avatar HDD): confere o que já está lá e manda
// só o que falta ou mudou, com as mesmas regras do exploit no disco externo (dados do Aurora e perfis não são trocados).
// Só depende do Foundation, para poder ser testado fora do app.

import Foundation

/// O que já está num disco do Xbox 360, pelo caminho relativo em minúsculas (o FATX não diferencia maiúsculas).
struct FTPRemoteState: Equatable, Sendable {
    /// Tamanho de cada arquivo.
    var sizes: [String: Int64] = [:]
    /// Pastas que existem.
    var folders: Set<String> = []
}

enum FTPPackageInstall {
    static let defaultDrive = "Hdd1"
    /// A pasta dos jogos que a instalação cria na raiz do disco (a que a aba FTP › Jogos e o envio pela rede usam).
    static let gamesFolderName = "Put_Games_Here"

    /// Os discos da raiz do FTP onde dá para instalar: HD, discos USB e memory units, com o Hdd1 primeiro.
    /// Ficam de fora a memória interna do console (Flash), o atalho do jogo aberto (Game) e as partições do sistema.
    static func drives(_ root: [FTPEntry]) -> [String] {
        let usable = root.filter(\.isDir).map(\.name).filter { name in
            let n = name.lowercased()
            if n == "hddx" || n == "game" || n.hasPrefix("flash") || n.hasPrefix("sys") { return false }
            return ["hdd", "usb", "mu", "int", "mmc"].contains { n.hasPrefix($0) }
        }
        return usable.sorted { a, b in
            let (x, y) = (a.lowercased() == "hdd1", b.lowercased() == "hdd1")
            if x != y { return x }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
    }

    /// O disco que vem escolhido: o Hdd1, se estiver na lista.
    static func preferredDrive(_ drives: [String]) -> String {
        drives.first { $0.lowercased() == defaultDrive.lowercased() } ?? drives.first ?? defaultDrive
    }

    /// O que do pacote já está em `drive`: arquivos com o tamanho e as pastas (as da raiz do disco também, para saber
    /// se a pasta dos jogos existe). Lista cada pasta do pacote que existe no Xbox 360 uma vez só.
    static func remoteState(_ package: ExploitPackage, on drive: String, list: (String) throws -> [FTPEntry],
                            cancel: CancelFlag? = nil) throws -> FTPRemoteState {
        var sizes: [String: Int64] = [:]
        // pastas (em minúsculas) que existem lá; a raiz do disco sempre
        var present: Set<String> = [""]
        let dirs = [""] + package.items.filter(\.isDir).map(\.rel)
            .sorted { $0.split(separator: "/").count < $1.split(separator: "/").count }
        for dir in dirs {
            if cancel?.isCancelled == true { throw CancellationError() }
            let key = dir.lowercased()
            guard present.contains(key), let entries = try? list(dir.isEmpty ? drive : FTPListing.join(drive, dir)) else { continue }
            for e in entries {
                let rel = (dir.isEmpty ? e.name : dir + "/" + e.name).lowercased()
                if e.isDir { present.insert(rel) } else { sizes[rel] = e.size }
            }
        }
        present.remove("")
        return FTPRemoteState(sizes: sizes, folders: present)
    }

    /// Compara o pacote com o que já está no disco do Xbox 360.
    static func status(_ package: ExploitPackage, _ state: FTPRemoteState) -> ExploitPackage.Status {
        package.status { state.sizes[$0.lowercased()] }
    }

    /// Pastas da raiz do disco que a instalação cria e que ainda não existem.
    static func missingFolders(_ names: [String], in state: FTPRemoteState) -> [String] {
        names.filter { !state.folders.contains($0.lowercased()) }
    }

    /// O plano de envio, na raiz de `drive`: as pastas extras (a dos jogos), as pastas do pacote e os arquivos que
    /// faltam ou mudaram. Pasta que já existe não é criada de novo.
    static func plan(_ package: ExploitPackage, status: ExploitPackage.Status, drive: String, folders: [String] = []) -> [FTPTransferItem] {
        folders.map { FTPTransferItem(local: package.root, remote: FTPListing.join("/" + drive, $0), isDir: true, size: 0) }
            + FTPTransfer.sendPlan(package.plan(for: status), from: package.root, to: "/" + drive)
    }
}
