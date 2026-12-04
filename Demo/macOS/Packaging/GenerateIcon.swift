import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum IconError: Error {
    case missingOutputFile
    case drawingContext
    case imageDestination
    case imageEncoding
}

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
}

func gradient(
    _ context: CGContext, colors: [CGColor], from start: CGPoint, to end: CGPoint
) {
    guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: nil) else {
        return
    }
    context.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

func ring(center: CGPoint, radius: CGFloat) -> CGRect {
    CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
}

func drawIcon(in context: CGContext) {
    let outline = CGPath(roundedRect: CGRect(x: 87, y: 87, width: 850, height: 850), cornerWidth: 188, cornerHeight: 188, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -19), blur: 28, color: color(0.01, 0.02, 0.04, alpha: 0.52))
    context.addPath(outline)
    context.setFillColor(color(0.07, 0.09, 0.15))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(outline)
    context.clip()
    gradient(context, colors: [color(0.19, 0.23, 0.37), color(0.06, 0.08, 0.14), color(0.10, 0.13, 0.23)],
             from: CGPoint(x: 250, y: 940), to: CGPoint(x: 780, y: 86))
    context.addPath(outline)
    context.setLineWidth(9)
    context.setStrokeColor(color(0.55, 0.66, 0.92, alpha: 0.18))
    context.strokePath()

    let center = CGPoint(x: 505, y: 514)
    let disc = ring(center: center, radius: 300)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -14), blur: 26, color: color(0.01, 0.02, 0.05, alpha: 0.86))
    context.setFillColor(color(0.045, 0.065, 0.11))
    context.fillEllipse(in: disc)
    context.restoreGState()

    context.saveGState()
    context.addEllipse(in: disc)
    context.clip()
    gradient(context, colors: [color(0.29, 0.35, 0.56), color(0.09, 0.115, 0.21), color(0.03, 0.055, 0.11), color(0.23, 0.28, 0.42)],
             from: CGPoint(x: 335, y: 797), to: CGPoint(x: 682, y: 260))
    context.setLineWidth(5)
    for radius in stride(from: 292.0, through: 150.0, by: -15) {
        context.setStrokeColor(color(0.55, 0.69, 0.91, alpha: radius.truncatingRemainder(dividingBy: 30) > 15 ? 0.17 : 0.10))
        context.strokeEllipse(in: ring(center: center, radius: radius))
    }
    context.restoreGState()

    context.setLineWidth(3.5)
    context.setStrokeColor(color(0.46, 0.57, 0.81, alpha: 0.70))
    context.strokeEllipse(in: disc)
    context.setFillColor(color(0.12, 0.16, 0.28))
    context.fillEllipse(in: ring(center: center, radius: 122))
    context.setStrokeColor(color(0.44, 0.53, 0.76, alpha: 0.46))
    context.strokeEllipse(in: ring(center: center, radius: 122))
    context.setFillColor(color(0.05, 0.07, 0.14))
    context.fillEllipse(in: ring(center: center, radius: 17))

    let wave = CGMutablePath()
    wave.move(to: CGPoint(x: 292, y: 492))
    wave.addLine(to: CGPoint(x: 383, y: 492))
    wave.addLine(to: CGPoint(x: 429, y: 576))
    wave.addLine(to: CGPoint(x: 489, y: 419))
    wave.addLine(to: CGPoint(x: 553, y: 638))
    wave.addLine(to: CGPoint(x: 608, y: 487))
    wave.addLine(to: CGPoint(x: 668, y: 550))
    wave.addLine(to: CGPoint(x: 744, y: 550))
    context.setLineJoin(.round)
    context.setLineCap(.round)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -6), blur: 24, color: color(0.00, 0.96, 0.80, alpha: 0.30))
    context.addPath(wave)
    context.setLineWidth(37)
    context.setStrokeColor(color(0.06, 0.95, 0.77))
    context.strokePath()
    context.restoreGState()
    context.addPath(wave)
    context.setLineWidth(26)
    context.setStrokeColor(color(0.39, 1, 0.87))
    context.strokePath()
    context.restoreGState()
}

func render(size: Int) throws -> Data {
    guard let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
        space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw IconError.drawingContext
    }
    let scale = CGFloat(size) / 1024
    context.scaleBy(x: scale, y: scale)
    drawIcon(in: context)
    let data = NSMutableData()
    guard let image = context.makeImage(),
          let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
        throw IconError.imageDestination
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw IconError.imageEncoding }
    return data as Data
}

// ICNS stores PNG representations as type-length-data chunks. Chunk lengths
// include eight bytes for the type and the big-endian byte count.
func chunk(_ type: String, data: Data) -> Data {
    var result = Data(type.utf8)
    var length = UInt32(data.count + 8).bigEndian
    withUnsafeBytes(of: &length) { result.append(contentsOf: $0) }
    result.append(data)
    return result
}

guard CommandLine.arguments.count == 2 else { throw IconError.missingOutputFile }
let output = URL(fileURLWithPath: CommandLine.arguments[1])
let representations = [
    ("icp4", 16), ("icp5", 32), ("icp6", 64),
    ("ic07", 128), ("ic08", 256), ("ic09", 512), ("ic10", 1024),
]
var icons = Data()
for (type, size) in representations {
    try icons.append(chunk(type, data: render(size: size)))
}
try chunk("icns", data: icons).write(to: output, options: .atomic)
