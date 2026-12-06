// Cadastro automático da pasta dos jogos no Aurora (Settings › Content › Scan Paths).
//
// O Aurora guarda cada caminho de busca com o número de série do disco, e esse número só o Xbox 360 calcula
// (no disco externo é um hash; o banco nem existe antes do primeiro boot). Por isso o cadastro não é feito
// no Mac: o app deixa um script Lua na pasta de filtros do Aurora, que o Aurora roda sozinho ao abrir.
// O script acha o disco que tem ele mesmo, cadastra a pasta dos jogos se faltar e reinicia o Aurora uma vez.
// Só depende do Foundation, para poder ser testado fora do app.

import Foundation

enum AuroraScanScript {
    static let fileName = "iXbox360.lua"
    /// Marca que o script grava no Xbox 360 quando reinicia o Aurora: sem ela, um banco que não grava
    /// faria o Aurora reiniciar a cada boot.
    static let restartMarkName = "iXbox360-reiniciou.txt"
    /// Níveis abaixo da pasta dos jogos: Games › Nome › TitleID › 00007000 › arquivo do jogo.
    static let depth = 3

    enum Outcome: Equatable {
        case installed, updated, unchanged, removed, nothingToDo
        /// O disco não tem o Aurora.
        case noAurora
        /// A pasta dos jogos é a raiz do disco: buscar ali pegaria o exploit e o próprio Aurora.
        case gamesAtRoot
    }

    /// A pasta do Aurora no disco (a que tem default.xex). Funciona antes do primeiro boot, quando ainda não tem banco.
    static func auroraFolder(onVolume volume: URL) -> URL? {
        let fm = FileManager.default
        func dirs(_ url: URL) -> [URL] {
            ((try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        func isAurora(_ url: URL) -> Bool {
            url.lastPathComponent.lowercased().contains("aurora")
                && fm.fileExists(atPath: url.appendingPathComponent("default.xex").path)
        }
        let top = dirs(volume)
        return top.first(where: isAurora) ?? top.lazy.flatMap { dirs($0) }.first(where: isAurora)
    }

    static func scriptURL(aurora: URL) -> URL {
        aurora.appendingPathComponent("User/Scripts/Content/Filters", isDirectory: true).appendingPathComponent(fileName)
    }

    static func restartMarkURL(aurora: URL) -> URL {
        aurora.appendingPathComponent("User", isDirectory: true).appendingPathComponent(restartMarkName)
    }

    /// Caminho do jeito que o Aurora guarda: "\Games", "\Jogos\360".
    static func scanPath(_ components: [String]) -> String {
        "\\" + components.joined(separator: "\\")
    }

    /// Caminho de `url` a partir da raiz do disco, com \ ("_Tools\Aurora").
    static func xboxPath(of url: URL, in volume: URL) -> String {
        let base = volume.standardizedFileURL.pathComponents, parts = url.standardizedFileURL.pathComponents
        return parts.dropFirst(base.count).joined(separator: "\\")
    }

    /// Texto Lua entre aspas. Fora do ASCII vira \ddd: o arquivo fica só em ASCII, que é o que o Aurora lê com certeza.
    static func luaString(_ s: String) -> String {
        var out = "\""
        for byte in s.utf8 {
            switch byte {
            case 0x5C: out += "\\\\"
            case 0x22: out += "\\\""
            case 0x20...0x7E: out += String(UnicodeScalar(byte))
            default: out += "\\" + String(byte)
            }
        }
        return out + "\""
    }

    /// O script. `auroraPath` é a pasta do Aurora a partir da raiz do disco ("_Tools\Aurora").
    static func script(gamesComponents: [String], auroraPath: String) -> String {
        let me = auroraPath + "\\User\\Scripts\\Content\\Filters\\" + fileName
        let mark = auroraPath + "\\User\\" + restartMarkName
        let lines = [
            "-- iXbox360: cadastra a pasta dos jogos do disco externo no Aurora (Settings > Content > Scan Paths).",
            "-- O Aurora roda este arquivo sozinho ao abrir. Ele foi gravado pelo app iXbox360 no Mac;",
            "-- pode apagar se nao quiser mais o cadastro automatico.",
            "scriptPermissions = { \"filesystem\", \"sql\" }",
            "",
            "local GAMES_PATH = \(luaString(scanPath(gamesComponents)))",
            "local DEPTH = \(depth)",
            "local THIS_SCRIPT = \(luaString(me))",
            "local RESTART_MARK = \(luaString(mark))",
            "",
            "local function log(text)",
            "    print(\"iXbox360: \" .. text)",
            "end",
            "",
            "-- O Aurora mostra o disco de onde abriu (Game:) com um _ antes do numero de serie.",
            "local function serialKey(serial)",
            "    local s = string.lower(tostring(serial or \"\"))",
            "    if string.sub(s, 1, 1) == \"_\" then s = string.sub(s, 2) end",
            "    return s",
            "end",
            "",
            "local function pathKey(path)",
            "    local p = string.lower(tostring(path or \"\"))",
            "    p = string.gsub(p, \"^\\\\+\", \"\")",
            "    p = string.gsub(p, \"\\\\+$\", \"\")",
            "    return p",
            "end",
            "",
            "local function rootOf(drive)",
            "    local mount = tostring(drive[\"MountPoint\"] or \"\")",
            "    if mount ~= \"\" and string.sub(mount, -1) ~= \"\\\\\" then mount = mount .. \"\\\\\" end",
            "    return mount",
            "end",
            "",
            "-- O disco preparado pelo iXbox360 e o que tem este script. Se tiver mais de um, fica com o",
            "-- disco de onde o Aurora abriu.",
            "local function findDisk()",
            "    local drives = FileSystem.GetDrives(false) or {}",
            "    local running = \"\"",
            "    for _, drive in pairs(drives) do",
            "        if string.lower(string.sub(rootOf(drive), 1, 5)) == \"game:\" then running = serialKey(drive[\"Serial\"]) end",
            "    end",
            "    local found, count = {}, 0",
            "    for _, drive in pairs(drives) do",
            "        local root = rootOf(drive)",
            "        local serial = tostring(drive[\"Serial\"] or \"\")",
            "        if root ~= \"\" and serial ~= \"\" and string.lower(string.sub(root, 1, 5)) ~= \"game:\"",
            "           and FileSystem.FileExists(root .. THIS_SCRIPT) then",
            "            if running ~= \"\" and serialKey(serial) == running then return root, serial end",
            "            if found[serialKey(serial)] == nil then count = count + 1 end",
            "            found[serialKey(serial)] = { root = root, serial = serial }",
            "        end",
            "    end",
            "    if count == 1 then",
            "        for _, d in pairs(found) do return d.root, d.serial end",
            "    end",
            "    return nil, nil",
            "end",
            "",
            "local function quote(text)",
            "    return \"'\" .. (string.gsub(text, \"'\", \"''\")) .. \"'\"",
            "end",
            "",
            "local function run(sql)",
            "    local ok, result = pcall(Sql.Execute, sql)",
            "    if not ok then log(\"erro no banco: \" .. tostring(result)) end",
            "end",
            "",
            "-- A linha da pasta dos jogos neste disco; false se nao tem; nil se nao deu para ler.",
            "local function current(serial)",
            "    local ok, rows = pcall(Sql.ExecuteFetchRows,",
            "        \"SELECT Id AS id, Path AS path, DeviceId AS device, Depth AS depth FROM ScanPaths\")",
            "    if not ok or rows == nil then return nil end",
            "    for _, row in pairs(rows) do",
            "        if pathKey(row[\"path\"]) == pathKey(GAMES_PATH) and serialKey(row[\"device\"]) == serialKey(serial) then",
            "            return row",
            "        end",
            "    end",
            "    return false",
            "end",
            "",
            "-- true se mudou o banco.",
            "local function register(serial)",
            "    local row = current(serial)",
            "    if row == nil then",
            "        log(\"nao deu para ler os caminhos de busca\")",
            "        return false",
            "    end",
            "    if row then",
            "        local id = tonumber(row[\"id\"])",
            "        if id == nil or (tonumber(row[\"depth\"]) or 0) >= DEPTH then return false end",
            "        run(\"UPDATE ScanPaths SET Depth = \" .. DEPTH .. \" WHERE Id = \" .. id)",
            "        log(GAMES_PATH .. \": profundidade da busca aumentada para \" .. DEPTH)",
            "        return true",
            "    end",
            "    local values = quote(GAMES_PATH) .. \", \" .. quote(serial) .. \", \" .. DEPTH",
            "    run(\"INSERT INTO ScanPaths (Path, DeviceId, Depth, ScriptData) VALUES (\" .. values .. \", '')\")",
            "    if not current(serial) then",
            "        run(\"INSERT INTO ScanPaths (Path, DeviceId, Depth) VALUES (\" .. values .. \")\")",
            "    end",
            "    if current(serial) then",
            "        log(GAMES_PATH .. \" cadastrada nos caminhos de busca\")",
            "        return true",
            "    end",
            "    log(\"nao deu para cadastrar \" .. GAMES_PATH)",
            "    return false",
            "end",
            "",
            "local function main()",
            "    if FileSystem == nil or Sql == nil then",
            "        log(\"sem acesso ao disco ou ao banco do Aurora\")",
            "        return",
            "    end",
            "    local root, serial = findDisk()",
            "    if root == nil then",
            "        log(\"disco externo do iXbox360 nao encontrado\")",
            "        return",
            "    end",
            "    local mark = root .. RESTART_MARK",
            "    if not register(serial) then",
            "        -- ja estava cadastrada: o reinicio anterior valeu",
            "        if FileSystem.FileExists(mark) then FileSystem.DeleteFile(mark) end",
            "        return",
            "    end",
            "    -- O Aurora so le os caminhos de busca ao abrir: reinicia uma vez. Se ja reiniciou por isso e o",
            "    -- cadastro nao ficou, nao reinicia de novo (o Xbox 360 ficaria reiniciando a cada boot).",
            "    if FileSystem.FileExists(mark) then",
            "        log(\"cadastrada sem reiniciar; se os jogos nao aparecerem, veja Settings > Content > Scan Paths\")",
            "        return",
            "    end",
            "    FileSystem.WriteFile(mark, \"iXbox360\\r\\n\")",
            "    if FileSystem.FileExists(mark) and Aurora ~= nil and Aurora.Restart ~= nil then",
            "        log(\"reiniciando o Aurora para ler a pasta nova\")",
            "        Aurora.Restart()",
            "    end",
            "end",
            "",
            "local ok, err = pcall(main)",
            "if not ok then log(\"erro: \" .. tostring(err)) end",
        ]
        // CRLF, como os scripts que vêm com o Aurora
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// Grava, atualiza ou tira o script do disco. Script novo apaga a marca de reinício: o Aurora pode reiniciar de novo
    /// para ler a pasta nova.
    static func sync(volume: URL, gamesComponents: [String], enabled: Bool) throws -> Outcome {
        let fm = FileManager.default
        guard let aurora = auroraFolder(onVolume: volume) else { return .noAurora }
        let url = scriptURL(aurora: aurora)
        let exists = fm.fileExists(atPath: url.path)
        guard enabled, !gamesComponents.isEmpty else {
            if exists { try fm.removeItem(at: url) }
            if !enabled { return exists ? .removed : .nothingToDo }
            return .gamesAtRoot
        }
        let text = script(gamesComponents: gamesComponents, auroraPath: xboxPath(of: aurora, in: volume))
        let data = Data(text.utf8)
        if exists, (try? Data(contentsOf: url)) == data { return .unchanged }
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        // um ._iXbox360.lua do macOS seria lido pelo Aurora como script
        try? fm.removeItem(at: url.deletingLastPathComponent().appendingPathComponent("._" + fileName))
        try? fm.removeItem(at: restartMarkURL(aurora: aurora))
        return exists ? .updated : .installed
    }
}
