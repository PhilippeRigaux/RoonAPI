import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Original, procedural sleeve designs. Artwork is created locally for the chosen record.
enum DemoArtwork {
    private static let palettes: [(UInt32, UInt32, UInt32)] = [
        (0x222849, 0xFFA35F, 0xF6DBB6), (0x153F47, 0x67C5BC, 0xF4C581),
        (0x573B41, 0xED8A5E, 0xE2DDC5), (0x302C4C, 0xC4A5D7, 0xECE2CC),
        (0x374C3D, 0xD4CB85, 0xEB9062), (0x484255, 0xD5A1BC, 0x8EC5C0)
    ]

    static func render(record: Int, width: Int?, height: Int?, jpeg: Bool) -> Data? {
        let w = min(1024, max(1, width ?? 500))
        let h = min(1024, max(1, height ?? 500))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.scaleBy(x: CGFloat(w) / 400, y: CGFloat(h) / 400)
        let palette = palettes[record % palettes.count]
        func color(_ rgb: UInt32) -> CGColor {
            CGColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
        ctx.setFillColor(color(palette.0))
        ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
        ctx.setFillColor(color(palette.1))
        ctx.setStrokeColor(color(palette.2))
        ctx.setLineWidth(2.5)
        let shift = CGFloat(record % 4) * 13
        switch record % 3 {
        case 0:
            ctx.fillEllipse(in: CGRect(x: 98 + shift, y: 138, width: 176, height: 176))
            for line in 0..<18 {
                let x = CGFloat(line * 17)
                ctx.move(to: CGPoint(x: x - 100, y: 0))
                ctx.addLine(to: CGPoint(x: x + 120 + shift, y: 252))
                ctx.strokePath()
            }
        case 1:
            ctx.fillEllipse(in: CGRect(x: 218 - shift, y: 224, width: 108, height: 108))
            for line in 0..<13 {
                let y = CGFloat(line) * 10 + 64
                ctx.move(to: CGPoint(x: -30, y: y))
                ctx.addCurve(to: CGPoint(x: 430, y: y - 10), control1: CGPoint(x: 135, y: y + 180),
                             control2: CGPoint(x: 240 + shift, y: y - 90))
                ctx.strokePath()
            }
        default:
            ctx.translateBy(x: 200, y: 200)
            ctx.rotate(by: .pi / 4)
            for line in 0..<10 {
                let offset = CGFloat(line * 12)
                let rect = CGRect(x: -128 + offset, y: -128 + offset, width: 256 - offset * 2, height: 256 - offset * 2)
                if line == 5 { ctx.fill(rect) } else { ctx.stroke(rect) }
            }
        }
        guard let image = ctx.makeImage() else { return nil }
        let blob = NSMutableData()
        let type = jpeg ? UTType.jpeg : UTType.png
        guard let dest = CGImageDestinationCreateWithData(blob, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return blob as Data
    }
}
