import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    .init(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
          blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func gradient(_ colors: [CGColor], _ stops: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: stops)!
}
let tile = CGPath(roundedRect: CGRect(x: 96, y: 98, width: 832, height: 832),
                  cornerWidth: 194, cornerHeight: 194, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -13), blur: 24, color: color(0x080E17, 0.38))
ctx.addPath(tile)
ctx.setFillColor(color(0x121E36))
ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(tile)
ctx.clip()
ctx.drawLinearGradient(gradient([color(0x354F72), color(0x192D49), color(0x0B152A)], [0, 0.52, 1]),
                       start: CGPoint(x: 180, y: 955), end: CGPoint(x: 865, y: 90), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
ctx.drawRadialGradient(gradient([color(0x86CDFF, 0.29), color(0x74C3FF, 0)], [0, 1]),
                       startCenter: CGPoint(x: 260, y: 1010), startRadius: 0,
                       endCenter: CGPoint(x: 260, y: 1010), endRadius: 520, options: [])
ctx.addPath(tile)
ctx.setLineWidth(8)
ctx.setStrokeColor(color(0xA7D8FB, 0.18))
ctx.strokePath()
ctx.restoreGState()


let mascot = CGMutablePath()
func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: 182 + x * 660, y: 182 + (1 - y) * 660) }
mascot.move(to: pt(0.50, 0.10))
mascot.addQuadCurve(to: pt(0.62, 0.19), control: pt(0.57, 0.10))
mascot.addLine(to: pt(0.91, 0.70))
mascot.addQuadCurve(to: pt(0.80, 0.88), control: pt(1.00, 0.87))
mascot.addLine(to: pt(0.20, 0.88))
mascot.addQuadCurve(to: pt(0.09, 0.70), control: pt(0.00, 0.87))
mascot.addLine(to: pt(0.38, 0.19))
mascot.addQuadCurve(to: pt(0.50, 0.10), control: pt(0.43, 0.10))
mascot.closeSubpath()
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -17), blur: 28, color: color(0x001622, 0.64))
ctx.addPath(mascot)
ctx.setFillColor(color(0x6DBDA0))
ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(mascot)
ctx.clip()
ctx.drawLinearGradient(gradient([color(0xE1FAB7), color(0xA0E0AC), color(0x61C0A4)], [0, 0.52, 1]),
                       start: pt(0.15, 0.10), end: pt(0.85, 0.88), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
ctx.addPath(mascot)
ctx.setLineWidth(8)
ctx.setStrokeColor(color(0xF1FFD6, 0.62))
ctx.strokePath()
ctx.restoreGState()
ctx.setFillColor(color(0x152E34))
for x in [0.376, 0.624] {
    let eye = pt(x, 0.575)
    ctx.addPath(CGPath(roundedRect: CGRect(x: eye.x - 25, y: eye.y - 38, width: 50, height: 76),
                       cornerWidth: 25, cornerHeight: 25, transform: nil))
    ctx.fillPath()
}
ctx.move(to: pt(0.465, 0.705))
ctx.addQuadCurve(to: pt(0.535, 0.705), control: pt(0.50, 0.762))
ctx.setLineWidth(18)
ctx.setLineCap(.round)
ctx.setStrokeColor(color(0x20463F))
ctx.strokePath()

guard CommandLine.arguments.count == 2,
      let image = ctx.makeImage(),
      let file = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, UTType.png.identifier as CFString, 1, nil)
else { fatalError("Forneça um destino PNG") }
CGImageDestinationAddImage(file, image, nil)
guard CGImageDestinationFinalize(file) else { fatalError("Falha ao escrever PNG") }
