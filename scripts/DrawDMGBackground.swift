import AppKit

// Background of the installer window (800 × 500 pt, drawn at 2×): the app on the left, an arrow, Applications on
// the right. Icon positions in make-dmg.sh must match `appCenter` and `appsCenter`.
// Usage: swift scripts/DrawDMGBackground.swift <saída.png>
let size = NSSize(width: 800, height: 500)
let appCenter = NSPoint(x: 210, y: 245), appsCenter = NSPoint(x: 590, y: 245) // from the top-left, like Finder

guard CommandLine.arguments.count == 2 else { exit(2) }
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = size
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func flip(_ y: CGFloat) -> CGFloat { size.height - y }

// Soft mint-to-white wash, same family as the icon.
NSGradient(colors: [rgb(0xF2FBF7), rgb(0xFFFFFF)])!.draw(in: NSRect(origin: .zero, size: size), angle: -90)
let glow = NSGradient(colors: [rgb(0x34D399, 0.16), rgb(0x34D399, 0)])!
glow.draw(fromCenter: NSPoint(x: 400, y: flip(-40)), radius: 0, toCenter: NSPoint(x: 400, y: flip(-40)), radius: 520, options: [])

// Title and hint.
let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center
func text(_ string: String, _ font: NSFont, _ color: NSColor, y: CGFloat) {
    let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
    let height = string.size(withAttributes: attributes).height
    string.draw(in: NSRect(x: 0, y: flip(y) - height, width: size.width, height: height), withAttributes: attributes)
}
text("HealthCheck", .systemFont(ofSize: 30, weight: .bold), rgb(0x0B3D36), y: 36)
text("A saúde do teu Mac, explicada.", .systemFont(ofSize: 13, weight: .regular), rgb(0x0B3D36, 0.6), y: 76)
text("Arraste o HealthCheck para a pasta Aplicativos", .systemFont(ofSize: 15, weight: .medium), rgb(0x0B3D36, 0.75), y: 395)

// Arrow between the two icons.
let arrow = NSBezierPath()
let y = flip(appCenter.y)
arrow.move(to: NSPoint(x: appCenter.x + 110, y: y))
arrow.line(to: NSPoint(x: appsCenter.x - 112, y: y))
arrow.lineWidth = 5; arrow.lineCapStyle = .round
rgb(0x16A47A, 0.85).setStroke(); arrow.stroke()
let head = NSBezierPath()
head.move(to: NSPoint(x: appsCenter.x - 132, y: y + 20))
head.line(to: NSPoint(x: appsCenter.x - 110, y: y))
head.line(to: NSPoint(x: appsCenter.x - 132, y: y - 20))
head.lineWidth = 5; head.lineCapStyle = .round; head.lineJoinStyle = .round
head.stroke()

NSGraphicsContext.restoreGraphicsState()
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
