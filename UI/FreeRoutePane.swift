// 免费路线的界面：设置里挑翻译，和会议详情里的「复制给 AI 写纪要」。

import AppKit
import SwiftUI
import Translation

// MARK: - 设置

// 仓库里的界面状态都放在 @Observable 对象里：只装 Command Line Tools 时编不了 @State。
@MainActor @Observable
private final class PaneState {
    static let shared = PaneState()
    var found: [String: String] = [:]   // 原文语言 → installed 或 supported
    var checked: String?                // found 查的是哪种译文语言
    var request: PackRequest?

    // Hy-MT3 要用户点了下载才装
    let installer = LocalInstaller(translator: true)
    var installText = ""
    var installed = false

    // 「测试」按钮的结果。tested 是测的哪一种
    var tested: FreeTranslator?
    var test = SettingsModel.Check.none

    /// 查这台 Mac 上有哪些翻译语言包。
    func refresh(_ model: SettingsModel) async {
        let target = model.config.string("target_language")
        let result = await Task.detached { AppleTranslation.languages(to: target) }.value
        guard target == model.config.string("target_language") else { return }
        found = result
        checked = target
    }
}

/// 免费路线在「服务」页里的几个 Section。放进别的 Form 时，那个 Form 要一起挂上 FreeRouteLoading。
struct FreeRouteSections: View {
    @Bindable var model: SettingsModel
    @Bindable private var state = PaneState.shared

    private var target: String { model.config.string("target_language") }
    private var chosen: FreeTranslator { .chosen(model.config) }

    @ViewBuilder var body: some View {
        Section {
            Text(L("不用任何密钥。语音识别在这台 Mac 上做，翻译从下面三种里选一种。开完会得到文字记录和译文，不自动写纪要，可以复制给你自己在用的 AI 写。"))
        } header: { Text(L("免费路线")) } footer: {
            footnote(L("这三种翻译都常有错，尤其是金额、折扣和付款条件。查得出的可疑处会提醒，查不出的错也会有，谈价格和条款请对照原文。"))
        }
        Section { speech } header: { Text(L("语音识别")) }
        Section {
            Picker(L("翻译方式"), selection: Binding(get: { chosen }, set: { model.set("free_translator", $0.rawValue) })) {
                ForEach(FreeTranslator.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            Picker(L("译成"), selection: model.text("target_language")) {
                ForEach(Services.targets, id: \.code) { Text($0.name).tag($0.code) }
            }
            switch chosen {
            case .apple: packs
            case .google: google
            case .hymt: local
            }
        } header: { Text(L("翻译")) } footer: {
            if chosen == .apple {
                footnote(L("语言包由系统保管，各应用共用。也可以在「系统设置 → 通用 → 语言与地区 → 翻译语言」里下载。"))
            }
        }
    }

    private var google: some View {
        LabeledContent {
            Button(L("测试")) { test(.google) }
        } label: {
            Text(L("会议里的每句话都会发给谷歌"))
            Text(L("用的是谷歌翻译网页的非正式接口，不用密钥，可能被限流或随时停用。"))
            result(.google)
        }
    }

    private var local: some View {
        LabeledContent {
            if state.installed {
                Button(L("测试")) { test(.hymt) }
            } else {
                Button(L("下载（约 1.4 GB）"), action: state.installer.start).disabled(state.installer.running)
            }
        } label: {
            Text(L("本机翻译模型"))
            if state.installed {
                Text(L("已装好，文字不离开这台 Mac。开会时约占 1.6 GB 内存。"))
                result(.hymt)
            } else if state.installText.isEmpty {
                Text(L("腾讯的开源翻译模型，文字不离开这台 Mac。约下载 1.4 GB，开会时约占 1.6 GB 内存，8 GB 内存的 Mac 可能会卡。"))
            } else {
                Text(state.installText)
            }
        }
    }

    @ViewBuilder private func result(_ engine: FreeTranslator) -> some View {
        if state.tested == engine {
            Group {
                switch state.test {
                case .none: EmptyView()
                case .busy(let text): HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(text) }.foregroundStyle(.secondary)
                case .good(let text): Label(text, systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                case .bad(let text):
                    Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.caution).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.callout)
        }
    }

    /// 真的翻一个词。
    private func test(_ engine: FreeTranslator) {
        state.tested = engine
        state.test = .busy(engine == .hymt ? L("正在载入模型…") : L("正在连接…"))
        Task {
            do {
                let reply = try await Backend.run(["check", "--kind", "translator", "--provider", engine.rawValue])
                state.test = .good(reply["message"] as? String ?? "")
            } catch { state.test = .bad(error.localizedDescription) }
        }
    }

    @ViewBuilder private var speech: some View {
        if model.packs.isEmpty {
            LabeledContent(L("Mac 自带识别")) { Text(L("免费路线要 macOS 26 或更新的系统")).foregroundStyle(Theme.caution) }
        } else {
            LabeledContent {
                if let note = model.packNote, !model.packFailed {
                    HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(note) }
                } else if !model.packNames("supported").isEmpty {
                    Menu(L("下载语音包")) {
                        ForEach(model.packNames("supported"), id: \.code) { item in Button(item.name) { model.installPack(item.code) } }
                    }
                    .fixedSize()
                }
            } label: {
                Text(L("Mac 自带识别"))
                let names = model.packNames("installed").map(\.name)
                if model.packFailed, let note = model.packNote { Text(note).foregroundStyle(Theme.caution) }
                else if names.isEmpty { Text(L("还没下载语音包，下载后才能开会")).foregroundStyle(Theme.caution) }
                else { Text(L("已有语音包：{0}。", names.joined(separator: L("、")))) }
            }
        }
    }

    @ViewBuilder private var packs: some View {
        if let problem = AppleTranslation.tool == nil ? AppleTranslation.problem(language: "auto", target: target) : nil {
            Text(problem).foregroundStyle(Theme.caution)
        } else if state.checked != target {
            HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(L("正在查语言包…")) }
        } else {
            ForEach(Services.languages.filter { state.found[$0.code] != nil }, id: \.code) { item in
                LabeledContent(L("{0}的翻译语言包", item.name)) {
                    if state.found[item.code] == "installed" {
                        Label(L("已下载"), systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                    } else {
                        Button(L("下载")) {
                            state.request = PackRequest(source: item.code, target: target, attempt: (state.request?.attempt ?? 0) + 1)
                        }
                    }
                }
            }
            Button(L("重新检查")) { Task { await state.refresh(model) } }
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 进这一页要做的事：查语言包、听系统的下载请求、接上 Hy-MT3 的安装进度。整页只挂一次。
struct FreeRouteLoading: ViewModifier {
    let model: SettingsModel
    @Bindable private var state = PaneState.shared

    private var target: String { model.config.string("target_language") }

    func body(content: Content) -> some View {
        content
            // 合进带路线选择器的页面后，别的路线上不查；切到免费时再查
            .task(id: "\(FreeRoute.on(model.config)) \(target)") { if FreeRoute.on(model.config) { await state.refresh(model) } }
            .modifier(PackDownload(request: $state.request) { await state.refresh(model) })
            .onAppear(perform: watchInstall)
    }

    private func watchInstall() {
        state.installed = LocalTranslation.installed && !state.installer.running
        state.installer.onChange = { [weak model] text in
            let state = PaneState.shared
            state.installText = text
            let ready = LocalTranslation.installed && !state.installer.running
            if ready, !state.installed { model?.onChange?("free_translator") }   // 「开会前检查」要跟着变
            state.installed = ready
        }
    }
}

/// 要下载哪一对语言。attempt 让同一对能再点一次。
struct PackRequest: Equatable { let source, target: String; var attempt = 0 }

/// 请系统下载语言包。系统自己弹窗问用户，同意了才下载。
private struct PackDownload: ViewModifier {
    @Binding var request: PackRequest?
    let done: () async -> Void

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.modifier(SystemPackDownload(request: $request, done: done))
        } else {
            content
        }
    }
}

@available(macOS 15.0, *)
@MainActor @Observable
private final class Downloading {
    static let shared = Downloading()
    var configuration: TranslationSession.Configuration?
}

@available(macOS 15.0, *)
private struct SystemPackDownload: ViewModifier {
    @Binding var request: PackRequest?
    let done: () async -> Void
    private var state: Downloading { .shared }

    func body(content: Content) -> some View {
        content
            .onChange(of: request) { _, value in
                guard let value else { return }
                let source = Locale.Language(identifier: value.source), target = Locale.Language(identifier: value.target)
                if state.configuration?.source == source, state.configuration?.target == target {
                    state.configuration?.invalidate()
                } else {
                    state.configuration = .init(source: source, target: target)
                }
            }
            .translationTask(state.configuration) { session in
                do { try await session.prepareTranslation() } catch { log("translation download: \(errorCode(error))") }
                await done()
            }
            // 离开这一页就清掉，下次打开不会自己再弹下载框
            .onDisappear { state.configuration = nil; request = nil }
    }
}

// MARK: - 纪要

@MainActor @Observable
private final class CopyState {
    static let shared = CopyState()
    var folder = ""           // note 说的是哪场会
    var note: String?
    var busy = false
}

/// 「复制给 AI 写纪要」：把纪要要求和全部发言放进剪贴板，用户粘贴到自己在用的 AI。
struct FreeMinutes: View {
    let folder: String
    let templates: [SummaryTemplate]
    var alignment = HorizontalAlignment.center
    private var state: CopyState { .shared }

    var body: some View {
        VStack(alignment: alignment, spacing: 8) {
            Menu {
                ForEach(templates) { t in
                    Button { copy(t.id) } label: { Text(L(t.name)); Text(L(t.description)) }
                }
            } label: {
                Text(L("复制给 AI 写纪要"))
            } primaryAction: {
                copy("")
            }
            .fixedSize().disabled(state.busy)
            Group {
                Text((state.folder == folder ? state.note : nil) ?? L("粘贴到 ChatGPT、豆包、Claude 等你常用的 AI，它会写出纪要。内容会发给你选的那家 AI，粘贴前请确认参会者同意。"))
                    .textSelection(.enabled)
                if Config.load().raw["hide_numbers"] as? Bool == true {
                    Text(L("「遮住号码」开着：复制出去的内容里，号码已经换成代号，贴出去就换不回来了。"))
                }
            }
            .font(.callout).foregroundStyle(.secondary)
            .multilineTextAlignment(alignment == .center ? .center : .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func copy(_ template: String) {
        guard !state.busy else { return }
        state.busy = true
        state.folder = folder
        state.note = nil
        Task {
            do {
                let result = try await Backend.run(["minutes-text", folder] + (template.isEmpty ? [] : ["--template", template]))
                guard let text = result["text"] as? String, !text.isEmpty else { throw BackendError(message: L("操作没有完成")) }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                state.note = L("已复制（{0} 个字符）。到你自己的 AI 里粘贴发送。内容很长时，有的 AI 会收不全。", text.count)
            } catch { state.note = error.localizedDescription }
            state.busy = false
        }
    }
}
