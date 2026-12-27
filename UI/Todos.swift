// 待办：各场纪要里要做的事汇总在一页，勾掉会写回那场的纪要。还有能把纪要发到哪些群。

import AppKit
import Observation
import SwiftUI

struct TodoItem: Identifiable {
    let key, text, folder, name: String
    let started: Date
    let time: Double?      // 在录音里的秒数
    var done: Bool
    var id: String { folder + "#" + key }

    init?(_ j: [String: Any], folder: String? = nil) {
        guard let key = j["id"] as? String, let folder = folder ?? j["folder"] as? String else { return nil }
        self.key = key
        self.folder = folder
        text = j["text"] as? String ?? ""
        name = j["name"] as? String ?? ""
        started = MeetingBrief.date(j["started"] as? String ?? "")
        time = (j["time"] as? NSNumber)?.doubleValue
        done = j["done"] as? Bool ?? false
    }
}

@MainActor @Observable
final class TodoModel {
    struct Group: Identifiable {
        var items: [TodoItem]
        var id: String { items[0].folder }
    }

    var items: [TodoItem] = []
    var loaded = false
    var error: String?
    var days = 0
    var doneShown = false
    private var ticked: Set<String> = []   // 这次刚勾掉的先留在原处，点错了还能改回来
    private var task: Task<Void, Never>?

    var left: Int { items.filter { !$0.done }.count }

    func load() {
        task?.cancel()
        task = Task {
            do {
                let result = try await Backend.run(["todos", "--all"])
                guard !Task.isCancelled else { return }
                items = (result["todos"] as? [[String: Any]] ?? []).compactMap { TodoItem($0) }
                error = nil
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
            loaded = true
        }
    }

    /// 换到这一页时重新读一遍，上次勾掉的不再占地方。
    func open() {
        ticked = []
        load()
    }

    func set(_ id: String, done: Bool) {
        if done { ticked.insert(id) } else { ticked.remove(id) }
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].done = done }
    }

    func groups(now: Date = Date()) -> [Group] {
        let since = Calendar.current.date(byAdding: .day, value: -days, to: now) ?? .distantPast
        var out: [Group] = []
        for item in items where (doneShown || !item.done || ticked.contains(item.id)) && (days == 0 || item.started >= since) {
            if out.last?.id == item.folder { out[out.count - 1].items.append(item) } else { out.append(Group(items: [item])) }
        }
        return out
    }
}

struct TodosPage: View {
    @Bindable var model: TodoModel
    let library: LibraryModel

    var body: some View {
        let groups = model.groups()
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text(model.left == 0 ? L("都做完了") : model.left == 1 ? L("还有 1 件没做") : L("还有 {0} 件没做", model.left)).foregroundStyle(.secondary).monospacedDigit()
                    .opacity(model.items.isEmpty ? 0 : 1)
                Spacer()
                Button(L("放进提醒事项")) { library.remind(groups.flatMap(\.items)) }.disabled(groups.allSatisfy { $0.items.allSatisfy(\.done) })
                    .help(L("把下面没做完的放进 Mac 的「提醒事项」，手机上也能看到。放过的不会重复放"))
                Toggle(L("显示做完的"), isOn: $model.doneShown).toggleStyle(.checkbox)
                Picker(L("范围"), selection: $model.days) {
                    Text(L("全部会议")).tag(0)
                    Text(L("最近 7 天")).tag(7)
                    Text(L("最近 30 天")).tag(30)
                }
                .labelsHidden().fixedSize()
            }
            .padding(.horizontal, 24).padding(.vertical, 10)
            Divider()
            if let error = model.error {
                ContentUnavailableView {
                    Label(L("读不出待办"), systemImage: "exclamationmark.triangle")
                } description: { Text(error) } actions: { Button(L("再试一次"), action: model.load) }
            } else if !model.loaded {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if groups.isEmpty {
                ContentUnavailableView(L("没有要做的事"), systemImage: "checklist", description: Text(L("纪要里写到的待办会汇总到这里。勾掉后，那场会议的纪要也会一起改。")))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 26) {
                        ForEach(groups) { group in section(group) }
                    }
                    .frame(maxWidth: 720, alignment: .leading).padding(24).frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func section(_ group: TodoModel.Group) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { library.page = .meeting(group.id) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(group.items[0].name).font(.headline).lineLimit(1)
                    Text(day(group.items[0].started)).font(.callout).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(L("打开这场会议")).accessibilityAddTraits(.isHeader)
            ForEach(group.items) { item in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    TodoBox(item: item, mark: library.mark)
                    Text(Highlights.text(item.text)).strikethrough(item.done).foregroundStyle(item.done ? .secondary : .primary).textSelection(.enabled)
                    Spacer(minLength: 8)
                    if let time = item.time {
                        Button(clock(Int(time))) { library.open(item.folder, at: time) }
                            .buttonStyle(.plain).font(.callout.monospacedDigit().weight(.medium)).foregroundStyle(Theme.accent).help(L("打开这场会议，跳到这个时间"))
                    }
                }
            }
        }
    }

    private func day(_ date: Date) -> String {
        date == .distantPast ? "" : date.formatted(.dateTime.locale(UILanguage.current.locale).month().day().weekday())
    }
}

/// 能勾的方框。读屏软件会念出是哪一件事。
struct TodoBox: View {
    let item: TodoItem
    let mark: (TodoItem, Bool) -> Void
    var body: some View {
        Toggle(item.text, isOn: Binding(get: { item.done }, set: { mark(item, $0) }))
            .toggleStyle(.checkbox).labelsHidden().help(item.done ? L("改回没做完") : L("做完了"))
    }
}

// MARK: - 发到群里

/// 能发到的地方。id、钥匙串服务名和域名要与 push.py 一致。
struct PushService: Identifiable {
    let id, name, host, sample: String
    var signed = false     // 可以另填签名密钥
    var keyService: String { "hearlate-push-" + id }
    var secretService: String { keyService + "-secret" }
    func env(_ suffix: String = "") -> String { "HEARLATE_PUSH_" + id.uppercased() + suffix }

    var displayName: String {
        switch id {
        case "feishu": L("飞书")
        case "dingtalk": L("钉钉")
        case "wecom": L("企业微信")
        case "webhook": L("自定义地址")
        default: name
        }
    }

    var displayHelp: String {
        switch id {
        case "feishu": L("在群设置里添加自定义机器人，把它给的地址粘到这里。开了签名校验的，再填签名密钥。")
        case "dingtalk": L("在群设置里添加自定义机器人，把它给的地址粘到这里。安全设置选加签的，再填 SEC 开头的密钥；选关键词的，填「会议纪要」。")
        case "wecom": L("在群里添加群机器人，把它给的地址粘到这里。")
        case "slack": L("用 Incoming Webhook 的地址。")
        case "webhook": L("发到你自己的服务，内容是 JSON：会议名称、时间、时长、语言、纪要和待办。")
        default: ""
        }
    }

    static let all = [
        PushService(id: "feishu", name: "飞书", host: "open.feishu.cn", sample: "https://open.feishu.cn/open-apis/bot/v2/hook/…", signed: true),
        PushService(id: "dingtalk", name: "钉钉", host: "oapi.dingtalk.com", sample: "https://oapi.dingtalk.com/robot/send?access_token=…", signed: true),
        PushService(id: "wecom", name: "企业微信", host: "qyapi.weixin.qq.com", sample: "https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=…"),
        PushService(id: "slack", name: "Slack", host: "hooks.slack.com", sample: "https://hooks.slack.com/services/…"),
        PushService(id: "webhook", name: "自定义地址", host: "", sample: "https://…"),
    ]

    /// 地址不对时返回原因。
    func problem(_ text: String) -> String? {
        guard let url = URL(string: text), let host = url.host(), !host.isEmpty, url.user() == nil else { return L("这不是一个完整的地址，请重新复制") }
        if ["localhost", "127.0.0.1", "::1"].contains(host) { return nil }
        if url.scheme != "https" { return L("地址要以 https:// 开头") }
        let hosts = id == "feishu" ? [self.host, "open.larksuite.com"] : [self.host]
        return id == "webhook" || hosts.contains(host) ? nil : L("这不是{0}的机器人地址", displayName)
    }

    /// 发之前要让人看清发给谁、发什么。
    var question: String { id == "webhook" ? L("把纪要发到你填的地址？") : L("把纪要发到{0}群？", displayName) }
    func detail(_ meeting: String) -> String {
        id == "webhook"
            ? L("会发出「{0}」的名称、时间、纪要和待办，全文和录音不会发。发出去后，在这里撤不回来。", meeting)
            : L("会发出「{0}」的名称、时间、纪要和待办，群里的人都能看到。全文和录音不会发。发出去后，在这里撤不回来。", meeting)
    }
}
