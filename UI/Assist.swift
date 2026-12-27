// 会中帮手和跨会议提问。前者只读本场实时字幕，后者查全部会议记录，都用翻译服务来回答。

import AppKit
import Observation
import SwiftUI

// MARK: - 会中帮手

@MainActor @Observable
final class AssistModel {
    enum Mode: String {
        case recap, reply, say
        var title: String {
            switch self {
            case .recap: L("刚才说了什么")
            case .reply: L("可以这样接话")
            case .say: L("念这一句")
            }
        }
    }

    /// 正在录的那一场。为空时不显示帮手。
    var directory: String?
    var mode = Mode.recap
    var text = ""
    var answer = ""
    var failed = false
    var busy = false
    private var task: Task<Void, Never>?

    var shown: Bool { busy || !answer.isEmpty }

    func run(_ mode: Mode) {
        guard let directory, !busy else { return }
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if mode == .say, words.isEmpty { return }
        self.mode = mode
        answer = ""
        failed = false
        busy = true
        task = Task {
            var result = "", bad = false
            do {
                let arguments = ["assist", "--mode", mode.rawValue] + (mode == .say ? ["--text=" + words] : []) + ["--", directory]
                result = try await Backend.run(arguments)["answer"] as? String ?? ""
            } catch { result = error.localizedDescription; bad = true }
            guard !Task.isCancelled else { return }
            answer = result
            failed = bad
            busy = false
            if mode == .say, !bad { text = "" }
        }
    }

    func close() {
        task?.cancel()
        busy = false
        answer = ""
    }

    func end() { close(); directory = nil; text = "" }
}

/// 回看本场字幕时，窗口下方的一条。
struct AssistBar: View {
    @Bindable var model: AssistModel

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            if model.shown { result }
            HStack(spacing: 8) {
                Button(L("刚才说了什么")) { model.run(.recap) }.help(L("用几句话说明最近五分钟讲到哪了"))
                Button(L("帮我接话")) { model.run(.reply) }.help(L("给出三种可以直接念的回答"))
                TextField(L("想说的话"), text: $model.text, prompt: Text(L("想说的话，翻成对方的语言"))).labelsHidden()
                    .textFieldStyle(.roundedBorder).onSubmit { model.run(.say) }
                Button(L("翻译")) { model.run(.say) }.disabled(model.text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .disabled(model.busy).padding(12)
        }
    }

    private var result: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(model.mode.title).font(.headline)
                if model.busy { ProgressView().controlSize(.small) }
                Spacer()
                if !model.answer.isEmpty, !model.failed {
                    Button(L("复制")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(model.answer, forType: .string)
                    }
                }
                Button(action: model.close) { Image(systemName: "xmark") }.accessibilityLabel(L("关闭")).help(L("关闭"))
            }
            .buttonStyle(.borderless)
            if model.failed {
                Label(model.answer, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.caution)
            } else if !model.answer.isEmpty {
                HugHeight(limit: 220) { ScrollView { answer } }
            }
        }
        .padding(.horizontal, 16).padding(.top, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var answer: some View {
        Text(model.answer).font(.title3).lineSpacing(4).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 问全部会议

struct MeetingSource: Identifiable {
    let id: Int
    let folder, name, time: String
    let started: Date
    let start: Double

    init?(_ index: Int, _ j: [String: Any]) {
        guard let folder = j["folder"] as? String else { return nil }
        id = index + 1
        self.folder = folder
        name = j["name"] as? String ?? ""
        time = j["time"] as? String ?? ""
        started = MeetingBrief.date(j["started"] as? String ?? "")
        start = (j["start"] as? NSNumber)?.doubleValue ?? 0
    }
}

@MainActor @Observable
final class OverviewModel {
    struct Item: Identifiable {
        let id = UUID()
        let title: String
        var text: String?
        var note = ""
        var failed = false
        var sources: [MeetingSource] = []
    }

    var items: [Item] = []
    var question = ""
    var days = 0
    var busy: Bool { items.last.map { $0.text == nil } ?? false }

    func ask() {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        question = ""
        run(text, ["ask-all", "--days", String(days), "--", text], "answer")
    }

    func digest(_ days: Int) {
        guard !busy else { return }
        run(L("最近 {0} 天汇总", days), ["digest", "--days", String(days)], "summary")
    }

    func prepare(_ about: String) {
        let about = about.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !about.isEmpty, !busy else { return }
        run(L("会前提醒：{0}", about), ["prepare", "--", about], "summary")
    }

    private func run(_ title: String, _ arguments: [String], _ key: String) {
        let item = Item(title: title)
        items.append(item)
        Task {
            var done = item
            do {
                let result = try await Backend.run(arguments)
                done.text = result[key] as? String ?? ""
                done.sources = (result["sources"] as? [[String: Any]] ?? []).enumerated().compactMap(MeetingSource.init)
                let count = (result["meetings"] as? NSNumber)?.intValue ?? 0, skipped = (result["skipped"] as? NSNumber)?.intValue ?? 0
                let base = count == 1 ? L("看了 1 场会议") : L("看了 {0} 场会议", count)
                if skipped > 0 {
                    let more = skipped == 1 ? L("较早的 1 场放不下，没有算进来") : L("较早的 {0} 场放不下，没有算进来", skipped)
                    done.note = L("{0}，{1}", base, more)
                } else {
                    done.note = base
                }
            } catch {
                done.text = error.localizedDescription
                done.failed = true
            }
            if let i = items.firstIndex(where: { $0.id == item.id }) { items[i] = done }
        }
    }
}

struct OverviewPage: View {
    @Bindable var model: OverviewModel
    let library: LibraryModel

    var body: some View {
        VStack(spacing: 0) {
            if model.items.isEmpty {
                ContentUnavailableView {
                    Label(L("问全部会议"), systemImage: "text.magnifyingglass")
                } description: {
                    Text(L("在所有会议里找答案，并标出是哪一场、什么时候说的。关掉应用后，问答不会保留。"))
                } actions: {
                    HStack {
                        Button(L("汇总最近 7 天")) { model.digest(7) }
                        Button(L("汇总最近 30 天")) { model.digest(30) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 28) {
                            ForEach(model.items) { item in OverviewItem(item: item, open: open).id(item.id) }
                        }
                        .frame(maxWidth: 720, alignment: .leading).padding(24).frame(maxWidth: .infinity)
                    }
                    .onChange(of: model.items.count) { if let last = model.items.last { withAnimation { proxy.scrollTo(last.id, anchor: .top) } } }
                }
            }
            Divider()
            HStack(spacing: 10) {
                TextField(L("输入问题"), text: $model.question, prompt: Text(L("例如 上次谈到的交期是哪天？"))).labelsHidden()
                    .textFieldStyle(.roundedBorder).onSubmit(model.ask)
                Picker(L("范围"), selection: $model.days) {
                    Text(L("全部会议")).tag(0)
                    Text(L("最近 7 天")).tag(7)
                    Text(L("最近 30 天")).tag(30)
                }
                .labelsHidden().fixedSize()
                Button(L("提问"), action: model.ask).disabled(model.busy || model.question.trimmingCharacters(in: .whitespaces).isEmpty)
                if !model.items.isEmpty {
                    Menu(L("汇总")) {
                        Button(L("最近 7 天")) { model.digest(7) }
                        Button(L("最近 30 天")) { model.digest(30) }
                    }
                    .fixedSize().disabled(model.busy)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 12)
        }
    }

    private func open(_ source: MeetingSource) { library.open(source.folder, at: source.start) }
}

private struct OverviewItem: View {
    let item: OverviewModel.Item
    let open: (MeetingSource) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(item.title).font(.title3.weight(.semibold)).textSelection(.enabled)
            if let text = item.text {
                if item.failed {
                    Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.caution)
                } else {
                    NotesText(text: text, sources: item.sources.count)
                    if !item.sources.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(item.sources) { source in
                                Button { open(source) } label: {
                                    HStack(spacing: 8) {
                                        Text("[\(source.id)]").foregroundStyle(Theme.accent).frame(minWidth: 26, alignment: .trailing)
                                        Text(source.name).lineLimit(1)
                                        Text(day(source.started) + source.time).foregroundStyle(.secondary).monospacedDigit()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).help(L("打开这场会议，跳到这个时间"))
                            }
                        }
                        .font(.callout)
                    }
                    Text(item.note).font(.callout).foregroundStyle(.secondary)
                }
            } else { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(L("正在看会议记录…")).foregroundStyle(.secondary) } }
        }
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "hearlate", url.host() == "source", let source = item.sources.first(where: { String($0.id) == url.lastPathComponent }) else { return .systemAction }
            open(source)
            return .handled
        })
    }

    private func day(_ date: Date) -> String {
        date == .distantPast ? "" : date.formatted(.dateTime.locale(UILanguage.current.locale).month().day()) + " "
    }
}
