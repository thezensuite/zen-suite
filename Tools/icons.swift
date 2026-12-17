// The approved Suite mark uses curves outside the rectangular ZenIcons vocabulary.
import AppKit

let svg = try String(contentsOfFile: "Resources/Mark.svg")
for size in [18, 36, 1024] {
    let app = size == 1024
    let source = svg.replacingOccurrences(of: "currentColor", with: app ? "#ffffff" : "#000000")
    guard let mark = NSImage(data: Data(source.utf8)),
          let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let gfx = NSGraphicsContext(bitmapImageRep: bitmap) else { fatalError("Invalid mark") }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = gfx
    gfx.imageInterpolation = .high
    if app {
        NSColor(srgbRed: 24/255, green: 25/255, blue: 27/255, alpha: 1).setFill()
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 512, y: 926))
        for (end, first, second) in [
            (NSPoint(x: 926, y: 512), NSPoint(x: 906, y: 926), NSPoint(x: 926, y: 906)),
            (NSPoint(x: 512, y: 98), NSPoint(x: 926, y: 118), NSPoint(x: 906, y: 98)),
            (NSPoint(x: 98, y: 512), NSPoint(x: 118, y: 98), NSPoint(x: 98, y: 118)),
            (NSPoint(x: 512, y: 926), NSPoint(x: 98, y: 906), NSPoint(x: 118, y: 926))
        ] { path.curve(to: end, controlPoint1: first, controlPoint2: second) }
        path.close()
        path.fill()
    }
    let side = app ? 640 : size
    let inset = (size-side)/2
    mark.draw(in: NSRect(x: inset, y: inset, width: side, height: side))
    NSGraphicsContext.restoreGraphicsState()
    let name = app ? "AppIcon" : size == 18 ? "SuiteTemplate" : "SuiteTemplate@2x"
    try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "Resources/" + name + ".png"))
}
