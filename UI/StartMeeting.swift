// 开会前的准备：会议信息、权限和密钥检查、试音。菜单打开的小窗和主窗口首页共用。

import AppKit
import AVFoundation
import Observation
import SwiftUI

@MainActor @Observable
final class StartModel {
    enum Words: Hashable { case automatic, common, named(String) }

    var name = ""
    var language = "auto"
    var words = Words.automatic
    var extra = ""
    var room = false               // 几个人围着这台 Mac 开会，用麦克风出字幕
    var glossaries: [String] = []
    var unfinished = 0

    var microphone = AVAuthorizationStatus.notDetermined
    var canRecognize = false
    var needsTranslation = true
    var canTranslate = false
    var showRoute: ((ServiceRoute) -> Void)?
    var offerStandard = false
    var free = false               // 免费路线
    var freeProblem: String?       // 免费路线现在翻不了的原因
    var canSummarize = false
    var configValid = true
    // 下面几句话要查钥匙串才知道，刷新时算好，不能放到绘制时再查
    var recognizer = ""
    var recognizerMissing = ""
    var translator = ""
    var privacy = ""
    var tellsApart = false         // 会后识别能不能区分发言人

    // 从日历填的会议名和参会人。人家改过的不动，会议过了就清掉
    var calendar: () -> CalendarMeeting? = { MeetingCalendar.current() }
    private(set) var filled: CalendarMeeting?
    private var filledPeople: String { filled?.attendees.joined(separator: ", ") ?? "" }

    // 试音
    var testing = false
    var theirs = 0
    var mine = 0
    var heardTheirs = false
    var heardMine = false
    var testError: String?
    private var tap: SystemAudioTap?
    private var mic: MicCapture?
    private var testID = 0

    var ready: Bool { configValid && canRecognize && microphone != .denied && microphone != .restricted }

    func refresh() {
        let config = Config.load()
        configValid = config.valid
        language = config.language
        glossaries = Glossary(config).profiles.keys.sorted()
        if case .named(let name) = words, !glossaries.contains(name) { words = .automatic }
        microphone = AVCaptureDevice.authorizationStatus(for: .audio)
        let system = SystemSpeech.ready(config.language)
        canRecognize = SettingsWindow.canRecognize(config, system: system)
        free = FreeRoute.on(config)
        freeProblem = free ? FreeTranslator.chosen(config).problem(language: config.language, target: config.string("target_language")) : nil
        recognizerMissing = config.liveASR == "system" || free
            ? (config.language == "auto" ? L("还没下载语音包") : L("还没下载{0}语音包", Services.languageName(config.language)))
            : L("填一个识别服务的密钥，或者改用 Mac 自带的识别")
        needsTranslation = !Services.sameLanguage(config.language, config.string("target_language"))
        canTranslate = Services.canTranslate(config)
        offerStandard = !canTranslate && Services.standard(config)
        canSummarize = Services.canSummarize(config)
        recognizer = Services.recognitionName(config, system: system)
        translator = Services.translationName(config)
        privacy = Services.privacy(config)
        tellsApart = Services.speech(config, stage: .final)?.options["diarize"] as? Bool == true
        fill(config.raw["use_calendar"] as? Bool == true ? calendar() : nil)
    }

    /// 同一场会只填一次，用户清空后不会又填回来。
    private func fill(_ meeting: CalendarMeeting?) {
        guard meeting != filled else { return }
        let nameKept = !name.isEmpty && name != filled?.name, extraKept = !extra.isEmpty && extra != filledPeople
        filled = meeting
        if !nameKept { name = meeting?.name ?? "" }
        if !extraKept { extra = filledPeople }
    }

    /// 录音开始后清空，给下一场用。
    func clear() {
        name = ""
        extra = ""
        words = .automatic
        room = false
        filled = nil
    }

    func setLanguage(_ code: String) {
        guard code != language else { return }
        Config.set("language", code)
        refresh()
    }

    /// 传给 Controller 的词库选择：nil 按会议名匹配，空字符串只用通用词。
    var glossaryChoice: String? {
        switch words {
        case .automatic: nil
        case .common: ""
        case .named(let name): name
        }
    }

    func requestMicrophone() {
        if microphone == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in Task { @MainActor in self.refresh() } }
        } else {
            openPrivacy("Privacy_Microphone")
        }
    }

    func openPrivacy(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }

    /// 只看音量，不保存、不发送。12 秒后自动停。
    func startTest() {
        stopTest()
        testing = true
        testError = nil
        heardTheirs = false
        heardMine = false
        testID += 1
        let id = testID
        let tap = SystemAudioTap(), mic = MicCapture()
        tap.onSamples = { [weak self] samples, _ in self?.measure(samples, theirs: true, id) }
        mic.onSamples = { [weak self] samples, _ in self?.measure(samples, theirs: false, id) }
        if !room { do { try tap.start(); self.tap = tap } catch { testError = error.localizedDescription } }
        do { try mic.start(); self.mic = mic } catch { testError = L("麦克风打不开：{0}", error.localizedDescription) }
        // 放一声系统提示音，这样不用另外找视频来播
        if !room { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if self.testID == id { NSSound(named: "Glass")?.play() } } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { if self.testID == id { self.stopTest() } }
    }

    func stopTest() {
        tap?.stop()
        mic?.stop()
        tap = nil
        mic = nil
        testing = false
        theirs = 0
        mine = 0
        testID += 1
    }

    nonisolated private func measure(_ samples: [Float], theirs side: Bool, _ id: Int) {
        guard !samples.isEmpty else { return }
        let level = LevelScale.bars(sqrt(samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)))
        Task { @MainActor in
            guard self.testID == id, self.testing else { return }
            if side { self.theirs = level; if level > 0 { self.heardTheirs = true } }
            else { self.mine = level; if level > 0 { self.heardMine = true } }
        }
    }
}

enum LevelScale {
    static func bars(_ level: Float) -> Int { max(0, min(5, Int((20 * log10(max(level, 1e-6)) + 55) / 8))) }
}

struct StartForm: View {
    @Bindable var model: StartModel
    let begin: () -> Void
    let settings: () -> Void
    var cancel: (() -> Void)?
    var prepare: ((String) -> Void)?
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { space in Form {
                Section {
                    if ServiceRoute.supportsFree, let showRoute = model.showRoute {
                        LabeledContent(L("服务方式")) {
                            ForEach(ServiceRoute.allCases) { route in
                                Button {
                                    showRoute(route)
                                } label: {
                                    if model.free == (route == .free) {
                                        Label(route.title, systemImage: "checkmark")
                                    } else {
                                        Text(route.title)
                                    }
                                }
                                .disabled(!model.configValid)
                            }
                        }
                    }
                    TextField(L("会议名称"), text: $model.name, prompt: Text(L("例如 项目周会，可以不填"))).focused($nameFocused).onSubmit(start)
                    Picker(selection: $model.room) {
                        Text(L("线上会议")).tag(false)
                        Text(L("线下会议")).tag(true)
                    } label: {
                        Text(L("会议方式"))
                        if model.room {
                            Text(model.tellsApart ? L("几个人围着这台 Mac，用麦克风出字幕。会后区分发言人。")
                                : L("几个人围着这台 Mac，用麦克风出字幕。现在的识别服务分不清谁在说，会都记成「发言人」。"))
                        }
                    }
                    .pickerStyle(.segmented)
                    Picker(L("会议语言"), selection: Binding(get: { model.language }, set: model.setLanguage)) {
                        ForEach(Services.meetingLanguages, id: \.code) { Text($0.name).tag($0.code) }
                    }
                    Picker(L("词库"), selection: $model.words) {
                        Text(L("按会议名称自动选")).tag(StartModel.Words.automatic)
                        Text(L("只用通用词")).tag(StartModel.Words.common)
                        if !model.glossaries.isEmpty { Divider() }
                        ForEach(model.glossaries, id: \.self) { Text($0).tag(StartModel.Words.named($0)) }
                    }
                    TextField(L("这场的专有名词"), text: $model.extra, prompt: Text(L("人名、产品名，用逗号隔开")))
                    if let prepare, model.canTranslate {
                        LabeledContent {
                            Button(L("看一看")) { prepare(model.name) }.disabled(model.name.trimmingCharacters(in: .whitespaces).isEmpty)
                        } label: {
                            Text(L("以前谈到哪了"))
                            Text(L("按会议名称找以前的会，列出谈到哪、还欠着什么。以前的纪要会发给翻译服务。"))
                        }
                    }
                } footer: {
                    if let meeting = model.filled {
                        Text(meeting.attendees.isEmpty ? L("会议名称是从日历填的，可以改。") : L("会议名称和参会人是从日历填的，可以改。")).font(.callout).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Section(L("开会前检查")) {
                    microphone
                    if model.offerStandard {
                        if model.canRecognize { recognition }
                        StatusRow(mark: .attention, title: model.canRecognize ? L("翻译和纪要") : L("语音识别") + " · " + L("翻译和纪要"), detail: L("只需一把密钥，推荐 OpenAI，也可选阿里云百炼或 Google Gemini")) {
                            Button(L("快速连接"), action: settings)
                        }
                    } else {
                        recognition
                        if model.needsTranslation { translation }
                    }
                    sound
                }
            }
            .formStyle(.grouped)
            .scrollBounceBehavior(.basedOnSize)
            .contentMargins(.horizontal, max(0, (space.size.width - 640) / 2), for: .scrollContent)
            }
            Divider()
            HStack(alignment: .center, spacing: 14) {
                // 滚动区以外的长文字不能用 fixedSize 撑高：系统试算最窄宽度时会变成一字一行，整个窗口跟着变高，按钮就掉到窗口外面
                Text(model.privacy).font(.callout).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if let cancel { Button(L("取消"), action: cancel).keyboardShortcut(.cancelAction) }
                Button(L("开始录音"), action: start).buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction)
                    .disabled(!model.ready)
            }
            .padding(.horizontal, 20).padding(.vertical, 14).frame(maxWidth: 640)
        }
        .frame(maxWidth: .infinity)
        .onAppear { model.refresh(); nameFocused = true }
        .onDisappear { model.stopTest() }
        .onChange(of: model.room) { model.stopTest(); model.heardMine = false; model.heardTheirs = false; model.testError = nil }
        // 用户去系统设置里开完权限再回来，状态要跟着变
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.refresh() }
    }

    private func start() {
        guard model.ready else { return }
        model.stopTest()
        begin()
    }

    @ViewBuilder private var microphone: some View {
        switch model.microphone {
        case .authorized: StatusRow(mark: .good, title: L("麦克风"), detail: L("可以录你说的话")) {}
        case .notDetermined:
            StatusRow(mark: .unknown, title: L("麦克风"), detail: L("点「允许」后，系统会弹窗询问")) { Button(L("允许"), action: model.requestMicrophone) }
        default:
            StatusRow(mark: .attention, title: L("没有麦克风权限"), detail: L("在系统设置的「麦克风」里打开 Hearlate")) { Button(L("打开系统设置"), action: model.requestMicrophone) }
        }
    }

    @ViewBuilder private var recognition: some View {
        if !model.configValid {
            StatusRow(mark: .attention, title: L("配置文件有误"), detail: L("config.json 里有无效的内容，改好之前不能开始")) {
                Button(L("在访达中显示")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: Paths.config)]) }
            }
        } else if model.canRecognize {
            StatusRow(mark: .good, title: L("语音识别"), detail: model.recognizer) {}
        } else {
            StatusRow(mark: .attention, title: L("还不能识别语音"), detail: model.recognizerMissing) { Button(L("去设置"), action: settings) }
        }
    }

    @ViewBuilder private var translation: some View {
        if model.free {
            if let problem = model.freeProblem {
                StatusRow(mark: .attention, title: L("还不能翻译"), detail: L("{0}。可以开会，但只显示原文", problem)) { Button(L("去设置"), action: settings) }
            } else {
                StatusRow(mark: .good, title: L("翻译"), detail: model.translator) {}
            }
        } else if model.canSummarize {
            StatusRow(mark: .good, title: L("翻译和纪要"), detail: model.translator) {}
        } else if model.canTranslate {
            StatusRow(mark: .attention, title: L("还不能写纪要"), detail: L("字幕能翻译，会后用的模型还没选全")) { Button(L("去设置"), action: settings) }
        } else {
            StatusRow(mark: .attention, title: L("还不能翻译"), detail: L("可以开会，但只显示原文，会后也写不了纪要")) { Button(L("去设置"), action: settings) }
        }
    }

    @ViewBuilder private var sound: some View {
        if model.room { roomSound } else { bothSounds }
    }

    @ViewBuilder private var roomSound: some View {
        if let error = model.testError {
            StatusRow(mark: .attention, title: L("试音没成功"), detail: error) { Button(L("再试一次"), action: model.startTest) }
        } else if model.testing {
            StatusRow(mark: model.heardMine ? .good : .busy, title: L("屋里的声音"), detail: model.heardMine ? L("听到了") : L("请坐得最远的人说句话")) {
                LevelMeter(level: model.mine, tint: Theme.accent)
                Button(L("停止试音"), action: model.stopTest)
            }
        } else if model.heardMine {
            StatusRow(mark: .good, title: L("屋里的声音"), detail: L("听到了")) { Button(L("再试一次"), action: model.startTest) }
        } else {
            StatusRow(mark: .unknown, title: L("屋里的声音"), detail: L("可以先试一下坐得远的人听不听得到，试音内容不会保存")) { Button(L("试音"), action: model.startTest) }
        }
    }

    @ViewBuilder private var bothSounds: some View {
        if model.testing {
            VStack(alignment: .leading, spacing: 10) {
                StatusRow(mark: model.heardTheirs ? .good : .busy, title: L("电脑里的声音"),
                          detail: model.heardTheirs ? L("听到了") : L("正在听，会响一声提示音")) { LevelMeter(level: model.theirs, tint: Theme.accent) }
                StatusRow(mark: model.heardMine ? .good : .busy, title: L("你的声音"),
                          detail: model.heardMine ? L("听到了") : L("说句话试试")) { LevelMeter(level: model.mine, tint: Theme.accent) }
                Button(L("停止试音"), action: model.stopTest)
            }
        } else if let error = model.testError {
            StatusRow(mark: .attention, title: L("试音没成功"), detail: error) { Button(L("再试一次"), action: model.startTest) }
        } else if model.heardTheirs {
            StatusRow(mark: .good, title: L("电脑里的声音"),
                      detail: model.heardMine ? L("两路声音都听到了") : L("对方的声音听到了，但没听到你的麦克风")) { Button(L("再试一次"), action: model.startTest) }
        } else {
            StatusRow(mark: .unknown, title: L("电脑里的声音"), detail: L("第一次录音时，系统会询问是否允许。可以先试一下，试音内容不会保存")) {
                Button(L("试音"), action: model.startTest)
            }
        }
    }
}
