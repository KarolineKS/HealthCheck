import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// HealthCheck: a heartbeat that ends in a check mark, white on an emerald-to-teal macOS tile.
// Usage: swift scripts/DrawIcon.swift <saída.png | pasta.iconset>
enum IconError: Error { case invalidDestination, renderFailed, writeFailed }

func paint(size: Int, to file: URL) throws {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw IconError.renderFailed }
    ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    let small = size <= 64

    func color(_ rgb: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: alpha)
    }
    func gradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
        CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations)!
    }

    // Standard macOS tile: 824 pt rounded square on a 1024 canvas, soft drop shadow.
    let rect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tile = CGPath(roundedRect: rect, cornerWidth: 186, cornerHeight: 186, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x000000, 0.30))
    ctx.addPath(tile); ctx.setFillColor(color(0x0F766E)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(tile); ctx.clip()
    ctx.drawLinearGradient(gradient([color(0x4ADE9B), color(0x16A47A), color(0x0B6B63)], [0, 0.5, 1]),
                           start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // Gentle top light, like Apple's own tiles.
    ctx.drawRadialGradient(gradient([color(0xFFFFFF, 0.28), color(0xFFFFFF, 0)], [0, 1]),
                           startCenter: CGPoint(x: 512, y: 980), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 980), endRadius: 620, options: [])
    ctx.restoreGState()
    // Hairline edge so the tile reads on dark and light docks.
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 185, cornerHeight: 185, transform: nil))
    ctx.setStrokeColor(color(0xFFFFFF, 0.18)); ctx.setLineWidth(3); ctx.strokePath()
    ctx.restoreGState()

    // Glyph: a flat line and one heartbeat whose low point is the bottom of a check mark.
    let glyph = CGMutablePath()
    glyph.move(to: CGPoint(x: 232, y: 492))
    glyph.addLine(to: CGPoint(x: 376, y: 492))
    glyph.addLine(to: CGPoint(x: 438, y: 640))
    glyph.addLine(to: CGPoint(x: 522, y: 366))
    glyph.addLine(to: CGPoint(x: 792, y: 676))
    let width: CGFloat = small ? 84 : 62

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: small ? 0 : 18, color: color(0x053B36, 0.45))
    ctx.addPath(glyph)
    ctx.setLineWidth(width); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    ctx.setStrokeColor(color(0xFFFFFF)); ctx.strokePath()
    ctx.restoreGState()

    guard let image = ctx.makeImage(),
          let png = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw IconError.renderFailed }
    CGImageDestinationAddImage(png, image, nil)
    guard CGImageDestinationFinalize(png) else { throw IconError.writeFailed }
}

guard CommandLine.arguments.count == 2 else { throw IconError.invalidDestination }
let target = URL(fileURLWithPath: CommandLine.arguments[1])
if target.pathExtension == "png" {
    try paint(size: 1024, to: target)
} else {
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    for nominal in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let filename = "icon_\(nominal)x\(nominal)\(scale == 2 ? "@2x" : "").png"
            try paint(size: nominal * scale, to: target.appendingPathComponent(filename))
        }
    }
}
