// Controller 的界面部分：菜单栏、各个窗口、把会议状态翻译成屏幕上的内容。

import AppKit
import AVFoundation
import SwiftUI

extension Controller {
    // MARK: 字幕窗

    func buildWindow() {
        transcript.jots.onAdd = { [weak self] jot, saved in self?.jotted(jot, saved) }
        transcript.onRememberFix = { [weak self] fix in self?.rememberTermFix(fix) }
        library.wordsChanged = { [weak self] in self?.settings.model.reload() }
        panel = makeCaptionPanel()
        applyHideFromShare()
        watchCompact()
        watchHideFromShare()
    }

    private func makeCaptionPanel() -> CaptionPanel {
        let recap = { [weak self] in
            self?.showHistory()
            self?.transcript.assist.run(.recap)
        }
        let openMinutes = { [weak self] in
            guard let self else { return }
            self.transcript.mode = .minutes
            self.showHistory()
            if !self.transcript.minutes.hasContent, !self.transcript.minutes.busy {
                self.transcript.minutes.refresh(force: true)
            }
        }
        let actions = CaptionActions(transcript: { [weak self] in self?.showHistory() }, minutes: openMinutes, recap: recap, star: { [weak self] in self?.markMoment() },
                                     toggleShareHide: { [weak self] in self?.toggleHideFromShare() }, hide: { [weak self] in self?.toggleWindow() },
                                     stop: { [weak self] in self?.stopMeeting() }, settings: { [weak self] in self?.settings.show(pane: .services) },
                                     toggleCompact: { [weak self] in self?.toggleCompact() }, language: { [weak self] in self?.askLanguage() },
                                     languageFine: { [weak self] in self?.languageFine = true; self?.live.notice = nil })
        return CaptionPanel(live: live, prefs: prefs, actions: actions) { [weak self] in self?.captionClicked() }
    }

    /// 设置窗口里也能切精简模式，窗口高度跟着变。
    private func watchCompact() {
        withObservationTracking { _ = prefs.compact } onChange: { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.panel?.setHeight(compact: self.prefs.compact)
                self.compactItem?.state = self.prefs.compact ? .on : .off
                self.watchCompact()
            }
        }
    }

    private func watchHideFromShare() {
        withObservationTracking { _ = prefs.hideFromShare } onChange: { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.applyHideFromShare()
                self.watchHideFromShare()
            }
        }
    }

    func applyHideFromShare() {
        let hidden = prefs.hideFromShare
        let type: NSWindow.SharingType = hidden ? .none : .readOnly
        if !hidden, let old = panel, old.sharingType == .none {
            // macOS 窗口一旦设为 .none 就不能原位改回 .readOnly，需要原位置重建窗口才能恢复共享可见
            let visible = old.isVisible
            let frame = old.frame
            old.orderOut(nil)
            let fresh = makeCaptionPanel()
            fresh.setFrame(frame, display: true)
            if visible { fresh.orderFrontRegardless() }
            panel = fresh
        } else {
            panel?.sharingType = type
        }
        if !hidden, let old = transcriptPanel, old.panel.sharingType == .none {
            let visible = old.panel.isVisible
            let frame = old.panel.frame
            old.panel.orderOut(nil)
            let fresh = TranscriptPanel(live: live, model: transcript, hideFromShare: false)
            fresh.panel.setFrame(frame, display: true)
            if visible { fresh.show() }
            transcriptPanel = fresh
        } else {
            transcriptPanel?.panel.sharingType = type
        }
        AppWindow.hideFromShare = hidden
        hideShareItem?.state = hidden ? .on : .off
    }

    @objc func toggleHideFromShare() { prefs.hideFromShare.toggle() }

    private func captionClicked() {
        if recording { showHistory() }
    }

    /// 没在录音时，在字幕窗里说一件事。录音中不能盖住字幕，改成短暂的提示。
    func say(_ title: String, _ detail: String = "", _ tone: LiveState.Message.Tone = .plain, _ actions: [LiveState.Action] = []) {
        if recording { flash(detail.isEmpty ? title : L("{0}：{1}", title, detail)); return }
        live.message = LiveState.Message(title: title, detail: detail, tone: tone, actions: actions)
        panel?.orderFrontRegardless()
    }

    func flash(_ text: String, symbol: String? = nil) {
        flashUntil = Date().addingTimeInterval(6)
        live.notice = LiveState.Notice(text: text, symbol: symbol)
    }

    @objc func markMoment() {
        if recording { transcript.jots.star() } else { NSSound.beep() }
    }

    /// 记上了闪一下就行，没记上要多停一会儿。
    private func jotted(_ jot: JotModel.Jot, _ saved: Bool) {
        guard recording else { return }
        guard saved else { flash(L("没记上，请检查磁盘空间")); return }
        flashUntil = Date().addingTimeInterval(2)
        let stamp = clock(Int(jot.at))
        live.notice = .init(text: jot.text.isEmpty ? L("已标重点 {0}", stamp) : L("记下了 {0}", stamp), symbol: "star.fill")
    }

    @objc func toggleCompact() { prefs.compact.toggle() }

    @objc func toggleWindow() {
        guard let panel else { return }
        if panel.isVisible { panel.orderOut(nil) } else { panel.orderFrontRegardless() }
    }

    private func move(_ place: (NSRect, NSSize) -> NSPoint) {
        guard let panel else { return }
        let screen = (panel.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        panel.setFrameOrigin(place(screen, panel.frame.size))
        panel.saveFrame(usingName: CaptionPanel.autosave)
        panel.orderFrontRegardless()
    }
    @objc func moveTop() { move { s, w in NSPoint(x: s.midX - w.width / 2, y: s.maxY - w.height - 12) } }
    @objc func moveBottom() { move { s, w in NSPoint(x: s.midX - w.width / 2, y: s.minY + 40) } }

    // MARK: 其他窗口

    @objc func showHistory() {
        if transcriptPanel == nil { transcriptPanel = TranscriptPanel(live: live, model: transcript, hideFromShare: prefs.hideFromShare) }
        transcriptPanel?.show()
    }

    @objc func showSettings() { settings.show() }
    @objc func showWords() { settings.show(pane: .words) }

    @objc func showLibrary() {
        if mainWindow == nil {
            let actions = MainActions(begin: { [weak self] in self?.begin() }, stop: { [weak self] in self?.stopMeeting() },
                                      retry: { [weak self] in self?.retryUnfinished() }, settings: { [weak self] in self?.settings.show(pane: .services) },
                                      addPush: { [weak self] in self?.settings.show(pane: .push) },
                                      chooseLanguage: { [weak self] in self?.chooseFirstLanguage($0) })
            mainWindow = AppWindow(title: "Hearlate", size: NSSize(width: 1040, height: 700), minimum: NSSize(width: 780, height: 500), autosave: "HearlateMain",
                                   content: MainView(library: library, live: live, start: start, transcript: transcript, actions: actions))
            mainWindow?.onClose = { [weak self] in self?.library.detail?.player.pause() }
            settings.onClose = { [weak self] in self?.start.refresh() }
        }
        start.refresh()
        library.reload()
        mainWindow?.show()
    }

    /// 从菜单开始会议：主窗口开着就用它，否则只弹一个小窗。
    func showStart() {
        if let mainWindow, mainWindow.window.isVisible {
            library.page = .start
            mainWindow.show()
            return
        }
        if startWindow == nil {
            let form = StartForm(model: start, begin: { [weak self] in self?.begin() },
                                 settings: { [weak self] in self?.settings.show(pane: .services) },
                                 cancel: { [weak self] in self?.startWindow?.close() },
                                 prepare: { [weak self] about in
                                     self?.startWindow?.close()
                                     self?.showLibrary()
                                     self?.library.prepare(about)
                                 })
            startWindow = AppWindow(title: L("开始会议"), size: NSSize(width: 560, height: 660), minimum: NSSize(width: 480, height: 440), autosave: "", content: form)
            settings.onClose = { [weak self] in self?.start.refresh() }
        }
        start.refresh()
        startWindow?.show()
    }

    /// 准备页上点了「开始录音」。
    func begin() {
        selectedGlossary = start.glossaryChoice
        extraTerms = start.extra
        nextRoom = start.room
        let name = start.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let go = { [weak self] in
            guard let self else { return }
            self.startWindow?.close()
            self.startMeeting(name: name)
            if self.recording { self.start.clear() }
        }
        if start.microphone == .authorized { go() } else {
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                DispatchQueue.main.async { if ok { go() } else { self.start.refresh() } }
            }
        }
    }

    // MARK: 提醒录音和快捷键

    func watchForMeetings() {
        detector.onChange = { [weak self] in self?.meetingSeen($0) }
        start.showRoute = { [weak self] route in
            self?.settings.show(pane: .services)
            self?.settings.model.chooseRoute(route)
        }
        settings.model.onChange = { [weak self] key in
            if ["credentials", "service_route", "free_translator", "target_language", "live_asr", "final_asr", "chat_provider"].contains(key) { self?.start.refresh() }
            if key == "detect_meetings" { self?.switchDetector() }
            if key == "live_minutes" { self?.transcript.minutes.autoUpdate = Config.load().raw["live_minutes"] as? Bool ?? true }
            if key == "push" { self?.library.refreshPush() }
            if key == "audio" { self?.library.audioDropped() }
            if key == "ui_language" || key == "target_language" { self?.endLanguagePrompt() }   // 在设置里选过，就不用再问
            if key == "ui_language" { self?.applyLanguageChange() }
            if key == "check_updates" { Updates.shared.start() }
        }
        settings.model.useHotKey = { [weak self] which, combo in
            HotKeys.shared.set(which.rawValue, combo) { if which == .record { self?.hotKeyPressed() } else { self?.markMoment() } }
        }
        switchDetector()
        for which in SettingsModel.HotKey.allCases where !(settings.model.useHotKey?(which, settings.model.hotKey(which)) ?? true) {
            log("hotkey taken by another app: \(which.rawValue)")
        }
    }

    private func switchDetector() {
        if Config.load().raw["detect_meetings"] as? Bool == true { detector.start() } else { detector.stop() }
    }

    private func hotKeyPressed() {
        if recording { stopMeeting(); return }
        start.refresh()
        if start.ready { begin() } else { showStart() }
    }

    /// 第一次打开时在主窗口选了语言：界面和译文一起换。空着是关掉入口，保持简体中文。
    func chooseFirstLanguage(_ language: UILanguage?) {
        endLanguagePrompt()
        guard let language else { return }
        settings.model.set("target_language", language.targetLanguage)
        settings.model.set("ui_language", language.rawValue)
    }

    private func endLanguagePrompt() {
        guard AppLanguage.shared.askLanguage else { return }
        AppLanguage.shared.askLanguage = false
        Config.set("choose_language", false)
    }

    /// 切换界面语言后立刻更新菜单、窗口标题和缓存文案。
    func applyLanguageChange() {
        AppLanguage.shared.refresh()
        buildMainMenu()
        if statusItem != nil { rebuildStatusMenu() }
        startWindow?.window.title = L("开始会议")
        transcriptPanel?.updateTitle()
        settings.updateTitle()
        start.refresh()
        if recording { showLanguages(Config.load(), spoken: language) }
        if library.loaded { library.reload() }
    }

    /// 只提醒，不自动开始，也不自动结束。
    func meetingSeen(_ change: MeetingWatch.Change) {
        switch change {
        case .began(let name):
            meetingGone = nil
            guard !recording else { return }
            let hide = { [weak self] in
                self?.live.message = nil
                self?.panel?.orderOut(nil)
            }
            say(name == MeetingWatch.browser ? L("浏览器在用麦克风，要录这场会议吗？") : L("「{0}」在开会，要录音吗？", MeetingWatch.displayName(name)),
                L("点了才会开始录。请先取得参会者同意。"), .question, [
                .init(L("开始录音")) { [weak self] in hide(); self?.hotKeyPressed() },
                .init(L("不录"), hide),
                .init(L("以后不提醒")) { [weak self] in hide(); self?.settings.model.set("detect_meetings", false) },
            ])
        case .ended(let name):
            if recording { meetingGone = name } else if live.message?.tone == .question {
                live.message = nil
                panel?.orderOut(nil)
            }
        }
    }

    // MARK: 会议状态

    func meetingStarted(_ config: Config) {
        meetingGone = nil
        live.message = nil
        live.notice = nil
        flashUntil = .distantPast
        live.recording = true
        live.room = room
        live.seconds = 0
        live.level = 0
        live.ready = workerReady
        showLanguages(config, spoken: language)
        live.assisted = Services.canTranslate(config)
        transcript.assist.directory = live.assisted ? recordingDir : nil
        transcript.minutes.begin(live.assisted ? recordingDir : nil)
        transcript.jots.begin(recordingDir, at: startedAt)
        library.page = .live
        startItem.title = L("结束会议")
        historyItem?.isEnabled = true
        markItem?.isEnabled = true
        updateStatusIcon()
        panel?.orderFrontRegardless()
    }

    private func showLanguages(_ config: Config, spoken: String) {
        let target = config.string("target_language")
        live.translated = !Services.sameLanguage(spoken, target) && translator != nil
        let source = spoken == "auto" ? L("自动识别") : Services.languageName(spoken)
        live.languages = live.translated ? "\(source) → \(Services.languageName(target))" : source
    }

    /// 识别自己换了语言。原来说的就是译文那种语言时没有备翻译，这时补上。
    func heardLanguage(_ code: String) {
        let config = Config.load()
        if translator == nil { translator = LiveSources.translator(config, language: code, terms: terms) }
        showLanguages(config, spoken: code)
        flash(L("听到的是{0}，字幕已经换过去", Services.languageName(code)), symbol: "globe")
        render()
    }

    /// 在鼠标的位置弹出语言列表，和菜单栏里的是同一份。
    private func askLanguage() { languageMenu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) }

    func changeLanguage(_ code: String) {
        guard recording, code != language, let worker else { return }
        let config = Config.load()
        language = code
        languageFine = false
        translator = LiveSources.translator(config, language: code, terms: terms)
        // 前面已经认出过字，说明这场不止一种语言，会后整理时让它自己分辨
        var meta = readMeta(recordingDir)
        meta["language"] = finals.isEmpty ? code : "auto"
        writeMeta(meta)
        worker.change(to: LiveSources.router(config, language: code, terms: terms))
        showLanguages(config, spoken: code)
        flash(L("会议语言换成「{0}」，刚才没认出来的会重听", code == "auto" ? L("自动识别") : Services.languageName(code)), symbol: "globe")
        log("language changed to \(code)")
    }

    func meetingEnded() {
        live.recording = false
        transcript.assist.end()
        transcript.minutes.end()
        transcript.jots.end()
        markItem?.isEnabled = false
        live.notice = nil
        live.level = 0
        if library.page == .live { library.page = .start }
        startItem.title = L("开始会议…")
        updateStatusIcon()
    }

    func tick() {
        guard recording else { return }
        let seconds = Int(Date().timeIntervalSince(startedAt))
        let main = room ? micWriter : systemWriter
        let (level, heard) = writeQueue.sync { (main?.level ?? 0, main?.heardAnything ?? false) }
        let bars = LevelScale.bars(level)
        if live.level != bars { live.level = bars }
        guard live.seconds != seconds || seconds == 0 else { return }
        live.seconds = seconds
        updateStatusIcon()

        let trouble = worker?.hasTrouble == true
        let engine = trouble ? "" : (worker?.state ?? "")
        if live.engine != engine { live.engine = engine }
        guard Date() > flashUntil else { return }
        var notice: LiveState.Notice?
        if let text = worker?.troubleNotice { notice = .init(text: text, settings: worker?.keyIssue == true) }
        else if let name = meetingGone { notice = .init(text: L("「{0}」已经不用麦克风了，会议结束了吗？", MeetingWatch.displayName(name)), stop: true) }
        else if watch.stuck, !languageFine {
            let text = language == "auto"
                ? L("听到有人说话，但一直没认出字。指定会议语言，可能会好些")
                : L("听到有人说话，但一直没认出字。会议语言选的是「{0}」，对吗？", Services.languageName(language))
            notice = .init(text: text, language: true)
        }
        else if seconds >= 20, !heard { notice = .init(text: room ? L("还没收到麦克风的声音。请检查麦克风有没有选对、是不是静音了") : L("还没收到电脑里的声音。请确认会议软件在出声，并允许 Hearlate 录制系统音频")) }
        else if let text = (translator as? CheckedTranslator)?.problem { notice = .init(text: text, settings: true) }
        else if translator == nil, !Services.sameLanguage(language, Config.load().string("target_language")) {
            let config = Config.load()
            let why = FreeRoute.on(config) ? FreeTranslator.chosen(config).problem(language: language, target: config.string("target_language")) : nil
            notice = .init(text: why ?? L("没有翻译密钥，只显示原文"), settings: true)
        }
        if live.notice != notice { live.notice = notice }
    }

    /// 屏幕上放最近几句：已定稿的、正在翻译的，最后是对方还在说的那句。
    func render() {
        guard recording else { return }
        let translated = live.translated || translator != nil
        var rows: [LiveState.Row] = []
        for i in finals.indices.suffix(max(4, finals.count - nextCommit + 2)).suffix(8) {
            let line = finals[i]
            func row(_ text: String, _ kind: LiveState.Row.Kind) {
                var made = LiveState.Row(id: i, text: text, kind: kind)
                made.calibrated = line.calibrated
                if kind == .done, translated, !line.check.isEmpty { (made.check, made.source) = (line.check, line.source) }
                rows.append(made)
            }
            let ready = i < nextCommit ? line.zh ?? "" : pendingResults[i] ?? ""
            if !translated { row(line.source, .done) }
            else if !ready.isEmpty { row(ready, .done) }
            else if i < nextCommit || pendingResults[i] != nil { row(line.source, .untranslated) }
            else if let text = streaming[i], text.count >= line.draft.count { row(text, .draft) }
            else if !line.draft.isEmpty { row(line.draft, .draft) }
            else { row("", .waiting) }
        }
        if !partialText.isEmpty {
            // 编号接着往下排，这句定稿后还是同一行，不会闪
            let drafts = translated && translator?.translatesDrafts != false   // 不翻半句的服务，先显示原文
            rows.append(.init(id: finals.count, text: drafts ? partialZh : partialText,
                              kind: drafts && partialZh.isEmpty ? .waiting : .draft))
        }
        if live.rows != rows { live.rows = rows }
        let source = partialText.isEmpty ? finals.last?.source ?? "" : partialText
        if live.source != source { live.source = source }
    }

    // MARK: 会后整理

    func finalizing(_ step: String) {
        live.finalizing = step
        finalizeItem.isHidden = false
        finalizeItem.title = L("正在整理：{0}", step)
        updateStatusIcon()
        guard !recording, live.message?.tone != .question else { return }
        let hide = LiveState.Action(L("先隐藏")) { [weak self] in self?.panel?.orderOut(nil) }
        // 用户隐藏之后，进度更新不能再把窗口弹出来
        if live.message?.tone == .busy { live.message?.detail = step } else { say(L("正在整理会议记录"), step, .busy, [hide]) }
    }

    func finalized(_ folder: String) {
        library.reload()
        start.refresh()
        guard !recording else { return }
        say(L("会议记录整理好了"), (folder as NSString).lastPathComponent, .good, [
            .init(L("查看")) { [weak self] in self?.openMeeting(folder) },
            .init(L("在访达中打开")) { [weak self] in
                NSWorkspace.shared.open(URL(fileURLWithPath: folder))
                self?.panel?.orderOut(nil)
            },
        ])
    }

    func finalizeFailed(_ reason: String, folder: String?) {
        library.reload()
        guard !recording else { return }
        var actions = [LiveState.Action(L("重新整理")) { [weak self] in self?.retryUnfinished() }]
        if let folder { actions.append(.init(L("先看已有的")) { [weak self] in self?.openMeeting(folder) }) }
        actions.append(.init(L("关闭")) { [weak self] in self?.panel?.orderOut(nil) })
        say(L("会议记录没整理完"), L("{0}。录音还在", reason), .problem, actions)
    }

    func openMeeting(_ folder: String) {
        panel?.orderOut(nil)
        showLibrary()
        library.page = .meeting(folder)
    }

    // MARK: 菜单栏

    func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        if button.image == nil {
            button.image = StatusIcon.image
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        }
        button.title = recording ? " " + clock(live.seconds) : live.finalizing != nil ? " " + L("整理中") : ""
        button.contentTintColor = recording ? .systemRed : nil
        button.toolTip = recording ? L("Hearlate 正在录音") : "Hearlate"
        button.setAccessibilityLabel(recording ? L("Hearlate，正在录音") : "Hearlate")
    }

    func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        rebuildStatusMenu()
    }

    func rebuildStatusMenu() {
        let historyEnabled = historyItem?.isEnabled ?? false
        let finalizeHidden = finalizeItem?.isHidden ?? true
        let finalizeTitle = finalizeItem?.title ?? ""
        let openHidden = openResultItem?.isHidden ?? (lastResultFolder == nil)
        let menu = NSMenu()
        menu.autoenablesItems = false
        startItem = menu.addItem(withTitle: recording ? L("结束会议") : L("开始会议…"), action: #selector(toggleMeeting), keyEquivalent: "")
        historyItem = menu.addItem(withTitle: L("回看本场字幕"), action: #selector(showHistory), keyEquivalent: "")
        historyItem?.isEnabled = recording || historyEnabled
        markItem = menu.addItem(withTitle: L("标重点"), action: #selector(markMoment), keyEquivalent: "")
        markItem?.isEnabled = recording
        menu.addItem(.separator())

        menu.addItem(withTitle: L("会议记录…"), action: #selector(showLibrary), keyEquivalent: "")
        finalizeItem = menu.addItem(withTitle: finalizeTitle, action: nil, keyEquivalent: "")
        finalizeItem.isEnabled = false
        finalizeItem.isHidden = finalizeHidden
        openResultItem = menu.addItem(withTitle: L("查看刚整理好的会议"), action: #selector(openLastResult), keyEquivalent: "")
        openResultItem.isHidden = openHidden
        retryItem = menu.addItem(withTitle: "", action: #selector(retryUnfinished), keyEquivalent: "")
        retryItem.isHidden = true
        menu.addItem(.separator())

        languageMenu.removeAllItems()
        for choice in Services.meetingLanguages {
            let item = languageMenu.addItem(withTitle: choice.name, action: #selector(pickLanguage(_:)), keyEquivalent: "")
            item.representedObject = choice.code
            item.target = self
        }
        languageMenu.delegate = self
        menu.setSubmenu(languageMenu, for: menu.addItem(withTitle: L("会议语言"), action: nil, keyEquivalent: ""))
        menu.addItem(withTitle: L("词库…"), action: #selector(showWords), keyEquivalent: "")

        let captions = NSMenu()
        captions.addItem(withTitle: L("显示或隐藏"), action: #selector(toggleWindow), keyEquivalent: "")
        compactItem = captions.addItem(withTitle: L("精简模式"), action: #selector(toggleCompact), keyEquivalent: "")
        compactItem?.state = prefs.compact ? .on : .off
        hideShareItem = captions.addItem(withTitle: L("屏幕共享时隐藏窗口"), action: #selector(toggleHideFromShare), keyEquivalent: "")
        hideShareItem?.state = prefs.hideFromShare ? .on : .off
        captions.addItem(.separator())
        captions.addItem(withTitle: L("移到屏幕顶部"), action: #selector(moveTop), keyEquivalent: "")
        captions.addItem(withTitle: L("移到屏幕底部"), action: #selector(moveBottom), keyEquivalent: "")
        for item in captions.items { item.target = self }
        menu.setSubmenu(captions, for: menu.addItem(withTitle: L("字幕窗"), action: nil, keyEquivalent: ""))
        menu.addItem(.separator())

        updateItem = menu.addItem(withTitle: "", action: #selector(openUpdatePage), keyEquivalent: "")
        menu.addItem(withTitle: L("设置…"), action: #selector(showSettings), keyEquivalent: ",")
        menu.addItem(withTitle: L("退出 Hearlate"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for item in menu.items where item.action != nil && item.action != #selector(NSApplication.terminate(_:)) { item.target = self }
        statusItem.menu = menu
        refreshRetryItem()
        refreshUpdateItem()
        updateStatusIcon()
    }

    /// 有新版时菜单里多一行，点了打开下载页。
    func refreshUpdateItem() {
        let version = Updates.shared.notice
        updateItem?.isHidden = version == nil
        updateItem?.title = version.map { L("下载新版本 {0}…", $0) } ?? ""
    }

    @objc func openUpdatePage() { Updates.shared.openPage() }

    /// 有窗口打开时显示在屏幕顶上。没有它，输入框里的 ⌘V、⌘C、⌘A 都不起作用。
    func buildMainMenu() {
        let main = NSMenu()
        let app = NSMenu(title: "Hearlate"), file = NSMenu(title: L("文件")), edit = NSMenu(title: L("编辑")), window = NSMenu(title: L("窗口"))
        app.addItem(withTitle: L("设置…"), action: #selector(showSettings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: L("隐藏 Hearlate"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: L("退出 Hearlate"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        file.addItem(withTitle: L("开始或结束会议"), action: #selector(toggleMeeting), keyEquivalent: "n").target = self
        file.addItem(withTitle: L("导入录音…"), action: #selector(importRecording), keyEquivalent: "o").target = self
        file.addItem(.separator())
        file.addItem(withTitle: L("关闭窗口"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        edit.addItem(withTitle: L("撤销"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: L("重做"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: L("剪切"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L("拷贝"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("粘贴"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L("全选"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        window.addItem(withTitle: L("最小化"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: L("会议记录"), action: #selector(showLibrary), keyEquivalent: "0").target = self
        for menu in [app, file, edit, window] { main.addItem(withTitle: menu.title, action: nil, keyEquivalent: "").submenu = menu }
        NSApp.mainMenu = main
        NSApp.windowsMenu = window
    }

    @objc func importRecording() { showLibrary(); library.chooseImport() }

    @objc func pickLanguage(_ sender: NSMenuItem) {
        guard let code = sender.representedObject as? String else { return }
        guard recording else { start.setLanguage(code); return }
        var next = Config.load()
        next.raw["language"] = code
        // 比如用 Mac 自带识别，但这种语言的语音包还没下载
        guard SettingsWindow.canRecognize(next) else { flash(L("现在的识别服务用不了{0}，请到设置里看看", sender.title)); return }
        start.setLanguage(code)
        changeLanguage(code)
    }

    @objc func openLastResult() { if let folder = lastResultFolder { openMeeting(folder) } }
}

/// 语言也能在别处改，打开菜单时再打勾。
extension Controller: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        let current = recording ? language : Config.load().language
        for item in menu.items { item.state = item.representedObject as? String == current ? .on : .off }
    }
}

/// 菜单栏图标：左边声波，右边两行字，跟应用图标一致。
enum StatusIcon {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { _ in
            NSColor.black.setFill()
            for (x, height) in [(1.0, 5.0), (4.0, 11.0), (7.0, 7.0)] {
                NSBezierPath(roundedRect: NSRect(x: x, y: 8 - height / 2, width: 1.8, height: height), xRadius: 0.9, yRadius: 0.9).fill()
            }
            for (y, width) in [(9.4, 9.0), (4.8, 6.0)] {
                NSBezierPath(roundedRect: NSRect(x: 10.6, y: y, width: width, height: 1.8), xRadius: 0.9, yRadius: 0.9).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Hearlate"
        return image
    }()
}
