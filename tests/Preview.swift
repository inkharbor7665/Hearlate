#if PREVIEW
// 用虚构内容把每个界面画成图片。用法见 preview.sh。
import AppKit
import SwiftUI

@MainActor enum StartPreview {
    static func window(_ start: StartModel) -> NSWindow {
        start.refresh()
        return AppWindow(title: L("开始会议"), size: NSSize(width: 560, height: 660), minimum: NSSize(width: 480, height: 440), autosave: "",
                         content: StartForm(model: start, begin: {}, settings: {}, cancel: {})).window
    }
}

@main struct Preview {
    @MainActor static var folder = URL(fileURLWithPath: CommandLine.arguments[1])

    // 示例内容有两套：中文界面是英语会议译成中文，其他界面是西语会议译成英文。存档里的会议由 preview_library.py 准备
    static let chinese = UILanguage.current == .zhHans
    static let spoken = chinese ? "en" : "es"
    static func say(_ zh: String, _ en: String) -> String { chinese ? zh : en }
    /// 会上说的原话。
    static func said(_ en: String, _ es: String) -> String { chinese ? en : es }

    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        // Mac 自带识别用一个假的小程序代替，语音包的状态固定，截图不受本机影响
        let tool = Paths.appSupport + "/fake-speech"
        try? "#!/bin/sh\necho '{\"languages\":{\"zh\":\"installed\",\"en\":\"installed\",\"pt\":\"supported\",\"es\":\"supported\",\"ja\":\"supported\"}}'\n".write(toFile: tool, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool)
        setenv("MEETING_SPEECH_TOOL", tool, 1)
        setenv("MEETING_TRANSLATE_TOOL", tool, 1)
        Task { @MainActor in
            // 第二个参数只画一组，几组可以同时跑
            let part = CommandLine.arguments.dropFirst(2).first
            if part ?? "captions" == "captions" { await captions() }
            if part ?? "light" == "light" { await windows("", .aqua) }
            if part ?? "dark" == "dark" { await windows("_深色", .darkAqua) }
            exit(0)
        }
        app.run()
    }

    // 应用截自己的窗口不需要录屏权限。这个函数新版 SDK 里标成不可用，按名字取。
    typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    static let capture: Capture? = dlsym(dlopen(nil, RTLD_NOW), "CGWindowListCreateImage").map { unsafeBitCast($0, to: Capture.self) }

    /// 等异步读取和布局都停下来，再截整个窗口。
    @MainActor static func save(_ window: NSWindow, _ name: String, wait: Double = 0.6) async {
        window.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(wait))
        guard let image = capture?(.null, 1 << 3, UInt32(window.windowNumber), 1 | 1 << 3)?.takeRetainedValue(), image.width > 1 else {
            print("没截到", name); return
        }
        try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
    }

    @MainActor static func sample(_ live: LiveState) {
        live.recording = true
        live.ready = true
        live.seconds = 768
        live.level = 4
        live.languages = "\(Services.languageName(spoken)) → \(Services.languageName(chinese ? "zh-Hans" : "en"))"
        live.engine = L("Mac 自带识别")
        live.assisted = true
        let hello = say("大家好，我们先看一下进度。", "Hi everyone, let's start with the schedule.")
        let approved = say("上次的方案已经通过。", "The last proposal has been approved.")
        let friday = say("下次会议可以改到周五上午 10 点吗？", "Can we move the next meeting to Friday at 10 a.m.?")
        live.rows = [.init(id: 0, text: hello, kind: .done), .init(id: 1, text: approved, kind: .done), .init(id: 2, text: friday, kind: .done)]
        live.source = said("Can we move the next meeting to Friday at 10 a.m.?", "¿Podemos pasar la próxima reunión al viernes a las 10?")
        live.lines = [
            FinalLine(uid: 1, source: said("Hi everyone, let's start with the schedule.", "Hola a todos, empecemos por el cronograma."), zh: hello, start: 742, end: 746),
            FinalLine(uid: 2, source: said("The last proposal has been approved.", "La última propuesta ya está aprobada."), zh: approved, start: 751, end: 754),
            FinalLine(uid: 3, source: budget, zh: "", start: 756, end: 760),
            FinalLine(uid: 4, source: live.source, zh: friday, start: 762, end: 767),
        ]
    }
    static let budget = said("The budget is USD 48,500, freight not included.", "El presupuesto es de 48.500 USD, sin flete.")

    /// 在会议第 12 分钟标一个重点、记一句。
    @MainActor static func jot(_ model: TranscriptModel) {
        let folder = Paths.appSupport + "/录制中/预览"
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        model.jots.begin(folder, at: Date().addingTimeInterval(-752))
        model.jots.star()
        model.jots.begin(folder, at: Date().addingTimeInterval(-765))
        model.jots.text = say("周五开会前先问法务", "Check with legal before Friday")
        model.jots.write()
    }

    @MainActor static func captions() async {
        let live = LiveState(), prefs = CaptionPrefs()
        sample(live)
        let panel = CaptionPanel(live: live, prefs: prefs, actions: CaptionActions(recap: {})) {}
        panel.setContentSize(NSSize(width: 720, height: CaptionPanel.fullHeight))
        await save(panel, "字幕窗")
        (panel.contentView as? CaptionContainer)?.showToolbar(true)
        await save(panel, "字幕窗_鼠标移上去")
        (panel.contentView as? CaptionContainer)?.showToolbar(false)
        let rows = live.rows
        live.rows.append(.init(id: 3, text: say("第一批 12 吨定在 3 月 15 日交付，运费双方各担一半，合同经过法务确认之后，最晚下周三之前发给你们。",
                                             "The first batch of 12 tons is set for March 15, we split the freight fifty-fifty, and once legal has checked the contract you'll have it by next Wednesday at the latest."), kind: .done))
        await save(panel, "字幕窗_长句")
        live.rows.append(.init(id: 4, text: String(repeating: say("这一段说得很长，中间没有停顿，", "this part goes on without a single pause, "), count: 12)
                                + say("最后的结论是 4 月底再追加 20 吨", "and in the end it's 20 more tons by the end of April"), kind: .draft))
        live.source = String(repeating: said("And on it goes without a pause, ", "Y sigue sin ninguna pausa, "), count: 9) + said("20 more tons by the end of April", "20 toneladas más antes de fin de abril")
        await save(panel, "字幕窗_超长")
        sample(live)
        live.rows = rows
        prefs.compact = true
        panel.setHeight(compact: true, animate: false)
        await save(panel, "字幕窗_精简")
        prefs.compact = false
        panel.setHeight(compact: false, animate: false)
        live.notice = .init(text: L("没有翻译密钥，只显示原文"), settings: true)
        live.rows.append(.init(id: 3, text: budget, kind: .untranslated))
        await save(panel, "字幕窗_提醒")
        live.rows = rows
        live.notice = .init(text: L("「{0}」已经不用麦克风了，会议结束了吗？", "Zoom"), stop: true)
        await save(panel, "字幕窗_会议好像结束了")
        live.recording = false
        live.message = .init(title: L("「{0}」在开会，要录音吗？", "Zoom"), detail: L("点了才会开始录。请先取得参会者同意。"), tone: .question, actions: [.init(L("开始录音")) {}, .init(L("不录")) {}, .init(L("以后不提醒")) {}])
        await save(panel, "字幕窗_问要不要录")
        live.message = .init(title: L("会议记录整理好了"), detail: say("示例供应商周会", "Weekly supplier sync") + "_20261225-1000", tone: .good, actions: [.init(L("查看")) {}, .init(L("在访达中打开")) {}])
        await save(panel, "字幕窗_整理好")
        live.message = .init(title: L("会议记录没整理完"), detail: L("{0}。录音还在", L("{0}未完成，全文和录音已存好，可重新整理", say("翻译、纪要", "Translation, minutes"))), tone: .problem,
                             actions: [.init(L("重新整理")) {}, .init(L("先看已有的")) {}, .init(L("关闭")) {}])
        await save(panel, "字幕窗_没整理完")
        panel.orderOut(nil)

        sample(live)
        live.message = nil
        live.notice = nil
        live.notice = .init(text: L("已标重点 {0}", "12:48"), symbol: "star.fill")
        panel.orderFrontRegardless()
        await save(panel, "字幕窗_标了重点")
        let shownRows = live.rows, shownSource = live.source
        live.rows = []
        live.source = ""
        live.notice = .init(text: L("听到有人说话，但一直没认出字。会议语言选的是「{0}」，对吗？", Services.languageName(chinese ? "pt" : "en")), language: true)
        await save(panel, "字幕窗_没认出字")
        live.notice = .init(text: L("会议语言换成「{0}」，刚才没认出来的会重听", Services.languageName(spoken)), symbol: "globe")
        await save(panel, "字幕窗_换了语言")
        live.rows = shownRows
        live.source = shownSource
        panel.orderOut(nil)
        live.notice = nil
        let model = TranscriptModel()
        jot(model)
        let transcript = TranscriptPanel(live: live, model: model)
        await save(transcript.panel, "回看字幕")
        transcript.panel.orderOut(nil)
    }

    /// 屏幕不够高时，设置页最下面要滚过去才拍得到。
    @MainActor static func scrollToEnd(_ view: NSView?) {
        guard let view else { return }
        if let scroll = view as? NSScrollView, let page = scroll.documentView, page.frame.height > scroll.contentSize.height + 200 {
            page.scroll(NSPoint(x: 0, y: page.isFlipped ? page.frame.height : 0))
        }
        view.subviews.forEach(scrollToEnd)
    }

    @MainActor static func windows(_ suffix: String, _ name: NSAppearance.Name) async {
        NSApp.appearance = NSAppearance(named: name)
        Config.set("skipped_update", "")
        unsetenv("XAI_API_KEY")
        Config.set("chat_provider", "xai")
        Updates.shared = Updates(current: "1.4.0") { Data(#"{"tag_name":"v1.5.0","assets":[{"name":"Hearlate-1.5.0-macOS-arm64.dmg"}]}"#.utf8) }
        let library = LibraryModel(), live = LiveState(), start = StartModel(), transcript = TranscriptModel()
        start.showRoute = { _ in }
        let small = StartPreview.window(start)
        await save(small, "开会小窗_还没配置" + suffix)
        small.orderOut(nil)
        // 平时用的人都配好了服务。这时说明文字最长，最能看出排版问题
        setenv("XAI_API_KEY", "preview", 1)
        start.refresh()
        let main = AppWindow(title: "Hearlate", size: NSSize(width: 1040, height: 700), minimum: NSSize(width: 780, height: 500), autosave: "",
                             content: MainView(library: library, live: live, start: start, transcript: transcript, actions: MainActions()))
        library.reload()
        await save(main.window, "主窗口_开始会议" + suffix, wait: 1.5)
        // 全新安装第一次打开时，上方多一条语言入口。窗口缩到最小也要放得下
        if ServiceRoute.supportsFree {
            Config.set("service_route", "free")
            start.refresh()
        }
        AppLanguage.shared.askLanguage = true
        await save(main.window, "主窗口_首次打开" + suffix)
        main.window.setContentSize(NSSize(width: 780, height: 500))
        await save(main.window, "主窗口_首次打开_最小" + suffix)
        main.window.setContentSize(NSSize(width: 1040, height: 700))
        AppLanguage.shared.askLanguage = false
        Config.set("service_route", "own_keys")
        start.refresh()
        Updates.shared.start()
        await save(main.window, "主窗口_有新版" + suffix)
        Updates.shared.skip()   // 后面的图不带提醒，设置里仍然看得到
        start.room = true
        start.name = say("季度规划", "Quarterly planning")
        await save(main.window, "主窗口_线下会议" + suffix)
        start.clear()
        if let first = library.meetings.first {
            library.page = .meeting(first.folder)
            await save(main.window, "主窗口_纪要" + suffix, wait: 1.5)
            library.detail?.reveal(66)
            await save(main.window, "主窗口_全文" + suffix, wait: 1)
            library.detail?.tab = .ask
            library.detail?.answers = [.init(question: say("提到了哪些价格、数量和日期？", "What prices, quantities, and dates came up?"),
                                             text: say("- 预算 48,500 美元，不含运费。 [00:36]\n- 第一批 12 吨，3 月 15 日交付。 [00:21]",
                                                       "- Budget of USD 48,500, freight not included. [00:36]\n- First batch of 12 tons, arriving March 15. [00:21]"))]
            await save(main.window, "主窗口_提问" + suffix)
            library.query = say("运费", "freight")
            await save(main.window, "主窗口_搜索" + suffix, wait: 1.5)
        }
        library.query = ""
        library.page = .todos
        await save(main.window, "主窗口_待办" + suffix, wait: 1)
        if let first = library.meetings.first {
            library.page = .meeting(first.folder)
            try? await Task.sleep(for: .seconds(1))
            library.done = L("已发到{0}", L("飞书"))
            if let detail = library.detail {
                let marina = said("Good morning, this is Marina from purchasing.", "Buenos días, soy Marina, de compras.")
                let boxes = say("- [ ] 我方：下周三前发合同。 [01:50]\n- [x] 双方：周五上午 10 点再开一次会。 [02:01]",
                                "- [ ] Us: send the contract by next Wednesday. [01:50]\n- [x] Both: meet again on Friday at 10 a.m. [02:01]")
                detail.meeting?.summary = say("## 接下来要做的事\n", "## Next steps\n") + boxes
                    + say("\n## 讨论了什么\n- 批下来的预算是 48,500 美元，不含运费。 [00:36]", "\n## What was discussed\n- The approved budget is USD 48,500, freight not included. [00:36]")
                if var todos = detail.meeting?.todos, todos.count == 2 { todos[1].done = true; detail.meeting?.todos = todos }
                await save(main.window, "主窗口_待办方框" + suffix)
                let terms = TermsModel(folder: first.folder, meeting: first.name)
                terms.take([["term": "Marina", "count": 3, "start": 12, "text": marina], ["term": "Northport", "count": 2, "start": 66, "text": said("The second batch ships from Northport.", "El segundo lote sale de Northport.")], ["term": "Roadmap", "count": 1, "start": 95, "text": said("That is on the Roadmap for this quarter.", "Eso está en el Roadmap del trimestre.")]])
                terms.terms[2].on = false
                terms.busy = false
                let pick = NSWindow(contentViewController: NSHostingController(rootView: TermsSheet(model: terms, play: { _ in }, save: {}, close: {})))
                await save(pick, "挑专有名词" + suffix)
                pick.orderOut(nil)
                let extra = Meeting(["folder": first.folder, "name": first.name, "started": "2026-03-02T10:00:00", "duration": 141, "language": spoken, "has_audio": true,
                                     "note": "待补：翻译；" + L("{0}有 {1} 分钟有声音但没认出字", L("我"), 3),
                                     "summary": say("## 一句话总结\n- 第一批 12 吨定在 3 月 15 日交付，运费双方各担一半。 [00:21]",
                                                    "## In one sentence\n- The first batch of 12 tons arrives on March 15, and freight is split fifty-fifty. [00:21]"),
                                     "notes": [["start": 21, "time": "00:21", "text": "", "quote": say("第一批 12 吨，3 月 15 日能到。", "The first batch is 12 tons and can arrive on March 15.")], ["start": 66, "time": "01:06", "text": say("追加的数量会后再核对一次", "Double-check the extra quantity after the call"), "quote": ""]],
                                     "source": "room", "chapters": [["start": 0, "title": say("首批数量和交期", "First batch and delivery date")], ["start": 36, "title": say("预算和运费", "Budget and freight")], ["start": 92, "title": say("合同由谁签", "Who signs the contract")]],
                                     "talk": [["speaker": "对方 1", "seconds": 74, "share": 0.55], ["speaker": "我", "seconds": 41, "share": 0.3], ["speaker": "对方 2", "seconds": 20, "share": 0.15]],
                                     "paragraphs": ["对方 1", "我", "对方 2"].map { ["speaker": $0, "text": said("Hello", "Hola"), "zh": say("你好", "Hello")] }])
                let before = detail.meeting
                detail.meeting = extra
                await save(main.window, "主窗口_笔记和时长" + suffix)
                detail.meeting = before
                let draft = DraftModel(folder: first.folder, kind: .email)
                draft.subject = said("Next steps from today's meeting", "Próximos pasos de la reunión de hoy")
                draft.body = said("Hi ___,\n\nThank you for today's meeting. We agreed on the following:\n\n1. First batch of 12 tons on March 15.\n2. Freight split fifty-fifty.\n3. We will send the contract by Wednesday.\n\nBest regards,\n___",
                                  "Hola ___:\n\nGracias por la reunión de hoy. Quedamos en lo siguiente:\n\n1. Primer lote de 12 toneladas el 15 de marzo.\n2. Flete a medias.\n3. Enviaremos el contrato antes del miércoles.\n\nSaludos,\n___")
                draft.meaning = say("___ 您好：\n\n感谢今天的会议。我们谈定：\n1. 第一批 12 吨，3 月 15 日交付。\n2. 运费各付一半。\n3. 我们在周三前发出合同。",
                                    "Hi ___,\n\nThank you for today's meeting. We agreed on the following:\n1. First batch of 12 tons on March 15.\n2. Freight split fifty-fifty.\n3. We will send the contract by Wednesday.")
                draft.check = ["15"]
                let sheet = NSWindow(contentViewController: NSHostingController(rootView: DraftSheet(model: draft) {}))
                await save(sheet, "起草邮件" + suffix)
                sheet.orderOut(nil)
                detail.newSpeakers = ["对方 1": "Marina"]
                detail.guesses = ["对方 1": (12, marina)]
                detail.guessNote = L("填好了 1 个，看过依据没问题再保存")
                let names = NSWindow(contentViewController: NSHostingController(rootView: RenameSheet(model: detail, library: library)))
                await save(names, "改名字" + suffix)
                names.orderOut(nil)
            }
            library.done = nil
        }
        let asked = say("上次谈到的交期是哪天？", "What delivery date did we agree on last time?")
        library.overview.question = asked
        library.page = .overview
        await save(main.window, "主窗口_问全部会议_空" + suffix)
        if let first = library.meetings.first {
            var item = OverviewModel.Item(title: asked)
            item.text = say("- 第一批 12 吨定在 3 月 15 日交付。 [1]\n- 4 月底前再追加 20 吨，译文曾写成 22 吨，以录音为准。 [2]",
                            "- The first batch of 12 tons arrives on March 15. [1]\n- 20 more tons by the end of April. The translation once said 22, so go by the recording. [2]")
            item.note = L("看了 {0} 场会议", 6)
            item.sources = [(21, "00:21"), (66, "01:06")].enumerated().compactMap { i, at in
                MeetingSource(i, ["folder": first.folder, "name": first.name, "started": "2026-03-02T10:00:00", "start": at.0, "time": at.1])
            }
            library.overview.items = [item]
        }
        await save(main.window, "主窗口_问全部会议" + suffix)
        sample(live)
        transcript.assist.directory = "示例"
        jot(transcript)
        transcript.assist.answer = say("对方在等你确认下次会议的时间，提议周五上午 10 点。\n之前说了预算是 48,500 美元，不含运费。",
                                       "They are waiting for you to confirm the next meeting, and suggested Friday at 10 a.m.\nEarlier they said the budget is USD 48,500, freight not included.")
        library.page = .live
        await save(main.window, "主窗口_开会中" + suffix)
        live.recording = false
        main.window.orderOut(nil)

        unsetenv("XAI_API_KEY")
        Config.set("service_route", "own_keys")
        let settings = SettingsModel()
        settings.reload()
        let window = AppWindow(title: settings.pane.title, size: NSSize(width: 740, height: 600), minimum: NSSize(width: 660, height: 480), autosave: "",
                               content: SettingsView(model: settings, prefs: CaptionPrefs()))
        for pane in SettingsModel.Pane.allCases {
            settings.pane = pane
            await save(window.window, "设置_\(pane.rawValue)" + suffix, wait: 1)
        }
        settings.pushOpen = "feishu"
        settings.pane = .push
        await save(window.window, "设置_发到群里_展开" + suffix)
        settings.addGlossary()
        let supplier = say("示例供应商", "Sample supplier")
        settings.renameGlossary(L("新词库"), to: supplier)
        settings.editGlossary(supplier, say("Roadmap, Mike, 华东仓", "Roadmap, Mike, Northport"))
        settings.newWrong = say("华东昌", "North part")
        settings.newRight = say("华东仓", "Northport")
        settings.addReplacement()
        settings.pane = .words
        await save(window.window, "设置_词库有内容" + suffix)
        settings.set("record_hotkey", "control+option+M")
        settings.pane = .general
        window.window.setContentSize(NSSize(width: 740, height: 1260))
        await save(window.window, "设置_通用_全部" + suffix)
        scrollToEnd(window.window.contentView)
        await save(window.window, "设置_关于" + suffix)
        settings.pane = .services
        window.window.setContentSize(NSSize(width: 740, height: 1000))
        await save(window.window, "设置_服务_全部" + suffix)
        if ServiceRoute.supportsFree {
            settings.chooseRoute(.free)
            await save(window.window, "设置_免费" + suffix)
            settings.chooseRoute(.ownKeys)
        }
        // 识别和翻译选同一家，密钥只填一次
        settings.chooseSpeech("openai")
        settings.chooseChat("openai")
        await save(window.window, "设置_同一家_还没填" + suffix)
        setenv("OPENAI_API_KEY", "preview", 1)
        settings.reload()
        await save(window.window, "设置_同一家_已填好" + suffix, wait: 1)
        window.window.setContentSize(NSSize(width: 740, height: 1320))
        settings.advanced = ["speech", "chat"]
        await save(window.window, "设置_服务_高级" + suffix)
        unsetenv("OPENAI_API_KEY")
        settings.advanced = []
        window.window.setContentSize(NSSize(width: 740, height: 1000))
        settings.chooseChat("ollama")
        await save(window.window, "设置_没有默认模型" + suffix)
        settings.chooseSpeech("custom")
        await save(window.window, "设置_自定义识别" + suffix)
        // 会后识别另外选了一家，只能在 config.json 里这样设
        settings.chooseSpeech("system")
        Config.set("final_asr", "deepgram")
        settings.reload()
        await save(window.window, "设置_会后另选一家" + suffix, wait: 1)
        settings.chooseSpeech("xai")
        settings.chooseChat("deepseek")
        window.window.setContentSize(NSSize(width: 740, height: 600))
        settings.chooseSpeech("system")
        settings.set("language", spoken)
        settings.pane = .services
        await save(window.window, "设置_自带识别" + suffix, wait: 1)
        settings.set("language", "auto")
        settings.chooseSpeech("xai")
        settings.chooseChat("custom")
        settings.address("chat_base_url").wrappedValue = "http://example"
        settings.pane = .services
        await save(window.window, "设置_自定义服务" + suffix)
        window.window.orderOut(nil)
    }
}
#endif
