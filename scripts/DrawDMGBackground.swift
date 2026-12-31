import AppKit

// Background of the installer window (760 × 480 pt, drawn at 2×): the app on the left, the icon's pulse line leading
// to Aplicativos on the right. Icon positions in make-dmg.sh must match `appCenter` and `appsCenter`.
// Finder writes the icon names in black, also in dark mode, so the background stays light.
// Usage: swift scripts/DrawDMGBackground.swift <saída.png> [--primeira-abertura]
let size = NSSize(width: 760, height: 480)
let appCenter = NSPoint(x: 200, y: 222), appsCenter = NSPoint(x: 560, y: 222) // from the top-left, like Finder

let arguments = CommandLine.arguments.dropFirst()
guard let output = arguments.first, arguments.count <= 2 else { exit(2) }
// Only for apps that Apple hasn't notarized: macOS blocks the first launch and the way out is hard to find.
let explainsFirstLaunch = arguments.contains("--primeira-abertura")

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = size
NSGraphicsContext.saveGraphicsState()
let context = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = context

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func flip(_ y: CGFloat) -> CGFloat { size.height - y }
let ink = rgb(0x10201C), quiet = rgb(0x52635E)

rgb(0xF6F8F7).setFill()
NSRect(origin: .zero, size: size).fill()

let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center
func text(_ string: NSAttributedString, y: CGFloat) {
    let line = NSMutableAttributedString(attributedString: string)
    line.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: line.length))
    let height = line.size().height
    line.draw(in: NSRect(x: 0, y: flip(y) - height, width: size.width, height: height))
}
func styled(_ string: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, kern: CGFloat = 0) -> NSAttributedString {
    NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .kern: kern])
}

text(styled("Arrasta o HealthCheck para Aplicativos", 24, .semibold, ink, kern: -0.3), y: 50)

// The landing spot: tells where to drop without another word.
let spot = NSBezierPath(roundedRect: NSRect(x: appsCenter.x - 96, y: flip(appsCenter.y + 116), width: 192, height: 212), xRadius: 28, yRadius: 28)
rgb(0xE3F1EB).setFill(); spot.fill()

// The pulse of the icon, which ends as an arrow. It appears from the app and gets stronger towards the folder.
let y = flip(appCenter.y), start = appCenter.x + 88, end = appsCenter.x - 124
let pulse = CGMutablePath()
pulse.addLines(between: [NSPoint(x: start, y: y), NSPoint(x: start + 46, y: y), NSPoint(x: start + 58, y: y + 26),
                         NSPoint(x: start + 76, y: y - 30), NSPoint(x: start + 92, y: y), NSPoint(x: end, y: y)])
pulse.move(to: CGPoint(x: end - 14, y: y + 14))
pulse.addLine(to: CGPoint(x: end, y: y))
pulse.addLine(to: CGPoint(x: end - 14, y: y - 14))
let cg = context.cgContext
cg.saveGState()
cg.setLineWidth(5); cg.setLineCap(.round); cg.setLineJoin(.round)
cg.addPath(pulse); cg.replacePathWithStrokedPath(); cg.clip()
let green = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [rgb(0x34D399, 0.25).cgColor, rgb(0x16A47A).cgColor, rgb(0x0E7A66).cgColor] as CFArray,
                       locations: [0, 0.45, 1])!
cg.drawLinearGradient(green, start: CGPoint(x: start, y: y), end: CGPoint(x: end, y: y), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
cg.restoreGState()

if explainsFirstLaunch {
    rgb(0xFFFFFF).setFill(); NSRect(x: 0, y: 0, width: size.width, height: flip(376)).fill()
    rgb(0x10201C, 0.09).setFill(); NSRect(x: 0, y: flip(376), width: size.width, height: 0.5).fill()
    text(styled("Se o macOS bloquear na primeira vez", 13, .semibold, ink), y: 394)
    let path = NSMutableAttributedString(attributedString: styled("Abre Ajustes do Sistema  ›  Privacidade e Segurança  ›  ", 13, .regular, quiet))
    path.append(styled("Abrir Mesmo Assim", 13, .semibold, rgb(0x0E7A66)))
    text(path, y: 415)
}

NSGraphicsContext.restoreGraphicsState()
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
