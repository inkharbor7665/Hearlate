// 本场字幕的完整回看。悬浮小窗和主窗口共用同一个内容。

import AppKit
import Observation
import SwiftUI

@MainActor @Observable
final class TranscriptModel {
    var find = ""
    var sourceShown = true
    var atEnd = true
    var seen = 0          // 离开底部时已经有多少条
    let assist = AssistModel()
    let jots = JotModel()

    func matches(_ line: FinalLine) -> Bool {
        find.isEmpty || [line.source, line.zh ?? ""].contains {
            $0.range(of: find, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    static func plain(_ lines: [FinalLine], translated: Bool) -> String {
        lines.map { line in
            let zh = translated ? line.zh ?? "" : ""
            return "[\(clock(Int(line.start)))] \(line.source)" + (zh.isEmpty ? "" : "\n\(zh)")
        }.joined(separator: "\n\n")
    }
}

struct LiveTranscript: View {
    let live: LiveState
    @Bindable var model: TranscriptModel
    var stop: (() -> Void)?

    private var lines: [(index: Int, line: FinalLine)] {
        live.lines.enumerated().filter { $0.element.zh != nil && model.matches($0.element) }.map { ($0.offset, $0.element) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                TextField(L("在本场字幕里查找"), text: $model.find).textFieldStyle(.roundedBorder)
                if live.translated { Toggle(L("显示原文"), isOn: $model.sourceShown).toggleStyle(.checkbox) }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(TranscriptModel.plain(live.lines.filter { $0.zh != nil }, translated: live.translated), forType: .string)
                } label: { Label(L("复制全部"), systemImage: "doc.on.doc") }
                    .disabled(live.lines.isEmpty)
                if live.recording, let stop {
                    Button(role: .destructive, action: stop) { Label(L("结束会议"), systemImage: "stop.fill") }
                }
            }
            .padding(12)
            Divider()
            content
            if live.recording, model.jots.directory != nil { JotBar(model: model.jots) }
            if live.recording, model.assist.directory != nil { AssistBar(model: model.assist) }
        }
    }

    @ViewBuilder private var content: some View {
        let shown = lines
        let jots = model.jots.beside(live.lines.enumerated().filter { $0.element.zh != nil }.map { ($0.offset, Double($0.element.start)) })
        if shown.isEmpty {
            ContentUnavailableView {
                Label(model.find.isEmpty ? L("还没有字幕") : L("没有找到「{0}」", model.find), systemImage: model.find.isEmpty ? "waveform" : "magnifyingglass")
            } description: {
                Text(model.find.isEmpty ? (live.room ? L("有人说完第一句，这里就会出现。") : L("对方说完第一句，这里就会出现。")) : L("换个词试试，原文和译文都会查。"))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(shown, id: \.index) { item in row(item.line, jots[item.index] ?? []).id(item.index) }
                        Color.clear.frame(height: 1).id("end")
                            .onAppear { model.atEnd = true }
                            .onDisappear { model.atEnd = false; model.seen = live.lines.count }
                    }
                    .padding(16)
                }
                .defaultScrollAnchor(.bottom)
                .onChange(of: live.lines.last?.zh) { if model.atEnd, model.find.isEmpty { scroll.scrollTo("end", anchor: .bottom) } }
                .overlay(alignment: .bottom) {
                    if !model.atEnd, live.recording, live.lines.count > model.seen, model.find.isEmpty {
                        let unread = live.lines.count - model.seen
                        Button { withAnimation { scroll.scrollTo("end", anchor: .bottom) } } label: {
                            Label(unread == 1 ? L("1 条新字幕") : L("{0} 条新字幕", unread), systemImage: "arrow.down")
                        }
                        .buttonStyle(PrimaryButton()).padding(.bottom, 14)
                    }
                }
            }
        }
    }

    private func row(_ line: FinalLine, _ jots: [JotModel.Jot]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(clock(Int(line.start))).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                .frame(minWidth: 44, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                let zh = live.translated ? line.zh ?? "" : ""
                if zh.isEmpty {
                    if live.translated { Badge(text: L("译文暂缺")) }
                    Text(Highlights.text(line.source, find: model.find)).font(.title3)
                } else {
                    if !line.check.isEmpty { Badge(text: L("对照原文：{0}", line.check)) }
                    Text(Highlights.text(zh, find: model.find)).font(.title3)
                    if model.sourceShown || !line.check.isEmpty { Text(Highlights.text(line.source, enabled: false, find: model.find)).foregroundStyle(.secondary) }
                }
                JotLines(jots: jots)
            }
            .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }
}

/// 开会时浮在会议软件上面的回看小窗。点它不会把会议软件切到后台。
@MainActor
final class TranscriptPanel {
    let panel: NSPanel
    private let live: LiveState
    init(live: LiveState, model: TranscriptModel) {
        self.live = live
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 580, height: 520),
                        styleMask: [.titled, .closable, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.minSize = NSSize(width: 420, height: 260)
        let host = NSHostingView(rootView: Localized { LiveTranscript(live: live, model: model).tint(Theme.accent) })
        host.sizingOptions = []
        panel.contentView = host
        panel.center()
        panel.setFrameAutosaveName("HearlateTranscript")
    }
    func updateTitle() {
        panel.title = live.room ? L("本场字幕") : L("本场字幕：对方发言")
    }
    func show() {
        updateTitle()
        panel.orderFrontRegardless()
    }
}
