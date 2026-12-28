// 主窗口：左边是会议列表和搜索，右边是开会准备、正在进行的会议，或者某一场的记录。

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MainView: View {
    @Bindable var library: LibraryModel
    let live: LiveState
    let start: StartModel
    let transcript: TranscriptModel
    let actions: MainActions

    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 230, ideal: 270, max: 360)
        } detail: {
            VStack(spacing: 0) {
                if AppLanguage.shared.askLanguage { LanguagePrompt(choose: actions.chooseLanguage) }
                detail.frame(maxWidth: .infinity, maxHeight: .infinity)
                if let job = library.job { JobBar(job: job, cancel: library.cancelJob) } else if let done = library.done { DoneBar(text: done) }
            }
        }
        .navigationTitle("Hearlate")
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(LibraryModel.importable)
            guard library.job == nil, !files.isEmpty else { return false }
            library.importFiles(files)
            return true
        }
        .alert(L("没有完成"), isPresented: Binding(get: { library.failure != nil }, set: { if !$0 { library.failure = nil } })) {
            Button(L("好")) {}
        } message: { Text(library.failure ?? "") }
    }

    // MARK: 左边

    private var sidebar: some View {
        // 工具栏占用独立高度，列表和搜索结果只能滚到分隔线处。
        VStack(spacing: 0) {
            List(selection: $library.page) {
                if library.query.isEmpty { meetings } else { results }
            }
            .listStyle(.sidebar)
            .searchable(text: $library.query, placement: .sidebar, prompt: L("搜索全部会议"))
            if let version = Updates.shared.notice {
                Divider()
                UpdateRow(version: version)
            }
            Divider()
            HStack {
                Button(action: library.chooseImport) { Label(L("导入录音…"), systemImage: "square.and.arrow.down") }
                    .disabled(library.job != nil).help(L("也可以把录音或视频直接拖进来"))
                Spacer()
                Button(action: actions.settings) { Image(systemName: "gearshape") }.help(L("设置")).accessibilityLabel(L("设置"))
            }
            .buttonStyle(.borderless).padding(.horizontal, 14).padding(.vertical, 10)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var meetings: some View {
        if live.recording {
            Label {
                HStack { Text(L("正在开会")); Spacer(); Text(clock(live.seconds)).monospacedDigit().foregroundStyle(.secondary) }
            } icon: { Image(systemName: "record.circle").foregroundStyle(.red) }
                .tag(LibraryModel.Page.live)
        } else {
            Label(L("开始会议"), systemImage: "waveform").tag(LibraryModel.Page.start)
            Label(L("体验示例会议"), systemImage: "play.rectangle").tag(LibraryModel.Page.demo)
        }
        if !library.meetings.isEmpty {
            Label(L("商务核对"), systemImage: "arrow.left.arrow.right.square").tag(LibraryModel.Page.review)
            Label(L("问全部会议"), systemImage: "text.magnifyingglass").tag(LibraryModel.Page.overview)
            Label(L("待办"), systemImage: "checklist").badge(library.todos.left).tag(LibraryModel.Page.todos)
        }
        if let step = live.finalizing {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading) { Text(L("正在整理")); Text(step).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            .selectionDisabled()
        }
        if start.unfinished > 0, live.finalizing == nil {
            Button(action: actions.retry) {
                Label(start.unfinished == 1 ? L("重新整理 1 场没完成的") : L("重新整理 {0} 场没完成的", start.unfinished), systemImage: "arrow.clockwise")
            }
                .buttonStyle(.plain).foregroundStyle(Theme.caution).selectionDisabled()
        }
        ForEach(LibraryModel.groups(library.meetings), id: \.title) { group in
            Section(group.title) {
                ForEach(group.items) { item in
                    MeetingRow(item: item).tag(LibraryModel.Page.meeting(item.folder))
                        .contextMenu {
                            Button(L("在访达中打开")) { NSWorkspace.shared.open(URL(fileURLWithPath: item.folder)) }
                            Divider()
                            Button(L("移到废纸篓…")) { library.moveToTrash(item) }
                        }
                }
            }
        }
        if library.loaded, library.meetings.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(library.loadError ?? L("还没有会议记录")).foregroundStyle(.secondary).lineLimit(3)
                if library.loadError != nil { Button(L("再试一次")) { library.reload() }.buttonStyle(.link) }
            }
            .font(.callout).selectionDisabled()
        }
    }

    @ViewBuilder private var results: some View {
        let heading = library.searching ? L("正在找…") : library.hits.isEmpty ? L("没有找到")
            : library.hits.count == 1 ? L("1 处") : L("{0} 处", library.hits.count)
        Section(heading) {
            ForEach(library.hits) { hit in
                Button { library.open(hit) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(Highlights.text(hit.text, enabled: false, find: library.query)).lineLimit(3)
                        HStack(spacing: 6) {
                            if let start = hit.start { Text(clock(Int(start))).monospacedDigit() }
                            Text(hitLabel(hit)).lineLimit(1)
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(.vertical, 3)
            }
        }
    }

    private func hitLabel(_ hit: SearchHit) -> String {
        switch hit.kind {
        case "summary": L("{0}，纪要", hit.name)
        case "note": L("{0}，我的笔记", hit.name)
        case "chapter": L("{0}，话题", hit.name)
        default: hit.name
        }
    }

    // MARK: 右边

    @ViewBuilder private var detail: some View {
        switch library.page {
        case .meeting:
            if let model = library.detail { MeetingDetail(model: model, library: library, addPush: actions.addPush).id(model.folder) }
        case .demo where !live.recording:
            ReviewPage(library: library, demo: true).id("demo-\(UILanguage.current.rawValue)")
        case .review:
            ReviewPage(library: library, demo: false, initial: library.reviewFirst).id("review-\(UILanguage.current.rawValue)")
        case .overview:
            OverviewPage(model: library.overview, library: library)
        case .todos:
            TodosPage(model: library.todos, library: library)
        case .live where live.recording:
            LiveTranscript(live: live, model: transcript, stop: actions.stop)
        default:
            if live.recording { LiveTranscript(live: live, model: transcript, stop: actions.stop) } else {
                StartForm(model: start, begin: actions.begin, settings: actions.settings, prepare: library.meetings.isEmpty ? nil : { library.prepare($0) })
            }
        }
    }
}

struct MainActions {
    var begin: () -> Void = {}
    var stop: () -> Void = {}
    var retry: () -> Void = {}
    var settings: () -> Void = {}
    var addPush: () -> Void = {}
    var chooseLanguage: (UILanguage?) -> Void = { _ in }
}

private struct UpdateRow: View {
    let version: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(Theme.accent).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("新版本 {0} 可以下载", version)).help(L("新版本 {0} 可以下载", version))
                Button(L("打开下载页"), action: Updates.shared.openPage).buttonStyle(.link)
            }
            .lineLimit(1).minimumScaleFactor(0.85)   // 能换行的话，侧栏按最窄时的行数算高度，会把整个窗口顶出去
            Spacer(minLength: 0)
            Button(action: Updates.shared.skip) { Image(systemName: "xmark") }
                .buttonStyle(.borderless).help(L("这个版本不再提醒")).accessibilityLabel(L("这个版本不再提醒"))
        }
        .font(.callout).padding(.horizontal, 14).padding(.vertical, 10)
    }
}

private struct MeetingRow: View {
    let item: MeetingBrief
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.name).lineLimit(1)
            HStack(spacing: 6) {
                if item.started != .distantPast { Text(when) }
                Text(spokenDuration(item.duration))
                if !item.note.isEmpty { Text(noteDisplay).foregroundStyle(Theme.caution) }
            }
            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var noteDisplay: String {
        let parts = item.note.components(separatedBy: "；").filter { !$0.isEmpty }
        return parts.map { $0.hasPrefix("待补") ? DisplayText.pending($0) : $0 }.joined(separator: L("；"))
    }

    private var when: String {
        let locale = UILanguage.current.locale
        let recent = Calendar.current.isDateInToday(item.started) || Calendar.current.isDateInYesterday(item.started)
        return recent ? item.started.formatted(.dateTime.locale(locale).hour().minute())
            : item.started.formatted(.dateTime.locale(locale).month().day().hour().minute())
    }
}

private struct JobBar: View {
    let job: LibraryModel.Job
    let cancel: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            if let percent = job.percent { ProgressView(value: Double(percent), total: 100).frame(width: 120) } else { ProgressView().controlSize(.small) }
            Text(job.title).fontWeight(.medium)
            Text(job.message).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            if job.stoppable { Button(L("停止"), action: cancel) }
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

private struct DoneBar: View {
    let text: String
    var body: some View {
        Label { Text(text) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent) }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 10)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
    }
}
