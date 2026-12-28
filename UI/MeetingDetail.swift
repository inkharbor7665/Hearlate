// 一场会议的详情：纪要、双语全文、提问。时间都能点，点了就从那里放录音。

import AppKit
import SwiftUI

struct MeetingDetail: View {
    @Bindable var model: DetailModel
    @Bindable var library: LibraryModel
    var addPush: () -> Void = {}

    var body: some View {
        Group {
            if let meeting = model.meeting { content(meeting) }
            else if let error = model.error {
                ContentUnavailableView {
                    Label(L("打不开这场会议"), systemImage: "exclamationmark.triangle")
                } description: { Text(error) } actions: { Button(L("再试一次"), action: model.load) }
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "hearlate", let seconds = Double(url.lastPathComponent) else { return .systemAction }
            model.go(seconds)
            if let p = model.meeting?.paragraphs.last(where: { $0.start <= seconds + 0.5 }) { model.target = p.id }
            return .handled
        })
        .sheet(isPresented: $model.renaming) { RenameSheet(model: model, library: library) }
        .sheet(item: $model.draft) { draft in DraftSheet(model: draft) { draft.stop(); model.draft = nil } }
        .sheet(item: $model.terms) { terms in
            TermsSheet(model: terms, play: model.player.jump, save: { model.terms = nil; library.saveTerms(terms) }, close: { model.terms = nil })
        }
        .sheet(isPresented: $model.correcting) { CorrectSheet(model: model, library: library) }
    }

    private func content(_ meeting: Meeting) -> some View {
        VStack(spacing: 0) {
            header(meeting)
            Divider()
            switch model.tab {
            case .summary: SummaryPage(meeting: meeting, free: FreeRoute.on(Config.load()), rewrite: { rewrite(meeting, $0) }, templates: library.templates, busy: library.job != nil, mark: library.mark, play: model.go)
            case .transcript:
                TranscriptPage(model: model, meeting: meeting) { library.saveClip(meeting.brief, from: $0.start, to: $0.end) }
            case .ask: AskPage(model: model)
            }
            if meeting.brief.hasAudio, !model.player.failed {
                Divider()
                PlayerBar(player: model.player, chapters: meeting.chapters, busy: library.job != nil) { library.splitChapters(model.folder) }
            }
        }
        .toolbar { toolbar(meeting) }
    }

    private func header(_ meeting: Meeting) -> some View {
        // 说明里可能有好几句，用「；」隔开。「待补」短，做成标签；别的是整句话，单独占一行
        let parts = meeting.brief.note.components(separatedBy: "；").filter { !$0.isEmpty }
        let missing = parts.first { $0.hasPrefix("待补") }, remarks = parts.filter { !$0.hasPrefix("待补") }
        return header(meeting, missing, remarks)
    }

    private func header(_ meeting: Meeting, _ missing: String?, _ remarks: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(meeting.brief.name).font(.title2.weight(.semibold)).lineLimit(2).textSelection(.enabled)
                Spacer()
                Picker(L("内容"), selection: $model.tab) { ForEach(DetailModel.Tab.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            HStack(spacing: 8) {
                Text(facts(meeting)).foregroundStyle(.secondary)
                if let missing { Badge(text: DisplayText.pending(missing)) }
                if model.doubtful > 0 {
                    Button { model.tab = .transcript; model.doubtfulOnly = true } label: {
                        Badge(text: model.doubtful == 1 ? L("1 处要核对") : L("{0} 处要核对", model.doubtful))
                    }
                        .buttonStyle(.plain).help(L("只看识别或翻译拿不准的段落"))
                }
            }
            .font(.callout)
            if let first = meeting.gaps.first {
                Menu {
                    ForEach(meeting.gaps.indices, id: \.self) { i in
                        let gap = meeting.gaps[i]
                        Button(gap.text) { model.go(max(0, gap.start - 2)) }
                    }
                } label: {
                    let more = meeting.gaps.count > 1 ? "  +\(meeting.gaps.count - 1)" : ""
                    Label(L("录音缺失") + " · " + first.text + more, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.caution).monospacedDigit()
                }
                .menuStyle(.borderlessButton).tint(Theme.caution).fixedSize().help(L("选择缺失时段，从前两秒回听"))
            }
            ForEach(remarks, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Theme.caution).textSelection(.enabled) }
        }
        .padding(.horizontal, 24).padding(.vertical, 14)
    }

    private func facts(_ meeting: Meeting) -> String {
        let b = meeting.brief
        let date = b.started == .distantPast ? "" : b.started.formatted(.dateTime.locale(UILanguage.current.locale).year().month().day().weekday().hour().minute())
        let sourceTag = meeting.source == "room" ? L("线下会议") : meeting.source == "import" ? L("导入的录音") : ""
        return [date, spokenDuration(b.duration), Services.languageName(b.language), sourceTag].filter { !$0.isEmpty }.joined(separator: L("，"))
    }

    @ToolbarContentBuilder private func toolbar(_ meeting: Meeting) -> some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                library.reviewFirst = meeting.brief.folder
                library.page = .review
            } label: { Label(L("商务核对"), systemImage: "arrow.left.arrow.right.square") }
                .help(L("对比两场会议的报价、付款条件和交期"))
            Menu {
                ForEach([("srt", L("字幕（SRT）")), ("vtt", L("网页字幕（VTT）")), ("md", "Markdown"), ("txt", L("纯文本")), ("csv", L("表格（CSV）")), ("json", L("完整记录（JSON，含笔记）"))], id: \.0) { kind, title in
                    Button(title) { export(meeting, kind) }
                }
            } label: { Label(L("导出"), systemImage: "square.and.arrow.up") }
                .help(L("导出成别的格式"))
            Menu {
                Button(L("写跟进邮件…")) { model.startDraft(.email) }
                Button(L("写给同事的情况说明…")) { model.startDraft(.update) }
            } label: { Label(L("起草"), systemImage: "square.and.pencil") }
                .help(L("根据纪要写草稿，不会自动发送"))
            Menu {
                ForEach(PushService.all.filter { library.pushTargets.contains($0.id) }) { service in
                    Button(L("发到{0}…", service.displayName)) { library.push(meeting.brief, to: service) }
                }
                if !library.pushTargets.isEmpty { Divider() }
                Button(library.pushTargets.isEmpty ? L("添加群机器人…") : L("管理群机器人…"), action: addPush)
            } label: { Label(L("发到群里"), systemImage: "paperplane") }
                .help(L("把纪要发到飞书、钉钉、企业微信或 Slack 群")).disabled(meeting.summary.isEmpty || library.job != nil)
            Button { NSWorkspace.shared.open(URL(fileURLWithPath: model.folder)) } label: { Label(L("在访达中打开"), systemImage: "folder") }
                .help(L("打开文件夹，里面有 Word 纪要和全文"))
            Menu {
                Button(L("改名字…")) {
                    model.newName = meeting.brief.name
                    model.newSpeakers = meeting.speakers
                    model.guesses = [:]
                    model.guessNote = nil
                    model.renaming = true
                }
                Button(L("改错词…")) {
                    model.wrong = ""
                    model.right = ""
                    model.correcting = true
                }
                .disabled(library.job != nil)
                Button(L("挑专有名词加进词库…")) {
                    let terms = TermsModel(folder: model.folder, meeting: meeting.brief.name)
                    model.terms = terms
                    terms.load()
                }
                Menu(L("译成")) {
                    ForEach(Services.targets, id: \.code) { item in
                        Button(item.name) { translate(meeting, item.code) }
                    }
                }
                .disabled(library.job != nil)
                if meeting.brief.hasAudio {
                    Menu(L("重新识别")) {
                        Button(L("用原来的语言")) { redo(meeting, "") }
                        Divider()
                        ForEach(Services.languages, id: \.code) { item in Button(item.name) { redo(meeting, item.code) } }
                    }
                    .disabled(library.job != nil)
                }
                Divider()
                if meeting.brief.hasAudio { Button(L("只移走录音…")) { library.dropAudio(meeting.brief) }.disabled(library.job != nil) }
                Button(L("移到废纸篓…")) { library.moveToTrash(meeting.brief) }
            } label: { Label(L("更多"), systemImage: "ellipsis.circle") }
        }
    }

    private func export(_ meeting: Meeting, _ kind: String) {
        let save = NSSavePanel()
        save.nameFieldStringValue = meeting.brief.name.replacingOccurrences(of: "/", with: "-") + "." + kind
        guard save.runModal() == .OK, let url = save.url else { return }
        library.perform(L("正在导出"), ["export", model.folder, "--format", kind, "--out", url.path]) { _ in
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    private func translate(_ meeting: Meeting, _ code: String) {
        library.perform(L("正在译成{0}", Services.languageName(code)), ["translate", model.folder, "--target", code]) { _ in library.reload(select: model.folder) }
    }

    private func redo(_ meeting: Meeting, _ language: String) {
        let alert = NSAlert()
        alert.messageText = L("用存档的录音重新识别？")
        alert.informativeText = L("全文、译文和纪要会重做一遍，识别和翻译服务会再收一次费。没全部做完时，原来的记录不变。发言人的名字可能要重新填。")
        alert.addButton(withTitle: L("重新识别"))
        alert.addButton(withTitle: L("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        model.player.stop()
        library.perform(L("正在重新识别"), ["redo", model.folder] + (language.isEmpty ? [] : ["--language", language])) { result in
            library.reload(select: result["folder"] as? String ?? model.folder)
        }
    }

    private func rewrite(_ meeting: Meeting, _ template: String) {
        library.perform(L("正在重写纪要"), ["summarize", model.folder, "--template", template]) { _ in library.reload(select: model.folder) }
    }
}

// MARK: - 带时间链接的文字

enum StampedText {
    private static let stamp = try! NSRegularExpression(pattern: #"\[(\d{1,3}:\d{2}(?::\d{2})?|\d{1,3})\]"#)

    static func seconds(_ text: String) -> Int { text.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) } }

    /// 把 [12:30] 变成能点的时间。`sources` 是出处的条数，[1] 这样的脚注也变成能点的。
    static func make(_ text: String, sources: Int = 0) -> AttributedString {
        let whole = text as NSString
        var out = AttributedString(), from = 0
        for match in stamp.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            let number = Int(whole.substring(with: match.range(at: 1)))
            if let number, !(1...max(1, sources)).contains(number) || sources == 0 { continue }
            out += Highlights.text(whole.substring(with: NSRange(location: from, length: match.range.location - from)))
            let time = whole.substring(with: match.range(at: 1))
            var link = AttributedString(number == nil ? time : "[\(time)]")
            link.link = URL(string: number == nil ? "hearlate://seek/\(seconds(time))" : "hearlate://source/\(time)")
            link.foregroundColor = Theme.accent
            link.font = .callout.monospacedDigit().weight(.medium)
            out += link
            from = match.range.upperBound
        }
        return out + Highlights.text(whole.substring(from: from))
    }
}

/// 纪要和回答共用的排版：「## 」是标题，「- 」是条目，「- [ ] 」是待办，其余是正文。
struct NotesText: View {
    enum Line: Equatable { case title(String), item(String), todo(String, done: Bool, number: Int), text(String) }

    let text: String
    var sources = 0
    var todos: [TodoItem] = []
    var mark: (TodoItem, Bool) -> Void = { _, _ in }

    static func lines(_ text: String) -> [Line] {
        var number = 0
        return text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map { line in
            if line.hasPrefix("#") { return .title(String(line.drop { $0 == "#" || $0 == " " })) }
            guard let bullet = ["- ", "* ", "• "].first(where: line.hasPrefix) else { return .text(line) }
            let rest = line.dropFirst(bullet.count).trimmingCharacters(in: .whitespaces)
            guard let box = ["[ ] ", "[x] ", "[X] "].first(where: rest.hasPrefix) else { return .item(rest) }
            number += 1
            return .todo(String(rest.dropFirst(4)), done: box != "[ ] ", number: number - 1)
        }
    }

    var body: some View {
        let lines = Self.lines(text)
        // 方框和待办清单按先后一一对应。对不上时只画出来，不让勾，免得勾错
        let boxes = lines.filter { if case .todo = $0 { true } else { false } }.count
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                switch line {
                case .title(let title): Text(title).font(.headline).padding(.top, index == 0 ? 0 : 14).accessibilityAddTraits(.isHeader)
                case .item(let item):
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Circle().fill(.tertiary).frame(width: 5, height: 5).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                        Text(StampedText.make(item, sources: sources))
                    }
                case .todo(let item, let written, let number):
                    let todo = boxes == todos.count ? todos[number] : nil, done = todo?.done ?? written
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if let todo { TodoBox(item: todo, mark: mark) } else {
                            Image(systemName: done ? "checkmark.square" : "square").foregroundStyle(.secondary).accessibilityLabel(done ? L("已做完") : L("没做完"))
                        }
                        Text(StampedText.make(item, sources: sources)).strikethrough(done).foregroundStyle(done ? .secondary : .primary)
                    }
                case .text(let text): Text(StampedText.make(text, sources: sources))
                }
            }
        }
        .lineSpacing(4).textSelection(.enabled)
        .frame(maxWidth: 720, alignment: .leading)
    }
}

// MARK: - 纪要

private struct SummaryPage: View {
    let meeting: Meeting
    let free: Bool                 // 免费路线：不写纪要，复制给用户自己的 AI
    let rewrite: (String) -> Void
    let templates: [SummaryTemplate]
    let busy: Bool
    let mark: (TodoItem, Bool) -> Void
    let play: (Double) -> Void

    var body: some View {
        if meeting.summary.isEmpty, free {
            ContentUnavailableView {
                Label(L("文字记录整理好了"), systemImage: "doc.on.clipboard")
            } description: {
                Text(L("免费路线不自动写纪要。想自动出纪要，可以在设置里换成「自带 API」路线，填一个翻译 API 的密钥。"))
            } actions: {
                FreeMinutes(folder: meeting.brief.folder, templates: templates).frame(maxWidth: 460)
            }
        } else if meeting.summary.isEmpty {
            ContentUnavailableView {
                Label(L("还没有纪要"), systemImage: "doc.text")
            } description: { Text(L("可以按下面的模板，让翻译服务根据全文写一份。")) } actions: { menu(L("写纪要")) }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    NotesText(text: meeting.summary, todos: meeting.todos, mark: mark)
                    if !meeting.chapters.isEmpty { ChaptersSection(chapters: meeting.chapters, play: play) }
                    if !meeting.notes.isEmpty { NotesSection(notes: meeting.notes, play: play) }
                    if meeting.talk.count > 1 { TalkSection(talk: meeting.talk, names: meeting.speakerNames) }
                    Divider()
                    HStack {
                        Text(L("由 AI 根据录音整理，会有认错的词。重要内容请点时间回听。")).font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        if free { FreeMinutes(folder: meeting.brief.folder, templates: templates, alignment: .trailing) } else { menu(L("换个模板重写")) }
                    }
                    if !meeting.usage.isEmpty { Text(L("用量：{0}", meeting.usage)).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
                }
                .frame(maxWidth: 720).padding(24).frame(maxWidth: .infinity)
            }
        }
    }

    private func menu(_ title: String) -> some View {
        Menu(title) {
            ForEach(templates) { t in
                Button { rewrite(t.id) } label: { Text(L(t.name)); Text(L(t.description)) }
            }
        }
        .fixedSize().disabled(busy || templates.isEmpty)
    }
}

// MARK: - 全文

private struct TranscriptPage: View {
    @Bindable var model: DetailModel
    let meeting: Meeting
    let clip: (Paragraph) -> Void

    var body: some View {
        let shown = model.paragraphs
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                TextField(L("在这场会议里查找"), text: $model.find).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                if !model.find.isEmpty { Text(shown.count == 1 ? L("1 段") : L("{0} 段", shown.count)).foregroundStyle(.secondary).monospacedDigit() }
                Spacer()
                Toggle(L("只看要核对的"), isOn: $model.doubtfulOnly).disabled(model.doubtful == 0)
                Toggle(L("显示原文"), isOn: $model.sourceShown)
            }
            .toggleStyle(.checkbox).padding(.horizontal, 24).padding(.vertical, 10)
            Divider()
            if shown.isEmpty {
                ContentUnavailableView(L("没有符合的内容"), systemImage: "magnifyingglass", description: Text(L("换个词，或者取消「只看要核对的」。")))
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(shown) { p in
                                ParagraphRow(paragraph: p, tint: Theme.speaker(p.speaker, among: meeting.speakerNames), find: model.find,
                                             sourceShown: model.sourceShown, playing: model.playing == p.id) { model.go(p.start) }
                                    .contextMenu {
                                        Button(L("复制这一段")) {
                                            NSPasteboard.general.clearContents()
                                            NSPasteboard.general.setString([p.translation, p.text].filter { !$0.isEmpty }.joined(separator: "\n"), forType: .string)
                                        }
                                        if meeting.brief.hasAudio { Button(L("把这一段录音存成文件…")) { clip(p) } }
                                    }
                                    .id(p.id)
                            }
                        }
                        .frame(maxWidth: 780).padding(.vertical, 12).padding(.horizontal, 12).frame(maxWidth: .infinity)
                    }
                    .onAppear { if let target = model.target { scroll.scrollTo(target, anchor: .center) } }
                    .onChange(of: model.target) { _, target in
                        if let target { withAnimation { scroll.scrollTo(target, anchor: .center) }; model.target = nil }
                    }
                    .onChange(of: model.playing) { _, id in
                        if model.player.playing, let id { withAnimation { scroll.scrollTo(id, anchor: .center) } }
                    }
                }
            }
        }
    }
}

private struct ParagraphRow: View {
    let paragraph: Paragraph
    let tint: Color
    let find: String
    let sourceShown: Bool
    let playing: Bool
    let play: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Button(action: play) {
                Text(clock(Int(paragraph.start))).font(.callout.monospacedDigit().weight(.medium)).foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain).frame(width: 54, alignment: .trailing).help(L("从这里播放。右键可以把这一段录音存成文件"))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(DisplayText.speaker(paragraph.speaker)).font(.callout.weight(.semibold)).foregroundStyle(tint)
                    if paragraph.unclear { Badge(text: L("听不清")) }
                    if !paragraph.warnings.isEmpty { Badge(text: paragraph.warnings) }
                }
                if paragraph.translation.isEmpty {
                    Text(Highlights.text(paragraph.text, find: find))
                } else {
                    Text(Highlights.text(paragraph.translation, find: find))
                    if sourceShown { Text(Highlights.text(paragraph.text, enabled: !paragraph.warnings.isEmpty, find: find)).foregroundStyle(.secondary).font(.callout) }
                }
            }
            .lineSpacing(3).textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(playing ? Theme.accent.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - 提问

private struct AskPage: View {
    @Bindable var model: DetailModel
    private var samples: [String] { [L("对方最关心什么？"), L("提到了哪些价格、数量和日期？"), L("我答应了哪些事？")] }

    var body: some View {
        VStack(spacing: 0) {
            if model.answers.isEmpty {
                ContentUnavailableView {
                    Label(L("问问这场会议"), systemImage: "questionmark.bubble")
                } description: { Text(L("只根据全文回答，并标出依据的时间。关掉窗口后，问答不会保留。")) } actions: {
                    ForEach(samples, id: \.self) { text in Button(text) { model.question = text; model.ask() } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        ForEach(model.answers) { item in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(item.question).font(.headline)
                                if let text = item.text {
                                    if item.failed { Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.caution) } else { NotesText(text: text) }
                                } else { ProgressView().controlSize(.small) }
                            }
                            .id(item.id)
                        }
                    }
                    .frame(maxWidth: 720, alignment: .leading).padding(24).frame(maxWidth: .infinity)
                }
                .onChange(of: model.answers.last?.text) { if let last = model.answers.last { proxy.scrollTo(last.id, anchor: .top) } }
                .onChange(of: model.answers.count) { if let last = model.answers.last { proxy.scrollTo(last.id, anchor: .top) } }
                }
            }
            Divider()
            HStack(spacing: 10) {
                TextField(L("输入问题"), text: $model.question).textFieldStyle(.roundedBorder).onSubmit(model.ask)
                Button(L("提问"), action: model.ask).disabled(model.question.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 24).padding(.vertical, 12)
        }
    }
}

// MARK: - 改名

struct RenameSheet: View {
    @Bindable var model: DetailModel
    let library: LibraryModel

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField(L("会议名称"), text: $model.newName)
                Section {
                    ForEach(model.meeting?.original ?? [], id: \.self) { name in
                        let shown = DisplayText.speaker(name)
                        TextField(text: Binding(get: { model.newSpeakers[name] ?? "" }, set: { model.newSpeakers[name] = $0 }), prompt: Text(shown)) {
                            Text(shown)
                            if let guess = model.guesses[name] { Text(L("依据 {0}：「{1}」", clock(Int(guess.at)), guess.text)).lineLimit(3) }
                        }
                    }
                } header: { Text(L("发言人")) } footer: {
                    HStack(spacing: 8) {
                        Text(model.guessNote ?? L("可以按自我介绍猜名字，会把全文发给翻译服务。")).font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        if model.guessing { ProgressView().controlSize(.small) }
                        Button(L("猜名字"), action: model.guessNames).disabled(model.guessing)
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button(L("取消")) { model.renaming = false }.keyboardShortcut(.cancelAction)
                Button(L("保存"), action: save).keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 460, height: 400)
    }

    private func save() {
        model.renaming = false
        guard let data = try? JSONEncoder().encode(model.newSpeakers), let speakers = String(data: data, encoding: .utf8) else { return }
        library.perform(L("正在改名"), ["rename", model.folder, "--name=" + model.newName, "--speakers=" + speakers]) { _ in library.reload(select: model.folder) }
    }
}

// MARK: - 改错词

private struct CorrectSheet: View {
    @Bindable var model: DetailModel
    let library: LibraryModel

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField(L("认错的写法"), text: $model.wrong)
                    TextField(L("正确的写法"), text: $model.right).onSubmit(save)
                    Toggle(isOn: $model.remember) {
                        Text(L("以后的会议也这样改"))
                        Text(L("会记进「设置」的「词库」里，随时可以删。"))
                    }
                } footer: {
                    Text(L("全文、译文、纪要和 Word 文件会一起改。")).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button(L("取消")) { model.correcting = false }.keyboardShortcut(.cancelAction)
                Button(L("改"), action: save).keyboardShortcut(.defaultAction).disabled(!ready)
            }
            .padding(16)
        }
        .frame(width: 420, height: 270)
    }

    private var wrong: String { model.wrong.trimmingCharacters(in: .whitespaces) }
    private var right: String { model.right.trimmingCharacters(in: .whitespaces) }
    private var ready: Bool { !wrong.isEmpty && !right.isEmpty && wrong != right }

    private func save() {
        guard ready else { return }
        model.correcting = false
        let word = wrong
        library.perform(L("正在改错词"), ["correct"] + (model.remember ? ["--remember"] : []) + ["--", model.folder, word, right]) { result in
            library.wordsChanged()
            if (result["changed"] as? NSNumber)?.intValue == 0 { library.failure = L("这场会议里没有「{0}」", word) }
            library.reload(select: model.folder)
        }
    }
}
