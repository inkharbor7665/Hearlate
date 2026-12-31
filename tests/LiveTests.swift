import AppKit
import Foundation
import SwiftUI

final class FakeSource: CaptionSource {
    var onEvent: (([String:Any]) -> Void)?
    var onExit: ((Int32) -> Void)?
    var isRunning = false
    var samples: [Float] = []
    func start(language:String) throws { isRunning = true }
    func send(_ input:[Float]) { samples += input }
    func finish() { isRunning = false }
    func ready() { onEvent?(["t":"ready"]) }
    func final(_ text:String, _ end:Double) { onEvent?(["t":"final","start":0.0,"end":end,"text":text,"uid":1]) }
}

final class FakeTranslator: Translating {
    var glossary = ""
    var holdFirst: AsyncStream<Void>?
    func translate(_ source:String, context:[String], onPartial:@escaping (String)->Void) async throws -> String {
        onPartial("流式"+source)
        if source == "1", let holdFirst {
            for await _ in holdFirst { break }
        }
        try Task.checkCancellation()
        if source == "3" { throw URLError(.timedOut) }
        return "译"+source
    }
}

private extension SettingsModel {
    /// 配置是在模型外面改的，读一遍再看。
    func reloaded() -> SettingsModel { reload(); return self }
}

@main struct Tests {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let refused = HTTPURLResponse(url:URL(string:"https://example.invalid")!, statusCode:400, httpVersion:nil, headerFields:nil)
        precondition(errorCode(URLError(.badServerResponse), refused) == "NSURLErrorDomain -1011 HTTP 400")
        precondition(errorCode(URLError(.timedOut)) == "NSURLErrorDomain -1001")
        let defaults = Config.load()
        precondition(defaults.valid && defaults.language == "auto")
        precondition(Glossary(defaults).resolve("demo", choice:nil, extra:"").isEmpty)
        guard let root = ProcessInfo.processInfo.environment["MEETING_HOME"] else {
            fatalError("Run via tests/run.sh with an isolated MEETING_HOME")
        }
        let home = URL(fileURLWithPath: root, isDirectory:true).standardizedFileURL
        precondition(Paths.appSupport == home.path)
        precondition(Config.set("output_dir", "custom archive"))
        precondition(Config.load().outputDir == Paths.appSupport + "/custom archive")
        precondition(Paths.python.hasSuffix("/python/bin/python3.12") && !Paths.localReady)
        precondition(!SettingsWindow.canRecognize(Config.load()))
        try FileManager.default.createDirectory(atPath:Paths.appSupport + "/local-asr/python3.12", withIntermediateDirectories:true)
        precondition(Paths.localReady && SettingsWindow.canRecognize(Config.load()))
        try FileManager.default.removeItem(atPath:Paths.appSupport + "/local-asr")
        precondition(Config.set("python", "custom runtime/bin/python"))
        precondition(Paths.python == Paths.appSupport + "/custom runtime/bin/python")
        precondition(!Paths.localReady)
        try await settingsTests()
        precondition(Config.set("python", ""))
        try ownKeysTests()
        precondition(Config.set("customer_glossaries", ["Demo": "Project, demo"]))
        let words = Glossary(Config.load()).resolve("demo 周会", choice:nil,extra:"测试，Demo")
        precondition(words == ["测试", "Demo", "Project"])
        precondition(Glossary(Config.load()).resolve("Demo", choice:"",extra:"").isEmpty)
        let url = URL(fileURLWithPath: Paths.config)
        let original = try Data(contentsOf: url)
        try Data("invalid".utf8).write(to: url)
        precondition(!Config.load().valid && !Config.set("language","en"))
        let untouched = try Data(contentsOf: url)
        precondition(untouched == Data("invalid".utf8))
        try original.write(to: url)
        // 单个值无效时也不能写进去，免得应用下次打不开配置
        precondition(!Config.set("chat_base_url", "http://example.com/v1") && !Config.set("language", "xx") && !Config.set("live_asr", "nobody"))
        let kept = try Data(contentsOf: url)
        precondition(kept == original && Config.load().valid)
        print("PASS shared defaults, paths, private glossary, invalid config protection")
        let cloud = FakeSource(), second = FakeSource(), local = FakeSource(), spare = FakeSource()
        var clouds = [cloud, second], locals = [local, spare]
        let r = LiveRouting(language:"pt", cloud:{clouds.removeFirst()},local:{locals.removeFirst()})
        var events = [[String:Any]]()
        r.onEvent = { if $0["t"] as? String == "final" { events.append($0) } }
        r.start()
        precondition(cloud.isRunning && local.isRunning)
        r.send(Array(repeating:0.1,count:64000))
        local.ready()
        cloud.onExit?(1)
        precondition(local.samples.count == 64000 && r.cloudUnavailable)
        local.final("local",3)
        r.connect()
        r.send(Array(repeating:0.2,count:16000))
        second.ready()
        precondition(second.samples.count == 32000 && !r.cloudUnavailable && !local.isRunning)
        local.final("stale",5)
        second.final("cloud",1)
        precondition(events.count == 2 && events.last?["start"] as? Double == 3)
        second.onExit?(1)
        precondition(spare.samples.count == 16000)
        r.finish()
        precondition(!spare.isRunning)
        // 没装本机识别：断线时说明原因，录音照留，重连后补听
        let first = FakeSource(), again = FakeSource()
        var only = [first, again]
        let solo = LiveRouting(language:"pt", cloud:{only.removeFirst()}, local:nil)
        solo.cloudName = "示例识别"
        solo.start()
        precondition(solo.state == "连接云端" && first.isRunning)
        first.ready()
        solo.send(Array(repeating:0.1,count:16000))
        first.onExit?(1)
        precondition(solo.cloudUnavailable && solo.state.contains("正在重连"))
        solo.send(Array(repeating:0.1,count:16000))
        solo.connect()
        again.ready()
        precondition(again.samples.count == 32000 && solo.state == "示例识别")
        again.onExit?(401)
        precondition(solo.state.hasPrefix("示例识别 拒绝了密钥") && solo.state.hasSuffix("录音继续"))   // 界面靠这两处字样显示提醒
        solo.finish()
        // 中途换语言：时间接着往下排，没定稿的重听，旧连接迟到的结果不要
        let english = FakeSource(), portuguese = FakeSource()
        var heardEvents: [[String:Any]] = []
        let swap = LiveRouting(language:"en", cloud:{english}, local:nil)
        swap.onEvent = { heardEvents.append($0) }
        swap.start()
        english.ready()
        swap.send(Array(repeating:0.1,count:48000))
        english.final("ok", 1)
        let late = english.onEvent
        let next = LiveRouting(language:"pt", cloud:{portuguese}, local:nil)
        next.cloudName = "另一家"
        swap.change(to:next)
        precondition(!english.isRunning && portuguese.isRunning && swap.language == "pt" && !swap.cloudUnavailable)
        late?(["t":"final","start":1.0,"end":2.0,"text":"迟到","uid":1])
        swap.send(Array(repeating:0.1,count:16000))                    // 还没连上时说的也不能丢
        portuguese.ready()
        precondition(portuguese.samples.count == 48000 && swap.state == "另一家")
        portuguese.final("novo", 1)
        let said = heardEvents.filter { $0["t"] as? String == "final" }
        precondition(said.map { $0["text"] as? String } == ["ok", "novo"] && said[1]["start"] as? Double == 1 && said[1]["end"] as? Double == 2)
        swap.finish()
        swap.change(to:next)
        precondition(!swap.isListening)                                // 会议结束后不会又连回去

        let c = Controller()
        c.buildMainMenu()
        let edit = NSApp.mainMenu!.item(withTitle:"编辑")!.submenu!
        precondition(edit.items.contains { $0.keyEquivalent == "v" && $0.action == #selector(NSText.paste(_:)) })
        c.buildStatusItem()
        let menu = c.statusItem.menu!
        precondition(menu.item(withTitle:"回看本场字幕")?.action == #selector(Controller.showHistory) && c.historyItem?.isEnabled == false)
        precondition(menu.item(withTitle:"标重点")?.action == #selector(Controller.markMoment) && c.markItem?.isEnabled == false)
        precondition(menu.item(withTitle:"会议记录…")?.action == #selector(Controller.showLibrary))
        precondition(menu.item(withTitle:"会议语言")?.submenu?.items.count == Services.meetingLanguages.count)
        precondition(menu.item(withTitle:"字幕窗")?.submenu?.item(withTitle:"精简模式")?.action == #selector(Controller.toggleCompact))
        precondition(menu.items.allSatisfy { $0.action == nil || $0.target != nil || $0.action == #selector(NSApplication.terminate(_:)) })
        precondition(menu.item(withTitle:"设置…")?.action == #selector(Controller.showSettings))
        precondition(c.startItem.title == "开始会议…")
        // 发现会议软件时只提醒，不自动开始，也不自动结束
        c.meetingSeen(.began("Zoom"))
        precondition(!c.recording && c.live.message?.title == "「Zoom」在开会，要录音吗？" && c.live.message?.actions.map(\.title) == ["开始录音", "不录", "以后不提醒"])
        c.finalizing("写纪要")
        precondition(c.live.message?.tone == .question)          // 整理进度不能盖掉这句问话
        c.live.message?.actions[2].run()
        precondition(c.live.message == nil && Config.load().raw["detect_meetings"] as? Bool == false)
        precondition(Config.set("detect_meetings", true))
        c.meetingSeen(.began("Teams"))
        c.meetingSeen(.ended("Teams"))
        precondition(c.live.message == nil && c.meetingGone == nil)   // 没录音，会也散了，收起问话
        c.live.finalizing = nil

        // 有人说话却一直没字：提醒，能换语言，也能关掉
        precondition(Config.set("live_asr", "whisper") && Config.set("language", "en"))
        c.recordingDir = Paths.recordings + "/换语言"
        try FileManager.default.createDirectory(atPath:c.recordingDir, withIntermediateDirectories:true)
        c.writeMeta(["name": "示例", "language": "en"])
        c.language = "en"
        c.startedAt = Date().addingTimeInterval(-30)
        let first1 = FakeSource()
        c.worker = LiveRouting(language:"en", cloud:{first1}, local:nil)
        c.worker?.start()
        first1.ready()
        c.recording = true
        let voice = (0..<16000).map { Float(sin(Double($0) * 0.08) * 0.3) }
        func talk(_ from: Int) {
            for i in 0..<28 { c.watch.hear(voice); c.watch.hear([Float](repeating:0.0005, count:16000)); c.startedAt = Date().addingTimeInterval(-Double(from + i)); c.tick() }
        }
        talk(30)
        precondition(c.live.notice?.language == true && c.live.notice!.text.contains("「英语」"))
        c.handle(["t":"final", "uid":1, "start":0.0, "end":1.0, "text":"Hello"])
        c.startedAt = Date().addingTimeInterval(-70)
        c.tick()
        precondition(c.live.notice?.language != true)                  // 出字以后自己收起
        talk(80)
        precondition(c.live.notice?.language == true)
        c.languageFine = true
        c.startedAt = Date().addingTimeInterval(-120)
        c.tick()
        precondition(c.live.notice?.language != true)
        c.changeLanguage("pt")
        precondition(c.language == "pt" && !first1.isRunning && c.worker?.language == "pt" && c.live.languages.hasPrefix("葡萄牙语") && c.live.notice?.symbol == "globe")
        precondition(c.readMeta(c.recordingDir)["language"] as? String == "auto" && c.readMeta(c.recordingDir)["name"] as? String == "示例")   // 前面认出过英语
        c.finals = []
        c.changeLanguage("es")
        precondition(c.readMeta(c.recordingDir)["language"] as? String == "es")
        c.handle(["t":"language", "language":"en"])
        precondition(c.live.languages.hasPrefix("英语") && c.live.notice!.text.contains("英语") && c.language == "es")
        c.recording = false
        c.worker?.finish()
        c.worker = nil
        try FileManager.default.removeItem(atPath:c.recordingDir)
        precondition(Config.set("live_asr", "xai") && Config.set("language", "auto"))
        c.language = "auto"
        c.resetCaptions()
        NSStatusBar.system.removeStatusItem(c.statusItem)
        print("PASS menu structure and actions")
        // 明确扣住第一句，让其余译文先返回。机器负载只影响等待时间，不影响顺序。
        let gate = AsyncStream<Void>.makeStream()
        let translator = FakeTranslator()
        translator.holdFirst = gate.stream
        c.translator = translator
        c.recording = true
        for i in 1...4 { c.handle(["t":"final","uid":i,"text":String(i)]) }
        precondition(c.finalTasks.count == 2)
        let deadline = ContinuousClock.now + .seconds(10)
        while c.pendingResults[1] == nil || c.live.rows.first?.text != "流式1" {
            precondition(ContinuousClock.now < deadline, "Timed out waiting for the out-of-order result")
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(c.nextCommit == 0 && c.pendingResults[1] == "译2")
        precondition(c.live.rows.first?.text == "流式1")
        precondition(c.live.rows.map(\.id) == [0,1,2,3])
        gate.continuation.finish()
        let completion = ContinuousClock.now + .seconds(10)
        while c.nextCommit < 4 {
            precondition(ContinuousClock.now < completion, "Timed out committing the four lines")
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(c.finals.map{$0.zh ?? "missing"} == ["译1","译2","","译4"])
        precondition(c.live.rows.map(\.kind) == [.done,.done,.untranslated,.done] && c.live.rows[2].text == "3")
        c.handle(["t":"partial","uid":5,"text":"草稿未完成"])
        c.handle(["t":"drop","uid":5])
        c.handle(["t":"final","uid":6,"text":"1"])
        let cancelled = Array(c.finalTasks.values)
        c.resetCaptions()
        for task in cancelled { await task.value }
        precondition(c.finals.isEmpty && c.nextCommit == 0 && c.partialZh.isEmpty)
        c.recording = false
        print("PASS routing, replay, timestamps, glossary, streaming, ordering, cancellation, caption rows")
        try interfaceTests()
        try await followUpTests()
        try localizationTests()
        try await phase1Tests()
        try await updateTests()
    }

    /// 新版本提醒。用假的回答，不联网。
    @MainActor static func updateTests() async throws {
        for (a, b, wanted) in [("1.10.0", "1.9.9", true), ("1.4.1", "1.4", true), ("2.0", "1.99.99", true), ("1.4", "1.4.0", false),
                               ("1.4.0", "1.4.0", false), ("1.3.9", "1.4.0", false), ("1.5.0-beta", "1.4.0", false), ("", "1.4.0", false), ("1..5", "1.4.0", false)] {
            precondition(Updates.newer(a, than: b) == wanted, "\(a) \(b)")
        }
        func release(_ tag: String, _ file: String = "Hearlate-9.9.9-macOS-arm64.dmg") -> Data {
            try! JSONSerialization.data(withJSONObject: ["tag_name": tag, "html_url": "https://example.invalid", "assets": [["name": "SHA256SUMS.txt"], ["name": file]]])
        }
        let mac = try Updates.latest(release("v1.5.0")), windows = try Updates.latest(release("v1.5.0", "Hearlate-1.5.0-Windows-x64.exe"))
        precondition(mac == "1.5.0" && windows == nil)   // 没有 Mac 安装包的发布不提醒
        for bad in [Data("oops".utf8), Data("[]".utf8), Data("{}".utf8), release("nightly")] {
            precondition((try? Updates.latest(bad)) == nil)
        }

        let real = Updates.shared
        defer { Updates.shared = real }
        var answer: Result<Data, Error> = .success(release("v1.5.0"))
        var asked = 0
        let fetch: () async throws -> Data = { asked += 1; return try answer.get() }
        func wait(_ done: () -> Bool) async throws {
            for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(10)) }
            precondition(done())
        }
        let updates = Updates(current: "1.4.0", fetch: fetch)
        Updates.shared = updates
        let c = Controller()
        c.updateItem = NSMenuItem()
        updates.onChange = { c.refreshUpdateItem() }

        // 默认打开。启动时查一次，菜单里多一行
        updates.start()
        precondition(updates.notice == nil && c.updateItem?.isHidden == true)
        try await wait { updates.notice == "1.5.0" }
        precondition(asked == 1 && c.updateItem?.isHidden == false && c.updateItem!.title.contains("1.5.0"))

        // 自动检查没连上时留着上次的结果，自己点的要说没查成
        answer = .failure(URLError(.notConnectedToInternet))
        await updates.check()
        precondition(updates.notice == "1.5.0")
        await updates.check(manual: true)
        precondition(updates.state == .failed && updates.notice == nil && !updates.checking)

        // 关掉的版本不再提醒，重开应用也记得；出了更新的版本再提醒
        answer = .success(release("v1.5.0"))
        await updates.check()
        updates.skip()
        precondition(updates.notice == nil && updates.state == .available("1.5.0") && c.updateItem?.isHidden == true)
        let again = Updates(current: "1.4.0", fetch: fetch)
        again.start()
        try await wait { again.state == .available("1.5.0") }
        precondition(again.notice == nil)
        answer = .success(release("v1.6.0"))
        await again.check()
        precondition(again.notice == "1.6.0")

        // 已经是最新
        let newest = Updates(current: "1.6.0", fetch: fetch)
        await newest.check(manual: true)
        precondition(newest.state == .latest)

        // 关掉开关、没有版本号时都不联网。关掉开关后自己点仍然能查
        asked = 0
        precondition(Config.set("check_updates", false))
        let off = Updates(current: "1.4.0", fetch: fetch), source = Updates(current: nil, fetch: fetch)
        off.start()
        precondition(Config.set("check_updates", true))
        source.start()
        await source.check(manual: true)
        try await Task.sleep(for: .milliseconds(50))
        precondition(asked == 0 && source.state == .idle)
        await off.check(manual: true)
        precondition(asked == 1 && off.state == .available("1.6.0") && off.notice == nil)
        print("PASS updates")
    }

    /// 用 tests/run.sh 建的临时钥匙串，不碰个人钥匙串。
    @MainActor static func settingsTests() async throws {
        guard Paths.env("MEETING_KEYCHAIN") != nil else { fatalError("需要临时钥匙串") }
        let service = "hearlate-test"
        precondition(!Keychain.has(service:service) && Keychain.read(service:service) == nil)
        for key in ["sk-first", "xai-\"quoted\\ $HOME `x`'"] {
            precondition(Keychain.save(key, service:service))
            precondition(Keychain.has(service:service) && Keychain.read(service:service) == key)
        }
        precondition(!Keychain.save("sk", service:"bad\"name") && !Keychain.save("sk", service:"bad\nname"))
        Keychain.remove(service:service)
        precondition(!Keychain.has(service:service))

        precondition(Keychain.clean("  sk-abc \n") == "sk-abc")
        for bad in ["", " \n", "sk abc", "密钥", "a\u{0}b"] { precondition(Keychain.clean(bad) == nil) }

        precondition(Config.set("python", "") && !SettingsWindow.canRecognize(Config.load()))
        precondition(Keychain.save("xai-test", service:"hearlate-xai"))
        precondition(SettingsWindow.canRecognize(Config.load()))
        precondition(Config.set("live_asr", "whisper") && !SettingsWindow.canRecognize(Config.load()))
        precondition(Config.set("live_asr", "xai"))
        Keychain.remove(service:"hearlate-xai")

        // 换服务商时，上一家的地址和模型名要清掉；半截地址不进配置
        let model = SettingsModel()
        model.reload()
        precondition(Config.set("live_model", "old-model"))
        model.chooseChat("custom")
        precondition(Config.load().string("live_model").isEmpty && Services.chat(Config.load(), role:.live)?.id == "custom")
        let address = model.address("chat_base_url")
        address.wrappedValue = "http"
        precondition(address.wrappedValue == "http" && Config.load().chatBaseURL.isEmpty && !model.saveFailed)
        address.wrappedValue = "https://example.invalid/v1"
        precondition(Config.load().chatBaseURL == "https://example.invalid/v1" && model.addresses.isEmpty)
        address.wrappedValue = "http://localhost:11434/v1"
        precondition(Config.load().chatBaseURL == "http://localhost:11434/v1")
        model.chooseChat("deepseek")
        precondition(Config.load().chatBaseURL.isEmpty && !Services.canTranslate(Config.load()))
        precondition(Keychain.save("sk-test", service:Services.chat(Config.load(), role:.live)!.keyService))
        precondition(Services.canTranslate(Config.load()))
        Keychain.remove(service:Services.chat(Config.load(), role:.live)!.keyService)

        precondition(Services.standardProviders.map(\.id) == ["qwen", "openai", "xai", "gemini", "groq", "mistral"])
        precondition(Services.recommendedStandardIDs == ["qwen", "openai"])
        precondition(Services.isRecommendedStandard("qwen") && Services.isRecommendedStandard("openai") && !Services.isRecommendedStandard("xai"))
        precondition(Services.looksLikeKey("xai-1234567890abcdef", providerID: "xai") == "xai-1234567890abcdef")
        precondition(Services.looksLikeKey("sk-1234567890abcdef", providerID: "xai") == nil)
        precondition(Services.looksLikeKey("sk-proj-1234567890ab", providerID: "openai") == "sk-proj-1234567890ab")
        precondition(Services.looksLikeKey("AIzaSy1234567890abcdef", providerID: "gemini") == "AIzaSy1234567890abcdef")
        precondition(Services.looksLikeKey("AQ.Ab1234567890abcdef", providerID: "gemini") == "AQ.Ab1234567890abcdef")
        precondition(Services.looksLikeKey("sk-1234567890abcdef", providerID: "gemini") == nil)
        precondition(Services.looksLikeKey("gsk_1234567890abcdef", providerID: "groq") == "gsk_1234567890abcdef")
        precondition(Services.looksLikeKey("mistralkey1234567890", providerID: "mistral") == "mistralkey1234567890")
        precondition(Services.looksLikeKey("https://example.com/123456", providerID: "mistral") == nil)

        model.chooseChat("xai")
        precondition(Services.standard(model.config) && Services.standardProvider(model.config)?.id == "xai")
        let endpoint = model.speech!
        precondition(endpoint.keyService == model.chat?.keyService)
        var edited = model.config
        edited.raw["chat_base_url"] = "https://example.invalid"
        precondition(!Services.standard(edited))
        precondition(Keychain.save("previous", service: endpoint.keyService))
        model.typed[endpoint.keyService] = "candidate"
        model.verifyStandard = { _, key in
            precondition(key == "candidate")
            throw BackendError(message: "offline")
        }
        model.saveAndCheck(endpoint, kind: "standard")
        await model.checking?.value
        precondition(Keychain.read(service: endpoint.keyService) == "previous")
        precondition(model.checks["standardxai"] == .bad("offline"))
        model.verifyStandard = { _, _ in "ok" }
        model.saveAndCheck(endpoint, kind: "standard")
        await model.checking?.value
        precondition(Keychain.read(service: endpoint.keyService) == "candidate")
        precondition(model.typed[endpoint.keyService] == nil && Services.canTranslate(Config.load()))
        model.removeKey(endpoint, kind: "standard")

        // 快速连接切换到 OpenAI 和 Gemini，识别与翻译一起切换并按各自服务商验证
        model.chooseStandard("openai")
        precondition(Services.standardProvider(model.config)?.id == "openai" && model.speech?.id == "openai" && model.chat?.id == "openai")
        let openaiEndpoint = model.speech!
        model.typed[openaiEndpoint.keyService] = "sk-candidate123456"
        model.verifyStandard = { ep, key in
            precondition(ep.id == "openai" && key == "sk-candidate123456")
            return "openai ok"
        }
        model.saveAndCheck(openaiEndpoint, kind: "standard")
        await model.checking?.value
        precondition(Keychain.read(service: openaiEndpoint.keyService) == "sk-candidate123456")
        precondition(model.checks["standardopenai"] == .good("openai ok"))
        model.removeKey(openaiEndpoint, kind: "standard")

        model.chooseStandard("gemini")
        precondition(Services.standardProvider(model.config)?.id == "gemini" && model.speech?.id == "gemini" && model.chat?.id == "gemini")
        model.chooseStandard("xai")
        model.chooseChat("deepseek")

        model.newWrong = " 华东昌 "
        model.newRight = "华东仓"
        model.addReplacement()
        precondition(Config.load().raw["replacements"] as? [String:String] == ["华东昌": "华东仓"] && model.newWrong.isEmpty)
        model.removeReplacement("华东昌")
        precondition(model.replacements.isEmpty && Config.load().valid)
        let shared = try JSONSerialization.jsonObject(with:Data(SettingsModel.mcpConfig.utf8)) as! [String:[String:[String:Any]]]
        precondition((shared["mcpServers"]?["hearlate"]?["args"] as? [String])?.last == "mcp")

        // 快捷键：登记成功才存，被占用时保留原样
        var used: [KeyCombo?] = []
        model.useHotKey = { used.append($1); return $1?.text != "command+K" }
        model.captureHotKey(.record)
        precondition(model.capturing == .record && used == [nil])
        model.take(nil)
        precondition(model.capturing == .record && model.hotKeyNote != nil)
        model.take(KeyCombo("command+K"))
        precondition(model.capturing == .record && model.hotKey(.record) == nil && model.hotKeyNote!.contains("占用"))
        model.take(KeyCombo("control+option+M"))
        precondition(model.capturing == nil && model.hotKeyNote == nil && Config.load().string("record_hotkey") == "control+option+M" && model.hotKey(.record)?.symbols == "⌃⌥M")
        model.captureHotKey(.mark)
        model.take(KeyCombo("control+option+M"))                      // 两个快捷键不能用同一组
        precondition(model.capturing == .mark && model.hotKeyNote!.contains("已经用在") && model.hotKey(.mark) == nil)
        model.captureHotKey(.record)
        precondition(model.capturing == .record)
        model.stopCapture()
        precondition(used.last == KeyCombo("control+option+M"))       // 没换，恢复原来那组
        model.clearHotKey(.record)
        precondition(model.hotKey(.record) == nil && Config.load().valid)

        model.addGlossary()
        model.addGlossary()
        precondition(model.glossaries.keys.sorted() == ["新词库", "新词库 2"])
        precondition(!model.renameGlossary("新词库 2", to:"新词库") && !model.renameGlossary("新词库 2", to:"  "))
        precondition(model.renameGlossary("新词库 2", to:"示例客户") && model.selected == "示例客户")
        model.removeGlossary()
        precondition(Glossary(Config.load()).profiles.keys.sorted() == ["新词库"])
        print("PASS keychain, service choice, address check, glossaries")
    }

    /// 不开窗口也能查的界面逻辑。
    /// 服务路线和「自带 API」页面：老配置不变、同一家只填一次密钥、没有默认模型的要选模型。
    @MainActor static func ownKeysTests() throws {
        let url = URL(fileURLWithPath: Paths.config)
        let before = try Data(contentsOf: url)
        defer { try! before.write(to: url) }
        func write(_ json: String) throws { try Data(json.utf8).write(to: url) }

        // 升级前的配置：没有 service_route，改过地址、模型、密钥服务名和备用服务商
        let old = """
        {"live_asr":"openai","final_asr":"openai","stt_model":"my-stt","stt_live_model":"my-live-stt",
         "chat_provider":"openai","chat_base_url":"https://proxy.example/v1","chat_key_service":"my-own-key",
         "live_model":"a","final_model":"b","summary_model":"c","fallback_provider":"groq","fallback_model":"spare"}
        """
        try write(old)
        var config = Config.load()
        precondition(config.valid && ServiceRoute.written(config) == .ownKeys)
        let model = SettingsModel()
        model.reload()
        model.chooseChat("openai")          // 选回原来那一家，什么都不能丢
        model.chooseSpeech("openai")
        let untouched = try Data(contentsOf: url)
        precondition(untouched == Data(old.utf8), "打开设置页不能改老配置")
        precondition(model.route == .ownKeys && model.advanced == ["speech", "chat"] && model.pinned == ["chat"])
        let chat = Services.chat(config, role: .summary)!
        precondition(chat.baseURL == "https://proxy.example/v1" && chat.keyService == "my-own-key" && chat.model == "c")
        precondition(Services.speech(config, stage: .live)!.model == "my-live-stt" && Services.speech(config, stage: .final)!.model == "my-stt")
        precondition(LiveSources.fallback(config)?.model == "spare")
        precondition(!model.sharesKey(model.chat!))        // 翻译用的是另一个密钥服务名

        // 免费时不读云端服务，切回来后地址、模型和备用服务都保留。
        precondition(Config.set("service_route", "free") && model.reloaded().route == .free)
        precondition(model.chat == nil && model.speech?.id == "system" && !Services.standard(model.config))
        precondition(!SettingsWindow.canRecognize(model.config, system: false))
        precondition(LiveSources.fallback(model.config) == nil)
        model.chooseRoute(.ownKeys)
        precondition(model.chat?.baseURL == chat.baseURL && model.chat?.keyService == chat.keyService)
        precondition(model.speech?.model == "my-live-stt" && LiveSources.fallback(model.config)?.model == "spare")
        precondition(Config.set("service_route", "") && !Config.set("service_route", "vip"))
        try write("{\"service_route\":\"vip\"}")
        precondition(!Config.load().valid)

        // 识别和翻译同一家：密钥只填一次
        try write("{}")
        model.reload()
        precondition(model.advanced.isEmpty && model.pinned.isEmpty && !model.splitModels)     // 新用户：什么都收着
        precondition(!model.sharesKey(model.chat!))         // 默认两家不同
        model.chooseSpeech("openai")
        model.chooseChat("openai")
        precondition(model.sharesKey(model.chat!) && model.speech!.keyService == model.chat!.keyService)
        model.typed[model.speech!.keyService] = "sk-test"
        precondition(Keychain.save("sk-test", service: model.speech!.keyService))
        model.refreshKeys()
        precondition(model.saved.contains(model.chat!.keyService) && Services.canSummarize(Config.load()))
        model.checks = ["speechopenai": .good("ok"), "chatopenai": .good("ok")]
        model.removeKey(model.speech!, kind: "speech")
        precondition(model.checks["speechopenai"] == SettingsModel.Check.none && model.checks["chatopenai"] == SettingsModel.Check.none)
        model.typed = [:]
        model.chooseSpeech("system")
        precondition(!model.sharesKey(model.chat!))         // 本机识别不要密钥，翻译那里照常填

        // 会后识别另外选了一家时，也算得上共用
        precondition(Config.set("final_asr", "openai"))
        model.reload()
        precondition(model.finalSpeech?.id == "openai" && model.sharesKey(model.chat!))

        // 没有默认模型：填一个就翻译和纪要都用它；以前分开填的照样分开显示
        model.chooseChat("ollama")
        precondition(!model.splitModels && !Services.canSummarize(Config.load()))
        for key in SettingsModel.chatModelKeys { model.set(key, "qwen") }
        precondition(Services.canSummarize(Config.load()))
        precondition(Config.set("summary_model", ""))
        model.reload()
        precondition(model.splitModels && Services.canTranslate(Config.load()) && !Services.canSummarize(Config.load()))
        model.saveAndCheck(model.chat!, kind: "chat")      // 缺纪要模型，不算测试通过
        precondition(model.checks["chatollama"] == .bad("请先选一个模型"))

        // 自定义识别只填一个模型，实时识别跟着用
        try write("{\"live_asr\":\"custom\",\"final_asr\":\"custom\",\"stt_model\":\"m\",\"stt_base_url\":\"https://speech.example/v1\"}")
        config = Config.load()
        precondition(Services.speech(config, stage: .live)!.model == "m")
        // 测试时带的地址只属于实际在用它的那一家，别家的密钥不能发过去
        precondition(Config.set("final_asr", "openai"))
        model.reload()
        precondition(model.addressArgument(model.speech!, kind: "speech") == ["--base-url=https://speech.example/v1"])
        precondition(model.addressArgument(model.finalSpeech!, kind: "speech").isEmpty)
        print("PASS service route, upgraded config untouched, shared key entered once")
    }

    @MainActor static func interfaceTests() throws {
        func marked(_ text:String) -> [String] { Highlights.ranges(text).map { (text as NSString).substring(with:$0) } }
        precondition(marked("R$ 12,50/吨 10%") == ["R$ 12,50", "10%"])
        precondition(marked("定在 3 月 15 日，共 12 吨") == ["3 月 15 日", "12 吨"])
        precondition(marked("周五上午 10 点") == ["10 点"] && marked("没有数字").isEmpty)
        precondition(marked("12 tons on March 15, 6% and USD 48,500") == ["12 tons", "March 15", "6%", "USD 48,500"])
        precondition(marked("Friday at 10 a.m., you may 3 times") == ["10 a.m.", "3"])
        precondition(marked("12 toneladas el 15 de marzo, 48.500 USD") == ["12 toneladas", "15 de marzo", "48.500 USD"])
        precondition(marked("20 toneladas até 30 de março, às 10h") == ["20 toneladas", "30 de março", "10h"])
        precondition(marked("1 mesa, 3 modelos, 20 more tons") == ["1", "3", "20"])
        precondition(String(Highlights.text("运费 6%", find:"运费").characters) == "运费 6%")

        // 清单和 Python 共用，界面里不能缺名字
        precondition(Services.chatProviders.first?.id == "deepseek" && Services.speechProviders.contains { $0.id == "whisper" })
        precondition((Services.chatProviders + Services.speechProviders).allSatisfy { !$0.name.isEmpty })
        precondition(Services.sameLanguage("zh", "zh-Hans") && !Services.sameLanguage("zh", "zh-Hant") && !Services.sameLanguage("auto", "zh-Hans"))
        for good in ["https://example.com/v1", "http://127.0.0.1:1234/v1"] { precondition(Services.validAddress(good)) }
        for bad in ["http://example.com", "https://", "ftp://example.com", "https://user:pass@example.com", "https://example.com?a=1", "example.com"] {
            precondition(!Services.validAddress(bad))
        }

        let now = MeetingBrief.date("2026-03-10T12:00:00")
        let list = ["2026-03-10T09:00:00", "2026-03-09T23:59:00", "2026-03-05T10:00:00", "2026-03-01T10:00:00", "2025-12-31T10:00:00", ""].map {
            MeetingBrief(["folder": "/tmp/" + $0, "started": $0])!
        }
        precondition(LibraryModel.groups(list, now:now).map(\.title) == ["今天", "昨天", "最近 7 天", "2026 年 3 月", "2025 年 12 月", "日期不明"])

        precondition(StampedText.seconds("01:06") == 66 && StampedText.seconds("1:00:05") == 3605)
        let stamped = StampedText.make("交付日期 [00:21]")
        precondition(stamped.runs.contains { $0.link != nil } && !String(stamped.characters).contains("["))

        // Mac 自带识别：下好语音包就能开会，不用密钥。用一个假的小程序代替
        precondition(SystemSpeech.tool == nil && !SettingsWindow.canRecognize(Config.load()))
        let fake = Paths.appSupport + "/fake-speech"
        try "#!/bin/sh\necho '{\"languages\":{\"en\":\"installed\",\"pt\":\"supported\"}}'\n".write(toFile:fake, atomically:true, encoding:.utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath:fake)
        setenv("MEETING_SPEECH_TOOL", fake, 1)
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 {
            let before = Config.load().raw
            precondition(Config.set("live_asr", "system") && Config.set("final_asr", "system") && Config.set("language", "en"))
            var config = Config.load()
            precondition(SettingsWindow.canRecognize(config) && Services.speech(config, stage:.live)!.onDevice)
            precondition(Services.recognitionName(config, system:true) == "Mac 自带识别，声音不离开这台 Mac" && !Services.privacy(config).contains("识别"))
            precondition(Config.set("language", "pt"))
            precondition(!SettingsWindow.canRecognize(Config.load()))      // 语音包还没下载
            precondition(Config.set("language", "auto") && Config.set("live_asr", "whisper"))
            config = Config.load()
            precondition(!SettingsWindow.canRecognize(config))             // 选了 Whisper 却没装，会后整理不了
            precondition(Config.set("live_asr", "xai") && Config.set("final_asr", "xai"))
            precondition(SettingsWindow.canRecognize(Config.load()))       // 没有密钥，由自带的顶上
            precondition(Config.set("language", before["language"] as? String ?? "auto"))
        }
        unsetenv("MEETING_SPEECH_TOOL")

        // 开始录音前写明文字发给谁：备用服务商也会收到，不能漏掉。没填模型的备用不会用到，不提
        var routes = Config.load()
        for (key, value) in ["chat_provider": "lmstudio", "chat_base_url": "", "live_model": "示例模型", "fallback_provider": "", "fallback_model": ""] { routes.raw[key] = value }
        let named = { (id: String) in Services.chatProviders.first { $0.id == id }!.name }
        precondition(Services.privacy(routes).contains("文字会发给 \(named("lmstudio")) 翻译和写纪要。"), Services.privacy(routes))
        routes.raw["fallback_provider"] = "ollama"
        precondition(!Services.privacy(routes).contains(named("ollama")))
        routes.raw["fallback_model"] = "示例模型"
        precondition(Services.privacy(routes).contains("文字会发给 \(named("lmstudio")) 翻译和写纪要，它出错时改发给 \(named("ollama"))。"), Services.privacy(routes))
        // 「遮住号码」默认关，开关写进配置，实时翻译和会后整理读的是同一项
        var mixed = Config()
        mixed.raw["live_asr"] = "system"
        mixed.raw["final_asr"] = "xai"
        precondition(!Services.recognitionName(mixed, system: true).contains("声音不离开"))
        precondition(Services.privacy(mixed).contains("会后两路录音的语音片段会发给 xAI"))
        let masking = SettingsModel()
        precondition(!masking.flag("hide_numbers").wrappedValue)
        masking.flag("hide_numbers").wrappedValue = true
        precondition(Config.load().raw["hide_numbers"] as? Bool == true)
        masking.flag("hide_numbers").wrappedValue = false

        // 查钥匙串时不能顺带处理界面事件。以前会，从别的页面切回「开始会议」就崩溃
        for _ in 0..<5 {
            var handled = false
            RunLoop.main.perform { handled = true }
            _ = Keychain.has(service:"hearlate-test-missing")
            precondition(!handled)
        }

        // 脚注只有对得上出处的才能点，别的方括号原样留着
        let cited = StampedText.make("交期是 15 日 [1]，数量待定 [3]", sources:2)
        precondition(cited.runs.compactMap { $0.link?.absoluteString } == ["hearlate://source/1"] && String(cited.characters).hasSuffix("[3]"))
        precondition(StampedText.make("见附件 [1]").runs.allSatisfy { $0.link == nil })

        let usage = Meeting(["folder": "/tmp/m", "usage": ["audio_seconds": ["示例识别": 2700], "tokens": ["示例翻译": ["input": 11000, "output": 1000]]]])!.usage
        precondition(usage == "示例识别 45 分钟，示例翻译 1.2 万个词元")

        let meeting = Meeting(["folder": "/tmp/m", "name": "示例", "speakers": ["对方 1": "Mike"],
                               "paragraphs": [["speaker": "对方 1", "text": "Oi", "zh": "你好", "start": 1.5], ["speaker": "我", "text": "你好", "zh": "你好"]]])!
        precondition(meeting.speakerNames == ["Mike", "我"] && meeting.original == ["对方 1", "我"])
        precondition(meeting.paragraphs[0].translation == "你好" && meeting.paragraphs[1].translation.isEmpty)   // 本来就是中文的不重复显示

        let prefs = CaptionPrefs()
        prefs.size = 39
        prefs.resize(by:2)
        precondition(prefs.size == 40 && CaptionPrefs().size == 40)

        // 窗口缩到最小时，内容也不能比窗口高，不然最下面的按钮会掉到窗口外面。
        // 要搭真的窗口才量得出来：分栏窗口会先按最窄的宽度试算高度
        func overflow(_ view: some View, _ width:CGFloat, _ height:CGFloat) -> CGFloat {
            let window = AppWindow(title:"", size:NSSize(width:width, height:height), minimum:NSSize(width:width, height:height), autosave:"", content:view).window
            window.layoutIfNeeded()
            func tallest(_ v:NSView) -> CGFloat { v.subviews.reduce(v is NSSplitView ? v.frame.height : 0) { max($0, tallest($1)) } }
            return tallest(window.contentView!) - height
        }
        func height(_ view: some View, _ width:CGFloat, _ height:CGFloat) -> CGFloat {
            NSHostingController(rootView:view).sizeThatFits(in:CGSize(width:width, height:height)).height
        }
        let long = String(repeating:"声音会发给示例识别服务，文字会发给示例翻译服务。", count:6)
        let form = StartModel(), library = LibraryModel(), meeting2 = LiveState(), words = TranscriptModel(), options = SettingsModel()
        form.privacy = long
        words.assist.directory = "示例"
        words.jots.begin("/不存在的文件夹")
        words.jots.star()
        precondition(words.jots.failed && words.jots.list.isEmpty)      // 没记上要说，不能当作记上了
        words.assist.answer = long
        options.hint = long
        meeting2.recording = true
        meeting2.lines = [FinalLine(uid:1, source:long, zh:long, start:0, end:1)]
        let window = { MainView(library:library, live:meeting2, start:form, transcript:words, actions:MainActions()) }
        library.page = .live
        precondition(overflow(window(), 780, 500) == 0, "开会中")
        precondition(height(LiveTranscript(live:meeting2, model:words), 420, 228) <= 228, "回看小窗")
        meeting2.recording = false
        library.page = .start
        precondition(overflow(window(), 780, 500) == 0, "开始会议")
        form.room = true
        precondition(overflow(window(), 780, 500) == 0, "线下会议")
        form.clear()
        precondition(!form.room)                                      // 下一场默认还是线上
        precondition(height(StartForm(model:form, begin:{}, settings:{}, cancel:{}), 480, 408) <= 408, "开会小窗")
        precondition(overflow(SettingsView(model:options, prefs:CaptionPrefs()), 640, 480) == 0, "设置")

        // 工具条没露出来时，点其他按钮位置等于点字幕窗（不会误按「结束」），而右上角常驻的一键隐藏小图标可直接点中
        let live = LiveState()
        live.recording = true
        let panel = CaptionPanel(live:live, prefs:prefs, actions:CaptionActions()) {}
        panel.setContentSize(NSSize(width:720, height:CaptionPanel.fullHeight))
        let content = panel.contentView as! CaptionContainer
        content.layoutSubtreeIfNeeded()
        precondition(content.hitTest(NSPoint(x:560, y:CaptionPanel.fullHeight - 18)) === content)
        let quickPoint = NSPoint(x: content.quickHide.frame.midX, y: content.quickHide.frame.midY)
        precondition(content.hitTest(quickPoint)?.isDescendant(of: content.quickHide) == true)
        precondition(content.hitTest(NSPoint(x:200, y:80)) === content && !panel.canBecomeKey)
        print("PASS highlights, services, meeting list, time links, speakers, caption panel")
    }

    /// 待办、发到群里、从日历填会议名。
    @MainActor static func followUpTests() async throws {
        // 方框画成待办，其余照旧。方框里的时间照样能点
        let notes = "## 要做的事\n- [ ] 我方：发合同。 [01:50]\n- [x] 约时间\n\n- 普通条目\n正文"
        precondition(NotesText.lines(notes) == [.title("要做的事"), .todo("我方：发合同。 [01:50]", done:false, number:0), .todo("约时间", done:true, number:1), .item("普通条目"), .text("正文")])

        func todo(_ folder:String, _ key:String, _ done:Bool, _ started:String) -> TodoItem {
            TodoItem(["folder": folder, "id": key, "text": key, "done": done, "started": started, "name": folder])!
        }
        let todos = TodoModel(), now = MeetingBrief.date("2026-03-10T12:00:00")
        todos.items = [todo("/a", "1", false, "2026-03-09T10:00:00"), todo("/a", "2", true, "2026-03-09T10:00:00"), todo("/b", "1", false, "2026-01-05T10:00:00")]
        func shown() -> [[String]] { todos.groups(now:now).map { $0.items.map(\.id) } }
        precondition(todos.left == 2 && shown() == [["/a#1"], ["/b#1"]])
        todos.days = 7
        precondition(shown() == [["/a#1"]])
        todos.set("/a#1", done:true)
        precondition(todos.left == 1 && shown() == [["/a#1"]])        // 刚勾掉的还在，点错了能改回来
        todos.doneShown = true
        precondition(shown() == [["/a#1", "/a#2"]])

        // 地址填错地方时当场说出来，不等到发的时候
        func problem(_ id:String, _ url:String) -> String? { PushService.all.first { $0.id == id }!.problem(url) }
        precondition(problem("feishu", "https://open.feishu.cn/open-apis/bot/v2/hook/x") == nil && problem("feishu", "https://open.larksuite.com/x") == nil)
        precondition(problem("dingtalk", "https://oapi.dingtalk.com/robot/send?access_token=x") == nil)
        precondition(problem("wecom", "https://hooks.slack.com/services/x") == "这不是企业微信的机器人地址")
        precondition(problem("webhook", "https://example.com/hook") == nil && problem("webhook", "http://example.com/hook") != nil && problem("slack", "随便写的") != nil)
        // 名单、域名和钥匙串服务名要与 push.py 一致
        let python = try String(contentsOfFile:Paths.scripts + "/meeting_translate/push.py", encoding:.utf8)
        for service in PushService.all { precondition(python.contains("\"\(service.id)\": Target(\"\(service.name)\"") && (service.host.isEmpty || python.contains(service.host))) }
        precondition(python.contains("hearlate-push-{target}{suffix}") && python.contains("HEARLATE_PUSH_{target}{suffix}"))

        let settings = SettingsModel(), feishu = PushService.all[0]
        settings.savePush(feishu)
        precondition(settings.checks["pushfeishu"] == .bad("请先粘贴地址"))
        settings.typed[feishu.keyService] = " https://open.feishu.cn/open-apis/bot/v2/hook/test\n"
        settings.typed[feishu.secretService] = "test-secret"
        settings.savePush(feishu)
        precondition(Keychain.read(service:feishu.keyService) == "https://open.feishu.cn/open-apis/bot/v2/hook/test" && Keychain.read(service:feishu.secretService) == "test-secret")
        settings.removePush(feishu)
        precondition(!Keychain.has(service:feishu.keyService) && !Keychain.has(service:feishu.secretService))

        // 没给日历权限时，开关不能停在打开的位置
        settings.askCalendar = { false }
        settings.useCalendar(true)
        for _ in 0..<50 where settings.calendarNote == nil { try await Task.sleep(for:.milliseconds(20)) }
        precondition(settings.calendarNote != nil && Config.load().raw["use_calendar"] as? Bool == false)

        // 只填空着的，用户改过、清空的都不动；会议过了，没动过的跟着清掉
        func event(_ name:String, _ people:[String]) -> CalendarMeeting { CalendarMeeting(name:name, start:now, end:now, attendees:people, looksLikeMeeting:true) }
        let form = StartModel()
        var calendar: CalendarMeeting? = event("示例周会", ["Maria", "Mike"])
        form.calendar = { calendar }
        form.refresh()
        precondition(form.name.isEmpty && form.filled == nil)          // 没打开开关，不读日历
        precondition(Config.set("use_calendar", true))
        form.refresh()
        precondition(form.name == "示例周会" && form.extra == "Maria, Mike")
        form.name = ""
        form.refresh()
        precondition(form.name.isEmpty)
        calendar = event("设计评审", [])
        form.extra = "自己写的词"
        form.refresh()
        precondition(form.name == "设计评审" && form.extra == "自己写的词")
        calendar = nil
        form.refresh()
        precondition(form.name.isEmpty && form.extra == "自己写的词")
        precondition(Config.set("use_calendar", false))
        // 随手记：时间从动笔算；写到一半结束会议也记下来
        let folder = Paths.appSupport + "/jots"
        try FileManager.default.createDirectory(atPath:folder, withIntermediateDirectories:true)
        let jots = JotModel()
        var heard: [String] = []
        jots.onAdd = { jot, saved in heard.append("\(saved) \(jot.text)") }
        jots.star()
        precondition(jots.list.isEmpty && heard.isEmpty)               // 没在开会，不记
        jots.begin(folder, at:Date().addingTimeInterval(-60))
        jots.star()
        jots.text = "交期要问清楚"
        try await Task.sleep(for:.milliseconds(300))
        jots.write()
        precondition(jots.text.isEmpty && abs(jots.list[1].at - 60) < 0.25 && heard == ["true ", "true 交期要问清楚"])
        jots.text = "没写完的"
        jots.end()
        let written = try String(contentsOfFile:folder + "/notes.jsonl", encoding:.utf8)
        precondition(written.split(separator:"\n").count == 3 && written.contains("没写完的") && jots.directory == nil)
        precondition(jots.beside([(0, 10), (2, 59), (3, 70)]).mapValues(\.count) == [2: 3] && jots.beside([(5, 90)]).mapValues(\.count) == [5: 3] && jots.beside([]).isEmpty)

        let record = Meeting(["folder": "/tmp/m", "notes": [["start": 12.5, "time": "00:12", "text": "", "quote": "交期是 15 日"]], "talk": [["speaker": "对方 1", "seconds": 90, "share": 0.75], ["speaker": "我", "seconds": 30, "share": 0.25]]])!
        precondition(record.notes.first?.quote == "交期是 15 日" && record.notes.first?.start == 12.5 && record.talk.map(\.share) == [0.75, 0.25])

        let room = Meeting(["folder": "/tmp/m", "source": "room", "chapters": [["start": 0, "title": "报价"], ["start": 60.5, "title": "交期"]]])!
        precondition(room.source == "room" && room.chapters.map(\.title) == ["报价", "交期"] && room.chapters[1].start == 60.5 && record.chapters.isEmpty)

        // 清理旧录音：日期不明的不算旧，只清问过的那几场，取消就不动
        let cleaner = SettingsModel()
        let today = Date()
        cleaner.recordings = [.init(folder:"/a", started:today.addingTimeInterval(-100 * 86400), bytes:3_000_000), .init(folder:"/b", started:today.addingTimeInterval(-10 * 86400), bytes:1),
                              .init(folder:"/c", started:.distantPast, bytes:5)]
        precondition(cleaner.recordings(olderThan:90, now:today).map(\.folder) == ["/a"] && cleaner.recordings(olderThan:365, now:today).isEmpty)
        var asked: [String] = []
        cleaner.confirmClear = { title, detail in asked += [title, detail]; return false }
        cleaner.clearRecordings([], "90 天以前")
        precondition(asked.isEmpty)
        cleaner.clearRecordings(cleaner.recordings(olderThan:90, now:today), "90 天以前")
        precondition(asked[0].contains("90 天以前的 1 场") && asked[1].contains("3 MB") && !cleaner.clearing)

        // 提醒事项只放没做完的；一次导入多个，没成功的要列出来
        let shelf = LibraryModel()
        var reminded: [MeetingTodo] = []
        shelf.addReminders = { reminded = $0; return $0.count }
        shelf.remind([TodoItem(["id": "1", "text": "发合同", "name": "周会"], folder:"/tmp/m")!, TodoItem(["id": "2", "text": "做完的", "done": true], folder:"/tmp/m")!])
        try await Task.sleep(for:.milliseconds(100))
        precondition(reminded == [MeetingTodo(folder:"/tmp/m", id:"1", text:"发合同", meeting:"周会")] && shelf.done!.contains("1 条"))
        shelf.addReminders = { _ in throw TodoReminders.Failure.denied }
        shelf.remind([TodoItem(["id": "1", "text": "发合同"], folder:"/tmp/m")!])
        try await Task.sleep(for:.milliseconds(100))
        precondition(shelf.failure!.contains("权限"))
        shelf.imported([["file": "/x/甲.mp3", "folder": "/tmp/1", "error": ""], ["file": "/x/乙.mp3", "folder": "", "error": "没有声音"]])
        precondition(shelf.failure == "1 个整理好了，1 个没成功：\n乙.mp3：没有声音")
        shelf.imported([])
        precondition(shelf.failure!.contains("没有能导入的"))
        precondition(LibraryModel.importable(URL(fileURLWithPath:"/x/a.mp4")) && LibraryModel.importable(URL(fileURLWithPath:"/x", isDirectory:true)) && !LibraryModel.importable(URL(fileURLWithPath:"/x/a.pdf")))

        // 挑出来的词接在原有的后面，只加勾上的
        precondition(Config.set("vocabulary", "Roadmap，") && Config.set("customer_glossaries", ["示例客户": ""]))
        let terms = TermsModel(folder:"/tmp/m", meeting:"示例客户周会")
        precondition(terms.target == "示例客户")                        // 会议名里有客户名，默认加到那个词库
        terms.take([["term": "Marina", "count": 3, "start": 12, "text": "aqui é a Marina"], ["term": "华东仓", "count": 1, "start": 20, "text": "华东仓"]])
        terms.terms[1].on = false
        precondition(terms.save() == 1 && Glossary(Config.load()).profiles == ["示例客户": "Marina"])
        terms.target = ""
        precondition(terms.save() == 1 && Config.load().string("vocabulary") == "Roadmap, Marina")
        print("PASS to-dos, sending to groups, calendar, notes, terms")
    }

    /// 扫描 Swift 源码里的字符串字面量，区分是否传给了 L(...)。
    private static func scanSwiftStrings(at path: String) throws -> (localized: [String], unlocalizedCJK: [(line: Int, text: String)]) {
        let chars = Array(try String(contentsOfFile: path, encoding: .utf8))
        let n = chars.count
        var i = 0, line = 1
        var localized: [String] = []
        var unlocalizedCJK: [(Int, String)] = []

        func hasCJK(_ s: String) -> Bool {
            s.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        }
        func isIdent(_ c: Character) -> Bool {
            c.isLetter || c.isNumber || c == "_"
        }

        while i < n {
            if chars[i] == "\n" { line += 1; i += 1; continue }
            if i + 1 < n && chars[i] == "/" && chars[i + 1] == "/" {
                while i < n && chars[i] != "\n" { i += 1 }
                continue
            }
            if i + 1 < n && chars[i] == "/" && chars[i + 1] == "*" {
                i += 2
                while i + 1 < n && !(chars[i] == "*" && chars[i + 1] == "/") {
                    if chars[i] == "\n" { line += 1 }
                    i += 1
                }
                i = min(n, i + 2)
                continue
            }
            if chars[i] == "#" || chars[i] == "\"" {
                var hashes = 0, j = i
                while j < n && chars[j] == "#" { hashes += 1; j += 1 }
                if j < n && chars[j] == "\"" {
                    let startLine = line
                    // 判断前面紧邻的是不是 L(
                    var k = i - 1
                    while k >= 0 && (chars[k] == " " || chars[k] == "\t") { k -= 1 }
                    var isL = false
                    if k >= 1 && chars[k] == "(" && chars[k - 1] == "L" {
                        isL = (k == 1) || !isIdent(chars[k - 2])
                    }
                    j += 1
                    var buf = ""
                    while j < n {
                        let ch = chars[j]
                        if ch == "\\" && hashes == 0 && j + 1 < n {
                            let nxt = chars[j + 1]
                            switch nxt {
                            case "n": buf.append("\n"); j += 2; continue
                            case "t": buf.append("\t"); j += 2; continue
                            case "\"": buf.append("\""); j += 2; continue
                            case "\\": buf.append("\\"); j += 2; continue
                            default: buf.append(ch); buf.append(nxt); j += 2; continue
                            }
                        }
                        if ch == "\"" {
                            var ok = true
                            for h in 0..<hashes {
                                if j + 1 + h >= n || chars[j + 1 + h] != "#" { ok = false; break }
                            }
                            if ok { j += 1 + hashes; break }
                        }
                        if ch == "\n" { line += 1 }
                        buf.append(ch)
                        j += 1
                    }
                    if isL { localized.append(buf) } else if hasCJK(buf) { unlocalizedCJK.append((startLine, buf)) }
                    i = j
                    continue
                }
            }
            i += 1
        }
        return (localized, unlocalizedCJK)
    }

    @MainActor static func localizationTests() throws {
        let langs: [UILanguage] = [.en, .es, .ptBR]
        var tables: [UILanguage: [String: String]] = [:]
        for lang in langs {
            let path = Paths.scripts + "/meeting_translate/strings.\(lang.rawValue).json"
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            let dict = try JSONSerialization.jsonObject(with: data) as? [String: String]
            precondition(dict != nil && !dict!.isEmpty, "译文表读不出来：\(lang.rawValue)")
            tables[lang] = dict!
        }

        // 1. 三份译文的键完全一致
        let enKeys = Set(tables[.en]!.keys)
        precondition(enKeys == Set(tables[.es]!.keys), "strings.es.json 与 strings.en.json 键不一致")
        precondition(enKeys == Set(tables[.ptBR]!.keys), "strings.pt-BR.json 与 strings.en.json 键不一致")

        // 2. 扫描根目录和 UI/ 全部 .swift：每个 L("…") 的键三份译文都有，未包在 L() 里的含汉字字面量必须在白名单里
        let fm = FileManager.default
        let rootSwift = try fm.contentsOfDirectory(atPath: Paths.scripts).filter { $0.hasSuffix(".swift") }.sorted()
        let uiSwift = try fm.contentsOfDirectory(atPath: Paths.scripts + "/UI").filter { $0.hasSuffix(".swift") }.sorted().map { "UI/" + $0 }

        // 明确的未本地化汉字白名单（按 文件: 字面量集合，均注明原因）：
        // - Configuration.swift: 磁盘目录名「/录制中」
        // - LiveCalibrator.swift: 核对数字和日期有没有变的正则字符集
        // - LiveTranslate.swift: 发给模型的英文提示词里附带的中文语言名
        // - Localization.swift: 界面语言原生名「简体中文」、存档里的发言人称呼和「待补」标记（只做判断，显示时走 L）
        // - MeetingDetector.swift: 会议软件内部标识（显示时经 displayName 走 L）
        // - MeetingTranslate.swift: CoreAudio 私有虚拟设备名（用户不可见）
        // - Privacy.swift: 中文数字正则字符集
        // - Settings.swift: 匹配 install_local.py 标准输出的中文进度前缀
        // - UI/Library.swift: DetailModel.Tab rawValue（显示时走 .title）
        // - UI/MainWindow.swift / UI/MeetingDetail.swift: 存档里的「待补」标记判断（显示时走 DisplayText.pending）
        // - UI/SettingsView.swift: SettingsModel.Pane rawValue（显示时走 .title）
        // - UI/Theme.swift: 存档发言人「我」的颜色判断；数字高亮认的中文单位和日期连接词「年月」
        // - UI/Todos.swift: PushService.name 与 push.py 对齐的规范名（显示时走 .displayName）
        let rawWhitelist: [String: Set<String>] = [
            "Configuration.swift": ["/录制中"],
            "LiveCalibrator.swift": ["零〇一二两三四五六七八九十百千万亿半", "月日号点折成倍年天周块元美欧台件吨箱", "周|星期|礼拜|第", "一二三四五六日天",
                                     "美元|欧元|英镑|日元|人民币|今天|明天|后天|昨天"],
            "LiveTranslate.swift": ["Simplified Chinese (简体中文)", "Traditional Chinese (繁體中文)"],
            "Localization.swift": ["简体中文", "我", "对方", "现场", "发言人", "对方 ", "现场 ", "发言人 ", "待补：", "翻译", "纪要", "待补"],
            "MeetingDetector.swift": ["微信", "浏览器", "腾讯会议", "企业微信", "钉钉", "飞书"],
            "MeetingTranslate.swift": ["Hearlate 采集"],
            "Privacy.swift": ["零〇一二三四五六七八九幺"],
            "UI/Library.swift": ["纪要", "全文", "提问"],
            "UI/MainWindow.swift": ["待补"],
            "UI/MeetingDetail.swift": ["待补"],
            "UI/SettingsView.swift": ["服务", "字幕", "词库", "发到群里", "通用"],
            "UI/Theme.swift": ["我", "吨|千克|公斤|毫克|克|万元|元|美元|雷亚尔|年|个月|月|日|天|小时|分钟|点|万", "年月"],
            "UI/Todos.swift": ["飞书", "钉钉", "企业微信", "自定义地址"],
        ]

        var allUsedKeys = Set<String>()
        for rel in rootSwift + uiSwift {
            let (used, unlocalized) = try scanSwiftStrings(at: Paths.scripts + "/" + rel)
            for key in used {
                allUsedKeys.insert(key)
                for lang in langs {
                    precondition(tables[lang]![key] != nil, "缺少译文 [\(lang.rawValue)] (\(rel)): \(key)")
                }
            }
            let allowed = rawWhitelist[rel] ?? []
            for item in unlocalized {
                precondition(allowed.contains(item.text), "发现未走 L() 且不在白名单的汉字字面量 \(rel):\(item.line): \(item.text)")
            }
        }
        // providers.json 和 templates.json 里含汉字的名称/说明也要在三份译文里
        let hasCJK: (String) -> Bool = { $0.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) } }
        for p in Services.chatProviders + Services.speechProviders {
            let raw = p.text("name")
            if hasCJK(raw) {
                for lang in langs { precondition(tables[lang]![raw] != nil, "缺少服务商译文 [\(lang.rawValue)]: \(raw)") }
            }
        }
        let tmplData = try Data(contentsOf: URL(fileURLWithPath: Paths.scripts + "/meeting_translate/templates.json"))
        let tmpls = try JSONSerialization.jsonObject(with: tmplData) as? [[String: Any]] ?? []
        for t in tmpls {
            for field in ["name", "description"] {
                if let raw = t[field] as? String, hasCJK(raw) {
                    for lang in langs { precondition(tables[lang]![raw] != nil, "缺少模板译文 [\(lang.rawValue)]: \(raw)") }
                }
            }
        }

        // 3. 占位符集合一致 + 译文无残留汉字（白名单注明原因）
        let placeholderRegex = try NSRegularExpression(pattern: #"\{(\d+)\}"#)
        func placeholders(_ s: String) -> Set<String> {
            let ns = s as NSString
            return Set(placeholderRegex.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) })
        }
        // 钉钉/飞书自定义机器人选「关键词」安全校验时，必须填 push.py 实际发出的中文关键词「会议纪要」
        let translationCJKWhitelist: Set<String> = [
            "在群设置里添加自定义机器人，把它给的地址粘到这里。安全设置选加签的，再填 SEC 开头的密钥；选关键词的，填「会议纪要」。",
            "机器人设了关键词，请加上「会议纪要」",
            "没通过机器人的安全设置。请检查加签密钥，或把「会议纪要」加进关键词",
        ]
        for key in enKeys {
            let expected = placeholders(key)
            for lang in langs {
                let value = tables[lang]![key]!
                precondition(!value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "空译文 [\(lang.rawValue)]: \(key)")
                precondition(placeholders(value) == expected, "占位符不一致 [\(lang.rawValue)] \(key) -> \(value)")
                if hasCJK(value) {
                    precondition(translationCJKWhitelist.contains(key), "译文残留汉字 [\(lang.rawValue)] \(key) -> \(value)")
                }
            }
        }

        // 4. auto 匹配规则、环境变量优先、无效配置值不阻断启动
        precondition(UILanguage.match(["en-US", "zh-Hans-CN"]) == .en)
        precondition(UILanguage.match(["es-MX", "en-US"]) == .es)
        precondition(UILanguage.match(["pt-BR", "en-US"]) == .ptBR)
        precondition(UILanguage.match(["pt-PT"]) == .ptBR)
        precondition(UILanguage.match(["zh-Hans-CN"]) == .zhHans)
        precondition(UILanguage.match(["zh-Hant-TW"]) == .zhHans)
        precondition(UILanguage.match(["fr-FR", "de-DE", "ja-JP"]) == .en)
        precondition(UILanguage.match(["fr-FR", "es-ES"]) == .es)
        precondition(UILanguage.match([]) == .en)

        precondition(UILanguage.resolve(setting: "zh-Hans", env: "en", preferred: ["zh-Hans-CN"]) == .en)
        precondition(UILanguage.resolve(setting: "es", env: "pt-BR", preferred: ["en-US"]) == .ptBR)
        precondition(UILanguage.resolve(setting: "es", env: nil, preferred: ["en-US"]) == .es)
        precondition(UILanguage.resolve(setting: "auto", env: nil, preferred: ["pt-BR"]) == .ptBR)
        precondition(UILanguage.resolve(setting: "invalid-lang", env: nil, preferred: ["es-419"]) == .es)
        precondition(UILanguage.resolve(setting: "", env: nil, preferred: ["fr-FR"]) == .en)

        // config.json 里写了无效 ui_language 不能让配置失效
        let configURL = URL(fileURLWithPath: Paths.config)
        let savedConfig = try Data(contentsOf: configURL)
        try Data("{\"ui_language\":\"xx-INVALID\"}".utf8).write(to: configURL)
        precondition(Config.load().valid && UILanguage.setting(Config.load().string("ui_language")) == "auto")
        try Data("{\"ui_language\":\"\"}".utf8).write(to: configURL)
        precondition(Config.load().valid)
        try savedConfig.write(to: configURL)

        // 5. 全新安装默认简体中文；老用户的界面语言和译文语言一个字不动
        let firstRoot = Paths.appSupport + "/first-launch-tests"
        /// 系统语言是英语时，这个目录里的数据会让界面是什么语言。
        func shown(_ dir: String, system: String = "en-US") -> UILanguage {
            UILanguage.resolve(setting: UILanguage.storedSetting(in: dir), env: nil, preferred: [system])
        }
        func saved(_ dir: String) throws -> [String: Any] {
            try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: dir + "/config.json"))) as! [String: Any]
        }
        let fresh = firstRoot + "/new"
        precondition(shown(fresh) == .zhHans, "全新安装还没写配置时也该是中文")
        precondition(Config.initLanguagesIfFirstLaunch(in: fresh, supportsFree: true, legacyChat: false))
        let written = try saved(fresh)
        precondition(written["service_route"] as? String == "free")
        for key in ["live_asr", "final_asr", "chat_provider"] { precondition(written[key] as? String == "qwen") }
        let olderOS = firstRoot + "/older"
        precondition(Config.initLanguagesIfFirstLaunch(in: olderOS, supportsFree: false, legacyChat: false))
        let own = try saved(olderOS)
        precondition(own["service_route"] as? String == "own_keys" && own["chat_provider"] as? String == "qwen")
        let legacy = firstRoot + "/legacy"
        precondition(Config.initLanguagesIfFirstLaunch(in: legacy, supportsFree: true, legacyChat: true))
        let preserved = try saved(legacy)
        precondition(preserved["service_route"] == nil && preserved["chat_provider"] == nil && preserved["live_asr"] == nil)
        precondition(written["ui_language"] as? String == "zh-Hans" && written["target_language"] as? String == "zh-Hans", "\(written)")
        precondition(written["choose_language"] as? Bool == true)
        precondition(shown(fresh) == .zhHans)
        precondition(!Config.initLanguagesIfFirstLaunch(in: fresh))   // 再跑一次不动
        // 有了第一场会议以后仍然是中文
        try fm.createDirectory(atPath: fresh + "/Archives/新会议_20261228", withIntermediateDirectories: true)
        precondition(shown(fresh) == .zhHans)

        // 老用户：有 config.json，从没设过 ui_language，界面继续跟随系统，文件原样保留
        for (name, json) in [("no-ui-language", "{\"language\":\"en\"}\n"), ("auto", "{\"ui_language\":\"auto\",\"target_language\":\"en\"}\n")] {
            let dir = firstRoot + "/old-" + name
            try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try Data(json.utf8).write(to: URL(fileURLWithPath: dir + "/config.json"))
            precondition(!Config.initLanguagesIfFirstLaunch(in: dir))
            let kept = try Data(contentsOf: URL(fileURLWithPath: dir + "/config.json"))
            precondition(kept == Data(json.utf8))
            precondition(shown(dir) == .en && shown(dir, system: "es-MX") == .es && shown(dir, system: "pt-PT") == .ptBR, name)
        }
        // 老用户自己选过语言的，照旧
        let chosen = firstRoot + "/old-chosen"
        try fm.createDirectory(atPath: chosen, withIntermediateDirectories: true)
        try Data("{\"ui_language\":\"es\",\"target_language\":\"pt\"}".utf8).write(to: URL(fileURLWithPath: chosen + "/config.json"))
        precondition(!Config.initLanguagesIfFirstLaunch(in: chosen) && shown(chosen) == .es)
        let keptTarget = try saved(chosen)["target_language"] as? String
        precondition(keptTarget == "pt")
        // 没有 config.json 但已有会议存档，也算老用户
        let existingArchDir = firstRoot + "/has-archive"
        try fm.createDirectory(atPath: existingArchDir + "/Archives/旧会议_20250101", withIntermediateDirectories: true)
        precondition(!Config.initLanguagesIfFirstLaunch(in: existingArchDir))
        precondition(!fm.fileExists(atPath: existingArchDir + "/config.json"))
        precondition(shown(existingArchDir) == .en && shown(existingArchDir, system: "zh-Hans-CN") == .zhHans)
        // 环境变量仍然优先于全新安装的默认值
        precondition(UILanguage.resolve(setting: UILanguage.storedSetting(in: firstRoot + "/empty"), env: "es", preferred: ["en-US"]) == .es)

        // 主窗口的语言入口：点了哪种语言，界面和译文一起换；直接关掉就保持中文。两种情况都不再出现
        for (choice, ui, target): (UILanguage?, String, String) in [(.en, "en", "en"), (.ptBR, "pt-BR", "pt"), (nil, "zh-Hans", "zh-Hans")] {
            try Data("{\"ui_language\":\"zh-Hans\",\"target_language\":\"zh-Hans\",\"choose_language\":true}".utf8).write(to: configURL)
            AppLanguage.shared.askLanguage = true
            Controller().chooseFirstLanguage(choice)
            let after = Config.load()
            precondition(!AppLanguage.shared.askLanguage && after.raw["choose_language"] as? Bool == false)
            precondition(after.string("ui_language") == ui && after.string("target_language") == target, "\(after.raw)")
        }
        try savedConfig.write(to: configURL)
        UILanguage.reloadFromConfig()

        // 6. 故障提醒在英文界面下照样弹出（不依赖中文字符串判断）
        let prevEnv = Paths.env("MEETING_UI_LANG")
        defer {
            if let prevEnv { setenv("MEETING_UI_LANG", prevEnv, 1) } else { unsetenv("MEETING_UI_LANG") }
        }
        setenv("MEETING_UI_LANG", "en", 1)
        let c = Controller()
        c.recording = true
        c.translator = FakeTranslator()
        c.startedAt = Date().addingTimeInterval(-10)
        c.language = "en"
        let s1 = FakeSource(), s2 = FakeSource()
        var sources = [s1, s2]
        let router = LiveRouting(language: "en", cloud: { sources.removeFirst() }, local: nil)
        router.cloudName = "xAI Grok"
        c.worker = router
        router.start()
        s1.ready()
        c.tick()
        precondition(c.live.engine == "xAI Grok" && c.live.notice == nil)
        s1.onExit?(401)
        c.startedAt = Date().addingTimeInterval(-11)
        c.tick()
        precondition(router.hasTrouble && router.keyIssue)
        precondition(c.live.engine.isEmpty && c.live.notice != nil && c.live.notice!.settings == true)
        precondition(c.live.notice!.text.contains("xAI Grok") && c.live.notice!.text.contains("Recording continues"))
        router.connect()
        s2.ready()
        c.startedAt = Date().addingTimeInterval(-12)
        c.tick()
        precondition(!router.hasTrouble && c.live.engine == "xAI Grok" && c.live.notice == nil)
        s2.onExit?(1)
        c.startedAt = Date().addingTimeInterval(-13)
        c.tick()
        precondition(router.hasTrouble && !router.keyIssue && c.live.notice != nil && c.live.notice!.settings == false)
        precondition(c.live.notice!.text.contains("reconnecting"))
        router.finish()
        c.recording = false

        // 7. 发言人显示名、复数、服务商名、语言名以及 install_local 结构化输出解析在多语言下正常
        precondition(LocalInstaller.interpret(output: #"{"state":"running","message":"Preparing Whisper model"}"#, exitCode: nil) == "Preparing Whisper model")
        precondition(LocalInstaller.interpret(output: #"{"state":"running","message":"Preparing Whisper model"}"#, exitCode: 1) == L("没装成，请重试"))
        precondition(LocalInstaller.interpret(output: #"{"state":"failed","message":"Not enough disk space"}"#, exitCode: 1) == "Not enough disk space")
        precondition(LocalInstaller.interpret(output: #"{"state":"done","message":"On-device recognition is installed"}"#, exitCode: 0) == "On-device recognition is installed")
        precondition(DisplayText.speaker("我") == "Me" && DisplayText.speaker("对方 1") == "Other side 1" && DisplayText.speaker("Marina") == "Marina")
        precondition(DisplayText.pending("待补：翻译、纪要") == "Pending: Translation, Minutes")
        precondition(Services.languageName("pt") == "Portuguese" && Services.languageName("auto") == "Auto-detect")
        precondition(Services.speechProviders.first { $0.id == "whisper" }?.name == "Local Whisper")
        precondition(Services.chatProviders.first { $0.id == "qwen" }?.name == "Alibaba Cloud Model Studio (Qwen)")
        precondition(L("{0}的，1 场，{1}…", "Older than 30 days", "3 MB") == "Older than 30 days — 1 meeting (3 MB)…")
        precondition(L("{0}的，{1} 场，{2}…", "Older than 30 days", 2, "6 MB") == "Older than 30 days — 2 meetings (6 MB)…")

        setenv("MEETING_UI_LANG", "es", 1)
        precondition(DisplayText.speaker("我") == "Yo" && DisplayText.speaker("对方 2") == "Otra parte 2")
        precondition(Services.languageName("en") == "Inglés" && Services.speechProviders.first { $0.id == "whisper" }?.name == "Whisper local")

        setenv("MEETING_UI_LANG", "pt-BR", 1)
        precondition(DisplayText.speaker("我") == "Eu" && DisplayText.speaker("对方 1") == "Outro lado 1")
        precondition(Services.languageName("en") == "Inglês" && Services.speechProviders.first { $0.id == "whisper" }?.name == "Whisper local")

        // 恢复原语言环境
        if let prevEnv { setenv("MEETING_UI_LANG", prevEnv, 1) } else { unsetenv("MEETING_UI_LANG") }
        precondition(L("设置") == "设置")
        print("PASS localization tables (\(enKeys.count) keys), CJK check, auto matching, first-launch Chinese default, English trouble alert")
    }

    @MainActor static func phase1Tests() async throws {
        // 1. 零延迟词库模糊匹配（大小写、拆词、编辑距离 1）
        let ordinary: Set<String> = ["invoice", "invoices", "container", "containers", "notion", "notions", "convey", "apple", "stripe",
                                     "stripes", "pay", "letter", "of", "credit", "cube", "net", "ease", "the", "balance"]
        func glossary(_ terms: [String]) -> FuzzyGlossary { FuzzyGlossary(terms) { ordinary.contains($0.lowercased()) } }
        let fuzzy = glossary(["Hearlate", "OpenAI", "DeepSeek", "Kubernetes"])
        let r1 = fuzzy.apply("We run hearlate on kubernates with open ai and deep-seek.")
        precondition(r1.text == "We run Hearlate on Kubernetes with OpenAI and DeepSeek.", r1.text)
        precondition(r1.fixes.count == 4, "\(r1.fixes)")
        let r2 = fuzzy.apply("Normal words stay untouched.")
        precondition(r2.text == "Normal words stay untouched." && r2.fixes.isEmpty)

        // 普通单词、单复数、句首大写和型号都不能动
        let trade = glossary(["invoice", "container", "Notion", "Convex", "Apple", "Stripe", "Letter of Credit", "Kubernetes", "SKU1234X"])
        for text in ["Please send the invoices for three containers.", "Invoice attached.", "Those notions convey little.",
                     "an apple with stripes", "a letter of credit", "ship SKU1235X today", "two Kubernete"] {
            let kept = trade.apply(text)
            precondition(kept.text == text && kept.fixes.isEmpty, kept.text)
        }
        // 真的系统词典也要认得这些常用词；词典缺语言时按「不改」处理
        for word in ["invoices", "containers", "convey", "pay", "Notions"] { precondition(CommonWords.contains(word), word) }
        // 改法能不能扩散到全场和会后记录
        precondition(!trade.canSpread(TermFix(wrong: "Pay", right: "PayPal")))
        precondition(!trade.canSpread(TermFix(wrong: "the balance", right: "Balance Inc")))
        precondition(!trade.canSpread(TermFix(wrong: "公司", right: "工思")))
        precondition(!trade.canSpread(TermFix(wrong: "Boeing 737", right: "Boeing 747")))
        precondition(trade.canSpread(TermFix(wrong: "cube net ease", right: "Kubernetes")))
        precondition(trade.canSpread(TermFix(wrong: "kubernates", right: "Kubernetes")))

        // 数字守卫
        for (a, b) in [("Budget is 48500 dollars", "Budget is 48,500 dollars."), ("May I ask", "May I ask?"), ("预算 48500 美元", "预算 48,500 美元。"),
                       ("We may march on", "We may march on."), ("我们一起看一下", "我们一起看一下。")] {
            precondition(NumberGuard.same(a, b), "\(a) / \(b): \(NumberGuard.figures(a)) \(NumberGuard.figures(b))")
        }
        for (a, b) in [("Pay 30% deposit", "Pay 50% deposit"), ("30% now, 70% later", "70% now, 30% later"), ("USD 48,500", "USD 45,800"), ("USD 48,500", "EUR 48,500"), ("by May 15", "by May 5"),
                       ("by May 15", "by March 15"), ("thirty days", "sixty days"), ("付三成定金", "付五成定金"), ("周五交货", "周四交货"),
                       ("15 million", "15 billion"), ("48.5k", "48.5"), ("今天付款", "明天付款"), ("treinta días", "sesenta días"),
                       ("$-5", "$5"), ("9 am", "9 pm"), ("三十万", "三十"), ("48.500", "48,500"), ("15 de março", "15 de maio")] {
            precondition(!NumberGuard.same(a, b), "\(a) / \(b): \(NumberGuard.figures(a))")
        }

        // 2. LiveCalibrator JSON 解析与幻觉过滤
        let inputs = [
            CalibrationInput(index: 0, source: "We met cube net ease team", zh: "我们见了立方团队"),
            CalibrationInput(index: 1, source: "Budget is $48,500", zh: "预算 48500 美元"),
        ]
        let rawReply = """
        <think>checking proper nouns</think>
        ```json
        {"items":[
          {"id":0,"source":"We met Kubernetes team.","zh":"我们见了 Kubernetes 团队。","fixes":[
            {"wrong":"cube net ease","right":"Kubernetes"},
            {"wrong":"ghost term","right":"Hallucination"}
          ]},
          {"id":1,"source":"","zh":"预算 48,500 美元。","fixes":[]}
        ]}
        ```
        """
        // 乱序和截断的模型回复应当被丢弃，不能构造反向区间导致录音进程退出。
        for broken in ["} {", "</think> <think>", "<think>" + #"{"items":[{"id":0}]}"#] {
            precondition(LiveCalibrator.parse(broken, inputs: inputs, translated: true).isEmpty)
        }
        let parsed = LiveCalibrator.parse(rawReply, inputs: inputs, translated: true)
        precondition(parsed.count == 2)
        precondition(parsed[0].source == "We met Kubernetes team." && parsed[0].zh == "我们见了 Kubernetes 团队。")
        precondition(parsed[0].fixes == [TermFix(wrong: "cube net ease", right: "Kubernetes")])
        precondition(parsed[1].source == "Budget is $48,500" && parsed[1].zh == "预算 48,500 美元。")

        // 改了金额或日期的整句不用，连同它给的纠错；没改的照常
        let altered = #"{"items":[{"id":0,"source":"We met Kubernetes team.","zh":"我们见了 Kubernetes 团队。","fixes":[]},"#
            + #"{"id":1,"source":"Budget is $45,800","zh":"预算 45800 美元","fixes":[{"wrong":"Budget","right":"Budgeto"}]}]}"#
        precondition(LiveCalibrator.parse(altered, inputs: inputs, translated: true).map(\.index) == [0])
        // 只有译文的数字变了也不行
        let half = #"{"items":[{"id":1,"source":"Budget is $48,500","zh":"预算 45800 美元","fixes":[]}]}"#
        precondition(LiveCalibrator.parse(half, inputs: inputs, translated: true).isEmpty)

        // 3. Controller 二次校准 + AI 专有名词自动纠错 + 会话沉淀 + live.jsonl 覆盖 + 记住到永久词表
        final class FakeCalibrator: LiveCalibrating {
            var glossary = ""
            var calls = 0
            func calibrate(_ items: [CalibrationInput], context: [String], translated: Bool,
                           correctTerms: Bool, refineCaptions: Bool) async throws -> [CalibrationItem] {
                calls += 1
                return items.map { item in
                    let src = item.source.replacingOccurrences(of: "海尔雷特", with: "Hearlate")
                    let zh = item.zh + "（已校准）"
                    let fixes = item.source.contains("海尔雷特") ? [TermFix(wrong: "海尔雷特", right: "Hearlate")] : []
                    return CalibrationItem(index: item.index, source: src, zh: zh, fixes: fixes)
                }
            }
        }
        let recDir = Paths.recordings + "/phase1-test-" + UUID().uuidString.prefix(6)
        try FileManager.default.createDirectory(atPath: recDir, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: recDir + "/live.jsonl", contents: nil)
        let c = Controller()
        c.buildWindow()
        c.buildStatusItem()
        c.recording = true
        c.recordingDir = recDir
        c.liveLog = FileHandle(forWritingAtPath: recDir + "/live.jsonl")
        c.translator = FakeTranslator()
        let fakeCal = FakeCalibrator()
        c.calibrator = fakeCal
        c.fuzzyGlossary = glossary(["Kubernetes"])
        c.prefs.captionCalibration = true
        c.prefs.aiTermCorrection = true
        c.live.translated = true
        c.handle(["t": "final", "uid": 10, "start": 1.0, "end": 3.0, "text": "海尔雷特 runs on kubernates"])
        c.handle(["t": "final", "uid": 11, "start": 4.0, "end": 6.0, "text": "Second line"])
        for _ in 0..<80 where !(c.finals.count == 2 && c.finals[0].calibrated && c.finals[1].calibrated) {
            try await Task.sleep(for: .milliseconds(25))
        }
        precondition(fakeCal.calls == 1, "calls=\(fakeCal.calls)")
        precondition(c.finals[0].source == "Hearlate runs on Kubernetes", c.finals[0].source)
        precondition(c.finals[0].zh?.hasSuffix("（已校准）") == true, c.finals[0].zh ?? "")
        precondition(c.live.termFixes.contains(TermFix(wrong: "海尔雷特", right: "Hearlate")))
        precondition(c.live.termFixes.contains(TermFix(wrong: "kubernates", right: "Kubernetes")))
        // 会话内学到的纠错词对后续 partial 立刻生效
        c.handle(["t": "partial", "uid": 12, "text": "海尔雷特 is fast"])
        precondition(c.partialText == "Hearlate is fast", c.partialText)
        // live_fixes.json 落盘且 live.jsonl 追加校准记录
        let savedFixesData = FileManager.default.contents(atPath: recDir + "/live_fixes.json") ?? Data()
        let savedFixes = (try? JSONSerialization.jsonObject(with: savedFixesData)) as? [String: String] ?? [:]
        precondition(savedFixes["海尔雷特"] == "Hearlate", "\(savedFixes)")
        // 普通单词的改法只留在当句，不进会后记录，也不改后面的字幕
        c.recordTermFixes([TermFix(wrong: "Pay", right: "PayPal")])
        c.handle(["t": "partial", "uid": 13, "text": "we pay monthly"])
        precondition(c.partialText == "we pay monthly" && c.sessionFixes["Pay"] == nil, c.partialText)
        try? c.liveLog?.close()
        let logText = (try? String(contentsOfFile: recDir + "/live.jsonl", encoding: .utf8)) ?? ""
        precondition(logText.contains("\"calibrated\":true") && logText.contains("Hearlate runs on Kubernetes"))
        // 记住到 config.json 的 replacements
        c.rememberTermFix(TermFix(wrong: "海尔雷特", right: "Hearlate"))
        let rep = Config.load().raw["replacements"] as? [String: String] ?? [:]
        precondition(rep["海尔雷特"] == "Hearlate")
        c.cancelTranslations()
        c.recording = false

        // 4. 实时滚动会议纪要与议题/结论/待办模型
        let minutes = LiveMinutesModel()
        minutes.autoUpdate = true
        var fetchCalls = 0
        minutes.fetcher = { _, _ in
            fetchCalls += 1
            return [
                "processed_count": 3,
                "summary": "讨论了 Q3 报价与交付排期。",
                "topics": [
                    ["title": "报价条款", "time": "00:05", "start": 5.0, "status": "ongoing", "points": ["48,500 美元含运费"]],
                ],
                "decisions": [
                    ["text": "先按 48,500 美元出合同草稿", "time": "00:20", "start": 20.0],
                ],
                "todos": [
                    ["text": "周五前发合同", "owner": "Elena", "due": "周五", "time": "00:35", "start": 35.0],
                ],
            ]
        }
        minutes.begin(recDir)
        minutes.noteLines(count: 1)
        minutes.noteLines(count: 2)
        try await Task.sleep(for: .milliseconds(100))   // 请求是异步发的，等一下再看
        precondition(fetchCalls == 0 && !minutes.busy)   // 少于 3 句不触发
        minutes.noteLines(count: 3)
        for _ in 0..<40 where minutes.busy || !minutes.hasContent {
            try await Task.sleep(for: .milliseconds(25))
        }
        minutes.noteLines(count: 9)   // 刚更新过，25 秒内不再发
        try await Task.sleep(for: .milliseconds(100))
        precondition(fetchCalls == 1 && minutes.summary.contains("Q3"))
        precondition(minutes.topics.count == 1 && minutes.topics[0].ongoing)
        precondition(minutes.decisions.count == 1 && minutes.todos.count == 1 && minutes.todos[0].owner == "Elena")
        minutes.toggleTodo("周五前发合同")
        precondition(minutes.checkedTodos.contains("周五前发合同"))
        let md = minutes.markdown()
        precondition(md.contains("报价条款") && md.contains("[x] 周五前发合同") && md.contains("Elena"))
        minutes.end()

        // 5. 屏幕共享隐藏窗口（CaptionPanel / TranscriptPanel / AppWindow）
        c.showHistory()
        let appWin = AppWindow(title: "Test", size: NSSize(width: 400, height: 300), minimum: NSSize(width: 200, height: 200), autosave: "", content: EmptyView())
        let content = appWin.window.contentViewController
        appWin.window.setFrame(NSRect(x: 80, y: 90, width: 420, height: 330), display: false)
        c.prefs.hideFromShare = true
        c.applyHideFromShare()
        precondition(c.panel?.sharingType == NSWindow.SharingType.none)
        precondition(c.transcriptPanel?.panel.sharingType == NSWindow.SharingType.none)
        precondition(appWin.window.sharingType == NSWindow.SharingType.none)
        precondition(c.hideShareItem?.state == .on)
        c.prefs.hideFromShare = false
        c.applyHideFromShare()
        precondition(c.panel?.sharingType == NSWindow.SharingType.readOnly)
        precondition(c.transcriptPanel?.panel.sharingType == NSWindow.SharingType.readOnly)
        // 关掉以后，原来就开着的窗口也要恢复，内容、标题和位置不变
        precondition(appWin.window.sharingType == .readOnly && appWin.window.contentViewController === content)
        precondition(appWin.window.title == "Test" && appWin.window.frame == NSRect(x: 80, y: 90, width: 420, height: 330), "\(appWin.window.frame)")
        precondition(appWin.window.delegate === appWin && appWin.window.minSize == NSSize(width: 200, height: 200))
        let freshAppWin = AppWindow(title: "Test2", size: NSSize(width: 400, height: 300), minimum: NSSize(width: 200, height: 200), autosave: "", content: EmptyView())
        precondition(freshAppWin.window.sharingType == NSWindow.SharingType.readOnly)
        precondition(c.hideShareItem?.state == .off)
        print("PASS Phase 1: fuzzy glossary, AI term correction, secondary calibration, live minutes, screen-share privacy")
    }
}
