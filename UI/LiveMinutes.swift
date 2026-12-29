// 进行中会议的实时滚动纪要：实时摘要、议题进展、结论与待办事项。

import AppKit
import Observation
import SwiftUI

struct LiveTopic: Identifiable, Equatable {
    let id: Int
    let title: String
    let time: String
    let start: Double
    let status: String
    let points: [String]
    var ongoing: Bool { status != "done" }
}

struct LiveDecision: Identifiable, Equatable {
    let id: Int
    let text: String
    let time: String
    let start: Double
}

struct LiveTodo: Identifiable, Equatable {
    let id: Int
    let text: String
    let owner: String
    let due: String
    let time: String
    let start: Double
}

@MainActor @Observable
final class LiveMinutesModel {
    var directory: String?
    var autoUpdate: Bool {
        didSet { Config.set("live_minutes", autoUpdate) }
    }
    var summary = ""
    var topics: [LiveTopic] = []
    var decisions: [LiveDecision] = []
    var todos: [LiveTodo] = []
    var checkedTodos: Set<String> = []
    var busy = false
    var error: String?
    var updatedAt: Date?
    var processedCount = 0
    var totalLines = 0

    private var task: Task<Void, Never>?
    private var lastAttempt = Date.distantPast

    @ObservationIgnored var fetcher: (String, Bool) async throws -> [String: Any] = { dir, force in
        var args = ["live-minutes"]
        if force { args.append("--force") }
        args += ["--", dir]
        return try await Backend.run(args)
    }

    init() {
        autoUpdate = Config.load().raw["live_minutes"] as? Bool ?? true
    }

    var hasContent: Bool { !summary.isEmpty || !topics.isEmpty || !decisions.isEmpty || !todos.isEmpty }
    var highlightCount: Int { decisions.count + todos.count }

    func begin(_ directory: String?) {
        task?.cancel()
        task = nil
        self.directory = directory
        summary = ""
        topics = []
        decisions = []
        todos = []
        checkedTodos = []
        busy = false
        error = nil
        updatedAt = nil
        processedCount = 0
        totalLines = 0
        lastAttempt = .distantPast
    }

    func end() {
        task?.cancel()
        task = nil
        busy = false
        directory = nil
    }

    /// 新字幕提交后按节流策略触发增量更新，不打扰实时翻译。
    func noteLines(count: Int) {
        totalLines = count
        guard autoUpdate, directory != nil, !busy, count > processedCount else { return }
        let elapsed = Date().timeIntervalSince(lastAttempt)
        // 攒够 3 句才写第一份；之后攒够 4 句，或隔了一分钟又有新话，再更新。失败了也至少隔 25 秒再试
        let fresh = count - processedCount
        let shouldRun = processedCount == 0 ? count >= 3 && elapsed >= 25 : (fresh >= 4 && elapsed >= 25) || elapsed >= 60
        if shouldRun { refresh(force: false) }
    }

    func refresh(force: Bool = true) {
        guard let directory, !busy else { return }
        busy = true
        error = nil
        lastAttempt = Date()
        let dir = directory
        task = Task {
            do {
                let result = try await fetcher(dir, force)
                guard !Task.isCancelled else { return }
                apply(result)
                updatedAt = Date()
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
            busy = false
        }
    }

    func apply(_ json: [String: Any]) {
        if let text = json["summary"] as? String { summary = text }
        if let count = (json["processed_count"] as? NSNumber)?.intValue { processedCount = count }
        if let rawTopics = json["topics"] as? [[String: Any]] {
            topics = rawTopics.enumerated().compactMap { i, item in
                guard let title = item["title"] as? String, !title.isEmpty else { return nil }
                return LiveTopic(
                    id: i,
                    title: title,
                    time: item["time"] as? String ?? "",
                    start: (item["start"] as? NSNumber)?.doubleValue ?? 0,
                    status: item["status"] as? String ?? "ongoing",
                    points: item["points"] as? [String] ?? []
                )
            }
        }
        if let rawDecisions = json["decisions"] as? [[String: Any]] {
            decisions = rawDecisions.enumerated().compactMap { i, item in
                guard let text = item["text"] as? String, !text.isEmpty else { return nil }
                return LiveDecision(
                    id: i,
                    text: text,
                    time: item["time"] as? String ?? "",
                    start: (item["start"] as? NSNumber)?.doubleValue ?? 0
                )
            }
        }
        if let rawTodos = json["todos"] as? [[String: Any]] {
            todos = rawTodos.enumerated().compactMap { i, item in
                guard let text = item["text"] as? String, !text.isEmpty else { return nil }
                return LiveTodo(
                    id: i,
                    text: text,
                    owner: item["owner"] as? String ?? "",
                    due: item["due"] as? String ?? "",
                    time: item["time"] as? String ?? "",
                    start: (item["start"] as? NSNumber)?.doubleValue ?? 0
                )
            }
        }
    }

    func toggleTodo(_ text: String) {
        if checkedTodos.contains(text) { checkedTodos.remove(text) } else { checkedTodos.insert(text) }
    }

    func markdown() -> String {
        var parts: [String] = []
        if !summary.isEmpty {
            parts.append("## \(L("实时滚动纪要"))\n\(summary)")
        }
        if !topics.isEmpty {
            let body = topics.map { topic in
                let stamp = topic.time.isEmpty ? "" : "[\(topic.time)] "
                let state = topic.ongoing ? L("讨论中") : L("已讨论")
                let head = "- \(stamp)**\(topic.title)**（\(state)）"
                let sub = topic.points.map { "  - \($0)" }.joined(separator: "\n")
                return sub.isEmpty ? head : head + "\n" + sub
            }.joined(separator: "\n")
            parts.append("## \(L("实时议题"))\n\(body)")
        }
        if !decisions.isEmpty {
            let body = decisions.map { item in
                let stamp = item.time.isEmpty ? "" : " [\(item.time)]"
                return "- \(item.text)\(stamp)"
            }.joined(separator: "\n")
            parts.append("## \(L("结论"))\n\(body)")
        }
        if !todos.isEmpty {
            let body = todos.map { item in
                let mark = checkedTodos.contains(item.text) ? "x" : " "
                var extras: [String] = []
                if !item.owner.isEmpty { extras.append(item.owner) }
                if !item.due.isEmpty { extras.append(item.due) }
                let meta = extras.isEmpty ? "" : "（\(extras.joined(separator: " · "))）"
                let stamp = item.time.isEmpty ? "" : " [\(item.time)]"
                return "- [\(mark)] \(item.text)\(meta)\(stamp)"
            }.joined(separator: "\n")
            parts.append("## \(L("待办"))\n\(body)")
        }
        return parts.joined(separator: "\n\n")
    }
}

struct LiveMinutesView: View {
    let live: LiveState
    @Bindable var model: LiveMinutesModel
    var jump: (Double) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Label(L("实时纪要"), systemImage: "list.bullet.rectangle.portrait")
                .font(.headline)
            if model.busy {
                ProgressView().controlSize(.small)
                Text(L("正在更新…")).font(.caption).foregroundStyle(.secondary)
            } else if let updated = model.updatedAt {
                Text(L("更新于 {0}", updated.formatted(.dateTime.hour().minute().second())))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength: 0)
            Toggle(L("自动更新"), isOn: $model.autoUpdate).toggleStyle(.checkbox).font(.callout)
            Button {
                model.refresh(force: true)
            } label: {
                Label(L("立即更新"), systemImage: "arrow.clockwise")
            }
            .disabled(model.busy || model.directory == nil || live.lines.isEmpty)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(model.markdown(), forType: .string)
            } label: {
                Label(L("复制纪要"), systemImage: "doc.on.doc")
            }
            .disabled(!model.hasContent)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    @ViewBuilder private var content: some View {
        if !live.assisted, !model.hasContent {
            ContentUnavailableView {
                Label(L("实时纪要需要 AI 服务"), systemImage: "sparkles")
            } description: {
                Text(L("请在「设置 → 服务」里配置翻译与纪要服务，开会时即可自动滚动生成摘要、议题、结论和待办。"))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !model.hasContent {
            if model.busy {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(L("正在整理实时纪要…")).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label(L("等待实时纪要"), systemImage: "text.badge.checkmark")
                } description: {
                    if let err = model.error {
                        Text(err).foregroundStyle(Theme.caution)
                    } else {
                        Text(L("收到几句字幕后会自动生成滚动纪要、议题、结论和待办，也可以点右上角「立即更新」。"))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let err = model.error {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout).foregroundStyle(Theme.caution)
                    }
                    if !model.summary.isEmpty { summarySection }
                    if !model.topics.isEmpty { topicsSection }
                    if !model.decisions.isEmpty { decisionsSection }
                    if !model.todos.isEmpty { todosSection }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("实时滚动纪要")).font(.headline)
            Text(Highlights.text(model.summary))
                .font(.body).lineSpacing(4).textSelection(.enabled)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var topicsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("实时议题")).font(.headline)
            ForEach(model.topics) { topic in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if !topic.time.isEmpty { stampButton(topic.time, topic.start) }
                        Text(topic.title).font(.subheadline.weight(.semibold))
                        Badge(text: topic.ongoing ? L("讨论中") : L("已讨论"),
                              tint: topic.ongoing ? Theme.accent : .secondary)
                        Spacer(minLength: 0)
                    }
                    ForEach(Array(topic.points.enumerated()), id: \.offset) { _, point in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("•").foregroundStyle(.secondary)
                            Text(Highlights.text(point)).font(.callout).textSelection(.enabled)
                        }
                        .padding(.leading, 8)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var decisionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("结论")).font(.headline)
            ForEach(model.decisions) { item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(Theme.accent).font(.callout)
                    Text(Highlights.text(item.text)).font(.body).textSelection(.enabled)
                    Spacer(minLength: 4)
                    if !item.time.isEmpty { stampButton(item.time, item.start) }
                }
            }
        }
    }

    private var todosSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("待办")).font(.headline)
            ForEach(model.todos) { item in
                let done = model.checkedTodos.contains(item.text)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Button { model.toggleTodo(item.text) } label: {
                        Image(systemName: done ? "checkmark.square.fill" : "square")
                            .foregroundStyle(done ? Theme.accent : .secondary)
                    }
                    .buttonStyle(.plain)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(Highlights.text(item.text))
                            .font(.body).strikethrough(done).foregroundStyle(done ? .secondary : .primary)
                            .textSelection(.enabled)
                        if !item.owner.isEmpty || !item.due.isEmpty {
                            HStack(spacing: 6) {
                                if !item.owner.isEmpty { Badge(text: item.owner, tint: Theme.accent) }
                                if !item.due.isEmpty { Badge(text: item.due, tint: Theme.caution) }
                            }
                        }
                    }
                    Spacer(minLength: 4)
                    if !item.time.isEmpty { stampButton(item.time, item.start) }
                }
            }
        }
    }

    private func stampButton(_ label: String, _ start: Double) -> some View {
        Button(label) { jump(start) }
            .buttonStyle(.plain)
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(Theme.accent)
            .help(L("跳到这句字幕"))
    }
}
