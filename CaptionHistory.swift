import AppKit

enum Highlights {
    static let pattern = try! NSRegularExpression(pattern: #"(?i)(?:R\$|US\$|USD|BRL|CNY|¥|\$|￥)?\s*\d+(?:[.,:/\-]\d+)*(?:\s*(?:%|％|吨|千克|公斤|毫克|克|万元|元|美元|雷亚尔|年|月|日|天|万|kg|mg|g/t|ppm|FTU|USD|BRL|t\b))?"#)
    static func styled(_ text: String, font: NSFont, color: NSColor, dark: Bool = true) -> NSAttributedString {
        let s = NSMutableAttributedString(string:text,attributes:[.font:font,.foregroundColor:color])
        for m in pattern.matches(in: text, range: NSRange(location:0,length:s.length)) {
            s.addAttributes([.foregroundColor:dark ? NSColor(srgbRed:1,green:0.835,blue:0.485,alpha:1) : NSColor.labelColor,
                             .backgroundColor:NSColor.systemOrange.withAlphaComponent(dark ? 0.065 : 0.25),
                             .font:NSFont.monospacedDigitSystemFont(ofSize:font.pointSize,weight:.semibold)],range:m.range)
        }
        return s
    }
    static func set(_ label: NSTextField, _ text: String) {
        label.attributedStringValue = styled(text,font:label.font ?? .systemFont(ofSize:14),color:label.textColor ?? .white)
    }
}

@MainActor
final class CaptionHistory {
    private var panel: NSPanel?
    private let text = NSTextView()
    private let scroll = NSScrollView()
    private var count = 0

    func show(_ lines: [FinalLine], chinese: Bool) {
        if panel == nil {
            let size = NSSize(width:540,height:480)
            let p = NSPanel(contentRect:NSRect(origin:.zero,size:size),
                            styleMask:[.titled,.closable,.resizable,.nonactivatingPanel],backing:.buffered,defer:false)
            p.title = "本场字幕 · 对方发言"
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
            p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = false
            p.minSize = NSSize(width:340,height:240)
            scroll.frame = NSRect(origin:.zero,size:size)
            scroll.hasVerticalScroller = true
            scroll.autoresizingMask = [.width,.height]
            text.frame = NSRect(origin:.zero,size:scroll.contentSize)
            text.isEditable = false
            text.isSelectable = true
            text.isVerticallyResizable = true
            text.autoresizingMask = [.width]
            text.textContainer?.widthTracksTextView = true
            text.textContainerInset = NSSize(width:14,height:14)
            scroll.documentView = text
            p.contentView = scroll
            p.center()
            panel = p
        }
        panel?.orderFrontRegardless()
        reset()
        update(lines,chinese:chinese)
    }
    func reset() {
        text.string = ""
        count = 0
    }
    func update(_ lines: [FinalLine], chinese: Bool) {
        guard panel?.isVisible == true, let storage = text.textStorage else { return }
        let follow = count == 0 || scroll.contentView.bounds.maxY >= text.bounds.maxY - 36
        if count == 0 {
            text.string = ""
            if lines.first?.zh == nil { text.string = "正在等待第一句定稿…" }
        }
        while count < lines.count, let zh = lines[count].zh {
            let line = lines[count]
            let sec = Int(line.start)
            let time = String(format:"%02d:%02d", sec/60, sec%60)
            storage.append(Highlights.styled(time+"   "+line.source+"\n",font:.systemFont(ofSize:chinese ? 16 : 13),
                                           color:chinese ? .labelColor : .secondaryLabelColor,dark:false))
            if !chinese {
                storage.append(Highlights.styled((zh.isEmpty ? "译文暂缺，见上方原文" : zh)+"\n",
                    font:.systemFont(ofSize:16),color:.labelColor,dark:false))
            }
            storage.append(NSAttributedString(string:"\n"))
            count += 1
        }
        if follow { text.scrollToEndOfDocument(nil) }
    }
}
