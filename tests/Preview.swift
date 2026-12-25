#if PREVIEW
import AppKit
@main struct Preview {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let panel = OverlayPanel(contentRect:NSRect(x:0,y:0,width:708,height:204), styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.appearance = NSAppearance(named:.darkAqua)
        let v = OverlayView(frame:NSRect(x:0,y:0,width:708,height:204))
        panel.contentView = v
        v.setMeter(4,recording:true)
        v.statusLabel.stringValue = "12:48    ·    PT → 中    ·    云端 xAI"
        Highlights.set(v.previousLabel,"上次的方案已经通过。")
        Highlights.set(v.currentLabel,"下次会议可以改到周五上午 10 点吗？")
        Highlights.set(v.sourceLabel,"Podemos mudar a próxima reunião para sexta-feira às 10h?")
        for compact in [false,true] {
            v.compact = compact
            panel.setContentSize(NSSize(width:708,height:compact ? 120:204))
            v.layoutSubtreeIfNeeded()
            let bitmap = v.bitmapImageRepForCachingDisplay(in:v.bounds)!
            v.cacheDisplay(in:v.bounds,to:bitmap)
            try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent(compact ? "精简字幕.png":"字幕预览.png"))
        }
        let settings = SettingsWindow()
        settings.build()
        settings.view!.window!.appearance = NSAppearance(named:.aqua)
        settings.view!.window!.backgroundColor = .windowBackgroundColor
        // 连标题栏一起画出来
        let frame = settings.view!.superview!
        let bitmap = frame.bitmapImageRepForCachingDisplay(in:frame.bounds)!
        frame.cacheDisplay(in:frame.bounds,to:bitmap)
        try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("设置.png"))
    }
}
#endif
