// Discos externos (o aparelho inteiro, não só a partição montada) e a formatação em FAT32 para o Xbox 360.
// Só depende do Foundation, para poder ser testado fora do app.

import Foundation

/// Um disco físico externo, como o diskutil vê. Aparece mesmo sem partição que o macOS consiga montar
/// (disco novo, NTFS, ou formatado pelo próprio Xbox 360).
struct ExternalDisk: Identifiable, Equatable, Sendable {
    struct Partition: Equatable, Sendable {
        let id: String          // disk4s1
        let name: String        // XBOX
        let content: String     // DOS_FAT_32, Apple_HFS, Microsoft Basic Data…
        let size: Int64
        let mountPoint: String?
        /// Nome do sistema de arquivos dado pelo `diskutil info` ("MS-DOS FAT32", "ExFAT"…).
        var filesystem = ""

        var isFAT32: Bool {
            if !filesystem.isEmpty { return filesystem.uppercased().contains("FAT32") }
            return content == "DOS_FAT_32" || content == "Windows_FAT_32"
        }

        /// "FAT32", "exFAT", "APFS", "NTFS"…
        var formatName: String {
            let fs = filesystem.lowercased()
            if fs.contains("fat32") { return "FAT32" }
            if fs.contains("fat16") { return "FAT16" }
            if fs.contains("fat12") { return "FAT12" }
            if fs.contains("exfat") { return "exFAT" }
            if fs.contains("apfs") || content == "Apple_APFS" { return "APFS" }
            if fs.contains("hfs") || fs.contains("mac os") || content == "Apple_HFS" { return String(localized: "Mac OS Expandido") }
            if fs.contains("ntfs") || content == "Windows_NTFS" { return "NTFS" }
            switch content {
            case "DOS_FAT_32", "Windows_FAT_32": return "FAT32"
            case "DOS_FAT_16", "Windows_FAT_16": return "FAT16"
            case "Linux", "Linux_Swap": return "Linux"
            case "": return String(localized: "sem formato")
            default: return filesystem.isEmpty ? String(localized: "formato desconhecido") : filesystem
            }
        }

        /// A partição EFI que o macOS cria em discos GUID: escondida, não interessa.
        var isEFI: Bool { content == "EFI" || name == "EFI" }
    }

    let id: String              // disk4
    let size: Int64
    /// FDisk_partition_scheme (MBR), GUID_partition_scheme (GPT), ou vazio (sem tabela de partições).
    let scheme: String
    var partitions: [Partition]
    var mediaName = ""
    var bus = ""
    var isVirtual = false
    var isInternal = false

    var isMBR: Bool { scheme == "FDisk_partition_scheme" }
    var visiblePartitions: [Partition] { partitions.filter { !$0.isEFI } }

    /// "SanDisk Ultra", ou o nome da partição se o disco não diz o modelo.
    var displayName: String {
        let m = mediaName.trimmingCharacters(in: .whitespaces)
        if !m.isEmpty && m != "Disk Image" { return m }
        if let p = visiblePartitions.first(where: { !$0.name.isEmpty }) { return p.name }
        return m.isEmpty ? String(localized: "Disco externo") : m
    }

    /// FAT32 só endereça 2 TB numa tabela MBR (setores de 512 bytes).
    static let mbrLimit: Int64 = 2 * 1024 * 1024 * 1024 * 1024
    var tooBigForMBR: Bool { size > Self.mbrLimit }

    /// Pronto para o Xbox 360: tabela MBR com uma partição FAT32.
    var isReadyForXbox: Bool {
        isMBR && visiblePartitions.count == 1 && visiblePartitions[0].isFAT32
    }

    /// O que dá para dizer do formato atual, para a pessoa saber o que vai perder.
    var stateDescription: String {
        let parts = visiblePartitions
        if parts.isEmpty { return scheme.isEmpty ? String(localized: "Sem formatação") : String(localized: "Sem partições") }
        return parts.map { p in
            let name = p.name.isEmpty ? String(localized: "sem nome") : p.name
            return "\(name) (\(p.formatName))"
        }.joined(separator: " · ")
    }

    /// Por que o Xbox 360 pode não ler (nil se estiver tudo certo).
    var xboxProblem: String? {
        if isReadyForXbox { return nil }
        let parts = visiblePartitions
        if parts.isEmpty { return String(localized: "Precisa formatar") }
        if parts.contains(where: \.isFAT32) {
            if !isMBR { return String(localized: "Está em FAT32, mas com tabela GUID: o Xbox 360 só lê MBR") }
            return String(localized: "Tem mais de uma partição: o Xbox 360 só lê a primeira")
        }
        return String(localized: "Está em \(parts[0].formatName): o Xbox 360 só lê FAT32")
    }

    func contains(mountPoint path: String) -> Bool {
        partitions.contains { $0.mountPoint.map { URL(fileURLWithPath: $0).standardizedFileURL.path } == URL(fileURLWithPath: path).standardizedFileURL.path }
    }
}

enum DiskUtil {
    static let executable = URL(fileURLWithPath: "/usr/sbin/diskutil")

    // MARK: Lista

    /// Lê `diskutil list -plist external`: os discos inteiros e suas partições.
    static func parseList(_ data: Data) -> [ExternalDisk] {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let all = plist["AllDisksAndPartitions"] as? [[String: Any]] else { return [] }
        return all.compactMap { d in
            guard let id = d["DeviceIdentifier"] as? String else { return nil }
            // contêiner APFS "sintetizado" (disk5 dentro do disk4): não é um aparelho
            if d["APFSPhysicalStores"] != nil { return nil }
            let parts = (d["Partitions"] as? [[String: Any]] ?? []).compactMap { p -> ExternalDisk.Partition? in
                guard let pid = p["DeviceIdentifier"] as? String else { return nil }
                return ExternalDisk.Partition(id: pid, name: p["VolumeName"] as? String ?? "",
                                              content: p["Content"] as? String ?? "",
                                              size: int64(p["Size"]), mountPoint: p["MountPoint"] as? String)
            }
            // disco sem tabela de partições, mas com sistema de arquivos direto nele (alguns pendrives de fábrica)
            var partitions = parts
            if parts.isEmpty, let mount = d["MountPoint"] as? String {
                partitions = [ExternalDisk.Partition(id: id, name: d["VolumeName"] as? String ?? "",
                                                     content: d["Content"] as? String ?? "", size: int64(d["Size"]), mountPoint: mount)]
            }
            let content = d["Content"] as? String ?? ""
            let scheme = content.hasSuffix("_partition_scheme") ? content : ""
            return ExternalDisk(id: id, size: int64(d["Size"]), scheme: scheme, partitions: partitions)
        }
    }

    /// Completa com o `diskutil info -plist <disco>`: modelo, barramento, se é interno ou imagem de disco.
    static func apply(info: [String: Any], to disk: inout ExternalDisk) {
        disk.mediaName = (info["MediaName"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        disk.bus = info["BusProtocol"] as? String ?? ""
        disk.isInternal = info["Internal"] as? Bool ?? false
        disk.isVirtual = (info["VirtualOrPhysical"] as? String) == "Virtual" || disk.bus == "Disk Image"
    }

    static func parseInfo(_ data: Data) -> [String: Any]? {
        try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }

    /// Os discos externos ligados agora. Imagens de disco só com `includeImages` (testes).
    static func externalDisks(includeImages: Bool = false) -> [ExternalDisk] {
        guard let list = run(["list", "-plist", "external"]), list.status == 0 else { return [] }
        return parseList(list.output).compactMap { disk -> ExternalDisk? in
            var disk = disk
            guard let r = run(["info", "-plist", disk.id]), r.status == 0, let info = parseInfo(r.output) else { return nil }
            apply(info: info, to: &disk)
            if disk.isInternal { return nil }
            if disk.isVirtual && !(includeImages && disk.bus == "Disk Image") { return nil }
            for i in disk.partitions.indices {
                if let r = run(["info", "-plist", disk.partitions[i].id]), r.status == 0, let pi = parseInfo(r.output) {
                    disk.partitions[i].filesystem = pi["FilesystemName"] as? String ?? pi["FilesystemUserVisibleName"] as? String ?? ""
                }
            }
            return disk
        }
        .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    /// Lê de novo o disco logo antes de apagar: o mesmo "disk4" pode ser outro aparelho se alguém desconectou e
    /// conectou outro. Devolve o motivo para não apagar, ou nil se for mesmo o disco que a pessoa escolheu.
    static func verifyBeforeErase(_ disk: ExternalDisk, allowImages: Bool = false) -> String? {
        guard let r = run(["info", "-plist", disk.id]), r.status == 0, let info = parseInfo(r.output) else {
            return String(localized: "O disco foi desconectado")
        }
        return checkBeforeErase(info: info, expected: disk, allowImages: allowImages)
    }

    static func checkBeforeErase(info: [String: Any], expected disk: ExternalDisk, allowImages: Bool) -> String? {
        if info["WholeDisk"] as? Bool != true { return String(localized: "Não é um disco inteiro") }
        if info["Internal"] as? Bool == true || info["OSInternalMedia"] as? Bool == true { return String(localized: "É um disco interno do Mac") }
        let bus = info["BusProtocol"] as? String ?? ""
        let virtual = (info["VirtualOrPhysical"] as? String) == "Virtual" || bus == "Disk Image"
        if virtual && !(allowImages && bus == "Disk Image") { return String(localized: "Não é um disco físico") }
        if int64(info["Size"]) != disk.size || (info["MediaName"] as? String ?? "").trimmingCharacters(in: .whitespaces) != disk.mediaName {
            return String(localized: "O disco mudou desde que a lista foi lida: confira o disco e tente de novo")
        }
        return nil
    }

    // MARK: Formatação

    /// Nome de volume FAT32: até 11 caracteres, maiúsculas, letras, números, _ e -. Vazio vira XBOX.
    static func volumeLabel(_ text: String) -> String {
        let out = labelCharacters(text).trimmingCharacters(in: CharacterSet(charactersIn: "_-"))
        return out.isEmpty ? "XBOX360" : out
    }

    /// Enquanto a pessoa digita: maiúsculas, sem acentos, espaço vira _, até 11 caracteres.
    static func labelCharacters(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US")).uppercased()
        var out = ""
        for ch in folded {
            guard let a = ch.asciiValue else { continue }
            if (a >= 65 && a <= 90) || (a >= 48 && a <= 57) || ch == "_" || ch == "-" { out.append(ch) }
            else if ch == " " { out.append("_") }
            if out.count == 11 { break }
        }
        return out
    }

    /// MBR + FAT32: o que o Xbox 360 lê. Apaga o disco inteiro, todas as partições.
    static func eraseArguments(disk: String, label: String) -> [String] {
        ["eraseDisk", "FAT32", volumeLabel(label), "MBRFormat", "/dev/" + disk]
    }

    /// Etapa da formatação, pela saída do diskutil.
    static func eraseStage(_ line: String) -> (fraction: Double, text: String)? {
        let l = line.lowercased()
        if l.hasPrefix("started erase") { return (0.05, String(localized: "Começando…")) }
        if l.hasPrefix("unmounting") { return (0.12, String(localized: "Desmontando o disco…")) }
        if l.hasPrefix("creating the partition map") { return (0.3, String(localized: "Criando a tabela de partições MBR…")) }
        if l.hasPrefix("waiting for partitions") { return (0.45, String(localized: "Esperando a partição…")) }
        if l.hasPrefix("formatting") { return (0.6, String(localized: "Formatando em FAT32…")) }
        if l.hasPrefix("mounting disk") { return (0.9, String(localized: "Montando o disco…")) }
        if l.hasPrefix("finished erase") { return (1, String(localized: "Pronto")) }
        return nil
    }

    /// Mensagem em português para quando a formatação falha.
    static func eraseError(_ lines: [String]) -> String {
        let text = lines.joined(separator: "\n").lowercased()
        if text.contains("could not unmount") || text.contains("unmount of") || text.contains("resource busy") || text.contains("-69888") {
            return String(localized: "O disco está em uso: feche os arquivos e janelas abertos nele (Finder, Fotos…) e tente de novo")
        }
        if needsAdmin(lines) { return String(localized: "O macOS não deixou formatar sem a senha de administrador") }
        if text.contains("could not find disk") || text.contains("no such") { return String(localized: "O disco foi desconectado") }
        if text.contains("write-protected") || text.contains("read-only") || text.contains("not writable") {
            return String(localized: "O disco está protegido contra gravação (veja se tem uma chave de trava)")
        }
        let last = lines.last { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        return last.isEmpty ? String(localized: "O diskutil não conseguiu formatar o disco") : last.replacingOccurrences(of: "Error: ", with: "")
    }

    static func needsAdmin(_ lines: [String]) -> Bool {
        let text = lines.joined(separator: "\n").lowercased()
        return text.contains("permission") || text.contains("not permitted") || text.contains("privilege")
            || text.contains("authoriz") || text.contains("must be run as root") || text.contains("-69877")
    }

    /// Comando do AppleScript que roda o diskutil como administrador (o macOS pede a senha).
    /// O nome do volume já passou por `volumeLabel`, então só tem letras, números, _ e -.
    static func adminScript(_ arguments: [String]) -> String {
        let cmd = ([executable.path] + arguments).map { "'" + $0 + "'" }.joined(separator: " ")
        return "do shell script \"\(cmd) 2>&1\" with administrator privileges"
    }

    /// Ponto de montagem da primeira partição depois de formatar (ex.: /Volumes/XBOX).
    static func mountPoint(ofFirstPartitionOf disk: String) -> String? {
        guard let r = run(["info", "-plist", disk + "s1"]), r.status == 0, let info = parseInfo(r.output),
              let m = info["MountPoint"] as? String, !m.isEmpty else { return nil }
        return m
    }

    // MARK: Auxiliares

    private static func int64(_ v: Any?) -> Int64 {
        if let n = v as? NSNumber { return n.int64Value }
        if let i = v as? Int { return Int64(i) }
        return 0
    }

    /// Roda o diskutil e espera (só para as consultas rápidas, nunca para apagar).
    static func run(_ arguments: [String]) -> (status: Int32, output: Data)? {
        let p = Process()
        p.executableURL = executable
        p.arguments = arguments
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, data)
    }
}
