import AppKit

enum Icon {
  /// Two opposing brackets hand off the central unit. Integer edges at 1x.
  private static func mark(in context: CGContext) {
    context.setFillColor(NSColor.black.cgColor)
    for _ in 0..<2 {
      context.fill(CGRect(x: 1, y: 1, width: 3, height: 3))
      context.move(to: CGPoint(x: 6, y: 1))
      context.addLine(to: CGPoint(x: 11, y: 1))
      context.addCurve(
        to: CGPoint(x: 17, y: 7), control1: CGPoint(x: 15, y: 1),
        control2: CGPoint(x: 17, y: 3))
      context.addLine(to: CGPoint(x: 17, y: 12))
      context.addLine(to: CGPoint(x: 14, y: 12))
      context.addLine(to: CGPoint(x: 14, y: 7))
      context.addCurve(
        to: CGPoint(x: 11, y: 4), control1: CGPoint(x: 14, y: 5),
        control2: CGPoint(x: 13, y: 4))
      context.addLine(to: CGPoint(x: 6, y: 4))
      context.fillPath()
      context.translateBy(x: 18, y: 18)
      context.scaleBy(x: -1, y: -1)
    }
    context.addPath(
      CGPath(
        roundedRect: CGRect(x: 7, y: 7, width: 4, height: 4),
        cornerWidth: 1, cornerHeight: 1, transform: nil))
    context.fillPath()
  }

  static let status: NSImage = {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
      guard let context = NSGraphicsContext.current?.cgContext else { return false }
      mark(in: context)
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "AI Usage Monitor"
    return image
  }()
}
