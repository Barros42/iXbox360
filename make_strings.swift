// Gera as traduções do app (pt-BR.lproj, en.lproj e es.lproj) no build.
//   make_strings <pasta .stringsdata> <pasta Localization> <Contents/Resources> [--info-plist Info.plist] [--keys <arquivo.json>]
// As chaves são os textos em português do código (o swiftc tira com -emit-localized-strings).
// Localization/en.json e es.json: { "texto em português": "tradução" }.
// Localization/InfoPlist.json: { "en": { "NSLocalNetworkUsageDescription": "…" }, "es": { … } }; o português sai do
// Info.plist (e os nomes de tipo de documento são a própria chave), para o macOS não cair no inglês.
// Confere: chaves sem tradução e traduções que sobraram (só avisa) e marcadores (%@, %lld…) diferentes (para o build).

import Foundation

let args = CommandLine.arguments
guard args.count >= 4 else {
    FileHandle.standardError.write("uso: make_strings <stringsdata> <Localization> <Resources> [--keys arquivo.json]\n".data(using: .utf8)!)
    exit(2)
}
let stringsDir = URL(fileURLWithPath: args[1])
let localizationDir = URL(fileURLWithPath: args[2])
let resources = URL(fileURLWithPath: args[3])
func option(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
let keysOut = option("--keys")
let infoPlistPath = option("--info-plist")
let fm = FileManager.default

func fail(_ message: String) -> Never {
    FileHandle.standardError.write("make_strings: \(message)\n".data(using: .utf8)!)
    exit(1)
}

// MARK: - Chaves do código

var keys = Set<String>()
/// O texto em português de cada chave: a própria chave, ou o defaultValue de String(localized:defaultValue:)
/// (usado quando o mesmo texto tem dois sentidos, como "Disco": o do Mac e o do jogo).
var source: [String: String] = [:]
let dataFiles = ((try? fm.contentsOfDirectory(at: stringsDir, includingPropertiesForKeys: nil)) ?? [])
    .filter { $0.pathExtension == "stringsdata" }
guard !dataFiles.isEmpty else { fail("nenhum .stringsdata em \(stringsDir.path)") }
for file in dataFiles {
    guard let data = try? Data(contentsOf: file),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let tables = json["tables"] as? [String: Any] else { fail("não deu para ler \(file.lastPathComponent)") }
    for (table, entries) in tables {
        guard table == "Localizable" else {
            print("  aviso: tabela \(table) em \(file.lastPathComponent) fica de fora")
            continue
        }
        for entry in entries as? [[String: Any]] ?? [] {
            // "" é o "sem dica" de .help(x ? "" : "…"): não tem o que traduzir
            if let key = entry["key"] as? String, !key.isEmpty {
                keys.insert(key)
                source[key] = entry["value"] as? String ?? source[key] ?? key
            }
        }
    }
}
let sortedKeys = keys.sorted()
if let keysOut {
    let data = try JSONSerialization.data(withJSONObject: sortedKeys, options: [.prettyPrinted, .withoutEscapingSlashes])
    try data.write(to: URL(fileURLWithPath: keysOut))
}

// MARK: - Marcadores (%@, %lld, %1$@…)

let specifier = try NSRegularExpression(
    pattern: #"%(?:(\d+)\$)?[-+ #0']*(?:\d+|\*)?(?:\.(?:\d+|\*))?(hh|h|ll|l|q|z|t|j|L)?([@dDiuUxXoOfFeEgGcCsSpaA%])"#)

/// Posição → tipo de cada marcador ("lld", "@"…). nil se mistura marcadores com e sem posição.
func placeholders(_ s: String) -> [Int: String]? {
    var result: [Int: String] = [:]
    var next = 1, positional = false, sequential = false
    for m in specifier.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
        let conversion = Range(m.range(at: 3), in: s).map { String(s[$0]) } ?? ""
        if conversion == "%" { continue }
        let length = Range(m.range(at: 2), in: s).map { String(s[$0]) } ?? ""
        var type = length + conversion
        if type == "i" { type = "d" }
        if let r = Range(m.range(at: 1), in: s), let index = Int(s[r]) {
            positional = true
            result[index] = type
        } else {
            sequential = true
            result[next] = type
            next += 1
        }
    }
    return positional && sequential ? nil : result
}

// MARK: - Traduções

func readJSON(_ name: String) -> [String: Any] {
    let url = localizationDir.appendingPathComponent(name)
    guard fm.fileExists(atPath: url.path) else { return [:] }
    guard let data = try? Data(contentsOf: url),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { fail("\(name) não é um JSON válido") }
    return obj
}

func write(_ table: [String: String], _ name: String, _ lproj: String) throws {
    let dir = resources.appendingPathComponent("\(lproj).lproj", isDirectory: true)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let data = try PropertyListSerialization.data(fromPropertyList: table, format: .xml, options: 0)
    try data.write(to: dir.appendingPathComponent(name))
}

var errors: [String] = []
// português: o próprio texto do código (assim nada cai para outro idioma)
try write(Dictionary(uniqueKeysWithValues: sortedKeys.map { ($0, source[$0] ?? $0) }), "Localizable.strings", "pt-BR")

for lang in ["en", "es"] {
    let raw = readJSON("\(lang).json")
    var table: [String: String] = [:]
    var missing: [String] = []
    for key in sortedKeys {
        let original = source[key] ?? key
        guard let value = raw[key] as? String, !value.isEmpty else {
            missing.append(key)
            table[key] = original
            continue
        }
        if placeholders(original) == nil || placeholders(value) != placeholders(original) {
            errors.append("\(lang): os marcadores não batem em \"\(key)\" → \"\(value)\"")
        }
        table[key] = value
    }
    let stale = raw.keys.filter { !keys.contains($0) }.sorted()
    try write(table, "Localizable.strings", lang)
    print("  \(lang): \(sortedKeys.count - missing.count) de \(sortedKeys.count) textos traduzidos")
    if !missing.isEmpty {
        print("  aviso: \(missing.count) sem tradução em \(lang).json (ficam em português):")
        for key in missing.prefix(15) { print("    \(key)") }
        if missing.count > 15 { print("    …") }
    }
    if !stale.isEmpty { print("  aviso: \(stale.count) traduções em \(lang).json que o código não usa mais") }
}

let infoPlist = readJSON("InfoPlist.json")
var infoKeys = Set<String>()
for (lang, entries) in infoPlist {
    guard let table = entries as? [String: String] else { fail("InfoPlist.json: \(lang) não é um dicionário de textos") }
    try write(table, "InfoPlist.strings", lang)
    infoKeys.formUnion(table.keys)
}
if let infoPlistPath, !infoKeys.isEmpty {
    guard let data = fm.contents(atPath: infoPlistPath),
          let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
        fail("não deu para ler \(infoPlistPath)")
    }
    // chave do Info.plist (NS…/CF…) → o texto que está lá; nome de tipo de documento → ele mesmo
    let portuguese = Dictionary(uniqueKeysWithValues: infoKeys.map { ($0, info[$0] as? String ?? $0) })
    try write(portuguese, "InfoPlist.strings", "pt-BR")
}

if !errors.isEmpty {
    errors.forEach { FileHandle.standardError.write("make_strings: \($0)\n".data(using: .utf8)!) }
    exit(1)
}
