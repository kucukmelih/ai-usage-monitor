// swift scripts/make_icon.swift build/AppIcon.iconset
import AppKit

guard CommandLine.arguments.count == 2, CommandLine.arguments[1].hasSuffix(".iconset") else {
  fatalError("Çıktı için bir .iconset klasörü belirtin.")
}
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func tile() -> CGPath {
  // A continuous corner on the macOS 824 x 824 grid.
  let path = CGMutablePath()
  path.move(to: CGPoint(x: 512, y: 100))
  for i in 0..<4 {
    let t = CGAffineTransform(translationX: 512, y: 512).rotated(by: CGFloat(i) * .pi / 2)
    path.addLine(to: CGPoint(x: 104, y: -412), transform: t)
    path.addCurve(
      to: CGPoint(x: 412, y: -104), control1: CGPoint(x: 342, y: -412),
      control2: CGPoint(x: 412, y: -342), transform: t)
    path.addLine(to: CGPoint(x: 412, y: 0), transform: t)
  }
  path.closeSubpath()
  return path
}

func png(_ pixels: Int) -> Data {
  let context = CGContext(
    data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
    bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  let scale = CGFloat(pixels) / 1024
  context.scaleBy(x: scale, y: scale)
  context.saveGState()
  context.setShadow(
    offset: CGSize(width: 0, height: -14 * scale), blur: 24 * scale,
    color: CGColor(gray: 0, alpha: 0.23))
  context.addPath(tile())
  context.setFillColor(CGColor(red: 0.095, green: 0.13, blue: 0.21, alpha: 1))
  context.fillPath()
  context.restoreGState()
  // The status mark, with softer terminals on the larger canvas.
  let step: CGFloat = pixels <= 32 ? 40 : 36
  context.translateBy(x: 512 - 9 * step, y: 512 - 9 * step)
  context.scaleBy(x: step, y: step)
  func square(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat) {
    context.addPath(
      CGPath(
        roundedRect: CGRect(x: x, y: y, width: size, height: size),
        cornerWidth: 0.72, cornerHeight: 0.72, transform: nil))
    context.fillPath()
  }
  for color in [
    CGColor(red: 0.40, green: 0.86, blue: 0.77, alpha: 1),
    CGColor(red: 1, green: 0.65, blue: 0.45, alpha: 1),
  ] {
    context.setFillColor(color)
    square(1, 1, 3)
    context.move(to: CGPoint(x: 6, y: 1.6))
    context.addQuadCurve(to: CGPoint(x: 6.6, y: 1), control: CGPoint(x: 6, y: 1))
    context.addLine(to: CGPoint(x: 11, y: 1))
    context.addCurve(
      to: CGPoint(x: 17, y: 7), control1: CGPoint(x: 15, y: 1),
      control2: CGPoint(x: 17, y: 3))
    context.addLine(to: CGPoint(x: 17, y: 11.4))
    context.addQuadCurve(to: CGPoint(x: 16.4, y: 12), control: CGPoint(x: 17, y: 12))
    context.addLine(to: CGPoint(x: 14.6, y: 12))
    context.addQuadCurve(to: CGPoint(x: 14, y: 11.4), control: CGPoint(x: 14, y: 12))
    context.addLine(to: CGPoint(x: 14, y: 7))
    context.addCurve(
      to: CGPoint(x: 11, y: 4), control1: CGPoint(x: 14, y: 5),
      control2: CGPoint(x: 13, y: 4))
    context.addLine(to: CGPoint(x: 6.6, y: 4))
    context.addQuadCurve(to: CGPoint(x: 6, y: 3.4), control: CGPoint(x: 6, y: 4))
    context.fillPath()
    context.translateBy(x: 18, y: 18)
    context.scaleBy(x: -1, y: -1)
  }
  context.setFillColor(CGColor(gray: 1, alpha: 1))
  square(7, 7, 4)
  return NSBitmapImageRep(cgImage: context.makeImage()!).representation(
    using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
  for factor in 1...2 {
    let name = "icon_\(size)x\(size)" + (factor == 2 ? "@2x" : "") + ".png"
    try png(size * factor).write(to: output.appendingPathComponent(name))
  }
}
