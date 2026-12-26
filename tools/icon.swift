// يجهز الشعار 1024×1024 بدون شفافية. إذا فيه icon.png ياخذه، وإلا يرسم واحد بسيط
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let src = URL(fileURLWithPath: CommandLine.arguments[1]), dst = URL(fileURLWithPath: CommandLine.arguments[2])
let n = 1024, s = CGFloat(n), space = CGColorSpace(name: CGColorSpace.sRGB)!
let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, 1])! }
c.interpolationQuality = .high

if let i = CGImageSourceCreateWithURL(src as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(i, 0, nil) {
    c.setFillColor(color(1, 1, 1)); c.fill(CGRect(x: 0, y: 0, width: s, height: s))
    let k = max(s / CGFloat(img.width), s / CGFloat(img.height))
    let w = CGFloat(img.width) * k, h = CGFloat(img.height) * k
    c.draw(img, in: CGRect(x: (s - w) / 2, y: (s - h) / 2, width: w, height: h))
} else {
    let g = CGGradient(colorsSpace: space, colors: [color(0.05, 0.42, 0.40), color(0.03, 0.22, 0.27)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(g, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])
    func box(_ r: CGRect, _ rad: CGFloat, _ col: CGColor) {
        c.addPath(CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil)); c.setFillColor(col); c.fillPath()
    }
    // محفظة: جيب وقفل وبطاقة طالعة
    box(CGRect(x: 262, y: 420, width: 460, height: 330), 48, color(0.98, 0.76, 0.36))
    box(CGRect(x: 202, y: 270, width: 620, height: 400), 84, color(0.95, 0.97, 0.96))
    box(CGRect(x: 602, y: 400, width: 260, height: 140), 70, color(0.05, 0.36, 0.36))
    c.setFillColor(color(0.98, 0.76, 0.36)); c.fillEllipse(in: CGRect(x: 640, y: 438, width: 64, height: 64))
}
let out = CGImageDestinationCreateWithURL(dst as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(out, c.makeImage()!, nil)
if !CGImageDestinationFinalize(out) { exit(1) }
