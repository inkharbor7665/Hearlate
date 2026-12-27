// 会上随手记的话和标的重点。开会时记，会后并进纪要，详情页里也单独列出来。

import AppKit
import Observation
import SwiftUI

@MainActor @Observable
final class JotModel {
    struct Jot: Identifiable, Equatable { let id: Int; let at: Double; let text: String }

    /// 正在录的那一场。为空时不能记。
    private(set) var directory: String?
    private(set) var list: [Jot] = []
    var failed = false
    /// 记的多半是刚听到的话，所以时间从动笔那一刻算，不等写完。
    var text = "" { didSet { if text.isEmpty { typing = nil } else if oldValue.isEmpty { typing = now() } } }
    private var typing: Double?
    private var started = Date()
    /// 说一声记没记上。
    @ObservationIgnored var onAdd: (Jot, Bool) -> Void = { _, _ in }

    func begin(_ directory: String, at date: Date = Date()) {
        self.directory = directory
        started = date
        list = []
        text = ""
        failed = false
    }

    /// 写到一半就结束会议的，也记下来。
    func end() {
        write()
        directory = nil
    }

    func star() { add("", at: now()) }

    func write() {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        if add(words, at: typing ?? now()) { text = "" }
    }

    private func now() -> Double { max(0, Date().timeIntervalSince(started)) }

    @discardableResult private func add(_ words: String, at: Double) -> Bool {
        guard let directory else { return false }
        let jot = Jot(id: list.count, at: at, text: words), saved = MeetingNotes.add(to: directory, at: at, text: words)
        failed = !saved
        if saved { list.append(jot) }
        onAdd(jot, saved)
        return saved
    }

    /// 每条归到那一刻之前最后开口的那一句，和 notes.py 的算法一致。
    func beside(_ starts: [(index: Int, start: Double)]) -> [Int: [Jot]] {
        guard let first = starts.first else { return [:] }
        return Dictionary(grouping: list) { jot in (starts.last { $0.start <= jot.at } ?? first).index }
    }
}

/// 回看本场字幕时，窗口下方记一句的地方。
struct JotBar: View {
    @Bindable var model: JotModel
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            HStack(spacing: 8) {
                Button(action: model.star) { Label(L("标重点"), systemImage: "star") }.help(L("标出刚才那句话，纪要里会写得更细"))
                TextField(L("记一句"), text: $model.text, prompt: Text(L("随手记一句，会后写进纪要"))).labelsHidden()
                    .textFieldStyle(.roundedBorder).onSubmit(model.write)
                Button(L("记下"), action: model.write).disabled(model.text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 12).padding(.top, 6)
            if model.failed {
                Label(L("没记上，请检查磁盘空间"), systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Theme.caution).padding(.horizontal, 12)
            }
        }
        .padding(.bottom, 10)
    }
}

/// 字幕下面显示记在这一句上的内容。
struct JotLines: View {
    let jots: [JotModel.Jot]
    var body: some View {
        ForEach(jots) { jot in
            Label(jot.text.isEmpty ? L("标了重点") : jot.text, systemImage: jot.text.isEmpty ? "star.fill" : "pencil")
                .font(.callout).foregroundStyle(Theme.accent)
        }
    }
}

// MARK: - 会后

struct MeetingNote: Identifiable {
    let id: Int
    let start: Double
    let time, text, quote: String
    init(_ id: Int, _ j: [String: Any]) {
        self.id = id
        start = (j["start"] as? NSNumber)?.doubleValue ?? 0
        time = j["time"] as? String ?? ""
        text = j["text"] as? String ?? ""
        quote = j["quote"] as? String ?? ""
    }
}

struct TalkShare: Identifiable {
    let speaker: String
    let seconds, share: Double
    var id: String { speaker }
    init?(_ j: [String: Any]) {
        guard let speaker = j["speaker"] as? String, let share = (j["share"] as? NSNumber)?.doubleValue else { return nil }
        self.speaker = speaker
        self.share = share
        seconds = (j["seconds"] as? NSNumber)?.doubleValue ?? 0
    }
}

struct Chapter: Identifiable {
    let id: Int
    let start: Double
    let title: String
    init(_ id: Int, _ j: [String: Any]) {
        self.id = id
        start = (j["start"] as? NSNumber)?.doubleValue ?? 0
        title = j["title"] as? String ?? ""
    }
}

struct ChaptersSection: View {
    let chapters: [Chapter]
    let play: (Double) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("话题")).font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(chapters) { chapter in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Button(clock(Int(chapter.start))) { play(chapter.start) }.buttonStyle(.plain)
                        .font(.callout.monospacedDigit().weight(.medium)).foregroundStyle(Theme.accent).help(L("跳到这里"))
                    Text(chapter.title)
                }
            }
        }
        .lineSpacing(4).textSelection(.enabled)
    }
}

struct NotesSection: View {
    let notes: [MeetingNote]
    let play: (Double) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("我的笔记")).font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(notes) { note in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Button(note.time) { play(note.start) }.buttonStyle(.plain)
                        .font(.callout.monospacedDigit().weight(.medium)).foregroundStyle(Theme.accent).help(L("从这里播放"))
                    if note.text.isEmpty {
                        Label { Text(note.quote.isEmpty ? L("标了重点") : L("「{0}」", note.quote)) } icon: { Image(systemName: "star.fill").foregroundStyle(Theme.accent) }
                    } else { Text(note.text) }
                }
            }
        }
        .lineSpacing(4).textSelection(.enabled)
    }
}

struct TalkSection: View {
    let talk: [TalkShare]
    let names: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("各人说了多久")).font(.headline).accessibilityAddTraits(.isHeader)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                ForEach(talk) { item in
                    GridRow {
                        Text(DisplayText.speaker(item.speaker)).lineLimit(1)
                        ProgressView(value: min(1, max(0, item.share))).tint(Theme.speaker(item.speaker, among: names)).frame(maxWidth: 260).accessibilityHidden(true)
                        Text("\(Int((item.share * 100).rounded()))%").monospacedDigit().gridColumnAlignment(.trailing)
                        Text(spokenDuration(item.seconds)).foregroundStyle(.secondary).monospacedDigit().gridColumnAlignment(.trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .font(.callout)
        }
    }
}

// MARK: - 挑专有名词

@MainActor @Observable
final class TermsModel: Identifiable {
    struct Term: Identifiable {
        let id, sentence: String
        let count: Int
        let start: Double
        var on = true
    }

    let folder: String
    var terms: [Term] = []
    var busy = true
    var error: String?
    var target = ""              // 加到哪个词库，空着是通用词
    let glossaries: [String]

    init(folder: String, meeting: String) {
        self.folder = folder
        glossaries = Glossary(Config.load()).profiles.keys.sorted()
        target = glossaries.first { meeting.localizedCaseInsensitiveContains($0) } ?? ""
    }

    func load() {
        busy = true
        error = nil
        Task {
            do { take(try await Backend.run(["suggest-terms", folder])["terms"] as? [[String: Any]] ?? []) } catch { self.error = error.localizedDescription }
            busy = false
        }
    }

    func take(_ found: [[String: Any]]) {
        terms = found.compactMap { j in
            (j["term"] as? String).map { Term(id: $0, sentence: j["text"] as? String ?? "", count: (j["count"] as? NSNumber)?.intValue ?? 1, start: (j["start"] as? NSNumber)?.doubleValue ?? 0) }
        }
    }

    var chosen: [String] { terms.filter(\.on).map(\.id) }

    /// 接在原有的词后面，返回加了几个，没存上时返回空。
    func save() -> Int? {
        let config = Config.load()
        func joined(_ old: String) -> String {
            let kept = old.trimmingCharacters(in: CharacterSet(charactersIn: ",，;； \n"))
            return ([kept].filter { !$0.isEmpty } + chosen).joined(separator: ", ")
        }
        var profiles = Glossary(config).profiles
        let saved: Bool
        if target.isEmpty { saved = Config.set("vocabulary", joined(config.string("vocabulary"))) } else {
            profiles[target] = joined(profiles[target] ?? "")
            saved = Config.set("customer_glossaries", profiles)
        }
        return saved ? chosen.count : nil
    }
}

struct TermsSheet: View {
    @Bindable var model: TermsModel
    let play: (Double) -> Void
    let save: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if model.busy {
                    VStack(spacing: 10) { ProgressView(); Text(L("正在从全文里挑…")).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = model.error {
                    ContentUnavailableView {
                        Label(L("没有挑出来"), systemImage: "exclamationmark.triangle")
                    } description: { Text(error) } actions: { Button(L("再试一次"), action: model.load) }
                } else if model.terms.isEmpty {
                    ContentUnavailableView(L("没有新的词"), systemImage: "character.book.closed", description: Text(L("会上说到的专有名词，词库里都有了。")))
                } else { list }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 10) {
                if !model.terms.isEmpty {
                    Picker(L("加到"), selection: $model.target) {
                        Text(L("通用词")).tag("")
                        ForEach(model.glossaries, id: \.self) { Text($0).tag($0) }
                    }
                    .fixedSize()
                }
                Spacer()
                Button(model.terms.isEmpty ? L("关闭") : L("取消"), action: close).keyboardShortcut(.cancelAction)
                if !model.terms.isEmpty {
                    Button(model.chosen.count == 1 ? L("加进词库（1 个）") : L("加进词库（{0} 个）", model.chosen.count), action: save).keyboardShortcut(.defaultAction).disabled(model.chosen.isEmpty)
                }
            }
            .padding(16)
        }
        .frame(width: 540, height: 480)
    }

    private var list: some View {
        Form {
            Section {
                ForEach($model.terms) { $term in
                    HStack(alignment: .firstTextBaseline) {
                        Toggle(isOn: $term.on) {
                            Text(term.id)
                            Text(L("「{0}」", term.sentence)).lineLimit(2)
                        }
                        .toggleStyle(.checkbox)
                        Spacer()
                        Text(term.count == 1 ? L("1 次") : L("{0} 次", term.count)).foregroundStyle(.secondary).monospacedDigit()
                        Button(clock(Int(term.start))) { play(term.start) }.buttonStyle(.plain)
                            .font(.callout.monospacedDigit().weight(.medium)).foregroundStyle(Theme.accent).help(L("听听是不是这个词"))
                    }
                }
            } header: { Text(L("会上说到的专有名词")) } footer: {
                Text(L("认错的词先别加，可以用「改错词」改好再来。")).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
    }
}
