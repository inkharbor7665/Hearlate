// 全部界面共用的颜色、时间格式、数字高亮和小控件。

import AppKit
import SwiftUI

enum Theme {
    /// 薄荷绿代表「正在听」和可以点的时间，琥珀色只用来标数字和需要核对的地方。
    static let mint = Color(red: 0.42, green: 0.91, blue: 0.78)
    static let amber = Color(red: 1, green: 0.835, blue: 0.485)
    static let accent = Color(nsColor: dynamic(light: (0.02, 0.45, 0.38), dark: (0.42, 0.91, 0.78)))
    static let caution = Color(nsColor: dynamic(light: (0.66, 0.36, 0), dark: (1, 0.76, 0.38)))
    /// 实心按钮的底色，两种外观下白字都看得清。
    static let fill = Color(nsColor: dynamic(light: (0.02, 0.45, 0.38), dark: (0.05, 0.47, 0.40)))
    static let numberWash = NSColor(srgbRed: 1, green: 0.78, blue: 0.3, alpha: 0.30)

    private static func dynamic(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> NSColor {
        NSColor(name: nil) { appearance in
            let c = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        }
    }

    /// 「我」固定用灰色，对方按出现顺序换颜色。
    static func speaker(_ name: String, among names: [String]) -> Color {
        if name == "我" { return .secondary }
        let palette: [Color] = [accent, .indigo, .pink, .blue, .brown]
        let others = names.filter { $0 != "我" }
        return palette[(others.firstIndex(of: name) ?? 0) % palette.count]
    }
}

func clock(_ seconds: Int) -> String {
    seconds >= 3600 ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
                    : String(format: "%02d:%02d", seconds / 60, seconds % 60)
}

/// 「1 小时 5 分」，用在列表里。
/// 后端给的字节数，写成「1.2 GB」。
func fileSize(_ bytes: Any?) -> String { ByteCountFormatter.string(fromByteCount: (bytes as? NSNumber)?.int64Value ?? 0, countStyle: .file) }

func spokenDuration(_ seconds: Double) -> String {
    let minutes = Int((seconds / 60).rounded())
    if minutes < 1 { return L("不到 1 分钟") }
    if minutes < 60 { return minutes == 1 ? L("1 分钟") : L("{0} 分钟", minutes) }
    let h = minutes / 60, m = minutes % 60
    if m == 0 { return h == 1 ? L("1 小时") : L("{0} 小时", h) }
    return L("{0} 小时 {1} 分", h, m)
}

// MARK: - 数字高亮

enum Highlights {
    static let pattern: NSRegularExpression = {
        // 「May」也是「可以」的意思，只认大写开头
        let month = "(?:January|February|March|April|(?-i:May)|June|July|August|September|October|November|December"
            + "|enero|febrero|marzo|abril|mayo|junio|julio|agosto|septiembre|octubre|noviembre|diciembre"
            + "|janeiro|fevereiro|março|maio|junho|julho|setembro|outubro|novembro|dezembro)"
        let words = "tons?|tonnes?|toneladas?|kilos?|pounds?|lbs?|kg|mg|g/t|ppm|FTU|t|USD|EUR|GBP|BRL|CNY|MXN|dollars?|dólares|euros?|reais|percent"
            + "|days?|días?|dias?|weeks?|semanas?|months?|mes|mês|meses|years?|años?|anos?|hours?|horas?|hrs?|h|minutes?|minutos?|mins?|am|pm"
        let chinese = "吨|千克|公斤|毫克|克|万元|元|美元|雷亚尔|年|个月|月|日|天|小时|分钟|点|万"
        let units = "%|％|\(chinese)|[ap]\\.\\s?m\\.|(?:\(words))\\b"
        return try! NSRegularExpression(pattern: "(?i)(?:\\b\(month)\\s+)?(?:R\\$|US\\$|USD|EUR|GBP|BRL|CNY|MXN|¥|\\$|￥|€|£)?\\s*\\d+(?:[.,:/\\-]\\d+)*"
            + "(?:\\s+(?:de\\s+)?\(month)\\b|\\s*(?:\(units)))?")
    }()

    /// 金额、日期、数量的位置，不含前面的空格。
    static func ranges(_ text: String) -> [NSRange] {
        let whole = text as NSString
        var result: [NSRange] = []
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            let piece = whole.substring(with: match.range)
            let lead = piece.utf16.count - piece.drop(while: \.isWhitespace).utf16.count
            let range = NSRange(location: match.range.location + lead, length: match.range.length - lead)
            // 「3 月 15 日」是一个日期，连成一块
            if let last = result.last, "年月".contains(whole.substring(with: NSRange(location: NSMaxRange(last) - 1, length: 1))),
               whole.substring(with: NSRange(location: NSMaxRange(last), length: range.location - NSMaxRange(last))).allSatisfy(\.isWhitespace) {
                result[result.count - 1] = NSUnionRange(last, range)
            } else { result.append(range) }
        }
        return result
    }

    /// 深色字幕窗里换字色，普通窗口里垫底色。`find` 是正在搜索的词。
    static func text(_ text: String, onDark: Bool = false, enabled: Bool = true, find: String = "") -> AttributedString {
        var result = AttributedString(text)
        if enabled {
            for range in ranges(text) {
                guard let r = Range(range, in: text), let a = Range(r, in: result) else { continue }
                if onDark { result[a].foregroundColor = Theme.amber } else { result[a].backgroundColor = Color(nsColor: Theme.numberWash) }
                result[a].inlinePresentationIntent = .stronglyEmphasized
            }
        }
        if !find.isEmpty {
            var from = text.startIndex
            while let r = text.range(of: find, options: [.caseInsensitive, .diacriticInsensitive], range: from..<text.endIndex) {
                if let a = Range(r, in: result) {
                    result[a].backgroundColor = Theme.accent.opacity(0.35)
                    result[a].underlineStyle = .single
                }
                from = r.upperBound
            }
        }
        return result
    }
}

// MARK: - 小控件

/// 五格音量。没在录音时整组亮着，当作应用标志。
struct LevelMeter: View {
    var level: Int
    var tint = Theme.mint
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array([6.0, 12, 18, 10, 6].enumerated()), id: \.offset) { index, height in
                Capsule().fill(tint).frame(width: 3, height: height).opacity(index < level ? 1 : 0.28)
            }
        }
        .frame(height: 18)
        .animation(.easeOut(duration: 0.15), value: level)
        .accessibilityElement()
        .accessibilityLabel(L("音量"))
        .accessibilityValue(L("{0} 格，共 5 格", level))
    }
}

struct Badge: View {
    let text: String
    var tint = Theme.caution
    var body: some View {
        Text(text).font(.caption.weight(.medium)).foregroundStyle(tint)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 5))
    }
}

/// 让滚动区跟着内容长高，到上限为止。地方不够时可以更矮，不会反过来把窗口撑高。
struct HugHeight: Layout {
    let limit: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let ideal = view.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: ideal.width, height: min(ideal.height, limit, proposal.height ?? .infinity))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// 一行状态：图标、标题、说明，右边放能解决问题的按钮。
struct StatusRow<Trailing: View>: View {
    enum Mark { case good, attention, unknown, busy }
    let mark: Mark
    let title: String
    let detail: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Group {
                switch mark {
                case .good: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                case .attention: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.caution)
                case .unknown: Image(systemName: "circle.dashed").foregroundStyle(.secondary)
                case .busy: ProgressView().controlSize(.small)
                }
            }
            .font(.title3).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            trailing
        }
        .accessibilityElement(children: .combine)
    }
}

struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.body.weight(.semibold)).foregroundStyle(.white)
            .padding(.horizontal, 18).padding(.vertical, 8)
            .background(Theme.fill.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 8))
            .opacity(enabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// 字幕类内容：贴着底边排，放不下时最旧的内容从上边淡出，新说的话始终看得见。
struct BottomAnchored<Content: View>: View {
    /// 内容没占满时靠上还是靠下。
    var short = Alignment.bottomLeading
    @ViewBuilder var content: Content
    var body: some View {
        GeometryReader { space in
            content
                .frame(minHeight: space.size.height, alignment: short)
                .fixedSize(horizontal: false, vertical: true)
                .mask { GeometryReader { inner in fade(over: inner.size.height - space.size.height, visible: space.size.height) } }
                .frame(width: space.size.width, height: space.size.height, alignment: .bottomLeading)
        }
        .clipped()
    }

    /// 只有真的放不下时，顶上才淡出。
    private func fade(over: CGFloat, visible: CGFloat) -> some View {
        VStack(spacing: 0) {
            if over > 0.5 {
                Color.clear.frame(height: over)
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: visible * 0.14)
            }
            Color.black
        }
    }
}


/// 跟随 AppLanguage 变化，切界面语言后立刻重新渲染整个窗口。
struct Localized<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        let lang = AppLanguage.shared
        content()
            .environment(\.locale, lang.current.locale)
            .id(lang.version)
    }
}

// MARK: - 窗口

/// 普通窗口。开着的时候应用出现在程序坞里，全部关掉后退回只有菜单栏。
@MainActor
final class AppWindow: NSObject, NSWindowDelegate {
    private static var open = Set<ObjectIdentifier>()
    private static var all = NSHashTable<AppWindow>.weakObjects()
    static var hideFromShare = false {
        didSet { for item in all.allObjects { item.applySharing() } }
    }
    private(set) var window: NSWindow
    private var sheetWait: NSObjectProtocol?
    var onClose: (() -> Void)?

    init(title: String, size: NSSize, minimum: NSSize, autosave: String, content: some View) {
        let host = NSHostingController(rootView: Localized { content.tint(Theme.accent) })
        host.sceneBridgingOptions = [.toolbars, .title]
        host.sizingOptions = []
        window = Self.make(host)
        window.title = title
        window.minSize = minimum
        window.setContentSize(size)
        window.sharingType = Self.hideFromShare ? .none : .readOnly
        window.center()
        super.init()
        Self.all.add(self)
        if !autosave.isEmpty { window.setFrameAutosaveName(autosave) }
        window.delegate = self
    }

    private static func make(_ content: NSViewController) -> NSWindow {
        let window = NSWindow(contentViewController: content)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.isReleasedWhenClosed = false
        return window
    }

    private func applySharing() {
        if Self.hideFromShare { window.sharingType = .none } else if window.sharingType == .none { rebuild() }
    }

    /// 设成不共享的窗口改不回来，只能把内容搬进一个新窗口。界面状态跟着内容走，不会丢。
    private func rebuild() {
        let old = window
        guard let content = old.contentViewController else { return }
        guard old.attachedSheet == nil else {   // 正开着对话框，等它关了再换
            guard sheetWait == nil else { return }
            sheetWait = NotificationCenter.default.addObserver(forName: NSWindow.didEndSheetNotification, object: old, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let wait = self.sheetWait { NotificationCenter.default.removeObserver(wait) }
                    self.sheetWait = nil
                    self.applySharing()
                }
            }
            return
        }
        let (frame, title, minimum, autosave) = (old.frame, old.title, old.minSize, old.frameAutosaveName)
        let (visible, key, small) = (old.isVisible, old.isKeyWindow, old.isMiniaturized)
        // 系统设成「总是合并成标签页」时，几个窗口在同一组里，换完要留在原位、选中的不变
        let group = (old.tabGroup?.windows.count ?? 0) > 1 ? old.tabGroup : nil
        let place = group?.windows.firstIndex(of: old), front = group?.selectedWindow
        old.setFrameAutosaveName("")
        old.delegate = nil
        old.contentViewController = nil
        if group == nil { old.orderOut(nil) }
        window = Self.make(content)
        window.title = title
        window.minSize = minimum
        window.setFrame(frame, display: false)
        if !autosave.isEmpty { window.setFrameAutosaveName(autosave) }
        window.delegate = self
        if let group, let place {
            group.insertWindow(window, at: place)
            group.removeWindow(old)
            old.orderOut(nil)
            if visible { window.orderFront(nil) }
            group.selectedWindow = front === old ? window : front
            if key { window.makeKey() }
        } else if key { window.makeKeyAndOrderFront(nil) } else if visible { window.orderFront(nil) }
        if small { window.miniaturize(nil) }
    }

    func show() {
        Self.open.insert(ObjectIdentifier(self))
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func close() { window.performClose(nil) }

    func windowWillClose(_ notification: Notification) {
        Self.open.remove(ObjectIdentifier(self))
        if Self.open.isEmpty { NSApp.setActivationPolicy(.accessory) }
        onClose?()
    }
}
