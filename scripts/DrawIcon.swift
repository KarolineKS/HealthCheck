import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Pulso: a vital-signs trace on a dark monitor glass. The tall beat is a triangle, Tri's mark.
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

    // Tile
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: color(0x000000, 0.45))
    ctx.addPath(tile); ctx.setFillColor(color(0x10201B)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(tile); ctx.clip()
    ctx.drawLinearGradient(gradient([color(0x1E3A31), color(0x12241E), color(0x0A1512)], [0, 0.55, 1]),
                           start: CGPoint(x: 300, y: 924), end: CGPoint(x: 724, y: 100), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.drawRadialGradient(gradient([color(0x2FBF8F, 0.22), color(0x2FBF8F, 0)], [0, 1]),
                           startCenter: CGPoint(x: 512, y: 560), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 560), endRadius: 430, options: [])
    // Monitor grid
    if !small {
        ctx.setStrokeColor(color(0x8FE3C4, 0.07)); ctx.setLineWidth(3)
        for i in stride(from: 100, through: 924, by: 103) {
            ctx.move(to: CGPoint(x: CGFloat(i), y: 100)); ctx.addLine(to: CGPoint(x: CGFloat(i), y: 924))
            ctx.move(to: CGPoint(x: 100, y: CGFloat(i))); ctx.addLine(to: CGPoint(x: 924, y: CGFloat(i)))
        }
        ctx.strokePath()
    }
    ctx.restoreGState()
    ctx.addPath(tile); ctx.setStrokeColor(color(0x8FE3C4, 0.18)); ctx.setLineWidth(5); ctx.strokePath()

    // The trace: flat, small bump, the triangle beat, a dip, flat, live dot.
    let base: CGFloat = 470
    let trace = CGMutablePath()
    trace.move(to: CGPoint(x: 170, y: base))
    trace.addLine(to: CGPoint(x: 300, y: base))
    trace.addQuadCurve(to: CGPoint(x: 380, y: base), control: CGPoint(x: 340, y: base + 70))
    trace.addLine(to: CGPoint(x: 410, y: base))
    trace.addLine(to: CGPoint(x: 512, y: 790))   // apex of the triangle
    trace.addLine(to: CGPoint(x: 600, y: 330))
    trace.addLine(to: CGPoint(x: 645, y: base))
    trace.addLine(to: CGPoint(x: 700, y: base))
    trace.addQuadCurve(to: CGPoint(x: 790, y: base), control: CGPoint(x: 745, y: base + 55))
    trace.addLine(to: CGPoint(x: 820, y: base))

    let width: CGFloat = small ? 74 : 50
    ctx.saveGState()
    ctx.setLineJoin(.round); ctx.setLineCap(.round)
    ctx.setShadow(offset: .zero, blur: small ? 0 : 40, color: color(0x2FBF8F, 0.9))
    ctx.addPath(trace); ctx.setLineWidth(width); ctx.setStrokeColor(color(0x2FBF8F)); ctx.strokePath()
    ctx.restoreGState()
    // Bright core
    ctx.saveGState()
    ctx.setLineJoin(.round); ctx.setLineCap(.round)
    ctx.addPath(trace); ctx.setLineWidth(width * 0.38); ctx.setStrokeColor(color(0xC8FFE9, 0.85)); ctx.strokePath()
    ctx.restoreGState()

    // Live cursor
    let dot = CGRect(x: 820 - 34, y: base - 34, width: 68, height: 68)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: small ? 0 : 30, color: color(0xE8A33D, 0.9))
    ctx.setFillColor(color(0xF5B851)); ctx.fillEllipse(in: dot)
    ctx.restoreGState()

    guard let image = ctx.makeImage(),
          let png = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw IconError.renderFailed }
    CGImageDestinationAddImage(png, image, nil)
    guard CGImageDestinationFinalize(png) else { throw IconError.writeFailed }
}

guard CommandLine.arguments.count == 2 else { throw IconError.invalidDestination }
let iconset = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for nominal in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let filename = "icon_\(nominal)x\(nominal)\(scale == 2 ? "@2x" : "").png"
        try paint(size: nominal * scale, to: iconset.appendingPathComponent(filename))
    }
}
