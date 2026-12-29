// 悬浮字幕窗。文字部分不接收鼠标，整块区域都能拖。只有右上角的工具条和说明里的按钮能点。

import AppKit
import SwiftUI

@MainActor
struct CaptionActions {
    var transcript: () -> Void = {}
    var minutes: (() -> Void)?
    var recap: (() -> Void)?
    var star: () -> Void = {}
    var toggleShareHide: () -> Void = {}
    var hide: () -> Void = {}
    var stop: () -> Void = {}
    var settings: () -> Void = {}
    var toggleCompact: () -> Void = {}
    var language: () -> Void = {}
    var languageFine: () -> Void = {}
}

// MARK: - 内容

struct CaptionView: View {
    let live: LiveState
    let prefs: CaptionPrefs

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if live.recording, let notice = live.notice {
                Label(notice.text, systemImage: notice.symbol ?? "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(notice.symbol == nil ? Theme.amber : Theme.mint)
                    .lineLimit(2).padding(.top, 6)
            }
            if let message = live.message { MessageView(message: message).padding(.top, 8) } else { stream }
        }
        .padding(.horizontal, 20).padding(.top, 13).padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(red: 0.045, green: 0.085, blue: 0.095).opacity(Double(prefs.opacity) / 100))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.14)))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        HStack(spacing: 10) {
            LevelMeter(level: live.recording ? live.level : 5)
            if live.recording {
                Text(clock(live.seconds)).monospacedDigit().foregroundStyle(Theme.mint)
                Text(live.languages).lineLimit(1)
                Text(live.engine).lineLimit(1)
            } else {
                Text("Hearlate")
            }
            if prefs.hideFromShare {
                Image(systemName: "rectangle.on.rectangle.slash")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.mint)
            }
            Spacer(minLength: 32)
        }
        .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.62))
        .frame(height: 19)
    }

    private var stream: some View {
        VStack(alignment: .leading, spacing: 0) {
            if live.rows.isEmpty {
                Text(live.ready ? (live.room ? L("正在听大家说话…") : L("正在听对方说话…")) : L("正在准备语音识别，录音已经开始…"))
                    .font(.system(size: CGFloat(prefs.size), weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            } else {
                // 放不下就少显示一句旧的，不露半行。最新一句自己就放不下时，留住结尾。
                ViewThatFits(in: .vertical) {
                    rows(3)
                    rows(2)
                    rows(1)
                    BottomAnchored { rows(1) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
            if prefs.original, !prefs.compact, live.translated {
                Rectangle().fill(.white.opacity(0.12)).frame(height: 1).padding(.vertical, 8)
                BottomAnchored(short: .topLeading) {
                    Text(Highlights.text(live.source, onDark: true, enabled: prefs.highlight))
                        .font(.system(size: max(12, CGFloat(prefs.size) * 0.62))).foregroundStyle(.white.opacity(0.7))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: max(12, CGFloat(prefs.size) * 0.62) * 2.5)
            }
        }
        .padding(.top, 8)
    }

    private func rows(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: CGFloat(prefs.size) * 0.36) {
            ForEach(live.rows.suffix(count)) { row in
                CaptionRow(row: row, current: row.id == live.rows.last?.id, prefs: prefs)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CaptionRow: View {
    let row: LiveState.Row
    let current: Bool
    let prefs: CaptionPrefs

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if row.kind == .untranslated {
                Text(L("译文暂缺，先看原文")).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.amber)
            }
            if !row.check.isEmpty {
                Label(L("对照原文：{0}", row.check), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.amber)
                Text(Highlights.text(row.source, onDark: true, enabled: prefs.highlight))
                    .font(.system(size: max(12, CGFloat(prefs.size) * 0.62))).foregroundStyle(.white.opacity(0.75))
            }
            Text(row.kind == .waiting ? AttributedString("…") : Highlights.text(row.text, onDark: true, enabled: prefs.highlight))
                .font(.system(size: CGFloat(prefs.size), weight: .semibold))
                .lineSpacing(CGFloat(prefs.size) * 0.12)
                .foregroundStyle(.white.opacity(row.kind == .draft ? 0.86 : 1))
        }
        .opacity(current ? 1 : 0.5)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MessageView: View {
    let message: LiveState.Message
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            switch message.tone {
            case .plain: EmptyView()
            case .question: Image(systemName: "record.circle").foregroundStyle(Theme.mint)
            case .busy: ProgressView().controlSize(.small)
            case .good: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.mint)
            case .problem: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.amber)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(message.title).font(.system(size: 18, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
                if !message.detail.isEmpty {
                    Text(message.detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.72)).lineLimit(3)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 能点的部分

/// 鼠标移到字幕窗上才出现的工具条。
struct CaptionToolbar: View {
    let live: LiveState
    let prefs: CaptionPrefs
    let actions: CaptionActions

    var body: some View {
        HStack(spacing: 2) {
            button("textformat.size.smaller", L("字小一点")) { prefs.resize(by: -2) }
                .disabled(prefs.size <= CaptionPrefs.sizes.lowerBound)
            button("textformat.size.larger", L("字大一点")) { prefs.resize(by: 2) }
                .disabled(prefs.size >= CaptionPrefs.sizes.upperBound)
            if live.translated {
                button("character.bubble", prefs.original ? L("不显示原文") : L("显示原文"), on: prefs.original && !prefs.compact) {
                    if prefs.compact { actions.toggleCompact(); prefs.original = true } else { prefs.original.toggle() }
                }
            }
            button("rectangle.compress.vertical", prefs.compact ? L("退出精简模式") : L("精简模式，只留译文"), on: prefs.compact, run: actions.toggleCompact)
            if live.recording {
                button("star", L("标重点"), run: actions.star)
                button("text.justify.left", L("回看本场字幕，随手记一句"), run: actions.transcript)
                if live.assisted, let minutes = actions.minutes { button("list.bullet.rectangle.portrait", L("实时纪要"), run: minutes) }
                if live.assisted, let recap = actions.recap { button("questionmark.bubble", L("刚才说了什么"), run: recap) }
            }
            button("rectangle.on.rectangle.slash", prefs.hideFromShare ? L("屏幕共享时隐藏已打开，点击关闭") : L("屏幕共享时隐藏窗口"), on: prefs.hideFromShare, run: actions.toggleShareHide)
            button("eye.slash.fill", L("一键隐藏字幕窗，录音不受影响"), run: actions.hide)
            if live.recording {
                Button(action: actions.stop) {
                    Label(L("结束"), systemImage: "stop.fill").font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 8).frame(height: 22)
                        .background(.red.opacity(0.75), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain).foregroundStyle(.white).padding(.leading, 4)
                .help(L("结束会议并开始整理"))
            }
        }
        .padding(4)
        .background(Color(red: 0.12, green: 0.17, blue: 0.18), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.12)))
        .fixedSize()
        .environment(\.colorScheme, .dark)
    }

    private func button(_ symbol: String, _ title: String, on: Bool = false, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).frame(width: 26, height: 22)
                .background(on ? Theme.mint.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(on ? Theme.mint : .white.opacity(0.85))
        .help(title).accessibilityLabel(title)
    }
}

/// 悬浮字幕窗右上角常驻的一键隐藏图标按钮（鼠标移入展开完整工具条时自动让位）。
struct CaptionQuickHide: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "eye.slash.fill")
                .font(.system(size: 12, weight: .medium))
                .frame(width: 28, height: 22)
                .foregroundStyle(.white.opacity(0.82))
                .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.white.opacity(0.16)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L("一键隐藏字幕窗，录音不受影响"))
        .accessibilityLabel(L("一键隐藏字幕窗"))
        .fixedSize()
        .environment(\.colorScheme, .dark)
    }
}

/// 说明文字下方的按钮，比如「查看」「重新整理」。
struct CaptionMessageButtons: View {
    let live: LiveState
    let actions: CaptionActions
    var body: some View {
        HStack(spacing: 8) {
            if let message = live.message {
                ForEach(Array(message.actions.enumerated()), id: \.element.id) { index, action in
                    pill(action.title, filled: index == 0, run: action.run)
                }
            } else if live.recording, live.notice?.settings == true {
                pill(L("去设置"), filled: false, run: actions.settings)
            } else if live.recording, live.notice?.stop == true {
                pill(L("结束会议"), filled: true, run: actions.stop)
            } else if live.recording, live.notice?.language == true {
                pill(L("换语言…"), filled: true, run: actions.language)
                pill(L("没选错"), filled: false, run: actions.languageFine)
            }
        }
        .fixedSize()
        .environment(\.colorScheme, .dark)
    }

    private func pill(_ title: String, filled: Bool, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title).font(.system(size: 12, weight: .semibold)).padding(.horizontal, 12).frame(height: 26)
                .foregroundStyle(filled ? Color.black.opacity(0.85) : .white)
                .background(filled ? AnyShapeStyle(Theme.mint) : AnyShapeStyle(.white.opacity(0.16)), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 窗口

private final class PassiveHost<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// 应用不在前台时，第一下点击也要起作用。
private final class ClickHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class CaptionContainer: NSVisualEffectView {
    var onClick: (() -> Void)?
    let quickHide: NSView
    private let toolbar: NSView
    private let buttons: NSView

    init(live: LiveState, prefs: CaptionPrefs, actions: CaptionActions) {
        quickHide = ClickHost(rootView: Localized { CaptionQuickHide(action: actions.hide) })
        toolbar = ClickHost(rootView: Localized { CaptionToolbar(live: live, prefs: prefs, actions: actions) })
        buttons = ClickHost(rootView: Localized { CaptionMessageButtons(live: live, actions: actions) })
        super.init(frame: .zero)
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        maskImage = Self.mask
        let text = PassiveHost(rootView: Localized { CaptionView(live: live, prefs: prefs) })
        text.sizingOptions = []
        for view in [text, quickHide, toolbar, buttons] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        toolbar.alphaValue = 0
        quickHide.alphaValue = 1
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: leadingAnchor), text.trailingAnchor.constraint(equalTo: trailingAnchor),
            text.topAnchor.constraint(equalTo: topAnchor), text.bottomAnchor.constraint(equalTo: bottomAnchor),
            quickHide.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            quickHide.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            toolbar.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            toolbar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            buttons.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            buttons.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    /// 圆角外面要全透明，系统阴影才会贴着圆角。
    private static let mask: NSImage = {
        let r: CGFloat = 16
        let image = NSImage(size: NSSize(width: r * 2 + 1, height: r * 2 + 1), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        image.resizingMode = .stretch
        return image
    }()

    // 工具条跟着鼠标出现。别的应用在前台时也要管用。
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { showToolbar(true) }
    override func mouseExited(with event: NSEvent) { showToolbar(false) }

    func showToolbar(_ visible: Bool) {
        NSAnimationContext.runAnimationGroup {
            $0.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
            toolbar.animator().alphaValue = visible ? 1 : 0
            quickHide.animator().alphaValue = visible ? 0 : 1
        }
    }

    // 哪里都能拖。没拖动、只点一下，就算「点击」。
    private var dragStart: NSPoint?
    private var moved = false
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if hit?.isDescendant(of: toolbar) == true, toolbar.alphaValue < 0.1 {
            // 工具条未展开时，若点在常驻一键隐藏图标上则交由 quickHide 处理，否则回退为拖动/点击字幕窗
            let local = convert(point, from: superview)
            if quickHide.alphaValue >= 0.1, quickHide.frame.contains(local),
               let quickHit = quickHide.hitTest(local) {
                return quickHit
            }
            return self
        }
        if hit?.isDescendant(of: quickHide) == true, quickHide.alphaValue < 0.1 { return self }
        return hit
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { dragStart = event.locationInWindow; moved = false }
    override func mouseDragged(with event: NSEvent) {
        guard let window, let start = dragStart else { return }
        let now = NSEvent.mouseLocation
        let origin = NSPoint(x: now.x - start.x, y: now.y - start.y)
        // 手抖一两个像素不算拖
        if !moved, hypot(origin.x - window.frame.minX, origin.y - window.frame.minY) < 3 { return }
        moved = true
        window.setFrameOrigin(origin)
    }
    override func mouseUp(with event: NSEvent) {
        dragStart = nil
        if moved { window?.saveFrame(usingName: CaptionPanel.autosave) } else { onClick?() }
    }

    override func isAccessibilityElement() -> Bool { false }
}

final class CaptionPanel: NSPanel {
    static let autosave = "MeetingTranslateOverlay"
    static let fullHeight: CGFloat = 214, compactHeight: CGFloat = 124
    override var canBecomeKey: Bool { false }

    @MainActor
    convenience init(live: LiveState, prefs: CaptionPrefs, actions: CaptionActions, onClick: @escaping () -> Void) {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let width = min(720, screen.width - 80)
        self.init(contentRect: NSRect(x: screen.midX - width / 2, y: screen.minY + 40, width: width, height: Self.fullHeight),
                  styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        sharingType = prefs.hideFromShare ? .none : .readOnly
        allowsToolTipsWhenApplicationIsInactive = true
        minSize = NSSize(width: 420, height: 104)
        appearance = NSAppearance(named: .darkAqua)
        let container = CaptionContainer(live: live, prefs: prefs, actions: actions)
        container.onClick = onClick
        contentView = container
        setFrameAutosaveName(Self.autosave)
        if prefs.compact != (frame.height < 170) { setHeight(compact: prefs.compact, animate: false) }
    }

    func setHeight(compact: Bool, animate: Bool = true) {
        var next = frame
        next.size.height = compact ? Self.compactHeight : Self.fullHeight
        if let visible = (screen ?? NSScreen.main)?.visibleFrame { next.origin.y = min(next.minY, visible.maxY - next.height) }
        setFrame(next, display: true, animate: animate)
    }
}
