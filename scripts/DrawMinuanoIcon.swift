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

func wave(_ from: CGPoint, ax: CGFloat, ay: CGFloat, bx: CGFloat, by: CGFloat, to: CGPoint, width: CGFloat) {
    let trace = CGMutablePath()
    trace.move(to: from)
    trace.addCurve(to: CGPoint(x: 637, y: by), control1: CGPoint(x: ax, y: ay), control2: CGPoint(x: bx, y: by + 36))
    trace.addQuadCurve(to: CGPoint(x: 745, y: to.y), control: CGPoint(x: 694, y: to.y))
    trace.addLine(to: to)
    let shape = trace.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 2)
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 12, color: color(0x000F1B, 0.56))
    ctx.setFillColor(color(0x158C78))
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(shape); ctx.clip()
    ctx.drawLinearGradient(gradient([color(0xA2FFF0), color(0x34E8C1), color(0x16AA93)], [0, 0.45, 1]),
                           start: CGPoint(x: 755, y: max(by, to.y) + width * 0.75),
                           end: CGPoint(x: 320, y: from.y - width / 2),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}
wave(CGPoint(x: 283, y: 473), ax: 455, ay: 473, bx: 517, by: 668, to: CGPoint(x: 827, y: 644), width: 50)
wave(CGPoint(x: 221, y: 350), ax: 446, ay: 350, bx: 510, by: 538, to: CGPoint(x: 827, y: 515), width: 63)
wave(CGPoint(x: 483, y: 348), ax: 521, ay: 358, bx: 556, by: 407, to: CGPoint(x: 827, y: 390), width: 49)
guard CommandLine.arguments.count == 2,
      let image = ctx.makeImage(),
      let file = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, UTType.png.identifier as CFString, 1, nil)
else { fatalError("Forneça um destino PNG") }
CGImageDestinationAddImage(file, image, nil)
guard CGImageDestinationFinalize(file) else { fatalError("Falha ao escrever PNG") }
