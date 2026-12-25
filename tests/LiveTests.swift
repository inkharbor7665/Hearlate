import AppKit
import Foundation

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
    func translate(_ source:String, context:[String], onPartial:@escaping (String)->Void) async throws -> String {
        onPartial("流式"+source)
        try await Task.sleep(nanoseconds:source == "1" ? 300_000_000 : 40_000_000)
        if source == "3" { throw URLError(.timedOut) }
        return "译"+source
    }
}

/// 代替真实服务：xAI 说可以用，翻译服务说密钥无效。
final class FakeService: URLProtocol {
    nonisolated(unsafe) static var seen: [String:String] = [:]
    override class func canInit(with request:URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let host = request.url!.host!
        DispatchQueue.main.sync { Self.seen[host] = request.value(forHTTPHeaderField:"Authorization") }
        let reply = HTTPURLResponse(url:request.url!, statusCode:host == "api.x.ai" ? 200 : 401, httpVersion:nil, headerFields:nil)!
        client?.urlProtocol(self, didReceive:reply, cacheStoragePolicy:.notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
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
        solo.start()
        precondition(solo.state == "连接云端" && first.isRunning)
        first.ready()
        solo.send(Array(repeating:0.1,count:16000))
        first.onExit?(1)
        precondition(solo.cloudUnavailable && solo.state.contains("正在重连"))
        solo.send(Array(repeating:0.1,count:16000))
        solo.connect()
        again.ready()
        precondition(again.samples.count == 32000 && solo.state == "云端 xAI")
        again.onExit?(401)
        precondition(solo.state.contains("拒绝了密钥"))
        solo.finish()
        let c = Controller()
        c.buildMainMenu()
        let edit = NSApp.mainMenu!.item(withTitle:"编辑")!.submenu!
        precondition(edit.items.contains { $0.keyEquivalent == "v" && $0.action == #selector(NSText.paste(_:)) })
        c.buildStatusItem()
        let menu = c.statusItem.menu!
        precondition(menu.item(withTitle:"回看本场字幕…")?.action == #selector(Controller.showHistory))
        precondition(menu.item(withTitle:"客户词库")?.submenu?.item(withTitle:"新增客户…") != nil)
        precondition(menu.item(withTitle:"设置…")?.action == #selector(Controller.showSettings))
        precondition(c.startItem.title == "开始会议…")
        NSStatusBar.system.removeStatusItem(c.statusItem)
        print("PASS menu structure and actions")
        c.overlay = OverlayView(frame:NSRect(x:0,y:0,width:640,height:160))
        c.translator = FakeTranslator()
        c.recording = true
        for i in 1...4 { c.handle(["t":"final","uid":i,"text":String(i)]) }
        precondition(c.finalTasks.count == 2)
        try await Task.sleep(nanoseconds:150_000_000)
        precondition(c.nextCommit == 0 && c.pendingResults[1] == "译2")
        precondition(c.overlay.currentLabel.stringValue == "流式1")
        try await Task.sleep(nanoseconds:400_000_000)
        precondition(c.finals.map{$0.zh ?? "missing"} == ["译1","译2","","译4"])
        c.handle(["t":"partial","uid":5,"text":"草稿未完成"])
        c.handle(["t":"drop","uid":5])
        c.handle(["t":"final","uid":6,"text":"1"])
        c.resetCaptions()
        try await Task.sleep(nanoseconds:350_000_000)
        precondition(c.finals.isEmpty && c.nextCommit == 0 && c.partialZh.isEmpty)
        let styled = Highlights.styled("R$ 12,50/吨 10%",font:.systemFont(ofSize:16),color:.white)
        precondition(styled.attribute(.backgroundColor,at:4,effectiveRange:nil) != nil)
        print("PASS routing, replay, timestamps, glossary, streaming, ordering, cancellation, highlights")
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

        precondition(KeyField.clean("  sk-abc \n") == "sk-abc")
        for bad in ["", " \n", "sk abc", "密钥", "a\u{0}b"] { precondition(KeyField.clean(bad) == nil) }
        for (status, good) in [(200, true), (401, false), (402, false), (500, false), (0, false)] {
            precondition(KeyField.verdict(status).good == good)
        }
        let fields = KeyField.list(Config.load())
        precondition(fields.map(\.service) == ["hearlate-xai", "hearlate-chat"])
        precondition(fields.allSatisfy { $0.check?.scheme == "https" && $0.site?.scheme == "https" })
        precondition(fields[1].check?.absoluteString == "https://api.deepseek.com/models")
        precondition(Config.set("chat_base_url", "https://example.invalid/v1/"))
        let other = KeyField.list(Config.load())[1]
        precondition(other.title.contains("example.invalid") && other.site == nil)
        precondition(other.check?.absoluteString == "https://example.invalid/v1/models")
        precondition(Config.set("chat_base_url", "https://api.deepseek.com"))

        precondition(Config.set("python", "") && !SettingsWindow.canRecognize(Config.load()))
        precondition(Keychain.save("xai-test", service:"hearlate-xai"))
        precondition(SettingsWindow.canRecognize(Config.load()))
        precondition(Config.set("live_asr", "whisper") && !SettingsWindow.canRecognize(Config.load()))
        precondition(Config.set("live_asr", "xai"))
        Keychain.remove(service:"hearlate-xai")
        let network = URLSessionConfiguration.ephemeral
        network.protocolClasses = [FakeService.self]
        let window = SettingsWindow(session:URLSession(configuration:network))
        window.build()
        precondition(window.view!.fittingSize.width > 400 && window.rows.allSatisfy { $0.remove.isHidden })
        window.rows[0].input.stringValue = " xai-pasted\n"
        window.rows[1].input.stringValue = "sk wrong"
        window.saveButton.performClick(nil)
        while !window.saveButton.isEnabled { try await Task.sleep(nanoseconds:20_000_000) }
        precondition(Keychain.read(service:"hearlate-xai") == "xai-pasted" && window.rows[0].input.stringValue.isEmpty)
        precondition(window.rows[0].status.stringValue.contains("可以用") && !window.rows[0].remove.isHidden)
        precondition(window.rows[1].status.stringValue.contains("不像密钥") && !window.rows[1].field.saved)
        precondition(FakeService.seen == ["api.x.ai":"Bearer xai-pasted"])
        window.rows[1].input.stringValue = "sk-chat"
        window.saveButton.performClick(nil)
        while !window.saveButton.isEnabled { try await Task.sleep(nanoseconds:20_000_000) }
        precondition(window.rows[1].status.stringValue.contains("密钥无效") && window.rows[1].field.saved)
        precondition(FakeService.seen["api.deepseek.com"] == "Bearer sk-chat")   // 密钥只发给对应的服务
        for row in window.rows { row.remove.performClick(nil) }
        precondition(window.rows.allSatisfy { !$0.field.saved })
        print("PASS keychain, key fields, settings window")
    }
}
