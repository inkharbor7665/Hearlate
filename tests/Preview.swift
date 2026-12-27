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

    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        // Mac 自带识别用一个假的小程序代替，语音包的状态固定，截图不受本机影响
        let tool = Paths.appSupport + "/fake-speech"
        try? "#!/bin/sh\necho '{\"languages\":{\"zh\":\"installed\",\"en\":\"installed\",\"pt\":\"supported\",\"es\":\"supported\",\"ja\":\"supported\"}}'\n".write(toFile: tool, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool)
        setenv("MEETING_SPEECH_TOOL", tool, 1)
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
        live.languages = "葡萄牙语 → 简体中文"
        live.engine = "xAI Grok"
        live.assisted = true
        live.rows = [
            .init(id: 0, text: "大家好，我们先看一下进度。", kind: .done),
            .init(id: 1, text: "上次的方案已经通过。", kind: .done),
            .init(id: 2, text: "下次会议可以改到周五上午 10 点吗？", kind: .done),
        ]
        live.source = "Podemos mudar a próxima reunião para sexta-feira às 10h?"
        live.lines = [
            FinalLine(uid: 1, source: "Olá a todos, vamos ver o cronograma primeiro.", zh: "大家好，我们先看一下进度。", start: 742, end: 746),
            FinalLine(uid: 2, source: "A proposta anterior já foi aprovada.", zh: "上次的方案已经通过。", start: 751, end: 754),
            FinalLine(uid: 3, source: "O orçamento é de R$ 48.500, sem frete.", zh: "", start: 756, end: 760),
            FinalLine(uid: 4, source: "Podemos mudar a próxima reunião para sexta-feira às 10h?", zh: "下次会议可以改到周五上午 10 点吗？", start: 762, end: 767),
        ]
    }

    /// 在会议第 12 分钟标一个重点、记一句。
    @MainActor static func jot(_ model: TranscriptModel) {
        let folder = Paths.appSupport + "/录制中/预览"
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        model.jots.begin(folder, at: Date().addingTimeInterval(-752))
        model.jots.star()
        model.jots.begin(folder, at: Date().addingTimeInterval(-765))
        model.jots.text = "周五开会前先问法务"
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
        live.rows.append(.init(id: 3, text: "第一批 12 吨定在 3 月 15 日交付，运费双方各担一半，合同经过法务确认之后，最晚下周三之前发给你们。", kind: .done))
        await save(panel, "字幕窗_长句")
        live.rows.append(.init(id: 4, text: String(repeating: "这一段说得很长，中间没有停顿，", count: 12) + "最后的结论是 4 月底再追加 20 吨", kind: .draft))
        live.source = String(repeating: "E continuando sem nenhuma pausa, ", count: 9) + "mais 20 toneladas até o fim de abril"
        await save(panel, "字幕窗_超长")
        sample(live)
        live.rows = rows
        prefs.compact = true
        panel.setHeight(compact: true, animate: false)
        await save(panel, "字幕窗_精简")
        prefs.compact = false
        panel.setHeight(compact: false, animate: false)
        live.notice = .init(text: L("没有翻译密钥，只显示原文"), settings: true)
        live.rows.append(.init(id: 3, text: "O orçamento é de R$ 48.500, sem frete.", kind: .untranslated))
        await save(panel, "字幕窗_提醒")
        live.rows = rows
        live.notice = .init(text: L("「{0}」已经不用麦克风了，会议结束了吗？", "Zoom"), stop: true)
        await save(panel, "字幕窗_会议好像结束了")
        live.recording = false
        live.message = .init(title: L("「{0}」在开会，要录音吗？", "Zoom"), detail: L("点了才会开始录。请先取得参会者同意。"), tone: .question, actions: [.init(L("开始录音")) {}, .init(L("不录")) {}, .init(L("以后不提醒")) {}])
        await save(panel, "字幕窗_问要不要录")
        live.message = .init(title: L("会议记录整理好了"), detail: "示例供应商周会_20261225-1000", tone: .good, actions: [.init(L("查看")) {}, .init(L("在访达中打开")) {}])
        await save(panel, "字幕窗_整理好")
        live.message = .init(title: L("会议记录没整理完"), detail: "翻译、纪要未完成，全文和录音已存好，可重新整理。录音还在", tone: .problem,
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
        live.notice = .init(text: L("听到有人说话，但一直没认出字。会议语言选的是「{0}」，对吗？", Services.languageName("en")), language: true)
        await save(panel, "字幕窗_没认出字")
        live.notice = .init(text: L("会议语言换成「{0}」，刚才没认出来的会重听", Services.languageName("pt")), symbol: "globe")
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

    @MainActor static func windows(_ suffix: String, _ name: NSAppearance.Name) async {
        NSApp.appearance = NSAppearance(named: name)
        let library = LibraryModel(), live = LiveState(), start = StartModel(), transcript = TranscriptModel()
        let small = StartPreview.window(start)
        await save(small, "开会小窗_还没配置" + suffix)
        small.orderOut(nil)
        // 平时用的人都配好了服务。这时说明文字最长，最能看出排版问题
        setenv("XAI_API_KEY", "preview", 1)
        setenv("DEEPSEEK_API_KEY", "preview", 1)
        start.refresh()
        let main = AppWindow(title: "Hearlate", size: NSSize(width: 1040, height: 700), minimum: NSSize(width: 780, height: 500), autosave: "",
                             content: MainView(library: library, live: live, start: start, transcript: transcript, actions: MainActions()))
        library.reload()
        await save(main.window, "主窗口_开始会议" + suffix, wait: 1.5)
        start.room = true
        start.name = "季度规划"
        await save(main.window, "主窗口_线下会议" + suffix)
        start.clear()
        if let first = library.meetings.first {
            library.page = .meeting(first.folder)
            await save(main.window, "主窗口_纪要" + suffix, wait: 1.5)
            library.detail?.reveal(66)
            await save(main.window, "主窗口_全文" + suffix, wait: 1)
            library.detail?.tab = .ask
            library.detail?.answers = [.init(question: "提到了哪些价格、数量和日期？", text: "- 预算 48,500 雷亚尔，不含运费。 [00:36]\n- 第一批 12 吨，3 月 15 日交付。 [00:21]")]
            await save(main.window, "主窗口_提问" + suffix)
            library.query = "运费"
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
                let boxes = "- [ ] 我方：下周三前发合同。 [01:50]\n- [x] 双方：周五上午 10 点再开一次会。 [02:01]"
                detail.meeting?.summary = "## 接下来要做的事\n" + boxes + "\n## 讨论了什么\n- 批下来的预算是 48,500 雷亚尔，不含运费。 [00:36]"
                if var todos = detail.meeting?.todos, todos.count == 2 { todos[1].done = true; detail.meeting?.todos = todos }
                await save(main.window, "主窗口_待办方框" + suffix)
                let terms = TermsModel(folder: first.folder, meeting: first.name)
                terms.take([["term": "Marina", "count": 3, "start": 12, "text": "Bom dia, aqui é a Marina, da área de compras."], ["term": "Itajaí", "count": 2, "start": 66, "text": "O segundo lote sai do porto de Itajaí."], ["term": "Roadmap", "count": 1, "start": 95, "text": "Isso está no Roadmap do trimestre."]])
                terms.terms[2].on = false
                terms.busy = false
                let pick = NSWindow(contentViewController: NSHostingController(rootView: TermsSheet(model: terms, play: { _ in }, save: {}, close: {})))
                await save(pick, "挑专有名词" + suffix)
                pick.orderOut(nil)
                let extra = Meeting(["folder": first.folder, "name": first.name, "started": "2026-03-02T10:00:00", "duration": 141, "language": "pt", "has_audio": true,
                                     "note": "待补：翻译；我有 3 分钟有声音但没认出字，如果说的是别的语言，可以换语言重新识别",
                                     "summary": "## 一句话总结\n- 第一批 12 吨定在 3 月 15 日交付，运费双方各担一半。 [00:21]",
                                     "notes": [["start": 21, "time": "00:21", "text": "", "quote": "第一批 12 吨，3 月 15 日能到。"], ["start": 66, "time": "01:06", "text": "追加的数量会后再核对一次", "quote": ""]],
                                     "source": "room", "chapters": [["start": 0, "title": "首批数量和交期"], ["start": 36, "title": "预算和运费"], ["start": 92, "title": "合同由谁签"]],
                                     "talk": [["speaker": "对方 1", "seconds": 74, "share": 0.55], ["speaker": "我", "seconds": 41, "share": 0.3], ["speaker": "对方 2", "seconds": 20, "share": 0.15]],
                                     "paragraphs": [["speaker": "对方 1", "text": "Oi", "zh": "你好"], ["speaker": "我", "text": "你好"], ["speaker": "对方 2", "text": "Oi", "zh": "你好"]]])
                let before = detail.meeting
                detail.meeting = extra
                await save(main.window, "主窗口_笔记和时长" + suffix)
                detail.meeting = before
                let draft = DraftModel(folder: first.folder, kind: .email)
                draft.subject = "Próximos passos da reunião de hoje"
                draft.body = "Olá ___,\n\nObrigado pela reunião de hoje. Ficou combinado:\n\n1. Primeiro lote de 12 toneladas em 15 de março.\n2. Frete dividido meio a meio.\n3. Enviaremos o contrato até quarta-feira.\n\nAbraços,\n___"
                draft.meaning = "___ 您好：\n\n感谢今天的会议。我们谈定：\n1. 第一批 12 吨，3 月 15 日交付。\n2. 运费各付一半。\n3. 我们在周三前发出合同。"
                draft.check = ["15"]
                let sheet = NSWindow(contentViewController: NSHostingController(rootView: DraftSheet(model: draft) {}))
                await save(sheet, "起草邮件" + suffix)
                sheet.orderOut(nil)
                detail.newSpeakers = ["对方 1": "Marina"]
                detail.guesses = ["对方 1": (12, "Bom dia, aqui é a Marina, da área de compras.")]
                detail.guessNote = L("填好了 1 个，看过依据没问题再保存")
                let names = NSWindow(contentViewController: NSHostingController(rootView: RenameSheet(model: detail, library: library)))
                await save(names, "改名字" + suffix)
                names.orderOut(nil)
            }
            library.done = nil
        }
        library.overview.question = "上次谈到的交期是哪天？"
        library.page = .overview
        await save(main.window, "主窗口_问全部会议_空" + suffix)
        if let first = library.meetings.first {
            var item = OverviewModel.Item(title: "上次谈到的交期是哪天？")
            item.text = "- 第一批 12 吨定在 3 月 15 日交付。 [1]\n- 4 月底前再追加 20 吨，译文曾写成 22 吨，以录音为准。 [2]"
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
        transcript.assist.answer = "对方在等你确认下次会议的时间，提议周五上午 10 点。\n之前说了预算是 48,500 雷亚尔，不含运费。"
        library.page = .live
        await save(main.window, "主窗口_开会中" + suffix)
        live.recording = false
        main.window.orderOut(nil)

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
        settings.renameGlossary(L("新词库"), to: "示例供应商")
        settings.editGlossary("示例供应商", "Roadmap, Mike, 华东仓")
        settings.newWrong = "华东昌"
        settings.newRight = "华东仓"
        settings.addReplacement()
        settings.pane = .words
        await save(window.window, "设置_词库有内容" + suffix)
        settings.set("record_hotkey", "control+option+M")
        settings.pane = .general
        window.window.setContentSize(NSSize(width: 740, height: 1260))
        await save(window.window, "设置_通用_全部" + suffix)
        settings.pane = .services
        window.window.setContentSize(NSSize(width: 740, height: 1000))
        await save(window.window, "设置_服务_全部" + suffix)
        window.window.setContentSize(NSSize(width: 740, height: 600))
        settings.chooseSpeech("system")
        settings.set("language", "pt")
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
