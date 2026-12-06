// Desenha o ícone do app (1024x1024) e salva como PNG.
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
let S: CGFloat = 1024

guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024,
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
rep.size = NSSize(width: S, height: S)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

// Fundo: quadrado arredondado verde com sombra (grade padrão de ícones do macOS)
let rect = NSRect(x: 100, y: 100, width: 824, height: 824)
let path = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
shadow.shadowBlurRadius = 24
shadow.shadowOffset = NSSize(width: 0, height: -12)
shadow.set()
NSColor(calibratedRed: 0.07, green: 0.45, blue: 0.09, alpha: 1).setFill()
path.fill()
NSGraphicsContext.restoreGraphicsState()
NSGradient(starting: NSColor(calibratedRed: 0.40, green: 0.84, blue: 0.32, alpha: 1),
           ending: NSColor(calibratedRed: 0.04, green: 0.40, blue: 0.08, alpha: 1))!
    .draw(in: path, angle: -90)

// Disco externo
let config = NSImage.SymbolConfiguration(pointSize: 380, weight: .regular)
    .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
if let drive = NSImage(systemSymbolName: "externaldrive.fill", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
    let w: CGFloat = 560
    let h = drive.size.height * w / drive.size.width
    drive.draw(in: NSRect(x: (S - w) / 2, y: 470, width: w, height: h))
}

// Texto "360"
let base = NSFont.systemFont(ofSize: 220, weight: .heavy)
let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 220) } ?? base
let text = NSAttributedString(string: "360", attributes: [.font: font, .foregroundColor: NSColor.white, .kern: 4])
let ts = text.size()
text.draw(at: NSPoint(x: (S - ts.width) / 2, y: 170))

NSGraphicsContext.restoreGraphicsState()
guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: out))
