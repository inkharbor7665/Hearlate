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
        precondition(Config.set("python", "custom runtime/bin/python"))
        precondition(Paths.python == Paths.appSupport + "/custom runtime/bin/python")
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
        let c = Controller()
        c.buildStatusItem()
        let menu = c.statusItem.menu!
        precondition(menu.item(withTitle:"回看本场字幕…")?.action == #selector(Controller.showHistory))
        precondition(menu.item(withTitle:"客户词库")?.submenu?.item(withTitle:"新增客户…") != nil)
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
}
