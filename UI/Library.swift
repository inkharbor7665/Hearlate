// 会议记录的读取和操作。真正干活的是 hearlate.py，这里负责启动它、读它逐行输出的 JSON。

import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

struct BackendError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

enum Backend {
    /// 在后台跑一条命令。任务取消时进程一起结束。
    static func run(_ arguments: [String], checkKey: String? = nil, progress: (@MainActor (String, Int?) -> Void)? = nil) async throws -> [String: Any] {
        let script = Paths.scripts + "/hearlate.py"
        guard FileManager.default.isExecutableFile(atPath: Paths.python), FileManager.default.fileExists(atPath: script) else {
            throw BackendError(message: L("应用里缺少 Python 组件，请重新下载安装"))
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: Paths.python)
        p.arguments = ["-IBu", script] + arguments
        var env = ProcessInfo.processInfo.environment
        env["HF_HUB_OFFLINE"] = "1"
        env["MEETING_UI_LANG"] = UILanguage.current.rawValue
        p.environment = env
        let pipe = Pipe()
        // 待验证的密钥只送入本次检查的标准输入，不经过命令行、配置或日志。
        let input = checkKey.map { _ in Pipe() }
        p.standardInput = input?.fileHandleForReading ?? FileHandle.nullDevice
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        return try await withTaskCancellationHandler {
            try p.run()
            if let input, let checkKey {
                defer { try? input.fileHandleForWriting.close() }
                try input.fileHandleForWriting.write(contentsOf: Data(checkKey.utf8))
            }
            var last: [String: Any] = [:]
            for try await line in pipe.fileHandleForReading.bytes.lines {
                guard let data = line.data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                if json["type"] as? String == "progress" {
                    await progress?(json["message"] as? String ?? "", (json["percent"] as? NSNumber)?.intValue)
                } else { last = json }
            }
            try Task.checkCancellation()
            switch last["type"] as? String {
            case "result": return last
            case "error": throw BackendError(message: last["message"] as? String ?? L("操作没有完成"))
            default: throw BackendError(message: L("操作中途停止了，请重试"))
            }
        } onCancel: { if p.isRunning { p.terminate() } }
    }
}

// MARK: - 数据

struct MeetingBrief: Identifiable, Hashable {
    let folder, name, language, target, note: String
    let audio: String            // 录音的完整路径。文件名跟随整理时的界面语言，由后端给出
    let started: Date
    let duration: Double
    let hasSummary, hasAudio: Bool
    var id: String { folder }

    init?(_ j: [String: Any]) {
        guard let folder = j["folder"] as? String else { return nil }
        self.folder = folder
        name = j["name"] as? String ?? (folder as NSString).lastPathComponent
        language = j["language"] as? String ?? "auto"
        target = j["target_language"] as? String ?? "zh-Hans"
        note = j["note"] as? String ?? ""
        started = Self.date(j["started"] as? String ?? "")
        duration = (j["duration"] as? NSNumber)?.doubleValue ?? 0
        hasSummary = j["has_summary"] as? Bool ?? false
        hasAudio = j["has_audio"] as? Bool ?? false
        audio = folder + "/" + (j["audio"] as? String ?? "")
    }

    /// 新记录带时区，旧记录只有本地时间。
    static func date(_ text: String) -> Date {
        if let d = ISO8601DateFormatter().date(from: text) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f.date(from: text) ?? .distantPast
    }
}

struct Paragraph: Identifiable {
    let id: Int
    let start, end: Double
    let speaker, text, translation, warnings: String
    let unclear: Bool

    init(_ id: Int, _ j: [String: Any]) {
        self.id = id
        start = (j["start"] as? NSNumber)?.doubleValue ?? 0
        end = (j["end"] as? NSNumber)?.doubleValue ?? 0
        speaker = j["speaker"] as? String ?? ""
        text = j["text"] as? String ?? ""
        let zh = j["zh"] as? String ?? ""
        translation = zh == text ? "" : zh
        warnings = j["warnings"] as? String ?? ""
        unclear = j["unclear"] as? Bool ?? false
    }
}

struct Meeting {
    let brief: MeetingBrief
    let engine, template: String
    var summary: String
    let usage: String
    let speakers: [String: String]
    let paragraphs: [Paragraph]
    let gaps: [(start: Double, text: String)]

    init?(_ j: [String: Any]) {
        guard let brief = MeetingBrief(j) else { return nil }
        self.brief = brief
        gaps = (j["gap_marks"] as? [[String: Any]] ?? []).compactMap {
            guard let start = $0["start"] as? Double, let text = $0["text"] as? String else { return nil }
            return (start, text)
        }
        engine = j["engine_note"] as? String ?? ""
        template = j["template"] as? String ?? "general"
        summary = j["summary"] as? String ?? ""
        usage = Self.usage(j["usage"] as? [String: Any] ?? [:])
        speakers = j["speakers"] as? [String: String] ?? [:]
        let names = speakers
        paragraphs = (j["paragraphs"] as? [[String: Any]] ?? []).enumerated().map { index, item in
            var item = item
            if let name = item["speaker"] as? String { item["speaker"] = names[name] ?? name }
            return Paragraph(index, item)
        }
        todos = (j["todos"] as? [[String: Any]] ?? []).compactMap { TodoItem($0, folder: brief.folder) }
        notes = (j["notes"] as? [[String: Any]] ?? []).enumerated().map(MeetingNote.init)
        chapters = (j["chapters"] as? [[String: Any]] ?? []).enumerated().map(Chapter.init)
        source = j["source"] as? String ?? ""
        talk = (j["talk"] as? [[String: Any]] ?? []).compactMap(TalkShare.init)
        original = Array(Set((j["paragraphs"] as? [[String: Any]] ?? []).compactMap { $0["speaker"] as? String })).sorted()
    }
    /// 「xAI 45 分钟，DeepSeek 1.2 万个词元」，给用户估费用。
    private static func usage(_ j: [String: Any]) -> String {
        let audio = (j["audio_seconds"] as? [String: NSNumber] ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key) \(spokenDuration($0.value.doubleValue))" }
        let tokens = (j["tokens"] as? [String: [String: NSNumber]] ?? [:]).sorted { $0.key < $1.key }.map { name, n in
            let total = (n["input"]?.intValue ?? 0) + (n["output"]?.intValue ?? 0)
            return "\(name) \(DisplayText.tokens(total))"
        }
        return (audio + tokens).joined(separator: L("，"))
    }
    /// 存档里的原始称呼，改名时用。
    let original: [String]
    var todos: [TodoItem]
    let notes: [MeetingNote]
    let talk: [TalkShare]
    var chapters: [Chapter]
    let source: String           // room 是线下会议，import 是导入的
    var speakerNames: [String] {
        var seen = Set<String>()
        return paragraphs.map(\.speaker).filter { seen.insert($0).inserted }
    }
}

struct SearchHit: Identifiable {
    let id: Int
    let folder, name, text, kind: String
    let start: Double?
    init?(_ id: Int, _ j: [String: Any]) {
        guard let folder = j["folder"] as? String else { return nil }
        self.id = id
        self.folder = folder
        name = j["name"] as? String ?? ""
        let zh = j["zh"] as? String ?? ""
        text = zh.isEmpty ? j["text"] as? String ?? "" : zh
        kind = j["where"] as? String ?? "text"
        start = (j["start"] as? NSNumber)?.doubleValue
    }
}

struct SummaryTemplate: Identifiable, Hashable { let id, name, description: String }

// MARK: - 列表

@MainActor @Observable
final class LibraryModel {
    enum Page: Hashable { case start, live, overview, todos, demo, review, meeting(String) }

    var page: Page? = .start { didSet { if page != oldValue { openPage() } } }
    var meetings: [MeetingBrief] = []
    var loaded = false
    var loadError: String?
    var templates: [SummaryTemplate] = []
    let overview = OverviewModel()
    let todos = TodoModel()
    var pushTargets: [String] = []   // 填好了地址的，按 PushService 的 id 记

    var query = "" { didSet { if query != oldValue { search() } } }
    var hits: [SearchHit] = []
    var searching = false

    var reviewFirst: String?
    var detail: DetailModel?
    var job: Job?          // 导入、换译文这类要等的操作，同一时间只做一件
    var failure: String?

    struct Job { var title: String; var message = ""; var percent: Int?; var stoppable = true }
    var done: String?        // 做完后在底部说一声，过几秒自己消失
    private var jobTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?

    func reload(select folder: String? = nil) {
        Task {
            do {
                let result = try await Backend.run(["list"])
                meetings = (result["meetings"] as? [[String: Any]] ?? []).compactMap(MeetingBrief.init)
                loadError = nil
            } catch { loadError = error.localizedDescription }
            loaded = true
            todos.load()
            refreshPush()
            if let folder {
                // 选中的就是当前这一场时，也要重新读内容
                if page == .meeting(folder) { openPage() } else { page = .meeting(folder) }
            }
            if templates.isEmpty, let result = try? await Backend.run(["templates"]) {
                templates = (result["templates"] as? [[String: String]] ?? []).map {
                    SummaryTemplate(id: $0["id"] ?? "", name: $0["name"] ?? "", description: $0["description"] ?? "")
                }
            }
        }
    }

    private func openPage() {
        detail?.player.stop()
        if page == .todos { todos.open() }
        guard case .meeting(let folder) = page else { detail = nil; return }
        let model = DetailModel(folder: folder)
        detail = model
        model.load()
    }

    func open(_ folder: String, at start: Double) {
        if page == .meeting(folder) { detail?.reveal(start) } else {
            page = .meeting(folder)
            detail?.pending = (start, "")
        }
    }

    func open(_ hit: SearchHit) {
        if page == .meeting(hit.folder) { detail?.reveal(hit.start, find: query) } else {
            page = .meeting(hit.folder)
            detail?.pending = (hit.start, query)
            if hit.kind == "summary" { detail?.tab = .summary }
        }
    }

    private func search() {
        searchTask?.cancel()
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { hits = []; searching = false; return }
        searching = true
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(250))   // 等手停下来再查
            guard !Task.isCancelled else { return }
            let result = try? await Backend.run(["search", "--limit", "80", "--", text])
            guard !Task.isCancelled else { return }
            hits = (result?["hits"] as? [[String: Any]] ?? []).enumerated().compactMap(SearchHit.init)
            searching = false
        }
    }

    /// 跑一件要等的事，期间在窗口底部显示进度。
    func perform(_ title: String, _ arguments: [String], stoppable: Bool = true, then: @escaping ([String: Any]) -> Void) {
        guard job == nil else { return }
        done = nil
        job = Job(title: title, stoppable: stoppable)
        jobTask = Task {
            do {
                let result = try await Backend.run(arguments) { message, percent in
                    self.job?.message = message
                    self.job?.percent = percent
                }
                job = nil
                then(result)
            } catch {
                job = nil
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }

    func cancelJob() { jobTask?.cancel() }

    // MARK: 待办和发到群里

    /// 先在界面上勾好，写不进纪要时再改回来。
    func mark(_ item: TodoItem, _ done: Bool) {
        func show(_ done: Bool) {
            todos.set(item.id, done: done)
            if let i = detail?.meeting?.todos.firstIndex(where: { $0.id == item.id }) { detail?.meeting?.todos[i].done = done }
        }
        show(done)
        Task {
            do { _ = try await Backend.run(["todo-done", item.folder, item.key] + (done ? [] : ["--undo"])) } catch {
                show(!done)
                failure = error.localizedDescription
            }
        }
    }

    /// 词库、改错词的对照表在别处改过，让设置窗口重新读，免得它拿旧的盖掉新的。
    @ObservationIgnored var wordsChanged: () -> Void = {}

    func say(_ text: String) {
        done = text
        Task {
            try? await Task.sleep(for: .seconds(5))
            if done == text { done = nil }
        }
    }

    func saveTerms(_ model: TermsModel) {
        guard let count = model.save() else { failure = L("没能保存，请检查 config.json"); return }
        wordsChanged()
        let dest = model.target.isEmpty ? L("通用词") : L("「{0}」", model.target)
        say(count == 1 ? L("已加 1 个词到{0}，下一场会议生效", dest) : L("已加 {0} 个词到{1}，下一场会议生效", count, dest))
    }

    /// 开会前看以前谈到哪了。答案和「问全部会议」放在一起，出处能点。
    func prepare(_ about: String) {
        page = .overview
        overview.prepare(about)
    }

    func refreshPush() {
        Task {
            let result = try? await Backend.run(["push-targets"])
            pushTargets = (result?["targets"] as? [[String: Any]] ?? []).filter { $0["ready"] as? Bool == true }.compactMap { $0["id"] as? String }
        }
    }

    /// 发出去就收不回来，所以每次都问。发到一半停掉会不知道发了没有，所以不给停。
    func push(_ meeting: MeetingBrief, to service: PushService) {
        let alert = NSAlert()
        alert.messageText = service.question
        alert.informativeText = service.detail(meeting.name)
        alert.addButton(withTitle: L("发送"))
        alert.addButton(withTitle: L("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        send(meeting.folder, to: service)
    }

    func send(_ folder: String, to service: PushService) {
        perform(L("正在发到{0}", service.displayName), ["push", folder, "--to", service.id], stoppable: false) { result in
            let count = (result["sent"] as? NSNumber)?.intValue ?? 1
            self.say(count > 1 ? L("已发到{0}，分成了 {1} 条", service.displayName, count) : L("已发到{0}", service.displayName))
        }
    }

    @ObservationIgnored var addReminders: ([MeetingTodo]) async throws -> Int = TodoReminders.add

    /// 把还没做的放进 Mac 的提醒事项。放过的不会重复放。
    func remind(_ items: [TodoItem]) {
        let left = items.filter { !$0.done }.map { MeetingTodo(folder: $0.folder, id: $0.key, text: $0.text, meeting: $0.name) }
        guard !left.isEmpty else { return }
        Task {
            do {
                let count = try await addReminders(left)
                say(count == 0 ? L("这些都已经放过了，没有重复放")
                    : count == 1 ? L("放进了 1 条，打开「提醒事项」就能看到")
                    : L("放进了 {0} 条，打开「提醒事项」就能看到", count))
            } catch { failure = error.localizedDescription }
        }
    }

    static func importable(_ url: URL) -> Bool {
        url.hasDirectoryPath || UTType(filenameExtension: url.pathExtension)?.conforms(to: .audiovisualContent) == true
    }

    func importFiles(_ urls: [URL]) {
        if urls.count == 1, !urls[0].hasDirectoryPath { return importFile(urls[0]) }
        guard !urls.isEmpty else { return }
        perform(urls.count == 1 ? L("正在整理 1 项录音") : L("正在整理 {0} 项录音", urls.count), ["import", "--"] + urls.map(\.path)) { result in
            self.imported(result["results"] as? [[String: Any]] ?? [])
        }
    }

    /// 一批里有没成功的，说清是哪几个、为什么。
    func imported(_ results: [[String: Any]]) {
        func text(_ item: [String: Any], _ key: String) -> String { item[key] as? String ?? "" }
        let bad = results.filter { !text($0, "error").isEmpty }, good = results.filter { text($0, "error").isEmpty }
        if results.isEmpty { failure = L("里面没有能导入的录音或视频") }
        else if !bad.isEmpty {
            let lines = bad.prefix(6).map { L("{0}：{1}", (text($0, "file") as NSString).lastPathComponent, text($0, "error")) }.joined(separator: "\n")
            let extra = bad.count > 6 ? "\n" + (bad.count - 6 == 1 ? L("还有 1 个") : L("还有 {0} 个", bad.count - 6)) : ""
            failure = L("{0} 个整理好了，{1} 个没成功：\n{2}", good.count, bad.count, lines + extra)
        } else { say(good.count == 1 ? L("1 个都整理好了") : L("{0} 个都整理好了", good.count)) }
        reload(select: good.count == 1 ? text(good[0], "folder") : nil)
    }

    func importFile(_ url: URL) {
        perform(L("正在整理「{0}」", url.lastPathComponent), ["import", "--", url.path]) { result in
            if let note = result["note"] as? String, !note.isEmpty { self.failure = note }
            self.reload(select: result["folder"] as? String)
        }
    }

    func chooseImport() {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.audio, .movie]
        open.allowsMultipleSelection = true
        open.canChooseDirectories = true
        open.message = L("选录音或视频，也可以选整个文件夹。每个文件整理成一场会议，原文件不会改动。")
        open.prompt = L("导入")
        if open.runModal() == .OK { importFiles(open.urls) }
    }

    func moveToTrash(_ meeting: MeetingBrief) {
        let alert = NSAlert()
        alert.messageText = L("把「{0}」移到废纸篓？", meeting.name)
        alert.informativeText = L("这场会议的录音、全文和纪要会一起移走。清空废纸篓之前都能找回来。")
        alert.addButton(withTitle: L("移到废纸篓"))
        alert.addButton(withTitle: L("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        NSWorkspace.shared.recycle([URL(fileURLWithPath: meeting.folder)]) { _, error in
            DispatchQueue.main.async {
                if error != nil { self.failure = L("没能移到废纸篓，请在访达里处理") }
                if self.page == .meeting(meeting.folder) { self.page = .start }
                self.reload()
            }
        }
    }

    /// 只移走录音，文字都留着。
    func dropAudio(_ meeting: MeetingBrief) {
        let alert = NSAlert()
        alert.messageText = L("只把「{0}」的录音移到废纸篓？", meeting.name)
        alert.informativeText = L("全文、译文和纪要都留着，但以后不能回听，也不能重新识别。清空废纸篓之前能找回来。")
        alert.addButton(withTitle: L("移走录音"))
        alert.addButton(withTitle: L("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        removeAudio(meeting.folder)
    }

    func removeAudio(_ folder: String) {
        detail?.player.stop()
        perform(L("正在移走录音"), ["drop-audio", "--", folder], stoppable: false) { result in
            self.say(L("录音（{0}）已移到废纸篓，清空后才腾出空间", fileSize(result["bytes"])))
            self.reload(select: folder)
        }
    }

    /// 在设置里清理过录音，列表和打开着的那场都重新读。
    func audioDropped() {
        guard case .meeting(let folder) = page else { return reload() }
        detail?.player.stop()
        reload(select: folder)
    }

    func splitChapters(_ folder: String) {
        perform(L("正在分话题"), ["chapters", "--", folder]) { result in
            let found = (result["chapters"] as? [[String: Any]] ?? []).enumerated().map(Chapter.init)
            if self.detail?.folder == folder { self.detail?.meeting?.chapters = found }
            self.say(found.count == 1 ? L("分成了 1 个话题") : L("分成了 {0} 个话题", found.count))
        }
    }

    func saveClip(_ meeting: MeetingBrief, from start: Double, to end: Double) {
        let save = NSSavePanel()
        save.allowedContentTypes = [.mpeg4Audio]
        save.nameFieldStringValue = AudioClip.name(meeting.name, start: start)
        guard save.runModal() == .OK, let url = save.url else { return }
        Task { await clip(meeting.audio, from: start, to: end, into: url) }
    }

    func clip(_ audio: String, from start: Double, to end: Double, into url: URL) async {
        do {
            let seconds = try await AudioClip.export(from: URL(fileURLWithPath: audio), start: start, end: end, to: url)
            let n = Int(seconds.rounded())
            say(n == 1 ? L("截出了 1 秒，存在「{0}」", url.lastPathComponent) : L("截出了 {0} 秒，存在「{1}」", n, url.lastPathComponent))
        } catch { failure = error.localizedDescription }
    }

    /// 按「今天、昨天、最近 7 天、年月」分组。
    static func groups(_ meetings: [MeetingBrief], now: Date = Date()) -> [(title: String, items: [MeetingBrief])] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        var out: [(String, [MeetingBrief])] = []
        for item in meetings {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: item.started), to: today).day ?? 0
            let part = calendar.dateComponents([.year, .month], from: item.started)
            let title = item.started == .distantPast ? L("日期不明") : days <= 0 ? L("今天") : days == 1 ? L("昨天") : days < 7 ? L("最近 7 天")
                : DisplayText.monthYear(item.started, part: part)
            if out.last?.0 == title { out[out.count - 1].1.append(item) } else { out.append((title, [item])) }
        }
        return out
    }
}

// MARK: - 单场会议

@MainActor @Observable
final class DetailModel {
    enum Tab: String, CaseIterable {
        case summary = "纪要", transcript = "全文", ask = "提问"
        var title: String {
            switch self {
            case .summary: L("纪要")
            case .transcript: L("全文")
            case .ask: L("提问")
            }
        }
    }
    struct Answer: Identifiable { let id = UUID(); let question: String; var text: String?; var failed = false }

    let folder: String
    let player = Player()
    var meeting: Meeting?
    var error: String?
    var tab = Tab.summary
    var find = ""
    var doubtfulOnly = false
    var sourceShown = true
    var target: Int?                              // 要滚动到的段落
    var pending: (start: Double?, find: String)?  // 从搜索结果进来，读完再跳
    var answers: [Answer] = []
    var question = ""
    var renaming = false
    var newName = ""
    var newSpeakers: [String: String] = [:]
    var correcting = false
    var wrong = ""
    var right = ""
    var remember = true
    var draft: DraftModel?
    var terms: TermsModel?
    var guessing = false
    var guesses: [String: (at: Double, text: String)] = [:]   // 猜名字的依据，按发言人原来的称呼记
    var guessNote: String?

    init(folder: String) { self.folder = folder }

    func load() {
        Task {
            do {
                let result = try await Backend.run(["show", folder])
                guard let meeting = (result["meeting"] as? [String: Any]).flatMap(Meeting.init) else { throw BackendError(message: L("读不出这场会议")) }
                self.meeting = meeting
                error = nil
                if meeting.summary.isEmpty, !FreeRoute.on(Config.load()) { tab = .transcript }
                if meeting.brief.hasAudio { player.open(meeting.brief.audio) }
                if let pending { reveal(pending.start, find: pending.find); self.pending = nil }
            } catch { self.error = error.localizedDescription }
        }
    }

    func startDraft(_ kind: DraftModel.Kind) {
        let model = DraftModel(folder: folder, kind: kind)
        draft = model
        model.write()
    }

    /// 猜到的名字先填进输入框，用户看过依据、点了保存才算数。已经填过的不动。
    func guessNames() {
        guard !guessing else { return }
        guessing = true
        guessNote = nil
        Task {
            do {
                let names = try await Backend.run(["guess-names", folder])["names"] as? [[String: Any]] ?? []
                var found = 0
                for item in names {
                    guard let speaker = item["speaker"] as? String, let name = item["name"] as? String, newSpeakers[speaker]?.isEmpty ?? true else { continue }
                    newSpeakers[speaker] = name
                    guesses[speaker] = ((item["start"] as? NSNumber)?.doubleValue ?? 0, item["text"] as? String ?? "")
                    found += 1
                }
                guessNote = found == 0 ? L("没听出谁报过名字，请自己填")
                    : found == 1 ? L("填好了 1 个，看过依据没问题再保存")
                    : L("填好了 {0} 个，看过依据没问题再保存", found)
            } catch { guessNote = error.localizedDescription }
            guessing = false
        }
    }

    var paragraphs: [Paragraph] {
        guard let all = meeting?.paragraphs else { return [] }
        let words = find.lowercased().split(separator: " ")
        return all.filter { p in
            (!doubtfulOnly || !p.warnings.isEmpty || p.unclear)
                && words.allSatisfy { (p.text + "\n" + p.translation + "\n" + p.speaker).lowercased().contains($0) }
        }
    }
    var doubtful: Int { meeting?.paragraphs.filter { !$0.warnings.isEmpty || $0.unclear }.count ?? 0 }

    /// 正在播放的那一段。
    var playing: Int? {
        guard player.time > 0 || player.playing, let all = meeting?.paragraphs else { return nil }
        return all.last { $0.start <= player.time + 0.05 }?.id
    }

    func reveal(_ start: Double?, find: String = "") {
        guard let start, let meeting else { return }
        tab = .transcript
        self.find = ""
        doubtfulOnly = false
        target = (meeting.paragraphs.last { $0.start <= start + 0.5 } ?? meeting.paragraphs.first)?.id
        player.seek(start)
    }

    /// 有录音就从那里放，没有就翻到那一段文字。
    func go(_ seconds: Double) {
        if meeting?.brief.hasAudio == true, !player.failed { player.jump(seconds) } else { reveal(seconds) }
    }

    func ask() {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, answers.last.map({ $0.text != nil }) ?? true else { return }
        question = ""
        let item = Answer(question: text)
        answers.append(item)
        Task {
            var text: String, failed = false
            do { text = try await Backend.run(["ask", "--", folder, item.question])["answer"] as? String ?? "" }
            catch { text = error.localizedDescription; failed = true }
            if let i = answers.firstIndex(where: { $0.id == item.id }) { answers[i].text = text; answers[i].failed = failed }
        }
    }
}
