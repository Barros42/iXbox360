// Deixa os jogos prontos no Aurora (o dashboard do Xbox 360) direto no disco externo, sem internet no Xbox 360:
//  • capa, fundo, ícone, banner e screenshots em arquivos .asset, em <Aurora>/Data/GameData/<TitleID>_<Id>/
//  • descrição, desenvolvedora, publisher e lançamento no banco <Aurora>/Data/DataBases/Content.db
// O formato .asset segue o Aurora Asset Editor (github.com/XboxUnity/AuroraAssetEditor, domínio público),
// conferido contra os arquivos de referência gerados pela biblioteca original do Aurora.
// O Aurora só cria a entrada de um jogo (o Id) quando encontra o jogo no Xbox 360, então um jogo recém-copiado
// precisa aparecer no Aurora uma vez antes de receber capa e descrição.
// Só depende de Foundation, CoreGraphics, ImageIO e SQLite3, para poder ser testado fora do app.

import Foundation
import CoreGraphics
import ImageIO
import SQLite3

/// Imagem RGBA sem alfa pré-multiplicado, 4 bytes por pixel, linha a linha de cima para baixo.
struct RGBAImage: Equatable {
    let width: Int
    let height: Int
    var pixels: [UInt8]

    init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    init(width: Int, height: Int, fill: (UInt8, UInt8, UInt8, UInt8)) {
        self.width = width
        self.height = height
        pixels = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<(width * height) {
            pixels[i * 4] = fill.0; pixels[i * 4 + 1] = fill.1; pixels[i * 4 + 2] = fill.2; pixels[i * 4 + 3] = fill.3
        }
    }
}

// MARK: - Textura do Xbox 360

/// Textura linear (não "tiled") do Xbox 360, como a biblioteca do Aurora grava:
/// DXT5 (BC3, a opção comprimida, padrão do Aurora) ou A8R8G8B8 sem compressão.
enum AuroraTexture {
    enum Format { case dxt5, argb }

    static let headerLength = 52

    struct Layout {
        let rowPitch: Int      // bytes por linha de blocos (ou de pixels)
        let rows: Int          // linhas gravadas, com as de enchimento
        let unitBytes: Int
        let unitsWide: Int
        let unitsHigh: Int
        var paddedLength: Int { rowPitch * rows }
    }

    private static func align(_ v: Int, _ a: Int) -> Int { (v + a - 1) / a * a }

    static func layout(width: Int, height: Int, format: Format) -> Layout {
        let side = format == .dxt5 ? 4 : 1
        let unitBytes = format == .dxt5 ? 16 : 4
        let wide = (width + side - 1) / side
        let high = (height + side - 1) / side
        return Layout(rowPitch: align(align(wide, 32) * unitBytes, 256), rows: align(high, 32),
                      unitBytes: unitBytes, unitsWide: wide, unitsHigh: high)
    }

    /// Os 52 bytes do D3DBaseTexture (big-endian).
    static func header(width: Int, height: Int, format: Format) -> [UInt8] {
        let l = layout(width: width, height: height, format: format)
        var w = [UInt32](repeating: 0, count: 13)
        w[0] = 3                         // recurso: textura
        w[1] = 1                         // contagem de referências
        w[5] = 0xFFFF_0000               // BaseFlush
        w[6] = 0xFFFF_0000               // MipFlush
        w[7] = (UInt32(l.rowPitch / 128) & 0x1FF) << 22 | 2   // linear, pitch em unidades de 128 bytes, tipo textura
        let (dataFormat, endian, swizzle): (UInt32, UInt32, [UInt32]) =
            format == .dxt5 ? (0x14, 1, [0, 1, 2, 3])           // DXT4/5, bytes trocados de 2 em 2, RGBA
                            : (0x06, 2, [2, 1, 0, 3])           // 8888, bytes trocados de 4 em 4, BGRA
        w[8] = endian << 6 | dataFormat
        w[9] = (UInt32(height - 1) & 0x1FFF) << 13 | (UInt32(width - 1) & 0x1FFF)
        w[10] = swizzle[0] << 1 | swizzle[1] << 4 | swizzle[2] << 7 | swizzle[3] << 10
        w[12] = 1 << 11 | 1 << 9         // mips empacotados, 2D
        return w.flatMap { [UInt8($0 >> 24), UInt8($0 >> 16 & 0xFF), UInt8($0 >> 8 & 0xFF), UInt8($0 & 0xFF)] }
    }

    /// Lê largura, altura e formato de um cabeçalho (nil se não for um formato que este app grava).
    static func describe(header h: [UInt8]) -> (width: Int, height: Int, format: Format)? {
        guard h.count >= headerLength else { return nil }
        func word(_ i: Int) -> UInt32 { UInt32(h[i * 4]) << 24 | UInt32(h[i * 4 + 1]) << 16 | UInt32(h[i * 4 + 2]) << 8 | UInt32(h[i * 4 + 3]) }
        let size = word(9)
        let width = Int(size & 0x1FFF) + 1, height = Int(size >> 13 & 0x1FFF) + 1
        switch word(8) & 0x3F {
        case 0x14: return (width, height, .dxt5)
        case 0x06: return (width, height, .argb)
        default: return nil
        }
    }

    static func encode(_ image: RGBAImage, format: Format) -> (header: [UInt8], data: [UInt8]) {
        let h = header(width: image.width, height: image.height, format: format)
        return (h, format == .dxt5 ? encodeDXT5(image) : encodeARGB(image))
    }

    static func encodeARGB(_ image: RGBAImage) -> [UInt8] {
        let l = layout(width: image.width, height: image.height, format: .argb)
        var out = [UInt8](repeating: 0, count: l.paddedLength)
        for y in 0..<image.height {
            for x in 0..<image.width {
                let s = (y * image.width + x) * 4, d = y * l.rowPitch + x * 4
                out[d] = image.pixels[s + 3]; out[d + 1] = image.pixels[s]
                out[d + 2] = image.pixels[s + 1]; out[d + 3] = image.pixels[s + 2]
            }
        }
        return out
    }

    static func encodeDXT5(_ image: RGBAImage) -> [UInt8] {
        let l = layout(width: image.width, height: image.height, format: .dxt5)
        var out = [UInt8](repeating: 0, count: l.paddedLength)
        // Bloco parcial na borda: as posições de fora copiam das colunas/linhas 0, 0, 0, 1 (como a biblioteca do Aurora).
        let source = [0, 0, 0, 1]
        func pos(_ p: Int, _ inside: Int) -> Int { var s = p; while s >= inside { s = source[s] }; return s }
        var texels = [UInt8](repeating: 0, count: 64)
        for by in 0..<l.unitsHigh {
            for bx in 0..<l.unitsWide {
                let cols = min(4, image.width - bx * 4), rows = min(4, image.height - by * 4)
                for i in 0..<16 {
                    let x = bx * 4 + pos(i % 4, cols), y = by * 4 + pos(i / 4, rows)
                    let s = (y * image.width + x) * 4
                    texels[i * 4] = image.pixels[s]; texels[i * 4 + 1] = image.pixels[s + 1]
                    texels[i * 4 + 2] = image.pixels[s + 2]; texels[i * 4 + 3] = image.pixels[s + 3]
                }
                let block = encodeBC3Block(texels)
                let start = by * l.rowPitch + bx * 16
                out.replaceSubrange(start..<start + 16, with: block)
            }
        }
        swap16(&out)
        return out
    }

    /// O Xbox 360 é big-endian: os bytes de cada palavra de 16 bits ficam trocados.
    static func swap16(_ d: inout [UInt8]) {
        var i = 0
        while i + 1 < d.count { d.swapAt(i, i + 1); i += 2 }
    }

    // MARK: Bloco BC3 (DXT5): 8 bytes de alfa + 8 de cor, para 4×4 pixels

    static func encodeBC3Block(_ t: [UInt8]) -> [UInt8] {
        var block = [UInt8](repeating: 0, count: 16)

        // Alfa: extremos e 6 níveis entre eles (modo de 8 níveis, a0 > a1)
        var minA = 255, maxA = 0
        for i in 0..<16 { minA = min(minA, Int(t[i * 4 + 3])); maxA = max(maxA, Int(t[i * 4 + 3])) }
        block[0] = UInt8(maxA); block[1] = UInt8(minA)
        if maxA > minA {
            var levels = [maxA, minA]
            for k in 1...6 { levels.append(((7 - k) * maxA + k * minA + 3) / 7) }
            var bits: UInt64 = 0
            for i in 0..<16 {
                let a = Int(t[i * 4 + 3])
                var best = 0, bestErr = Int.max
                for (code, v) in levels.enumerated() where abs(v - a) < bestErr { best = code; bestErr = abs(v - a) }
                bits |= UInt64(best) << UInt64(3 * i)
            }
            for b in 0..<6 { block[2 + b] = UInt8(bits >> UInt64(8 * b) & 0xFF) }
        } // tudo igual: índices 0 (= a0)

        // Cor: extremos no eixo principal das cores do bloco
        var pts = [(Float, Float, Float)]()
        pts.reserveCapacity(16)
        var mean: (Float, Float, Float) = (0, 0, 0)
        for i in 0..<16 {
            let p = (Float(t[i * 4]), Float(t[i * 4 + 1]), Float(t[i * 4 + 2]))
            pts.append(p); mean.0 += p.0; mean.1 += p.1; mean.2 += p.2
        }
        mean = (mean.0 / 16, mean.1 / 16, mean.2 / 16)
        var c = [Float](repeating: 0, count: 6) // rr rg rb gg gb bb
        for p in pts {
            let r = p.0 - mean.0, g = p.1 - mean.1, b = p.2 - mean.2
            c[0] += r * r; c[1] += r * g; c[2] += r * b; c[3] += g * g; c[4] += g * b; c[5] += b * b
        }
        var axis: (Float, Float, Float) = (1, 1, 1)
        for _ in 0..<8 {
            let n = (c[0] * axis.0 + c[1] * axis.1 + c[2] * axis.2,
                     c[1] * axis.0 + c[3] * axis.1 + c[4] * axis.2,
                     c[2] * axis.0 + c[4] * axis.1 + c[5] * axis.2)
            let len = max(abs(n.0), abs(n.1), abs(n.2))
            if len < 1e-6 { break }
            axis = (n.0 / len, n.1 / len, n.2 / len)
        }
        var lo = Float.greatestFiniteMagnitude, hi = -Float.greatestFiniteMagnitude
        for p in pts {
            let d = (p.0 - mean.0) * axis.0 + (p.1 - mean.1) * axis.1 + (p.2 - mean.2) * axis.2
            lo = min(lo, d); hi = max(hi, d)
        }
        let norm2 = axis.0 * axis.0 + axis.1 * axis.1 + axis.2 * axis.2
        func point(_ d: Float) -> (Float, Float, Float) {
            let k = norm2 > 0 ? d / norm2 : 0
            return (mean.0 + axis.0 * k, mean.1 + axis.1 * k, mean.2 + axis.2 * k)
        }
        var c0 = pack565(point(hi)), c1 = pack565(point(lo))
        if c0 < c1 { swap(&c0, &c1) }
        block[8] = UInt8(c0 & 0xFF); block[9] = UInt8(c0 >> 8)
        block[10] = UInt8(c1 & 0xFF); block[11] = UInt8(c1 >> 8)
        if c0 == c1 { return block } // cor única: índices 0

        // Com c0 > c1 a paleta tem 4 cores: c0, c1, 2/3·c0+1/3·c1, 1/3·c0+2/3·c1
        let e0 = unpack565(c0), e1 = unpack565(c1)
        let palette = [e0, e1,
                       (e0.0 + (e1.0 - e0.0) / 3, e0.1 + (e1.1 - e0.1) / 3, e0.2 + (e1.2 - e0.2) / 3),
                       (e0.0 + (e1.0 - e0.0) * 2 / 3, e0.1 + (e1.1 - e0.1) * 2 / 3, e0.2 + (e1.2 - e0.2) * 2 / 3)]
        var bits: UInt32 = 0
        for (i, p) in pts.enumerated() {
            var best = 0, bestErr = Float.greatestFiniteMagnitude
            for (code, q) in palette.enumerated() {
                let e = (p.0 - q.0) * (p.0 - q.0) + (p.1 - q.1) * (p.1 - q.1) + (p.2 - q.2) * (p.2 - q.2)
                if e < bestErr { best = code; bestErr = e }
            }
            bits |= UInt32(best) << UInt32(2 * i)
        }
        for b in 0..<4 { block[12 + b] = UInt8(bits >> UInt32(8 * b) & 0xFF) }
        return block
    }

    static func pack565(_ p: (Float, Float, Float)) -> UInt16 {
        func q(_ v: Float, _ maxv: Float) -> UInt16 { UInt16((min(max(v, 0), 255) * maxv / 255).rounded()) }
        return q(p.0, 31) << 11 | q(p.1, 63) << 5 | q(p.2, 31)
    }

    static func unpack565(_ c: UInt16) -> (Float, Float, Float) {
        let r = Int(c >> 11 & 31), g = Int(c >> 5 & 63), b = Int(c & 31)
        return (Float(r << 3 | r >> 2), Float(g << 2 | g >> 4), Float(b << 3 | b >> 2))
    }

    // MARK: Leitura (para conferir)

    static func decode(header: [UInt8], data: [UInt8]) -> RGBAImage? {
        guard let (w, h, format) = describe(header: header) else { return nil }
        let l = layout(width: w, height: h, format: format)
        func word(_ i: Int) -> UInt32 { UInt32(header[i * 4]) << 24 | UInt32(header[i * 4 + 1]) << 16 | UInt32(header[i * 4 + 2]) << 8 | UInt32(header[i * 4 + 3]) }
        let unit = format == .dxt5 ? 16 : 4
        let pitch = Int(word(7) >> 22 & 0x1FF) * 128 // o pitch vem do cabeçalho, como na biblioteca do Aurora
        guard pitch >= l.unitsWide * unit, data.count >= (l.unitsHigh - 1) * pitch + l.unitsWide * unit else { return nil }
        var img = RGBAImage(width: w, height: h, fill: (0, 0, 0, 0))
        if format == .argb {
            for y in 0..<h { for x in 0..<w {
                let s = y * pitch + x * 4, d = (y * w + x) * 4
                img.pixels[d] = data[s + 1]; img.pixels[d + 1] = data[s + 2]; img.pixels[d + 2] = data[s + 3]; img.pixels[d + 3] = data[s]
            } }
            return img
        }
        for by in 0..<l.unitsHigh {
            for bx in 0..<l.unitsWide {
                let start = by * pitch + bx * 16
                var block = Array(data[start..<start + 16])
                swap16(&block)
                let texels = decodeBC3Block(block)
                for i in 0..<16 {
                    let x = bx * 4 + i % 4, y = by * 4 + i / 4
                    guard x < w, y < h else { continue }
                    let d = (y * w + x) * 4
                    img.pixels.replaceSubrange(d..<d + 4, with: texels[i * 4..<i * 4 + 4])
                }
            }
        }
        return img
    }

    static func decodeBC3Block(_ b: [UInt8]) -> [UInt8] {
        let a0 = Int(b[0]), a1 = Int(b[1])
        var alphas = [a0, a1]
        if a0 > a1 { for k in 1...6 { alphas.append(((7 - k) * a0 + k * a1 + 3) / 7) } }
        else { for k in 1...4 { alphas.append(((5 - k) * a0 + k * a1 + 2) / 5) }; alphas += [0, 255] }
        var abits: UInt64 = 0
        for i in 0..<6 { abits |= UInt64(b[2 + i]) << UInt64(8 * i) }
        let c0 = UInt16(b[8]) | UInt16(b[9]) << 8, c1 = UInt16(b[10]) | UInt16(b[11]) << 8
        let e0 = unpack565(c0), e1 = unpack565(c1)
        let colors: [(Float, Float, Float)] = c0 > c1
            ? [e0, e1, (e0.0 + (e1.0 - e0.0) / 3, e0.1 + (e1.1 - e0.1) / 3, e0.2 + (e1.2 - e0.2) / 3),
               (e0.0 + (e1.0 - e0.0) * 2 / 3, e0.1 + (e1.1 - e0.1) * 2 / 3, e0.2 + (e1.2 - e0.2) * 2 / 3)]
            : [e0, e1, ((e0.0 + e1.0) / 2, (e0.1 + e1.1) / 2, (e0.2 + e1.2) / 2), (0, 0, 0)]
        let cbits = UInt32(b[12]) | UInt32(b[13]) << 8 | UInt32(b[14]) << 16 | UInt32(b[15]) << 24
        var out = [UInt8](repeating: 0, count: 64)
        for i in 0..<16 {
            let c = colors[Int(cbits >> UInt32(2 * i) & 3)]
            out[i * 4] = UInt8(c.0.rounded()); out[i * 4 + 1] = UInt8(c.1.rounded()); out[i * 4 + 2] = UInt8(c.2.rounded())
            out[i * 4 + 3] = UInt8(alphas[Int(abits >> UInt64(3 * i) & 7)])
        }
        return out
    }
}

// MARK: - Arquivo .asset

/// Um arquivo .asset do Aurora: cabeçalho "RXEA", tabela de 25 entradas e as texturas a partir do byte 2048.
/// Entradas: 0 ícone, 1 banner, 2 capa, 3 (sem uso), 4 fundo, 5…24 screenshots 1 a 20.
struct AuroraAssetFile {
    static let magic: UInt32 = 0x5258_4541
    static let entryCount = 25
    static let icon = 0, banner = 1, cover = 2, background = 4, firstScreenshot = 5

    var entries: [Int: (header: [UInt8], data: [UInt8])] = [:]

    mutating func set(_ index: Int, _ image: RGBAImage, format: AuroraTexture.Format = .dxt5) {
        entries[index] = AuroraTexture.encode(image, format: format)
    }

    var data: Data {
        var out = Data()
        func put(_ v: UInt32) { out.append(contentsOf: [UInt8(v >> 24), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)]) }
        let present = (0..<Self.entryCount).filter { entries[$0] != nil }
        put(Self.magic)
        put(1)
        put(UInt32(present.reduce(0) { $0 + entries[$1]!.data.count }))
        put(present.reduce(UInt32(0)) { $0 | 1 << UInt32($1) })
        put(UInt32(present.filter { $0 >= Self.firstScreenshot }.count))
        var offset: UInt32 = 0
        for i in 0..<Self.entryCount {
            if let e = entries[i] {
                put(offset); put(UInt32(e.data.count)); put(0); out.append(contentsOf: e.header)
                offset += UInt32(e.data.count)
            } else {
                put(0); put(0); put(0); out.append(contentsOf: [UInt8](repeating: 0, count: AuroraTexture.headerLength))
            }
        }
        out.append(contentsOf: [UInt8](repeating: 0, count: 2048 - out.count))
        for i in present { out.append(contentsOf: entries[i]!.data) }
        return out
    }

    /// nil se não for um .asset.
    static func parse(_ d: Data) -> AuroraAssetFile? {
        let b = [UInt8](d)
        guard b.count >= 2048 else { return nil }
        func u32(_ o: Int) -> UInt32 { UInt32(b[o]) << 24 | UInt32(b[o + 1]) << 16 | UInt32(b[o + 2]) << 8 | UInt32(b[o + 3]) }
        guard u32(0) == magic, u32(4) == 1 else { return nil }
        var file = AuroraAssetFile()
        var cursor = 2048
        for i in 0..<entryCount {
            let e = 20 + i * 64
            let size = Int(u32(e + 4))
            guard size > 0 else { continue }
            guard cursor + size <= b.count else { return nil }
            file.entries[i] = (Array(b[e + 12..<e + 12 + AuroraTexture.headerLength]), Array(b[cursor..<cursor + size]))
            cursor += size
        }
        return file
    }
}

// MARK: - Imagens

enum AuroraImage {
    static let coverSize = (900, 600), backgroundSize = (1280, 720), iconSize = (64, 64)
    static let bannerSize = (420, 95), screenshotSize = (1000, 562)

    static func load(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// Os pixels como estão no arquivo, quando a imagem já é RGBA/RGBX de 8 bits sem pré-multiplicar.
    static func raw(_ image: CGImage) -> RGBAImage? {
        let alpha = image.alphaInfo
        guard image.bitsPerComponent == 8, image.bitsPerPixel == 32, image.colorSpace?.model == .rgb,
              alpha == .last || alpha == .noneSkipLast,
              image.bitmapInfo.intersection(.byteOrderMask) == [] || image.bitmapInfo.contains(.byteOrder32Big),
              let bytes = image.dataProvider?.data, let ptr = CFDataGetBytePtr(bytes) else { return nil }
        var px = [UInt8](repeating: 0, count: image.width * image.height * 4)
        for y in 0..<image.height {
            for x in 0..<image.width {
                let s = y * image.bytesPerRow + x * 4, d = (y * image.width + x) * 4
                px[d] = ptr[s]; px[d + 1] = ptr[s + 1]; px[d + 2] = ptr[s + 2]
                px[d + 3] = alpha == .noneSkipLast ? 255 : ptr[s + 3]
            }
        }
        return RGBAImage(width: image.width, height: image.height, pixels: px)
    }

    /// Redimensiona esticando para o tamanho exato que o Aurora exige.
    static func rgba(_ image: CGImage, width: Int, height: Int) -> RGBAImage? {
        if image.width == width, image.height == height, let r = raw(image) { return r }
        guard let ctx = context(width, height) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pixels(of: ctx, width, height)
    }

    /// Capa só com a frente (catálogo da Xbox Live): monta a caixa inteira de 900×600 com a frente à direita
    /// e a lombada e o verso com a própria frente escurecida, como o Aurora espera.
    static func coverWrap(front: CGImage) -> RGBAImage? {
        let (w, h) = coverSize
        let frontWidth = Int((Double(w) * 129.5 / 273).rounded())
        guard let ctx = context(w, h) else { return nil }
        ctx.interpolationQuality = .high
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setAlpha(0.3)
        ctx.draw(front, in: CGRect(x: 0, y: 0, width: w - frontWidth, height: h))
        ctx.setAlpha(1)
        ctx.draw(front, in: CGRect(x: w - frontWidth, y: 0, width: frontWidth, height: h))
        return pixels(of: ctx, w, h)
    }

    private static func context(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// Lê o contexto desfazendo o alfa pré-multiplicado.
    private static func pixels(of ctx: CGContext, _ w: Int, _ h: Int) -> RGBAImage? {
        guard let base = ctx.data else { return nil }
        let src = base.bindMemory(to: UInt8.self, capacity: ctx.bytesPerRow * h)
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let s = y * ctx.bytesPerRow + x * 4, d = (y * w + x) * 4
                let a = Int(src[s + 3])
                for c in 0..<3 {
                    let v = Int(src[s + c])
                    px[d + c] = a == 255 || a == 0 ? UInt8(v) : UInt8(min(255, (v * 255 + a / 2) / a))
                }
                px[d + 3] = UInt8(a)
            }
        }
        return RGBAImage(width: w, height: h, pixels: px)
    }
}

// MARK: - Aurora no disco externo

struct AuroraLibrary {
    /// A pasta do Aurora (a que tem Data/DataBases/Content.db).
    let root: URL

    var database: URL { root.appendingPathComponent("Data/DataBases/Content.db") }
    var gameData: URL { root.appendingPathComponent("Data/GameData", isDirectory: true) }

    enum AssetKind: String, CaseIterable {
        case cover = "GC", background = "BK", iconBanner = "GL", screenshots = "SS"
    }

    enum Field: String, CaseIterable {
        case description = "Description", developer = "Developer", publisher = "Publisher", releaseDate = "ReleaseDate"
    }

    struct Item: Equatable {
        let id: Int64
        let titleID: String
        let name: String
        var fields: [Field: String]

        /// <TitleID>_<Id em hexadecimal>, o nome da pasta do jogo em GameData.
        var folderName: String { titleID + "_" + String(format: "%08X", UInt32(truncatingIfNeeded: id)) }
        /// Fora: sem Title ID e os IDs de sistema da Microsoft (FFFE…, ex.: FFFE07D1, que programas caseiros também usam).
        var isGame: Bool { titleID != "00000000" && !titleID.hasPrefix("FFFE") && !titleID.hasPrefix("FFFF") }
        func text(_ f: Field) -> String { fields[f]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    }

    /// Procura o Aurora na raiz do disco, numa pasta de primeiro nível (normalmente "Aurora") ou numa pasta "Aurora"
    /// de segundo nível (o exploit BadUpdate põe em _Tools/Aurora). Outras pastas de segundo nível ficam de fora:
    /// o Freestyle (_Tools/Freestyle) tem um content.db com o mesmo caminho, e o FAT32 não diferencia maiúsculas.
    static func find(onVolume volume: URL) -> AuroraLibrary? {
        let fm = FileManager.default
        func dirs(_ url: URL) -> [URL] {
            ((try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        let top = dirs(volume)
        var candidates = [volume.appendingPathComponent("Aurora", isDirectory: true),
                          volume.appendingPathComponent("_Tools/Aurora", isDirectory: true), volume]
        candidates += top.filter { !$0.lastPathComponent.lowercased().contains("freestyle") }
        candidates += top.flatMap { dirs($0).filter { $0.lastPathComponent.lowercased().contains("aurora") } }
        return candidates.lazy.map(AuroraLibrary.init(root:)).first { fm.fileExists(atPath: $0.database.path) }
    }

    func assetURL(_ kind: AssetKind, for item: Item) -> URL {
        gameData.appendingPathComponent(item.folderName, isDirectory: true)
                .appendingPathComponent(kind.rawValue + item.titleID + ".asset")
    }

    /// O arquivo existe e tem alguma imagem dentro.
    func hasAsset(_ kind: AssetKind, for item: Item) -> Bool {
        let url = assetURL(kind, for: item)
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        guard let head = try? h.read(upToCount: 12), head.count == 12 else { return false }
        let b = [UInt8](head)
        let dataSize = UInt32(b[8]) << 24 | UInt32(b[9]) << 16 | UInt32(b[10]) << 8 | UInt32(b[11])
        return dataSize > 0
    }

    /// Lê os jogos de uma cópia do banco, sem tocar no disco.
    func items() throws -> [Item] {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("aurora-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let copy = tmp.appendingPathComponent("Content.db")
        try FileManager.default.copyItem(at: database, to: copy)
        let wal = URL(fileURLWithPath: database.path + "-wal")
        if FileManager.default.fileExists(atPath: wal.path) {
            try FileManager.default.copyItem(at: wal, to: URL(fileURLWithPath: copy.path + "-wal"))
        }
        return try Self.readItems(database: copy)
    }

    /// `writable`: só numa cópia (um banco em modo WAL sem o -shm só abre assim).
    static func readItems(database: URL, writable: Bool = false) throws -> [Item] {
        let db = try SQLiteDB(database, writable: writable)
        guard try db.quickCheck() else { throw AppError(String(localized: "O banco do Aurora (Content.db) está danificado")) }
        let columns = Field.allCases.map(\.rawValue).joined(separator: ", ")
        return try db.rows("SELECT Id, TitleId, TitleName, \(columns) FROM ContentItems ORDER BY Id") { s in
            var fields: [Field: String] = [:]
            for (i, f) in Field.allCases.enumerated() { fields[f] = s.text(Int32(3 + i)) }
            return Item(id: s.int(0), titleID: String(format: "%08X", UInt32(truncatingIfNeeded: s.int(1))),
                        name: s.text(2), fields: fields)
        }
    }

    struct Update: Equatable {
        let id: Int64
        let field: Field
        let value: String
    }

    /// Preenche só campos vazios, numa transação. Devolve quantos campos mudaram.
    @discardableResult
    static func apply(_ updates: [Update], database: URL) throws -> Int {
        guard !updates.isEmpty else { return 0 }
        let db = try SQLiteDB(database, writable: true)
        guard try db.quickCheck() else { throw AppError(String(localized: "O banco do Aurora (Content.db) está danificado")) }
        try db.exec("BEGIN IMMEDIATE")
        do {
            var changed = 0
            for u in updates {
                let col = u.field.rawValue // nome de coluna fixo (enum), nunca vindo de fora
                changed += try db.run("UPDATE ContentItems SET \(col) = ?1 WHERE Id = ?2 AND (\(col) IS NULL OR TRIM(\(col)) = '')",
                                      u.value, u.id)
            }
            try db.exec("COMMIT")
            return changed
        } catch {
            try? db.exec("ROLLBACK")
            throw error
        }
    }
}

/// Imagens baixadas para o Aurora. As do catálogo da Xbox Live já vêm no tamanho que o Aurora usa.
struct AuroraArt {
    var cover: Data?           // caixa inteira (verso, lombada e frente), 900×600, do Xbox Unity
    var coverFrontOnly: Data?  // só a frente, do catálogo (o app monta a caixa)
    var background: Data?
    var icon: Data?
    var banner: Data?
    var screenshots: [Data] = []
}

extension AuroraArt {
    /// Quantas screenshots cabem num .asset (entradas 5 a 24).
    static let maxScreenshots = AuroraAssetFile.entryCount - AuroraAssetFile.firstScreenshot

    /// Um .asset pronto para gravar, com o que tem dentro para o log ("capa", "3 screenshots"…).
    struct Asset {
        let kind: AuroraLibrary.AssetKind
        let file: AuroraAssetFile
        let label: String
    }

    /// Converte as imagens nos .asset dos tipos pedidos (na ordem capa, fundo, ícone, screenshots).
    /// Tipo sem imagem que preste fica de fora.
    func assets(_ kinds: Set<AuroraLibrary.AssetKind>) -> [Asset] {
        var out: [Asset] = []
        func image(_ data: Data?, _ size: (Int, Int)) -> RGBAImage? {
            data.flatMap(AuroraImage.load).flatMap { AuroraImage.rgba($0, width: size.0, height: size.1) }
        }
        if kinds.contains(.cover),
           let img = image(cover, AuroraImage.coverSize) ?? coverFrontOnly.flatMap(AuroraImage.load).flatMap(AuroraImage.coverWrap) {
            var f = AuroraAssetFile(); f.set(AuroraAssetFile.cover, img)
            out.append(Asset(kind: .cover, file: f, label: String(localized: "capa")))
        }
        if kinds.contains(.background), let img = image(background, AuroraImage.backgroundSize) {
            var f = AuroraAssetFile(); f.set(AuroraAssetFile.background, img)
            out.append(Asset(kind: .background, file: f, label: String(localized: "fundo")))
        }
        if kinds.contains(.iconBanner) {
            var f = AuroraAssetFile()
            if let img = image(icon, AuroraImage.iconSize) { f.set(AuroraAssetFile.icon, img) }
            if let img = image(banner, AuroraImage.bannerSize) { f.set(AuroraAssetFile.banner, img) }
            if !f.entries.isEmpty { out.append(Asset(kind: .iconBanner, file: f, label: String(localized: "ícone"))) }
        }
        if kinds.contains(.screenshots) {
            var f = AuroraAssetFile()
            var slot = AuroraAssetFile.firstScreenshot
            for data in screenshots where slot < AuroraAssetFile.entryCount {
                if let img = image(data, AuroraImage.screenshotSize) { f.set(slot, img); slot += 1 }
            }
            let n = f.entries.count
            if n > 0 { out.append(Asset(kind: .screenshots, file: f, label: n == 1 ? String(localized: "1 screenshot") : String(localized: "\(n) screenshots"))) }
        }
        return out
    }
}

extension AuroraLibrary {
    /// Converte as imagens e grava os .asset que faltam. Devolve o que foi gravado ("capa", "fundo"…).
    func write(_ art: AuroraArt, for item: Item, missing: Set<AssetKind>) throws -> [String] {
        let fm = FileManager.default
        var written: [String] = []
        for asset in art.assets(missing) {
            let url = assetURL(asset.kind, for: item)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // grava ao lado e troca no fim: nada de arquivo pela metade se o disco sair no meio
            let part = url.appendingPathExtension("part")
            try asset.file.data.write(to: part)
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
            try fm.moveItem(at: part, to: url)
            written.append(asset.label)
        }
        return written
    }

    /// Os campos vazios do jogo que as informações da internet preenchem. A data só entra se o banco já tiver
    /// alguma data para copiar o formato (`dateStyle`).
    static func updates(for item: Item, from m: GameMetadata, dateStyle: AuroraDate.Style?) -> [Update] {
        let date = m.releaseDate.flatMap { d in dateStyle.flatMap { AuroraDate.format(d, yearOnly: m.releaseYearOnly, style: $0) } }
        let values: [Field: String?] = [.description: m.summary, .developer: m.developer, .publisher: m.publisher, .releaseDate: date]
        return Field.allCases.compactMap { f -> Update? in
            guard item.text(f).isEmpty, let v = values[f] ?? nil, !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return Update(id: item.id, field: f, value: v)
        }
    }

    /// O que dizer no log sobre os campos preenchidos: "descrição" se a descrição entrou, senão "informações".
    static func updatesLabel(_ updates: [Update]) -> String? {
        if updates.contains(where: { $0.field == .description }) { return String(localized: "descrição") }
        return updates.isEmpty ? nil : String(localized: "informações")
    }

    /// Copia o Content.db (e o -wal, se houver) para fora do disco antes de mexer, guardando as 20 últimas cópias.
    func backupDatabase(volumeName: String, in folder: URL? = nil) throws -> URL {
        try Self.backupDatabase(database, name: volumeName, in: folder)
    }

    /// Copia um Content.db (e o -wal, se houver) para ~/Library/Application Support/iXbox360/Backups, com `name`
    /// (o disco externo ou o Xbox 360) e a hora no nome do arquivo. Guarda as 20 últimas cópias.
    static func backupDatabase(_ database: URL, name: String, in folder: URL? = nil) throws -> URL {
        let fm = FileManager.default
        let dir = folder ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("iXbox360/Backups", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss-SSS"
        let dest = dir.appendingPathComponent("Content-\(Naming.folderName(for: name))-\(f.string(from: Date())).db")
        try fm.copyItem(at: database, to: dest)
        let wal = URL(fileURLWithPath: database.path + "-wal")
        if fm.fileExists(atPath: wal.path) { try fm.copyItem(at: wal, to: URL(fileURLWithPath: dest.path + "-wal")) }
        let old = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "db" && $0.lastPathComponent.hasPrefix("Content-") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        for url in old.dropFirst(20) {
            try? fm.removeItem(at: url)
            try? fm.removeItem(at: URL(fileURLWithPath: url.path + "-wal"))
        }
        return dest
    }
}

// MARK: - Data de lançamento no formato do banco

/// O Aurora guarda a data como texto. Para não inventar formato, copia o dos jogos que já têm data.
enum AuroraDate {
    enum Style: Equatable { case ymdDash(padded: Bool), ymdSlash(padded: Bool), mdy(padded: Bool), dmy(padded: Bool), year }

    static func style(from samples: [String]) -> Style? {
        var counts: [String: Int] = [:]
        var styles: [String: Style] = [:]
        var slashSamples: [[String]] = []
        for raw in samples {
            let s = raw.trimmingCharacters(in: .whitespaces)
            guard !s.isEmpty else { continue }
            let found: Style?
            if s.range(of: #"^\d{4}$"#, options: .regularExpression) != nil {
                found = .year
            } else if s.range(of: #"^\d{4}-\d{1,2}-\d{1,2}$"#, options: .regularExpression) != nil {
                found = .ymdDash(padded: padded(s.split(separator: "-").dropFirst()))
            } else if s.range(of: #"^\d{4}/\d{1,2}/\d{1,2}$"#, options: .regularExpression) != nil {
                found = .ymdSlash(padded: padded(s.split(separator: "/").dropFirst()))
            } else if s.range(of: #"^\d{1,2}/\d{1,2}/\d{4}$"#, options: .regularExpression) != nil {
                slashSamples.append(s.split(separator: "/").map(String.init))
                found = nil
            } else {
                found = nil
            }
            if let found { let k = "\(found)"; counts[k, default: 0] += 1; styles[k] = found }
        }
        if !slashSamples.isEmpty {
            // dia/mês ou mês/dia: só dá para saber se algum número passar de 12
            let dayFirst = slashSamples.contains { (Int($0[0]) ?? 0) > 12 }
            let monthFirst = slashSamples.contains { (Int($0[1]) ?? 0) > 12 }
            if dayFirst != monthFirst {
                let p = padded(slashSamples.flatMap { $0.prefix(2) }.map { Substring($0) })
                let st: Style = dayFirst ? .dmy(padded: p) : .mdy(padded: p)
                counts["\(st)", default: 0] += slashSamples.count; styles["\(st)"] = st
            }
        }
        return counts.max { $0.value < $1.value }.flatMap { styles[$0.key] }
    }

    /// Zeros à esquerda: sim, a não ser que as datas de exemplo tenham números de um dígito.
    private static func padded<S: Sequence>(_ parts: S) -> Bool where S.Element == Substring {
        !parts.contains { $0.count == 1 }
    }

    /// nil quando o formato não comporta a informação (ex.: só o ano num formato de data completa).
    static func format(_ date: Date, yearOnly: Bool, style: Style) -> String? {
        let c = GameMetadata.utc.dateComponents([.year, .month, .day], from: date)
        guard let y = c.year, let m = c.month, let d = c.day else { return nil }
        func two(_ v: Int, _ pad: Bool) -> String { pad ? String(format: "%02d", v) : String(v) }
        switch style {
        case .year: return String(y)
        case _ where yearOnly: return nil
        case .ymdDash(let p): return "\(y)-\(two(m, p))-\(two(d, p))"
        case .ymdSlash(let p): return "\(y)/\(two(m, p))/\(two(d, p))"
        case .mdy(let p): return "\(two(m, p))/\(two(d, p))/\(y)"
        case .dmy(let p): return "\(two(d, p))/\(two(m, p))/\(y)"
        }
    }
}

// MARK: - SQLite

final class SQLiteDB {
    private var handle: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(_ url: URL, writable: Bool) throws {
        let flags = writable ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK else {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "?"
            sqlite3_close(handle)
            throw AppError(String(localized: "Não foi possível abrir \(url.lastPathComponent): \(msg)"))
        }
        sqlite3_busy_timeout(handle, 3000)
    }

    deinit { sqlite3_close(handle) }

    private func fail(_ what: String) -> AppError {
        AppError("\(what): \(String(cString: sqlite3_errmsg(handle)))")
    }

    func exec(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw fail(String(localized: "Erro no banco")) }
    }

    func quickCheck() throws -> Bool {
        try rows("PRAGMA quick_check") { $0.text(0) }.first == "ok"
    }

    struct Row {
        let stmt: OpaquePointer?
        func int(_ i: Int32) -> Int64 { sqlite3_column_int64(stmt, i) }
        func text(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }
    }

    func rows<T>(_ sql: String, _ map: (Row) throws -> T) throws -> [T] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else { throw fail(String(localized: "Erro ao ler o banco")) }
        defer { sqlite3_finalize(stmt) }
        var out: [T] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw fail(String(localized: "Erro ao ler o banco")) }
            out.append(try map(Row(stmt: stmt)))
        }
        return out
    }

    /// Executa com parâmetros (?1 texto, ?2 inteiro) e devolve quantas linhas mudaram.
    func run(_ sql: String, _ text: String, _ id: Int64) throws -> Int {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else { throw fail(String(localized: "Erro ao gravar no banco")) }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, text, -1, Self.transient)
        sqlite3_bind_int64(stmt, 2, id)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw fail(String(localized: "Erro ao gravar no banco")) }
        return Int(sqlite3_changes(handle))
    }
}
