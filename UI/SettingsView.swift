// 设置窗口：服务、字幕、词库、发到群里、通用。改了就存，只有密钥要点「保存」。

import AppKit
import Observation
import SwiftUI

// MARK: - 数据

@MainActor @Observable
final class SettingsModel {
    enum Pane: String, CaseIterable, Identifiable {
        case services = "服务", captions = "字幕", words = "词库", push = "发到群里", general = "通用"
        var id: String { rawValue }
        var title: String {
            switch self {
            case .services: L("服务")
            case .captions: L("字幕")
            case .words: L("词库")
            case .push: L("发到群里")
            case .general: L("通用")
            }
        }
        var symbol: String {
            switch self {
            case .services: "key"
            case .captions: "captions.bubble"
            case .words: "character.book.closed"
            case .push: "paperplane"
            case .general: "gearshape"
            }
        }
    }

    enum Check: Equatable { case none, busy(String), good(String), bad(String) }

    var pane = Pane.services
    var hint: String?
    private(set) var config = Config.load()
    var saveFailed = false
    var onChange: ((String) -> Void)?

    // 快捷键
    var useHotKey: ((HotKey, KeyCombo?) -> Bool)?      // 向系统登记，被别的应用占了时返回 false
    private(set) var capturing: HotKey?
    var hotKeyNote: String?
    private var monitor: Any?

    // 密钥：按钥匙串服务名记，识别和翻译用同一家时只填一次
    var typed: [String: String] = [:]
    private(set) var saved: Set<String> = []
    var checks: [String: Check] = [:]
    var models: [String: [String]] = [:]

    /// 还没填对的服务地址。填对了才写进配置，免得半截地址让配置失效。
    private(set) var addresses: [String: String] = [:]

    // 服务页的排版：打开页面或换服务商时定下来，填的过程中不跟着跳。里面放的是 "speech"、"chat"
    var advanced: Set<String> = []                     // 哪几块「高级」是展开的
    private(set) var pinned: Set<String> = []          // 哪几块改过服务地址，要在「高级」里露出来
    var splitModels = false                            // 没有默认模型的翻译服务：三个模型分开填

    // 本机识别
    let installer = LocalInstaller()
    var installText = ""
    var localReady = false

    // Mac 自带识别的语音包：语言 → installed 或 supported。系统太旧时是空的
    private(set) var packs: [String: String] = [:]
    var packNote: String?
    var packFailed = false

    // 发到群里：哪几项存好了，按钥匙串服务名记
    private(set) var pushSaved: Set<String> = []
    var pushOpen: String?

    // 词库
    var glossaries: [String: String] = [:]
    var selected: String?
    var replacements: [String: String] = [:]   // 认错的写法 → 正确写法
    var newWrong = ""
    var newRight = ""
    var templates: [SummaryTemplate] = []

    init() {
        installer.onChange = { [weak self] text in
            self?.installText = text
            self?.localReady = Paths.localReady
        }
    }

    func reload() {
        config = Config.load()
        localReady = Paths.localReady
        glossaries = Glossary(config).profiles
        replacements = config.raw["replacements"] as? [String: String] ?? [:]
        if let selected, glossaries[selected] == nil { self.selected = nil }
        refreshKeys()
        arrange("speech")
        arrange("chat")
        refreshPacks()
        refreshPush()
        refreshRecordings()
        audioNote = nil
        if templates.isEmpty {
            Task {
                let result = try? await Backend.run(["templates"])
                templates = (result?["templates"] as? [[String: String]] ?? []).map {
                    SummaryTemplate(id: $0["id"] ?? "", name: $0["name"] ?? "", description: $0["description"] ?? "")
                }
            }
        }
    }

    func set(_ key: String, _ value: Any) {
        saveFailed = !Config.set(key, value)
        config = Config.load()
        if !saveFailed { onChange?(key) }
    }

    // MARK: 录音占的空间

    struct Recording { let folder: String; let started: Date; let bytes: Int64 }
    var recordings: [Recording]?          // 空着是还没查完
    var audioNote: String?
    var clearing = false
    @ObservationIgnored var confirmClear: (String, String) -> Bool = { title, detail in
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: L("移走录音"))
        alert.addButton(withTitle: L("取消"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    func refreshRecordings() {
        Task {
            guard let result = try? await Backend.run(["storage"]) else { return }
            recordings = (result["meetings"] as? [[String: Any]] ?? []).compactMap { j in
                (j["folder"] as? String).map { Recording(folder: $0, started: MeetingBrief.date(j["started"] as? String ?? ""), bytes: (j["bytes"] as? NSNumber)?.int64Value ?? 0) }
            }
        }
    }

    /// 日期不明的不算旧录音，免得误清。
    func recordings(olderThan days: Int, now: Date = Date()) -> [Recording] {
        let before = now.addingTimeInterval(-Double(days) * 86400)
        return (recordings ?? []).filter { $0.started != .distantPast && $0.started < before }
    }

    /// 只清点头时看到的那几场，不让后端按天数再算一遍。
    func clearRecordings(_ old: [Recording], _ title: String) {
        let size = fileSize(old.reduce(0) { $0 + $1.bytes })
        let prompt = old.count == 1 ? L("把{0}的 1 场录音移到废纸篓？", title) : L("把{0}的 {1} 场录音移到废纸篓？", title, old.count)
        let detail = L("一共 {0}。全文、译文和纪要都留着，但这些会议以后不能回听，也不能重新识别。清空废纸篓之前能找回来。", size)
        guard !old.isEmpty, !clearing, confirmClear(prompt, detail) else { return }
        clearing = true
        Task {
            do {
                let result = try await Backend.run(["drop-audio", "--"] + old.map(\.folder))
                let count = (result["folders"] as? [String])?.count ?? 0
                let bytes = fileSize(result["bytes"])
                audioNote = count == 1 ? L("已把 1 场的录音（{0}）移到废纸篓，清空后才腾出空间", bytes)
                    : L("已把 {0} 场的录音（{1}）移到废纸篓，清空后才腾出空间", count, bytes)
            } catch { audioNote = error.localizedDescription }
            clearing = false
            refreshRecordings()
            onChange?("audio")
        }
    }

    // MARK: 日历

    var calendarNote: String?
    var askCalendar: () async -> Bool = MeetingCalendar.ask

    /// 打开时才请求权限，没给就不打开。
    func useCalendar(_ on: Bool) {
        calendarNote = nil
        guard on else { return set("use_calendar", false) }
        Task {
            if await askCalendar() { set("use_calendar", true) } else {
                calendarNote = L("没有读日历的权限。请在「系统设置」的「隐私与安全性」里，给 Hearlate 打开「日历」的完全访问。")
            }
        }
    }

    // MARK: 快捷键

    enum HotKey: String, CaseIterable { case record = "record_hotkey", mark = "mark_hotkey" }

    func hotKey(_ which: HotKey) -> KeyCombo? { KeyCombo(config.string(which.rawValue)) }

    /// 等用户按下想用的键。期间先停用原来那组，免得按到就开始录音。
    func captureHotKey(_ which: HotKey) {
        if capturing != nil { stopCapture() }
        capturing = which
        hotKeyNote = nil
        _ = useHotKey?(which, nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.capturing != nil else { return event }
            if event.keyCode == 53 { self.stopCapture() } else { self.take(KeyCombo(event)) }   // 53 是 Esc
            return nil
        }
    }

    func take(_ combo: KeyCombo?) {
        guard let which = capturing else { return }
        guard let combo else { hotKeyNote = L("要带上 ⌃、⌥ 或 ⌘ 里的一个"); return }
        guard !HotKey.allCases.contains(where: { $0 != which && hotKey($0) == combo }) else { hotKeyNote = L("{0} 已经用在另一个快捷键上了", combo.symbols); return }
        guard useHotKey?(which, combo) ?? true else { hotKeyNote = L("{0} 被别的应用占用了，换一组试试", combo.symbols); return }
        set(which.rawValue, combo.text)
        endCapture()
    }

    func stopCapture() {
        guard let which = capturing else { return }
        endCapture()
        _ = useHotKey?(which, hotKey(which))
    }

    private func endCapture() {
        capturing = nil
        hotKeyNote = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    func clearHotKey(_ which: HotKey) {
        stopCapture()
        _ = useHotKey?(which, nil)
        set(which.rawValue, "")
    }

    func text(_ key: String) -> Binding<String> {
        Binding(get: { self.config.string(key) }, set: { self.set(key, $0) })
    }
    func flag(_ key: String) -> Binding<Bool> {
        Binding(get: { self.config.raw[key] as? Bool ?? false }, set: { self.set(key, $0) })
    }

    func address(_ key: String) -> Binding<String> {
        Binding(get: { self.addresses[key] ?? self.config.string(key) }, set: { text in
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if clean.isEmpty || Services.validAddress(clean) {
                self.addresses[key] = nil
                self.set(key, clean)
            } else { self.addresses[key] = text }
        })
    }

    // MARK: 服务商

    static let chatModelKeys = ["live_model", "final_model", "summary_model"]

    /// 已经选了免费时即使语音组件暂时不可用也不自动切换到云端。
    var route: ServiceRoute { ServiceRoute.written(config) }

    func chooseRoute(_ route: ServiceRoute) {
        guard route != .free || ServiceRoute.supportsFree else { return }
        guard route != self.route, checking == nil else { return }
        cancelCheck()
        set("service_route", route.rawValue)
        customize = false
        refreshKeys()
        arrange("speech")
        arrange("chat")
    }

    var chat: Endpoint? { Services.chat(config, role: .live) }
    var speech: Endpoint? { Services.speech(config, stage: .live) }
    /// 会后识别另外选了一家时（只能在 config.json 里这样设），页面上要单独列出来。
    var finalSpeech: Endpoint? {
        config.string("final_asr") == config.liveASR ? nil : Services.speech(config, stage: .final)
    }

    /// 翻译和识别用同一个密钥时，上面填过就不再要第二遍。
    func sharesKey(_ endpoint: Endpoint) -> Bool {
        [speech, finalSpeech].compactMap { $0 }.contains { !$0.onDevice && $0.keyService == endpoint.keyService }
    }

    /// 旧的地址和模型名属于上一家，要一起清掉。
    func chooseChat(_ id: String) {
        guard id != Services.chatProvider(config)?.id else { return }
        for key in ["chat_base_url", "chat_key_service"] + Self.chatModelKeys { set(key, "") }
        addresses["chat_base_url"] = nil
        set("chat_provider", id)
        refreshKeys()
        arrange("chat")
    }

    func chooseSpeech(_ id: String) {
        guard id != config.liveASR else { return }
        for key in ["stt_model", "stt_live_model", "stt_base_url"] { set(key, "") }
        addresses["stt_base_url"] = nil
        set("live_asr", id)
        set("final_asr", id)
        refreshKeys()
        arrange("speech")
    }

    /// 在「快速连接」里切换一条龙服务商：识别和翻译同时切到同一家，清掉自定义地址和模型。
    func chooseStandard(_ id: String) {
        guard checking == nil, Services.standardProviders.contains(where: { $0.id == id }) else { return }
        if Services.standardProvider(config)?.id == id {
            customize = false
            return
        }
        for key in ["chat_base_url", "stt_base_url", "chat_key_service", "keychain_service",
                    "stt_model", "stt_live_model", "fallback_provider"] + Self.chatModelKeys {
            if !config.string(key).isEmpty { set(key, "") }
        }
        addresses["chat_base_url"] = nil
        addresses["stt_base_url"] = nil
        set("live_asr", id)
        set("final_asr", id)
        set("chat_provider", id)
        customize = false
        refreshKeys()
        arrange("speech")
        arrange("chat")
    }

    /// 用户改过模型或地址的，「高级」先展开，免得以为设置丢了。
    private func arrange(_ kind: String) {
        let chat = kind == "chat"
        let provider = chat ? Services.chatProvider(config) : Services.speechProvider(config, stage: .live)
        let address = !config.string(chat ? "chat_base_url" : "stt_base_url").isEmpty
        if address { pinned.insert(kind) } else { pinned.remove(kind) }
        let hasDefaults = !(provider?.needsModel(chat ? "live_model" : "model") ?? false)
        let models = chat ? (hasDefaults ? Self.chatModelKeys : []) : (hasDefaults ? ["stt_model", "stt_live_model"] : ["stt_live_model"])
        let changed = models.contains { !config.string($0).isEmpty }
        // 要自己填地址的服务，地址本来就显示在外面
        let hidden = address && !(provider.map { $0.text("base_url").isEmpty || $0.keyOptional } ?? true)
        if changed || hidden { advanced.insert(kind) } else { advanced.remove(kind) }
        if chat { splitModels = Set(Self.chatModelKeys.map(config.string)).count > 1 }
    }

    func refreshKeys() {
        let endpoints = [chat, speech, finalSpeech].compactMap { $0 }.filter { !$0.keyService.isEmpty }
        saved = Set(endpoints.filter { Keychain.has(service: $0.keyService, env: $0.env) }.map(\.keyService))
    }

    /// 密钥换了，用这个密钥的几处旧测试结果都不作数。
    private func forgetChecks(_ keyService: String) {
        for p in Services.standardProviders where p.text("key_service") == keyService { checks["standard" + p.id] = nil }
        for e in [speech, finalSpeech].compactMap({ $0 }) where e.keyService == keyService { checks["speech" + e.id] = Check.none }
        if let chat, chat.keyService == keyService { checks["chat" + chat.id] = Check.none }
    }

    /// 只在用户改过地址时带给后端。按这次调用实际用的地址带，免得把密钥发到另一家的自定义地址。
    func addressArgument(_ endpoint: Endpoint, kind: String) -> [String] {
        let preset = (kind == "chat" ? Services.chatProviders : Services.speechProviders)
            .first { $0.id == endpoint.id }?.text("base_url")
        return endpoint.baseURL.isEmpty || endpoint.baseURL == preset ? [] : ["--base-url=" + endpoint.baseURL]
    }

    private(set) var checking: Task<Void, Never>?
    var customize = false

    func cancelCheck() {
        checking?.cancel()
        checking = nil
        checks = checks.filter { if case .busy = $0.value { return false }; return true }
        for service in Services.chatProviders + Services.speechProviders { typed[service.text("key_service")] = nil }
        for endpoint in [speech, chat].compactMap({ $0 }) { typed[endpoint.keyService] = nil }
    }

    /// 候选密钥只用于本次验证。用户取消或验证失败时保留原密钥。
    func saveAndCheck(_ endpoint: Endpoint, kind: String) {
        guard checking == nil else { return }
        let isStandard = kind == "standard" && Services.standard(config)
        let id = kind + endpoint.id
        let text = typed[endpoint.keyService] ?? ""
        let candidate = Keychain.clean(text)
        if !text.isEmpty && candidate == nil {
            checks[id] = .bad(L("这不像密钥，里面有空格或中文，请重新复制"))
            return
        }
        if candidate != nil && Paths.env(endpoint.env) != nil {
            checks[id] = .bad(L("正在使用环境变量 {0}，请先移除它再更换密钥", endpoint.env))
            return
        }
        let key = candidate ?? Services.key(endpoint)
        guard endpoint.keyOptional || key != nil else { checks[id] = .bad(L("请先粘贴密钥")); return }
        guard addresses[kind == "chat" ? "chat_base_url" : "stt_base_url"] == nil else { checks[id] = .bad(L("服务地址还没填对")); return }
        guard !endpoint.baseURL.isEmpty else { checks[id] = .bad(L("请先填服务地址")); return }
        // 翻译这一家还要写纪要，三个模型缺一个都不算可以用
        let complete = kind == "chat"
            ? [Services.Role.live, .final, .summary].allSatisfy { Services.chat(config, role: $0)?.model.isEmpty == false }
            : !endpoint.model.isEmpty
        guard complete else { checks[id] = .bad(L("请先选一个模型")); return }
        checks[id] = .busy(L("正在连接…"))
        var arguments = ["check", "--kind", kind, "--provider", endpoint.id, "--model=" + endpoint.model]
        if key != nil { arguments.append("--key-stdin") }
        arguments += addressArgument(endpoint, kind: kind)
        checking = Task {
            defer { if !Task.isCancelled { checking = nil } }
            do {
                let message: String
                if isStandard, let key, let endpoint = speech {
                    message = try await verifyStandard(endpoint, key)
                } else {
                    let result = try await Backend.run(arguments, checkKey: key)
                    message = result["message"] as? String ?? L("可以用")
                }
                try Task.checkCancellation()
                if let candidate, !Keychain.save(candidate, service: endpoint.keyService) {
                    checks[id] = .bad(L("没能存进钥匙串，请解锁钥匙串后重试"))
                    return
                }
                typed[endpoint.keyService] = nil
                if candidate != nil { forgetChecks(endpoint.keyService) }
                refreshKeys()
                checks[id] = .good(message)
                onChange?("credentials")
            } catch {
                if !Task.isCancelled { checks[id] = .bad(error.localizedDescription) }
            }
        }
    }

    var verifyStandard: (Endpoint, String) async throws -> String = { endpoint, key in
        let result = try await Backend.run(["check-standard", "--provider", endpoint.id], checkKey: key)
        guard result["ok"] as? Bool == true else { throw BackendError(message: L("操作没有完成")) }
        try await SpeechDialects.checkConnection(endpoint, key: key)
        let sample = result["sample"] as? String ?? ""
        return L("实时识别、会后转写、翻译和纪要均已通过测试") + "\n" + sample
    }

    func removeKey(_ endpoint: Endpoint, kind: String) {
        Keychain.remove(service: endpoint.keyService)
        typed[endpoint.keyService] = nil
        forgetChecks(endpoint.keyService)
        onChange?("credentials")
        refreshKeys()
    }

    func loadModels(_ endpoint: Endpoint, kind: String) {
        let id = kind + endpoint.id
        guard models[id] == nil else { return }
        let arguments = ["models", "--kind", kind, "--provider", endpoint.id] + addressArgument(endpoint, kind: kind)
        checks[id] = .busy(L("正在读取模型列表…"))
        Task {
            do {
                models[id] = try await Backend.run(arguments)["models"] as? [String] ?? []
                checks[id] = Check.none
            } catch { checks[id] = .bad(error.localizedDescription) }
        }
    }

    // MARK: Mac 自带识别

    private func refreshPacks() {
        Task { packs = await Task.detached { SystemSpeech.languages() }.value }
    }

    func packNames(_ state: String) -> [(code: String, name: String)] { Services.languages.filter { packs[$0.code] == state } }

    func installPack(_ language: String) {
        guard packNote == nil || packFailed else { return }
        packFailed = false
        packNote = L("正在下载{0}语音包…", Services.languageName(language))
        Task {
            do {
                let result = try await Backend.run(["speech-pack", "--install", language]) { message, _ in self.packNote = message }
                packs = result["languages"] as? [String: String] ?? packs
                packNote = nil
            } catch {
                packNote = error.localizedDescription
                packFailed = true
            }
        }
    }

    // MARK: 发到群里

    func refreshPush() {
        Task {
            pushSaved = await Task.detached {
                Set(PushService.all.flatMap { s in
                    [(s.keyService, s.env()), (s.secretService, s.env("_SECRET"))].filter { $0.0 == s.keyService || s.signed }
                }.filter { Keychain.has(service: $0.0, env: $0.1) }.map(\.0))
            }.value
        }
    }

    /// 地址和签名密钥都存钥匙串。填了哪项就存哪项，空着的不动。
    func savePush(_ service: PushService) {
        let id = "push" + service.id
        let address = (typed[service.keyService] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = (typed[service.secretService] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if address.isEmpty, !pushSaved.contains(service.keyService) { checks[id] = .bad(L("请先粘贴地址")); return }
        if !address.isEmpty, let problem = service.problem(address) { checks[id] = .bad(problem); return }
        for (text, name) in [(address, service.keyService), (secret, service.secretService)] where !text.isEmpty {
            guard let clean = Keychain.clean(text) else { checks[id] = .bad(L("里面有空格或中文，请重新复制")); return }
            guard Keychain.save(clean, service: name) else { checks[id] = .bad(L("没能存进钥匙串，请解锁钥匙串后重试")); return }
            typed[name] = ""
            pushSaved.insert(name)
        }
        checks[id] = .good(L("存好了。打开一场会议，点右上角的纸飞机就能发"))
        onChange?("push")
    }

    func removePush(_ service: PushService) {
        for name in [service.keyService, service.secretService] where pushSaved.contains(name) { Keychain.remove(service: name) }
        checks["push" + service.id] = Check.none
        refreshPush()
        onChange?("push")
    }

    // MARK: 词库

    func addGlossary() {
        var name = L("新词库"), n = 2
        while glossaries.keys.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { name = L("新词库 {0}", n); n += 1 }
        glossaries[name] = ""
        selected = name
        set("customer_glossaries", glossaries)
    }

    func removeGlossary() {
        guard let selected else { return }
        glossaries[selected] = nil
        self.selected = nil
        set("customer_glossaries", glossaries)
    }

    /// 名字空着或跟别的重复时不改，返回 false。
    @discardableResult func renameGlossary(_ old: String, to text: String) -> Bool {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != old else { return true }
        guard !name.isEmpty, !glossaries.keys.contains(where: { $0 != old && $0.caseInsensitiveCompare(name) == .orderedSame }) else { return false }
        glossaries[name] = glossaries.removeValue(forKey: old)
        selected = name
        set("customer_glossaries", glossaries)
        return true
    }

    func addReplacement() {
        let wrong = newWrong.trimmingCharacters(in: .whitespaces), right = newRight.trimmingCharacters(in: .whitespaces)
        guard !wrong.isEmpty, !right.isEmpty, wrong != right else { return }
        replacements[wrong] = right
        newWrong = ""
        newRight = ""
        set("replacements", replacements)
    }

    func removeReplacement(_ wrong: String) {
        replacements[wrong] = nil
        set("replacements", replacements)
    }

    /// 给 Claude 等 AI 工具用的配置，粘到它们的设置里就能查会议记录。
    static var mcpConfig: String {
        let server: [String: Any] = ["command": Paths.python, "args": ["-IB", Paths.scripts + "/hearlate.py", "mcp"]]
        let data = try? JSONSerialization.data(withJSONObject: ["mcpServers": ["hearlate": server]], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    func editGlossary(_ name: String, _ words: String) {
        glossaries[name] = words
        set("customer_glossaries", glossaries)
    }
}

// MARK: - 窗口

@MainActor
final class SettingsWindow {
    let model = SettingsModel()
    private let prefs: CaptionPrefs
    private var window: AppWindow?
    var onClose: (() -> Void)?

    init(prefs: CaptionPrefs) { self.prefs = prefs }

    /// 有办法把声音变成文字，才能开会：识别服务的密钥、Whisper、Mac 自带识别，有一样就行。
    /// 选了 Whisper 却没装时不行，会后整理只认它。
    static func canRecognize(_ config: Config, system: Bool? = nil) -> Bool {
        if FreeRoute.on(config) { return system ?? SystemSpeech.ready(config.language) }
        if Paths.localReady { return true }
        guard let e = Services.speech(config, stage: .live), e.api != "local" else { return false }
        if system ?? SystemSpeech.ready(config.language) { return true }
        if e.onDevice { return false }
        return !e.baseURL.isEmpty && !e.model.isEmpty && Services.hasKey(e)
    }

    func show(_ message: String? = nil, pane: SettingsModel.Pane? = nil) {
        if let pane { model.pane = pane }
        model.hint = message
        model.reload()
        if window == nil {
            window = AppWindow(title: model.pane.title, size: NSSize(width: 740, height: 600), minimum: NSSize(width: 660, height: 480),
                               autosave: "HearlateSettings", content: SettingsView(model: model, prefs: prefs))
            window?.onClose = { [weak self] in self?.model.stopCapture(); self?.model.cancelCheck(); self?.model.customize = false; self?.onClose?() }
        }
        window?.show()
    }

    func updateTitle() {
        window?.window.title = model.pane.title
    }
}

struct SettingsView: View {
    @Bindable var model: SettingsModel
    @Bindable var prefs: CaptionPrefs

    var body: some View {
        NavigationSplitView {
            List(SettingsModel.Pane.allCases, selection: Binding(get: { model.pane }, set: { if let p = $0 { model.pane = p } })) { pane in
                Label(pane.title, systemImage: pane.symbol).tag(pane)
            }
            .listStyle(.sidebar)
            .toolbar(removing: .sidebarToggle)
            .navigationSplitViewColumnWidth(min: 190, ideal: 190, max: 210)
        } detail: {
            VStack(spacing: 0) {
                if model.saveFailed || !model.config.valid {
                    banner(L("没能保存。config.json 里有无效的内容，改好之后重新打开设置。"), "exclamationmark.triangle.fill", Theme.caution)
                } else if let hint = model.hint { banner(hint, "info.circle.fill", Theme.accent) }
                switch model.pane {
                case .services: ServicesPane(model: model)
                case .captions: CaptionsPane(prefs: prefs)
                case .words: WordsPane(model: model)
                case .push: PushPane(model: model)
                case .general: GeneralPane(model: model)
                }
            }
            .navigationTitle(model.pane.title)
        }
    }

    private func banner(_ text: String, _ symbol: String, _ tint: Color) -> some View {
        Label { Text(text) } icon: { Image(systemName: symbol).foregroundStyle(tint) }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 10)
            .background(tint.opacity(0.1))
    }
}

// MARK: - 服务

private struct ServicesPane: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Form {
            if ServiceRoute.supportsFree || model.route == .free {
                Picker(L("服务方式"), selection: Binding(get: { model.route }, set: model.chooseRoute)) {
                    ForEach(ServiceRoute.allCases) { route in Text(route.title).tag(route) }
                }.pickerStyle(.segmented)
            }
            if model.route == .free {
                FreeRouteSections(model: model)
            } else if let standard = Services.standardProvider(model.config), !model.customize, let endpoint = model.speech {
                Section {
                    Picker(selection: Binding(get: { standard.id }, set: model.chooseStandard)) {
                        let main = Services.standardProviders.prefix(3)
                        let others = Services.standardProviders.dropFirst(3)
                        ForEach(main) { provider in
                            Text(Services.isRecommendedStandard(provider.id) ? L("{0}（推荐）", provider.name) : provider.name)
                                .tag(provider.id)
                        }
                        if !others.isEmpty {
                            Divider()
                            ForEach(others) { provider in
                                Text(Services.isRecommendedStandard(provider.id) ? L("{0}（推荐）", provider.name) : provider.name)
                                    .tag(provider.id)
                            }
                        }
                    } label: {
                        Text(L("服务商"))
                        Text(endpoint.options["stream"] != nil
                             ? L("边说边出字。也推荐阿里云百炼或 Google Gemini，更省钱，说完一句出一句。")
                             : L("说完一句出一句。想边说边出字，推荐 OpenAI。"))
                    }
                    KeyRow(model: model, endpoint: endpoint, kind: "standard")
                    Picker(L("译成"), selection: model.text("target_language")) {
                        ForEach(Services.targets, id: \.code) { Text($0.name).tag($0.code) }
                    }
                } header: { Text(L("快速连接") + " · " + standard.name) } footer: {
                    Text(L("一把密钥即可使用。音频和文字发给 {0}，按用量收费。测试只用静音和示例文字，可能产生少量费用。通过后密钥存入本机钥匙串。", standard.name))
                        .font(.callout).foregroundStyle(.secondary)
                }
                Button(L("自定义服务组合")) { model.customize = true }
            } else {
                if Services.standard(model.config) {
                    Button(L("快速连接")) { model.customize = false }
                } else {
                    Menu(L("快速连接")) {
                        let main = Services.standardProviders.prefix(3)
                        let others = Services.standardProviders.dropFirst(3)
                        ForEach(main) { provider in
                            Button(Services.isRecommendedStandard(provider.id) ? L("{0}（推荐）", provider.name) : provider.name) {
                                model.chooseStandard(provider.id)
                            }
                        }
                        if !others.isEmpty {
                            Divider()
                            ForEach(others) { provider in
                                Button(Services.isRecommendedStandard(provider.id) ? L("{0}（推荐）", provider.name) : provider.name) {
                                    model.chooseStandard(provider.id)
                                }
                            }
                        }
                    }
                }
                OwnKeys(model: model)
            }
        }
        .formStyle(.grouped)
        .modifier(FreeRouteLoading(model: model))
        .disabled(model.checking != nil)
        .overlay(alignment: .bottomTrailing) {
            if model.checking != nil { Button(L("取消")) { model.cancelCheck() }.padding() }
        }
    }
}

/// 自带 API：选识别服务和翻译服务，各填一个密钥。纪要跟着翻译那一家。
private struct OwnKeys: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Section {
            Picker(L("服务商"), selection: Binding(get: { model.config.liveASR }, set: model.chooseSpeech)) {
                ForEach(Services.speechProviders.filter { $0.id != "system" || !model.packs.isEmpty || model.config.liveASR == "system" }) { Text($0.name).tag($0.id) }
            }
            if let e = model.speech, !e.onDevice { speechRows(e, main: model.finalSpeech == nil ? "stt_model" : "stt_live_model") }
            if let e = model.finalSpeech {
                LabeledContent(L("会后识别"), value: L("在 config.json 里另外设成了 {0}", e.name))
                if !e.onDevice { speechRows(e, main: "stt_model") }
            }
            if uses("system") { if !model.packs.isEmpty { system } else {
                LabeledContent(L("Mac 自带识别")) { Text(L("要 macOS 26 或更新的系统，请换一个服务商")).foregroundStyle(Theme.caution) }
            } }
            if uses("whisper") { local }
            speechAdvanced
        } header: { Text(L("语音识别")) } footer: { note(L("把对方说的话变成文字。")) }
        Section {
            Picker(selection: Binding(get: { Services.chatProvider(model.config)?.id ?? "" }, set: model.chooseChat)) {
                ForEach(Services.chatProviders) { Text($0.name).tag($0.id) }
            } label: {
                Text(L("服务商"))
                Text(L("会议纪要也由它完成，不用另外设置。"))
            }
            if let e = model.chat { chatRows(e) }
            Picker(L("译成"), selection: model.text("target_language")) {
                ForEach(Services.targets, id: \.code) { Text($0.name).tag($0.code) }
            }
            Toggle(isOn: model.flag("hide_numbers")) {
                Text(L("遮住号码"))
                Text(L("手机号、邮箱、身份证号和银行卡号先换成代号再发出去，译文和纪要里照常显示。姓名和地址遮不住，云端识别也会听到原声。"))
            }
            if let e = model.chat { chatAdvanced(e) }
        } header: { Text(L("翻译和纪要")) } footer: {
            note(L("密钥只存在这台 Mac 的钥匙串里，只发给对应的服务。用你自己的账号，费用由服务商按用量收取。"))
        }
    }

    private func uses(_ id: String) -> Bool { model.config.liveASR == id || model.config.string("final_asr") == id }
    private func speechProvider(_ id: String) -> Provider? { Services.speechProviders.first { $0.id == id } }
    private func chatProvider(_ id: String) -> Provider? { Services.chatProviders.first { $0.id == id } }

    /// 默认就要看到的：必要时的地址、密钥，没有默认模型的再加一个模型。
    @ViewBuilder private func speechRows(_ e: Endpoint, main key: String) -> some View {
        let provider = speechProvider(e.id)
        if provider?.text("base_url").isEmpty ?? true { AddressRow(model: model, provider: provider, key: "stt_base_url") }
        KeyRow(model: model, endpoint: e, kind: "speech")
        if provider?.needsModel("model") == true {
            ModelRow(model: model, endpoint: e, kind: "speech", title: L("模型"), keys: [key], standard: "")
        }
    }

    @ViewBuilder private func chatRows(_ e: Endpoint) -> some View {
        let provider = chatProvider(e.id)
        if provider.map({ $0.text("base_url").isEmpty || $0.keyOptional }) ?? true {
            AddressRow(model: model, provider: provider, key: "chat_base_url")
        }
        KeyRow(model: model, endpoint: e, kind: "chat", shared: model.sharesKey(e))
        if provider?.needsModel("live_model") == true {
            if model.splitModels { chatModels(e) } else {
                ModelRow(model: model, endpoint: e, kind: "chat", title: L("模型"), keys: SettingsModel.chatModelKeys, standard: "")
            }
        }
    }

    @ViewBuilder private func chatModels(_ e: Endpoint) -> some View {
        let provider = chatProvider(e.id)
        ForEach(Array(zip([L("实时翻译模型"), L("会后翻译模型"), L("纪要模型")], SettingsModel.chatModelKeys)), id: \.1) { title, key in
            ModelRow(model: model, endpoint: e, kind: "chat", title: title, keys: [key], standard: provider?.text(key) ?? "")
        }
    }

    @ViewBuilder private func chatAdvanced(_ e: Endpoint) -> some View {
        let provider = chatProvider(e.id)
        let needsModel = provider?.needsModel("live_model") == true
        let address = model.pinned.contains("chat") && !(provider.map { $0.text("base_url").isEmpty || $0.keyOptional } ?? true)
        if !needsModel || !model.splitModels || address {
            advanced("chat") {
                if address { AddressRow(model: model, provider: provider, key: "chat_base_url") }
                if !needsModel { chatModels(e) } else if !model.splitModels {
                    Button(L("翻译和纪要分开选模型")) { model.splitModels = true }.buttonStyle(.link)
                }
            }
        }
    }

    @ViewBuilder private var speechAdvanced: some View {
        let live = model.speech, final = model.finalSpeech ?? live
        let provider = live.flatMap { speechProvider($0.id) }
        let address = model.pinned.contains("speech") && !(provider?.text("base_url").isEmpty ?? true)
        let cloud = [live, final].contains { $0?.onDevice == false }
        let packs = !uses("system") && !model.packs.isEmpty
        if cloud || packs || !uses("whisper") {
            advanced("speech") {
                if address { AddressRow(model: model, provider: provider, key: "stt_base_url") }
                if let e = live, !e.onDevice {
                    let needsModel = speechProvider(e.id)?.needsModel("model") == true
                    // 没有默认模型、又只有一个阶段用它时，外面那个「模型」已经是实时识别用的
                    if !needsModel || model.finalSpeech == nil {
                        ModelRow(model: model, endpoint: e, kind: "speech", title: L("实时识别模型"), keys: ["stt_live_model"],
                                 standard: speechProvider(e.id)?.text("live_model") ?? "",
                                 empty: needsModel ? L("和上面一样") : nil)
                    }
                }
                if let e = final, !e.onDevice, speechProvider(e.id)?.needsModel("model") != true {
                    ModelRow(model: model, endpoint: e, kind: "speech", title: L("会后识别模型"), keys: ["stt_model"],
                             standard: speechProvider(e.id)?.text("model") ?? "")
                }
                if packs { system }
                if !uses("whisper") { local }
            }
        }
    }

    private func advanced<Content: View>(_ kind: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        DisclosureGroup(isExpanded: Binding(get: { model.advanced.contains(kind) }, set: { open in
            if open { model.advanced.insert(kind) } else { model.advanced.remove(kind) }
        }), content: content) {
            Text(L("高级"))
        }
    }

    private var system: some View {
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
            Text(packs).foregroundStyle(model.packFailed || packMissing ? Theme.caution : .secondary)
        }
    }

    /// 选了自带识别，但还不能认这种会议语言。
    private var packMissing: Bool {
        guard uses("system") else { return false }
        return model.config.language == "auto" ? model.packNames("installed").isEmpty : model.packs[model.config.language] != "installed"
    }

    private var packs: String {
        if model.packFailed, let note = model.packNote { return note }
        if packMissing {
            let language = model.config.language
            if language != "auto", model.packs[language] == nil { return L("不支持{0}，请换一个服务商", Services.languageName(language)) }
            return language == "auto" ? L("还没下载语音包，下载后才能开会") : L("还没下载{0}语音包，下载后才能开会", Services.languageName(language))
        }
        let names = model.packNames("installed").map(\.name)
        return names.isEmpty ? L("不用密钥，声音不离开这台 Mac。每种语言要先下载语音包。")
            : L("不用密钥，声音不离开这台 Mac。已有语音包：{0}。", names.joined(separator: L("、")))
    }

    @ViewBuilder private var local: some View {
        if !model.config.string("python").isEmpty {
            LabeledContent(L("本机 Whisper"), value: L("用的是 config.json 里指定的 Python，由你自己维护"))
        } else if model.localReady {
            LabeledContent(L("本机 Whisper")) { Label(L("已装好，断网时自动接上"), systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent) }
        } else {
            LabeledContent {
                Button(L("安装"), action: model.installer.start).disabled(model.installer.running)
            } label: {
                Text(L("本机 Whisper（可选）"))
                Text(model.installText.isEmpty ? L("另一种在本机识别的办法，装好后断网时由它接上。约下载 2 GB，占用约 3 GB。") : model.installText)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 服务地址。自定义和本机服务默认显示，别的服务只有改过地址才在「高级」里出现。
private struct AddressRow: View {
    @Bindable var model: SettingsModel
    let provider: Provider?
    let key: String

    var body: some View {
        let preset = provider?.text("base_url") ?? ""
        LabeledContent {
            VStack(alignment: .trailing, spacing: 6) {
                TextField(L("服务地址"), text: model.address(key), prompt: Text(preset.isEmpty ? "https://…/v1" : preset))
                    .labelsHidden().textFieldStyle(.roundedBorder)
                if model.addresses[key] != nil {
                    Text(L("还没保存。要以 https:// 开头，本机的服务可以用 http://")).font(.callout).foregroundStyle(Theme.caution)
                }
            }
        } label: { Text(L("服务地址")) }
    }
}

/// 密钥和「保存并测试」。shared 时密钥在语音识别那边填，这里只测试。
private struct KeyRow: View {
    @Bindable var model: SettingsModel
    let endpoint: Endpoint
    let kind: String
    var shared = false

    private var provider: Provider? { (kind == "chat" || kind == "standard" ? Services.chatProviders : Services.speechProviders).first { $0.id == endpoint.id } }
    private var id: String { kind + endpoint.id }
    private var hasKey: Bool { model.saved.contains(endpoint.keyService) }
    private var empty: Bool { model.typed[endpoint.keyService]?.isEmpty ?? true }
    private var paste: Bool { kind == "standard" && empty && !hasKey }
    private var actionTitle: String { paste ? L("粘贴并连接") : empty ? L("测试") : L("验证并保存") }
    private var checked: Bool { (model.checks[id] ?? .none) != .none }

    var body: some View {
        LabeledContent {
            VStack(alignment: .trailing, spacing: 8) {
                HStack {
                    if shared {
                        if hasKey {
                            Label(L("和语音识别共用，已填好"), systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text(endpoint.keyOptional ? L("和语音识别共用，可以不填") : L("和语音识别共用，在上面填一次就行")).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        SecureField(L("密钥"), text: Binding(get: { model.typed[endpoint.keyService] ?? "" }, set: { model.typed[endpoint.keyService] = $0; model.checks[id] = nil }),
                                    prompt: Text(hasKey ? L("已保存，不改就留空") : endpoint.keyOptional ? L("可以不填") : L("粘贴密钥")))
                            .labelsHidden().textFieldStyle(.roundedBorder).frame(minWidth: 230).onSubmit { model.saveAndCheck(endpoint, kind: kind) }
                    }
                    Button(actionTitle) {
                        if paste {
                            guard let text = NSPasteboard.general.string(forType: .string),
                                  let key = Services.looksLikeKey(text, providerID: endpoint.id) else {
                                model.checks[id] = .bad(L("未识别到 {0} 密钥，请手动粘贴", provider?.name ?? endpoint.name))
                                return
                            }
                            model.typed[endpoint.keyService] = key
                        }
                        model.saveAndCheck(endpoint, kind: kind)
                    }
                    .help(L("真的连一次服务，会产生极少的费用"))
                }
                // 可以不填的本机服务，没填时这一行什么也没有，不占地方
                if !shared, hasKey || provider?.keyPage != nil || !endpoint.keyOptional || checked {
                    HStack(spacing: 10) {
                        if !checked { status }
                        Spacer(minLength: 8)
                        if hasKey && Paths.env(endpoint.env) == nil { Button(L("移除密钥")) { model.removeKey(endpoint, kind: kind) }.buttonStyle(.link).lineLimit(1).fixedSize() }
                        if let page = provider?.keyPage { Link(L("获取密钥"), destination: page).lineLimit(1).fixedSize() }
                    }
                    .font(.callout)
                }
                if checked {
                    status.font(.callout).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } label: { Text(L("密钥")) }
    }

    @ViewBuilder private var status: some View {
        switch model.checks[id] ?? .none {
        case .none:
            if hasKey { Label(L("已保存"), systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent).lineLimit(1).fixedSize() } else if !endpoint.keyOptional { Text(L("还没填")).foregroundStyle(.secondary).lineLimit(1).fixedSize() }
        case .busy(let text): HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(text) }.foregroundStyle(.secondary)
        case .good(let text): Label(text, systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
        case .bad(let text): Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.caution).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// 模型名。keys 多于一个时一次填好几项（翻译和纪要用同一个模型）。
private struct ModelRow: View {
    @Bindable var model: SettingsModel
    let endpoint: Endpoint
    let kind: String
    let title: String
    let keys: [String]
    let standard: String
    var empty: String?

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField(title, text: Binding(get: { model.config.string(keys[0]) }, set: set),
                          prompt: Text(empty ?? (standard.isEmpty ? L("填模型名") : standard))).labelsHidden().multilineTextAlignment(.trailing)
                Menu {
                    if !standard.isEmpty { Button(L("用默认的（{0}）", standard)) { set("") }; Divider() }
                    if let list = model.models[kind + endpoint.id] {
                        ForEach(list, id: \.self) { name in Button(name) { set(name) } }
                    } else { Button(L("读取可用的模型")) { model.loadModels(endpoint, kind: kind) } }
                } label: { Label(L("选择{0}", title), systemImage: "chevron.up.chevron.down").labelStyle(.iconOnly) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
        }
    }

    private func set(_ value: String) { for key in keys { model.set(key, value) } }
}

// MARK: - 字幕

private struct CaptionsPane: View {
    @Bindable var prefs: CaptionPrefs
    private var sample: LiveState {
        let s = LiveState()
        s.recording = true
        s.seconds = 768
        s.level = 4
        s.languages = L("葡萄牙语 → 中文")
        s.engine = "xAI"
        s.rows = [.init(id: 0, text: L("上次的方案已经通过。"), kind: .done), .init(id: 1, text: L("下次会议可以改到周五上午 10 点吗？"), kind: .done)]
        s.source = UILanguage.current == .ptBR ? "¿Podemos pasar la próxima reunión al viernes a las 10?" : "Podemos mudar a próxima reunião para sexta-feira às 10h?"
        return s
    }

    var body: some View {
        VStack(spacing: 0) {
            CaptionView(live: sample, prefs: prefs)
                .frame(height: prefs.compact ? CaptionPanel.compactHeight : CaptionPanel.fullHeight)
                .padding(20).background(LinearGradient(colors: [Color(white: 0.75), Color(white: 0.55)], startPoint: .top, endPoint: .bottom))
                .accessibilityLabel(L("字幕预览"))
            Form {
                LabeledContent(L("字号")) {
                    HStack {
                        Slider(value: Binding(get: { Double(prefs.size) }, set: { if Int($0) != prefs.size { prefs.size = Int($0) } }),
                               in: Double(CaptionPrefs.sizes.lowerBound)...Double(CaptionPrefs.sizes.upperBound)).labelsHidden()
                        Text("\(prefs.size)").monospacedDigit().foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                    }
                }
                LabeledContent(L("背景深浅")) {
                    HStack {
                        Slider(value: Binding(get: { Double(prefs.opacity) }, set: { if Int($0) != prefs.opacity { prefs.opacity = Int($0) } }), in: 40...100).labelsHidden()
                        Text("\(prefs.opacity)%").monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                    }
                }
                Toggle(L("精简模式，只留译文"), isOn: $prefs.compact)
                Toggle(L("显示原文"), isOn: $prefs.original).disabled(prefs.compact)
                Toggle(L("标出数字、金额和日期"), isOn: $prefs.highlight)
                Toggle(isOn: $prefs.hideFromShare) {
                    Text(L("屏幕共享时隐藏窗口"))
                    Text("\(Image(systemName: "exclamationmark.triangle.fill")) \(L("新版 macOS 可能会让此功能失效"))").foregroundStyle(Theme.caution)
                }
                Toggle(isOn: $prefs.captionCalibration) {
                    Text(L("字幕二次自动校准"))
                    Text(L("结合上下文在后台修正刚定稿的字幕原文与译文，不拖慢首次出字。数字和日期有变动的修改不采用。开会时会一直多调用翻译服务，可能增加费用。"))
                }
                Toggle(isOn: $prefs.aiTermCorrection) {
                    Text(L("AI 专有名词自动纠错"))
                    Text(L("按词库和上下文纠正认错的人名、产品名和术语，把握大的同步到会后记录。配了翻译服务时会多调用它，可能增加费用。"))
                }
            }
            .formStyle(.grouped)
        }
    }
}

// MARK: - 词库

private struct WordsPane: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Form {
            Section {
                TextField(L("会议背景"), text: model.text("meeting_context"), prompt: Text(L("例如 每周的供应商例会")), axis: .vertical).lineLimit(1...3)
                TextField(L("通用词"), text: model.text("vocabulary"), prompt: Text(L("每场都会用到的人名、产品名，用逗号隔开")), axis: .vertical).lineLimit(1...4)
            } header: { Text(L("每场会议都用")) }
            Section {
                if model.glossaries.isEmpty {
                    Text(L("还没有词库。可以给每个客户或项目建一个，会议名称里出现它的名字时自动用上。")).foregroundStyle(.secondary)
                }
                ForEach(model.glossaries.keys.sorted(), id: \.self) { name in
                    DisclosureGroup(isExpanded: Binding(get: { model.selected == name }, set: { model.selected = $0 ? name : nil })) {
                        GlossaryFields(model: model, name: name)
                    } label: {
                        HStack {
                            Text(name)
                            Spacer()
                            Text(count(model.glossaries[name] ?? "")).foregroundStyle(.secondary)
                        }
                    }
                }
                Button(L("新建词库"), systemImage: "plus", action: model.addGlossary)
            } header: { Text(L("按客户或项目")) } footer: {
                Text(L("词库能减少人名和产品名认错。下一场会议开始时生效，每场最多用 100 个词。")).font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                ForEach(model.replacements.keys.sorted(), id: \.self) { wrong in
                    HStack {
                        Text(wrong)
                        Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityLabel(L("改成"))
                        Text(model.replacements[wrong] ?? "")
                        Spacer()
                        Button { model.removeReplacement(wrong) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).accessibilityLabel(L("删除 {0}", wrong)).help(L("删除"))
                    }
                }
                HStack {
                    TextField(L("认错的写法"), text: $model.newWrong, prompt: Text(L("认错的写法"))).labelsHidden()
                    Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityLabel(L("改成"))
                    TextField(L("正确的写法"), text: $model.newRight, prompt: Text(L("正确的写法"))).labelsHidden().onSubmit(model.addReplacement)
                    Button(L("添加"), action: model.addReplacement)
                        .disabled(model.newWrong.trimmingCharacters(in: .whitespaces).isEmpty || model.newRight.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .textFieldStyle(.roundedBorder)
            } header: { Text(L("自动改错词")) } footer: {
                Text(L("总是认错的词，填在这里就会自动改过来，实时字幕和会后记录都管用。")).font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
    }

    private func count(_ words: String) -> String {
        let n = words.components(separatedBy: CharacterSet(charactersIn: ",，;；\n")).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        return n == 0 ? L("空") : n == 1 ? L("1 个词") : L("{0} 个词", n)
    }
}

private struct GlossaryFields: View {
    @Bindable var model: SettingsModel
    let name: String
    @FocusState private var naming: Bool

    var body: some View {
        // 失去焦点或按回车才改名，免得边打字边重排
        TextField(L("名称"), text: Binding(get: { model.typed["glossary:" + name] ?? name }, set: { model.typed["glossary:" + name] = $0 }))
            .focused($naming).onSubmit(rename).onChange(of: naming) { if !naming { rename() } }
        TextField(L("词"), text: Binding(get: { model.glossaries[name] ?? "" }, set: { model.editGlossary(name, $0) }),
                  prompt: Text(L("人名、产品名、术语，用逗号隔开")), axis: .vertical).lineLimit(3...8)
        Button(L("删除这个词库"), role: .destructive, action: model.removeGlossary)
    }

    private func rename() {
        let text = model.typed.removeValue(forKey: "glossary:" + name) ?? name
        if !model.renameGlossary(name, to: text) { NSSound.beep() }
    }
}

// MARK: - 发到群里

private struct PushPane: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Form {
            Section {
                ForEach(PushService.all) { service in
                    DisclosureGroup(isExpanded: Binding(get: { model.pushOpen == service.id }, set: { model.pushOpen = $0 ? service.id : nil })) {
                        PushFields(model: model, service: service)
                    } label: {
                        HStack {
                            Text(service.displayName)
                            Spacer()
                            if model.pushSaved.contains(service.keyService) {
                                Label(L("已填好"), systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                            } else { Text(L("没填")).foregroundStyle(.secondary) }
                        }
                    }
                }
            } header: { Text(L("机器人地址")) } footer: {
                Text(L("只有你点了发送，并确认之后才会发，只发纪要和待办。地址等于发消息的权限，所以和密钥一样存在这台 Mac 的钥匙串里。"))
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
    }
}

private struct PushFields: View {
    @Bindable var model: SettingsModel
    let service: PushService

    var body: some View {
        Text(service.displayHelp).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        field(L("地址"), service.keyService, service.sample)
        if service.signed { field(L("签名密钥（可选）"), service.secretService, L("没开就不填")) }
        HStack(spacing: 14) {
            switch model.checks["push" + service.id] ?? .none {
            case .good(let text): Label(text, systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
            case .bad(let text): Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.caution)
            default: EmptyView()
            }
            Spacer()
            if model.pushSaved.contains(service.keyService) { Button(L("移除")) { model.removePush(service) }.buttonStyle(.link) }
            Button(L("保存")) { model.savePush(service) }
                .disabled([service.keyService, service.secretService].allSatisfy { model.typed[$0]?.isEmpty ?? true })
        }
        .font(.callout)
    }

    private func field(_ title: String, _ name: String, _ sample: String) -> some View {
        LabeledContent(title) {
            SecureField(title, text: Binding(get: { model.typed[name] ?? "" }, set: { model.typed[name] = $0 }),
                        prompt: Text(model.pushSaved.contains(name) ? L("已保存，不改就留空") : sample))
                .labelsHidden().textFieldStyle(.roundedBorder).onSubmit { model.savePush(service) }
        }
    }
}

// MARK: - 通用

private struct GeneralPane: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Form {
            Section(L("界面")) {
                Picker(L("界面语言"), selection: Binding(
                    get: { UILanguage.setting(model.config.string("ui_language")) },
                    set: { model.set("ui_language", $0) }
                )) {
                    Text(L("跟随系统")).tag("auto")
                    ForEach(UILanguage.allCases) { lang in
                        Text(lang.nativeName).tag(lang.rawValue)
                    }
                }
            }
            Section(L("会议")) {
                Picker(L("会议语言"), selection: model.text("language")) {
                    ForEach(Services.meetingLanguages, id: \.code) { Text($0.name).tag($0.code) }
                }
                Picker(L("纪要模板"), selection: model.text("summary_template")) {
                    ForEach(model.templates) { Text(L($0.name)).tag($0.id) }
                    if !model.templates.contains(where: { $0.id == model.config.string("summary_template") }) {
                        Text(L("通用会议")).tag(model.config.string("summary_template"))
                    }
                }
                TextField(L("对纪要的额外要求"), text: model.text("summary_instructions"), prompt: Text(L("例如 待办事项写明负责人")), axis: .vertical).lineLimit(1...4)
                Toggle(isOn: Binding(get: { model.config.raw["use_calendar"] as? Bool ?? false }, set: model.useCalendar)) {
                    Text(L("从日历填会议名称"))
                    if let note = model.calendarNote { Text(note).foregroundStyle(Theme.caution) } else {
                        Text(L("准备开会时，把日历里这场会的名称和参会人填好，你可以改。参会人的名字会随录音发给云端识别服务，好少认错人名。"))
                    }
                }
                Toggle(isOn: model.flag("live_minutes")) {
                    Text(L("实时滚动会议纪要"))
                    Text(L("开会时自动更新摘要、议题、结论和待办，最快每 25 秒一次。每次都会调用翻译服务，可能增加费用。"))
                }
                Toggle(isOn: model.flag("auto_title")) {
                    Text(L("自动起名"))
                    Text(L("没填会议名称时，会后按纪要内容起一个。"))
                }
                Toggle(isOn: model.flag("echo_reduction")) {
                    Text(L("去掉麦克风里的回声"))
                    Text(L("不戴耳机开会时，对方的声音会漏进麦克风。只处理识别用的副本，存档录音保持原样。"))
                }
                Toggle(isOn: model.flag("diarize")) {
                    Text(L("区分多位发言人"))
                    Text(L("会后把「对方」分成几个人。只有部分识别服务支持。"))
                }
            }
            Section(L("录音")) {
                Toggle(isOn: model.flag("detect_meetings")) {
                    Text(L("开会时提醒录音"))
                    Text(L("发现 Zoom、Teams、腾讯会议等在用麦克风时问一声，点了才录。只看是哪个应用在用，不听内容。"))
                }
                hotKey(.record, L("开始和结束录音的快捷键"), L("在任何应用里按都管用。"))
                hotKey(.mark, L("标重点的快捷键"), L("开会时听到要紧的话就按一下，纪要里会写得更细。"))
            }
            Section(L("存档")) {
                LabeledContent {
                    Button(L("更改…")) { chooseFolder("output_dir", L("以后的会议记录会存到这个文件夹。已有的记录留在原处。")) }
                } label: {
                    Text(L("保存位置"))
                    Text((model.config.outputDir as NSString).abbreviatingWithTildeInPath).textSelection(.enabled)
                }
                LabeledContent {
                    if !notes.isEmpty { Button(L("清除")) { model.set("notes_dir", "") } }
                    Button(L("选择…")) { chooseFolder("notes_dir", L("以后每次整理完，会在这个文件夹里也放一份 Markdown。")) }
                } label: {
                    Text(L("同时放到笔记文件夹"))
                    Text(notes.isEmpty ? L("比如 Obsidian 的库。整理完会放进一份 Markdown，你改过的不会被覆盖。") : (notes as NSString).abbreviatingWithTildeInPath)
                }
                LabeledContent {
                    Menu(L("清理旧录音")) {
                        ForEach([(30, L("30 天以前")), (90, L("90 天以前")), (180, L("半年以前")), (365, L("一年以前"))], id: \.0) { days, label in
                            let old = model.recordings(olderThan: days)
                            let bytes = fileSize(old.reduce(0) { $0 + $1.bytes })
                            Button(old.count == 1 ? L("{0}的，1 场，{1}…", label, bytes) : L("{0}的，{1} 场，{2}…", label, old.count, bytes)) {
                                model.clearRecordings(old, label)
                            }.disabled(old.isEmpty)
                        }
                    }
                    .fixedSize().disabled(model.clearing || (model.recordings ?? []).isEmpty)
                } label: {
                    Text(L("录音占用"))
                    Text(model.audioNote ?? model.recordings.map {
                        if $0.isEmpty { return L("还没有录音") }
                        let bytes = fileSize($0.reduce(0) { $0 + $1.bytes })
                        return $0.count == 1 ? L("1 场，共 {0}", bytes) : L("{0} 场，共 {1}", $0.count, bytes)
                    } ?? L("正在计算…"))
                }
                Toggle(isOn: model.flag("keep_raw")) {
                    Text(L("保留原始录音"))
                    Text(L("整理成功后，默认把两路原始录音移到废纸篓，只留合成好的录音。"))
                }
            }
            Section(L("其他应用")) {
                LabeledContent {
                    Button(L("复制配置")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(SettingsModel.mcpConfig, forType: .string)
                    }
                } label: {
                    Text(L("让 AI 工具查会议记录"))
                    Text(L("把配置粘到 Claude 等支持 MCP 的应用里，它们就能查找和读取会议全文，但不能改动。读到的内容会发给那个应用用的服务。"))
                }
            }
            Section(L("关于")) {
                LabeledContent {
                    if case .available = updates.state { Button(L("打开下载页"), action: updates.openPage) }
                    Button(L("检查更新")) { Task { await updates.check(manual: true) } }.disabled(updates.checking || updates.current == nil)
                } label: {
                    Text(L("版本 {0}", updates.current ?? L("开发版")))
                    if let note = updateNote { Text(note) }
                }
                Toggle(isOn: model.flag("check_updates")) {
                    Text(L("有新版时提醒"))
                    Text(L("每天问一次 GitHub 有没有新版。只提醒，不会自动下载，也不发送会议内容。"))
                }
                LabeledContent(L("日志")) { Button(L("在访达中打开")) { NSWorkspace.shared.open(URL(fileURLWithPath: Paths.logs)) } }
                Link(L("项目主页和使用说明"), destination: URL(string: "https://github.com/inkharbor7665/Hearlate")!)
            }
        }
        .formStyle(.grouped)
    }

    private func hotKey(_ which: SettingsModel.HotKey, _ title: String, _ detail: String) -> some View {
        let capturing = model.capturing == which, combo = model.hotKey(which)
        return LabeledContent {
            if combo != nil, !capturing { Button(L("清除")) { model.clearHotKey(which) }.accessibilityLabel(L("清除{0}", title)) }
            Button(capturing ? L("请按键，Esc 取消") : combo?.symbols ?? L("设置快捷键…")) { if capturing { model.stopCapture() } else { model.captureHotKey(which) } }
                .accessibilityLabel(capturing ? L("请按键，Esc 取消") : L("{0}，{1}", title, combo?.symbols ?? L("没设置")))
        } label: {
            Text(title)
            if capturing, let note = model.hotKeyNote { Text(note).foregroundStyle(Theme.caution) } else { Text(detail) }
        }
    }

    private var notes: String { model.config.string("notes_dir") }
    private var updates: Updates { .shared }

    private var updateNote: String? {
        if updates.checking { return L("正在检查…") }
        switch updates.state {
        case .idle: return nil
        case .latest: return L("已经是最新版")
        case .failed: return L("没查成，请检查网络后再试")
        case .available(let version): return L("新版本 {0} 可以下载。退出 Hearlate 后用新版覆盖旧版，会议记录、设置和密钥都会保留。", version)
        }
    }

    private func chooseFolder(_ key: String, _ message: String) {
        let open = NSOpenPanel()
        open.canChooseDirectories = true
        open.canChooseFiles = false
        open.canCreateDirectories = true
        open.prompt = L("存到这里")
        open.message = message
        if open.runModal() == .OK, let url = open.url { model.set(key, url.path) }
    }
}
