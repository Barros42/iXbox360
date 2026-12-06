// Testes do script que cadastra a pasta dos jogos no Aurora (Sources/AuroraScript.swift).
// Sem Lua no Mac, o script não roda aqui: confere o texto gerado e a gravação no disco.
import Foundation

func auroraScriptTests(tmp: URL) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmp) }

    check(AuroraScanScript.luaString("a\\b\"c") == "\"a\\\\b\\\"c\"", "aurora script: aspas e \\ escapados")
    check(AuroraScanScript.luaString("Ação") == "\"A\\195\\167\\195\\163o\"", "aurora script: acento vira \\ddd (\(AuroraScanScript.luaString("Ação")))")
    check(AuroraScanScript.scanPath(["Jogos", "360"]) == "\\Jogos\\360" && AuroraScanScript.scanPath(["Games"]) == "\\Games",
          "aurora script: caminho do jeito do Aurora")

    let text = AuroraScanScript.script(gamesComponents: ["Games"], auroraPath: "_Tools\\Aurora")
    check(text.contains("scriptPermissions = { \"filesystem\", \"sql\" }"), "aurora script: pede acesso ao disco e ao banco")
    check(text.contains("local GAMES_PATH = \"\\\\Games\"\r\n"), "aurora script: pasta dos jogos")
    check(text.contains("local THIS_SCRIPT = \"_Tools\\\\Aurora\\\\User\\\\Scripts\\\\Content\\\\Filters\\\\iXbox360.lua\""),
          "aurora script: acha o disco pelo próprio script")
    check(text.contains("local RESTART_MARK = \"_Tools\\\\Aurora\\\\User\\\\iXbox360-reiniciou.txt\""), "aurora script: marca de reinício")
    check(text.contains("local DEPTH = 3"), "aurora script: profundidade")
    check(text.utf8.allSatisfy { $0 < 0x80 }, "aurora script: só ASCII")
    check(!text.replacingOccurrences(of: "\r\n", with: "").contains("\n"), "aurora script: linhas com CRLF")
    check(luaBlocksBalance(text), "aurora script: cada function/if/for/while fecha com end")
    check(text.contains("pcall(main)") && text.contains("Aurora.Restart()"), "aurora script: roda protegido e reinicia o Aurora")

    // gravar no disco
    let volume = tmp.appendingPathComponent("XBOX360", isDirectory: true)
    try fm.createDirectory(at: volume, withIntermediateDirectories: true)
    check(try AuroraScanScript.sync(volume: volume, gamesComponents: ["Games"], enabled: true) == .noAurora, "aurora script: disco sem Aurora")
    let freestyle = volume.appendingPathComponent("_Tools/Freestyle")
    let aurora = volume.appendingPathComponent("_Tools/Aurora")
    for dir in [freestyle, aurora] {
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("XEX2".utf8).write(to: dir.appendingPathComponent("default.xex"))
    }
    check(AuroraScanScript.auroraFolder(onVolume: volume)?.standardizedFileURL == aurora.standardizedFileURL,
          "aurora script: acha _Tools/Aurora antes do primeiro boot (sem banco), não o Freestyle")
    let script = AuroraScanScript.scriptURL(aurora: aurora)
    check(try AuroraScanScript.sync(volume: volume, gamesComponents: ["Games"], enabled: true) == .installed
          && (try? String(contentsOf: script, encoding: .utf8)) == text, "aurora script: gravado em User/Scripts/Content/Filters")
    check(try AuroraScanScript.sync(volume: volume, gamesComponents: ["Games"], enabled: true) == .unchanged, "aurora script: igual, não regrava")

    let mark = AuroraScanScript.restartMarkURL(aurora: aurora)
    try Data("iXbox360\r\n".utf8).write(to: mark)
    let appleDouble = script.deletingLastPathComponent().appendingPathComponent("._iXbox360.lua")
    try Data([0x00, 0x05, 0x16, 0x07]).write(to: appleDouble)
    check(try AuroraScanScript.sync(volume: volume, gamesComponents: ["Jogos", "360"], enabled: true) == .updated
          && (try? String(contentsOf: script, encoding: .utf8))?.contains("local GAMES_PATH = \"\\\\Jogos\\\\360\"") == true,
          "aurora script: pasta nova atualiza o script")
    check(!fm.fileExists(atPath: mark.path) && !fm.fileExists(atPath: appleDouble.path),
          "aurora script: script novo apaga a marca de reinício e o ._ do macOS")
    check(try AuroraScanScript.sync(volume: volume, gamesComponents: [], enabled: true) == .gamesAtRoot && !fm.fileExists(atPath: script.path),
          "aurora script: jogos na raiz do disco não cadastra")
    _ = try AuroraScanScript.sync(volume: volume, gamesComponents: ["Games"], enabled: true)
    check(try AuroraScanScript.sync(volume: volume, gamesComponents: ["Games"], enabled: false) == .removed && !fm.fileExists(atPath: script.path),
          "aurora script: desligado, sai do disco")
    check(try AuroraScanScript.sync(volume: volume, gamesComponents: ["Games"], enabled: false) == .nothingToDo, "aurora script: desligado e sem script")
    check(AuroraScanScript.xboxPath(of: aurora, in: volume) == "_Tools\\Aurora", "aurora script: caminho do Aurora a partir da raiz")
}

/// Conta os blocos do Lua (fora de comentários e textos): cada function, if, for e while precisa de um end.
private func luaBlocksBalance(_ lua: String) -> Bool {
    var code = ""
    for line in lua.components(separatedBy: "\r\n") {
        var out = "", inString = false, escaped = false
        var chars = Array(line)[...]
        while let c = chars.first {
            chars = chars.dropFirst()
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                continue
            }
            if c == "-", chars.first == "-" { break }
            if c == "\"" { inString = true; continue }
            out.append(c)
        }
        code += out + "\n"
    }
    let words = code.split { !($0.isLetter || $0.isNumber || $0 == "_") }.map(String.init)
    let opens = words.filter { ["function", "if", "for", "while"].contains($0) }.count
    let ends = words.filter { $0 == "end" }.count
    return opens == ends && opens > 10
}
