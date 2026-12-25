// 画应用图标：上面是声音，下面是字幕。改完图案后运行：
//   swift assets/icon.swift && iconutil -c icns AppIcon.iconset -o assets/AppIcon.icns && rm -r AppIcon.iconset
import AppKit

func draw(_ pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                                  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let context = NSGraphicsContext.current!.cgContext
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)

    // 苹果图标网格：1024 的画布，中间 824 的圆角方块
    let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: NSColor.black.withAlphaComponent(0.3).cgColor)
    NSColor(srgbRed: 0.05, green: 0.11, blue: 0.12, alpha: 1).setFill()
    plate.fill()
    context.restoreGState()
    NSGradient(starting: NSColor(srgbRed: 0.10, green: 0.22, blue: 0.22, alpha: 1),
               ending: NSColor(srgbRed: 0.03, green: 0.075, blue: 0.085, alpha: 1))!.draw(in: plate, angle: -90)

    func bar(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ color: NSColor) {
        color.setFill()
        let r = min(width, height) / 2
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: width, height: height), xRadius: r, yRadius: r).fill()
    }
    let mint = NSColor(srgbRed: 0.42, green: 0.90, blue: 0.76, alpha: 1)
    let heights: [CGFloat] = [120, 230, 340, 200, 270, 130]
    for (i, h) in heights.enumerated() { bar(256 + CGFloat(i) * 91.6, 610 - h / 2, 54, h, mint) }
    // 字幕：一行白的，里面有一个标出来的数字
    bar(256, 300, 270, 62, .white)
    bar(560, 300, 208, 62, NSColor(srgbRed: 1, green: 0.82, blue: 0.45, alpha: 1))
    return bitmap.representation(using: .png, properties: [:])!
}

let folder = URL(fileURLWithPath: "AppIcon.iconset")
try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try! draw(size).write(to: folder.appendingPathComponent("icon_\(size)x\(size).png"))
    try! draw(size * 2).write(to: folder.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
