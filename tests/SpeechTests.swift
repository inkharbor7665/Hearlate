import AVFoundation
// 实时识别和实时翻译的测试。只连本机假服务器，消息格式照各家公开文档写。

import Foundation
import Network

/// 假的 WebSocket 服务器：记下收到的每一帧，交给 reply 决定回什么。
final class SocketServer {
    private let listener: NWListener
    private let q = DispatchQueue(label: "socket-server")
    private var links: [NWConnection] = []
    private var got: [Data] = []
    var frames: [Data] { q.sync { got } }
    var url: String { "http://127.0.0.1:\(listener.port!.rawValue)/v1" }
    let greeting: [String]
    let reply: (Data, Int) -> [String]

    init(greeting: [String] = [], reply: @escaping (Data, Int) -> [String] = { _, _ in [] }) throws {
        self.greeting = greeting
        self.reply = reply
        let options = NWProtocolWebSocket.Options()
        options.autoReplyPing = true
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        listener = try NWListener(using: parameters)
        let up = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { up.signal() } }
        listener.newConnectionHandler = { [weak self] link in
            guard let self else { return }
            self.links.append(link)
            link.stateUpdateHandler = { state in
                if case .ready = state { self.greeting.forEach { self.send($0, link) } }
            }
            link.start(queue: self.q)
            self.receive(link)
        }
        listener.start(queue: q)
        precondition(up.wait(timeout: .now() + 5) == .success)
    }

    private func receive(_ link: NWConnection) {
        link.receiveMessage { [weak self] data, context, _, error in
            guard let self, error == nil else { return }
            let info = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            let data = data ?? Data()
            if !data.isEmpty || info?.opcode == .text {     // Soniox 用空的文字消息表示说完了
                self.got.append(data)
                self.reply(data, self.got.count).forEach { self.send($0, link) }
            }
            self.receive(link)
        }
    }

    private func send(_ text: String, _ link: NWConnection) {
        let context = NWConnection.ContentContext(identifier: "t", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        link.send(content: Data(text.utf8), contentContext: context, completion: .idempotent)
    }

    func stop() { q.sync { links.forEach { $0.cancel() }; listener.cancel() } }
}

/// 假的 HTTP 服务器：每个请求按顺序取一个回答。
final class HTTPServer {
    struct Request { let head: String; let body: [String: Any]; let text: String }
    private let listener: NWListener
    private let q = DispatchQueue(label: "http-server")
    private var got: [Request] = []
    private var replies: [String]
    var requests: [Request] { q.sync { got } }
    var url: String { "http://127.0.0.1:\(listener.port!.rawValue)" }

    init(_ replies: [String]) throws {
        self.replies = replies
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        listener = try NWListener(using: parameters)
        let up = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { up.signal() } }
        listener.newConnectionHandler = { [weak self] link in
            guard let self else { return }
            link.start(queue: self.q)
            self.read(link, Data())
        }
        listener.start(queue: q)
        precondition(up.wait(timeout: .now() + 5) == .success)
    }

    private func read(_ link: NWConnection, _ before: Data) {
        link.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, _, error in
            guard let self, error == nil, let data else { return }
            let all = before + data
            guard let split = all.range(of: Data("\r\n\r\n".utf8)) else { self.read(link, all); return }
            let head = String(decoding: all[..<split.lowerBound], as: UTF8.self)
            let size = head.lowercased().components(separatedBy: "content-length: ").dropFirst().first
                .flatMap { Int($0.prefix { $0.isNumber }) } ?? 0
            let body = all[split.upperBound...]
            guard body.count >= size else { self.read(link, all); return }
            self.got.append(Request(head: head, body: (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:],
                                    text: String(decoding: body, as: UTF8.self)))
            let reply = self.replies.count > 1 ? self.replies.removeFirst() : self.replies[0]
            link.send(content: Data(reply.utf8), completion: .contentProcessed { _ in link.cancel() })
        }
    }

    static func stream(_ events: [String]) -> String {
        "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n" + events.map { "data: \($0)\n\n" }.joined()
    }
    static func status(_ code: Int, _ extra: String = "") -> String {
        "HTTP/1.1 \(code) X\r\n\(extra)Content-Length: 2\r\nConnection: close\r\n\r\n{}"
    }
    static func openAI(_ pieces: String...) -> String {
        stream(pieces.map { "{\"choices\":[{\"delta\":{\"content\":\"\($0)\"},\"finish_reason\":null}]}" } + ["[DONE]"])
    }
}

func endpoint(_ stream: String, _ url: String, model: String = "m", options: [String: Any] = [:], api: String = "") -> Endpoint {
    Endpoint(id: stream, name: stream, api: api, baseURL: url, keyService: "", env: "", keyOptional: false, model: model,
             options: options.merging(["stream": stream]) { a, _ in a })
}

func object(_ data: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:] }
func words(_ list: [(String, Double, Double)], key: String = "text", extra: String = "") -> String {
    "[" + list.map { "{\"\(key)\":\"\($0.0)\",\"start\":\($0.1),\"end\":\($0.2)\(extra)}" }.joined(separator: ",") + "]"
}
func tone(_ seconds: Double, _ level: Float = 0.2) -> [Float] {
    (0..<Int(seconds * 16000)).map { sin(Float($0) * 0.2) * level }
}

/// 跑一条连接，把事件收齐。
@MainActor final class Session {
    let source: StreamingSTT
    private(set) var events: [[String: Any]] = []
    private(set) var exit: Int32?
    init(_ stream: String, _ url: String, language: String = "auto", terms: [String] = []) throws {
        let e = endpoint(stream, url)
        source = StreamingSTT(name: stream) { SpeechDialects.make(e, key: "test-key", language: $0, terms: terms) }
        source.onEvent = { [weak self] event in MainActor.assumeIsolated { self?.events.append(event) } }
        source.onExit = { [weak self] code in MainActor.assumeIsolated { self?.exit = code } }
        try source.start(language: language)
    }
    func kinds(_ t: String) -> [[String: Any]] { events.filter { $0["t"] as? String == t } }
    var finals: [String] { kinds("final").map { $0["text"] as? String ?? "" } }
    func wait(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<400 {
            if done() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        fatalError("等不到：\(what)，已收到 \(events)，退出码 \(String(describing: exit))")
    }
}

@main struct SpeechTests {
    @MainActor static func main() async throws {
        setvbuf(stdout, nil, _IOLBF, 0)   // 中途失败时也能看到前面过了哪些
        sentences()
        try pauses()
        requests()
        try await checkStandard()
        try await xai()
        try await deepgram()
        try await elevenlabs()
        try await assemblyai()
        try await soniox()
        try await corrections()
        try await openai()
        try await refusals()
        try await translation()
        try await fallback()
        try await withoutKeys()
        try selection()
        try await onThisMac()
        try await liveCalibratorHTTP()
        try await freeRoute()
        meetings()
        hotKeys()
        calendar()
        notes()
        captionWatch()
        try await clips()
        reminders()
    }

    static func reminders() {
        func todo(_ id: String, _ folder: String = "/Users/someone/Archives/周会_20260101") -> MeetingTodo {
            MeetingTodo(folder: folder, id: id, text: "发报价", meeting: "周会")
        }
        let link = todo("a1").link!
        precondition(link.scheme == "hearlate" && !link.absoluteString.contains("someone"))   // 不带本机路径
        precondition(TodoReminders.fresh([todo("a1"), todo("a1"), todo("b2")], existing: []).map(\.id) == ["a1", "b2"])
        precondition(TodoReminders.fresh([todo("a1"), todo("b2")], existing: [link]).map(\.id) == ["b2"])
        precondition(TodoReminders.fresh([todo("a1", "/别处/另一场")], existing: [link]).count == 1)       // 编号一样，会议不同
        print("PASS reminders")
    }

    /// 录一段每秒音量不同的声音，截中间一段，看时间对不对。
    static func clips() async throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("hearlate-clip-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("录音.m4a"), target = dir.appendingPathComponent(AudioClip.name("报价/周会", start: 754))
        precondition(target.lastPathComponent == "报价 周会 12分34秒.m4a" && AudioClip.name("", start: 3661) == "会议 1小时1分1秒.m4a")
        try {
            let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1]
            let file = try AVAudioFile(forWriting: source, settings: settings)
            let sound = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16000 * 20)!
            sound.frameLength = 16000 * 20
            for i in 0..<Int(sound.frameLength) { sound.floatChannelData![0][i] = (8..<10).contains(i / 16000) ? sin(Float(i) * 0.2) * 0.5 : 0 }
            try file.write(from: sound)
        }()
        for _ in 0..<2 {   // 第二次要能换掉已有的
            let length = try await AudioClip.export(from: source, start: 8, end: 10, to: target)
            precondition(abs(length - 3) < 0.01)
        }
        let clip = try AVAudioFile(forReading: target)
        let read = AVAudioPCMBuffer(pcmFormat: clip.processingFormat, frameCapacity: AVAudioFrameCount(clip.length))!
        try clip.read(into: read)
        let loud = (0..<Int(read.frameLength)).filter { abs(read.floatChannelData![0][$0]) > 0.1 }.map { Double($0) / 16000 }
        precondition(abs(loud.first! - 0.5) < 0.15 && abs(loud.last! - 2.5) < 0.15, "\(loud.first!) \(loud.last!) \(clip.length)")
        for (a, b, wanted) in [(30.0, 31.0, AudioClip.Failure.badRange), (5, 5, .badRange)] {
            do { try await AudioClip.export(from: source, start: a, end: b, to: target); preconditionFailure() }
            catch let error as AudioClip.Failure { precondition(error == wanted) }
        }
        do { try await AudioClip.export(from: dir.appendingPathComponent("没有.m4a"), start: 0, end: 1, to: target); preconditionFailure() }
        catch let error as AudioClip.Failure { precondition(error == .noAudio) }
        let left = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        precondition(left.count == 2, "\(left)")   // 不留半截文件
        print("PASS audio clips")
    }

    static func captionWatch() {
        var watch = CaptionWatch()
        let quiet = [Float](repeating: 0.0005, count: 16000)
        func talk(_ seconds: Int) { for _ in 0..<seconds { watch.hear(tone(1)); watch.hear(quiet) } }
        for _ in 0..<60 { watch.hear(quiet) }
        precondition(!watch.stuck)                                   // 没人说话不提醒
        talk(8)
        precondition(!watch.stuck)
        talk(20)
        precondition(watch.stuck)
        watch.see(["t": "partial", "text": ""])
        watch.see(["t": "drop"])
        precondition(watch.stuck)                                    // 空的草稿不算出字
        watch.see(["t": "final", "text": "Hello"])
        precondition(!watch.stuck)
        talk(8)
        precondition(!watch.stuck)
        print("PASS caption watch")
    }

    static func notes() {
        let dir = NSTemporaryDirectory() + "hearlate-notes-" + UUID().uuidString
        precondition(!MeetingNotes.add(to: dir, at: 1))      // 目录不在时要说没记上
        try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        precondition(MeetingNotes.add(to: dir, at: 12.345) && MeetingNotes.add(to: dir, at: -1, text: " 要问\n\"交期\" "))
        let lines = try! String(contentsOfFile: dir + "/notes.jsonl", encoding: .utf8).split(separator: "\n").map { object(Data($0.utf8)) }
        precondition(lines.count == 2 && lines[0]["at"] as? Double == 12.35 && lines[0]["text"] as? String == "")
        precondition(lines[1]["at"] as? Double == 0 && lines[1]["text"] as? String == "要问\n\"交期\"")
        print("PASS notes")
    }

    static func calendar() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func event(_ name: String, _ from: Double, _ to: Double, meeting: Bool = true) -> CalendarMeeting {
            CalendarMeeting(name: name, start: now.addingTimeInterval(from * 60), end: now.addingTimeInterval(to * 60), attendees: [], looksLikeMeeting: meeting)
        }
        func pick(_ events: CalendarMeeting...) -> String? { MeetingCalendar.pick(events, now: now)?.name }
        precondition(pick() == nil && pick(event("还早", 20, 50), event("开完了", -60, 0), event("", -5, 30)) == nil)
        precondition(pick(event("马上开始", 5, 35)) == "马上开始")
        precondition(pick(event("写报告", -1, 60, meeting: false), event("周会", -30, 30)) == "周会")
        precondition(pick(event("上一场拖堂", -60, 10), event("这一场", -2, 30)) == "这一场")
        precondition(MeetingCalendar.names([" 张三 ", "a@example.com", "张三", "", "Maria"]) == ["张三", "Maria"])
        precondition(MeetingCalendar.hasLink("https://us02web.Zoom.us/j/1") && !MeetingCalendar.hasLink("三楼会议室"))
        print("PASS calendar")
    }

    static func meetings() {
        var w = MeetingWatch()
        let zoom = ["us.zoom.xos"], chrome = ["com.google.Chrome.helper"]
        precondition(w.update(using: ["com.apple.VoiceMemos"], now: 0) == nil && w.current == nil)
        precondition(w.update(using: zoom, now: 0) == nil)
        precondition(w.update(using: [], now: 4) == nil)            // 只试了一下麦克风
        precondition(w.update(using: zoom, now: 8) == nil)
        precondition(w.update(using: zoom, now: 12) == nil)
        precondition(w.update(using: chrome + zoom, now: 16) == .began("Zoom"))
        precondition(w.update(using: zoom, now: 20) == nil)         // 只提醒一次
        precondition(w.update(using: [], now: 24) == nil)
        precondition(w.update(using: zoom, now: 40) == nil)         // 断开一小会儿不算结束
        precondition(w.update(using: chrome, now: 44) == nil)
        precondition(w.update(using: chrome, now: 64) == .ended("Zoom") && w.current == nil)
        precondition(w.update(using: chrome, now: 68) == nil)
        precondition(w.update(using: chrome, now: 76) == .began("浏览器"))
        w = MeetingWatch()
        let chat = ["com.tencent.xinWeChat"]
        precondition(w.update(using: chat, now: 0) == nil && w.update(using: chat, now: 60) == nil)   // 发语音消息
        precondition(w.update(using: chat, now: 66) == .began("微信"))
        precondition(MeetingWatch.name("com.microsoft.teams2") == "Teams" && MeetingWatch.name("com.tencent.meeting") == "腾讯会议")
        print("PASS meeting detection")
    }

    @MainActor static func hotKeys() {
        let combo = KeyCombo("Option+control+m")
        precondition(combo?.text == "control+option+M" && combo?.symbols == "⌃⌥M" && combo.flatMap { KeyCombo($0.text) } == combo)
        precondition(KeyCombo("F5")?.symbols == "F5" && KeyCombo("command+shift+Space")?.symbols == "⇧⌘Space")
        // 单个字母、只带 shift、没有主键、多个主键、认不出的键都不收
        precondition(["M", "shift+M", "control", "control+M+N", "control+?", "", "F"].allSatisfy { KeyCombo($0) == nil })
        print("PASS hot keys")
    }

    static func sentences() {
        func w(_ t: String, _ s: Double) -> SpokenWord { SpokenWord(text: t, start: s, end: s + 0.4) }
        var b = SentenceBuilder()
        precondition(b.add([w("Hello", 0), w("there.", 0.5), w("How", 1)], turnEnd: false).map(SentenceBuilder.text) == ["Hello there."])
        precondition(SentenceBuilder.text(b.pending) == "How")
        precondition(b.add([w("are", 1.5), w("you", 2)], turnEnd: true).map(SentenceBuilder.text) == ["How are you"] && b.pending.isEmpty)
        // 一口气说超过 20 秒，在最后一个逗号处切开
        let long = (0..<25).map { w($0 == 20 ? "word," : "word", Double($0)) }
        precondition(b.add(long, turnEnd: false).map(\.count) == [21] && b.pending.count == 4)
        // 已经收到过小段时，重发的整句不能再出一遍
        precondition(b.restate([w("whole", 0), w("sentence", 1)]).map(\.count) == [4])
        precondition(b.restate([w("whole", 0), w("sentence", 1)]).map(SentenceBuilder.text) == ["whole sentence"])
        precondition(SentenceBuilder.text([w("今天", 0), w("开会", 1), w("，", 2), w("OK", 3), w("吗", 4)]) == "今天开会， OK 吗")
        precondition(SentenceBuilder.text([w("안녕", 0), w("하세요", 1)]) == "안녕 하세요")
        print("PASS sentences")
    }

    static func pauses() throws {
        func pcm(_ s: [Float]) -> [Int16] { s.map { Int16($0 * 32767) } }
        let quiet = [Float](repeating: 0.0003, count: 16000)
        let input = pcm(quiet + tone(1.5) + quiet + tone(0.8) + quiet)
        var whole = PauseDetector(), pieces = PauseDetector()
        let a = whole.feed(input)
        var b: [PauseDetector.Action] = []
        for i in stride(from: 0, to: input.count, by: 1000) { b += pieces.feed(Array(input[i..<min(i + 1000, input.count)])) }
        func turns(_ x: [PauseDetector.Action]) -> [[Double]] {
            x.compactMap { if case .pause(let s, let e) = $0 { return [s, e] } else { return nil } }
        }
        func sent(_ x: [PauseDetector.Action]) -> [Int16] { x.flatMap { if case .speech(let s) = $0 { return s } else { return [] } } }
        precondition(turns(a) == turns(b) && sent(a) == sent(b) && turns(a).count == 2)
        let first = turns(a)[0], second = turns(a)[1]
        precondition(first[0] > 0.4 && first[0] < 1 && abs(first[1] - 2.75) < 0.15, "\(first)")
        precondition(second[0] > 3 && second[0] < 3.5 && abs(second[1] - 4.55) < 0.15, "\(second)")
        precondition(sent(a).count < input.count)     // 安静的部分没有发出去
        var endless = PauseDetector()
        let long = endless.feed(pcm(quiet + tone(45)))
        precondition(turns(long).count == 2 && turns(long).allSatisfy { $0[1] - $0[0] <= 20.5 })
        precondition(turns(endless.end()).count == 1 && endless.end().isEmpty)

        var up = Upsampler(), chunked = Upsampler()
        let sound = pcm(tone(0.5))
        let one = up.convert(sound)
        var many: [Int16] = []
        for i in stride(from: 0, to: sound.count, by: 333) { many += chunked.convert(Array(sound[i..<min(i + 333, sound.count)])) }
        precondition(one.count == sound.count * 3 / 2 && many == one)
        for i in 100..<1000 {   // 迟一个 16 kHz 采样，和直接算出来的 24 kHz 正弦对得上
            let want = sin((Float(i) * 2 / 3 - 1) * 0.2) * 0.2 * 32767
            precondition(abs(Float(one[i]) - want) < 60, "\(i) \(one[i]) \(want)")
        }
        print("PASS pause detection and 24 kHz conversion")
    }

    static func requests() {
        func make(_ stream: String, _ base: String, _ language: String) -> URLRequest {
            SpeechDialects.make(endpoint(stream, base), key: "test-key", language: language, terms: ["C++", "Demo & Co"])!.request()!
        }
        let x = make("xai", "https://api.x.ai/v1", "pt")
        precondition(x.url!.absoluteString.hasPrefix("wss://api.x.ai/v1/stt?model=m&") && x.url!.query!.contains("language=pt"))
        precondition(x.url!.query!.contains("keyterm=C%2B%2B&keyterm=Demo%20%26%20Co"))
        precondition(x.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
        let d = make("deepgram", "https://api.deepgram.com/v1", "auto")
        precondition(d.url!.path == "/v1/listen" && d.url!.query!.contains("language=multi"))
        precondition(d.value(forHTTPHeaderField: "Authorization") == "Token test-key")
        let l = make("elevenlabs", "https://api.elevenlabs.io/v1", "ja")
        precondition(l.url!.path == "/v1/speech-to-text/realtime" && l.url!.query!.contains("language_code=ja"))
        precondition(l.value(forHTTPHeaderField: "xi-api-key") == "test-key")
        let o = make("openai", "https://api.openai.com/v1", "en")
        precondition(o.url!.absoluteString == "wss://api.openai.com/v1/realtime?intent=transcription")
        let a = make("assemblyai", "https://api.assemblyai.com/v2", "en")
        precondition(a.url!.absoluteString.hasPrefix("wss://streaming.assemblyai.com/v3/ws?speech_model=m&"))
        precondition(a.url!.query(percentEncoded: false)!.contains("language_codes=[\"en\"]") && a.value(forHTTPHeaderField: "Authorization") == "test-key")
        let n = make("soniox", "https://api.soniox.com/v1", "en")
        precondition(n.url!.absoluteString == "wss://stt-rt.soniox.com/transcribe-websocket" && n.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
        for r in [x, d, l, o, a, n] { precondition(!r.url!.absoluteString.contains("test-key")) }
        print("PASS connection requests")
    }

    @MainActor static func checkStandard() async throws {
        for ready in [true, false] {
            let server = try SocketServer(greeting: [ready ? #"{"type":"transcript.created"}"# : #"{"type":"error"}"#])
            var cfg = Config()
            cfg.raw["stt_base_url"] = server.url
            let endpoint = Services.speech(cfg, stage: .live)!
            precondition(endpoint.baseURL == server.url)
            do {
                try await XaiSpeech.checkConnection(endpoint, key: "candidate")
                precondition(ready)
            } catch {
                precondition(!ready)
            }
            precondition(server.frames.isEmpty)
            server.stop()
        }
        // OpenAI 实时通道握手：发 session.update，收到 session.updated 即通过，不发音频
        for ready in [true, false] {
            let server = try SocketServer(greeting: [#"{"type":"session.created"}"#]) { data, _ in
                if object(data)["type"] as? String == "session.update" {
                    return [ready ? #"{"type":"session.updated"}"# : #"{"type":"error","error":{"code":"invalid_api_key"}}"#]
                }
                return []
            }
            var cfg = Config()
            cfg.raw["live_asr"] = "openai"
            cfg.raw["final_asr"] = "openai"
            cfg.raw["stt_base_url"] = server.url
            let endpoint = Services.speech(cfg, stage: .live)!
            do {
                try await SpeechDialects.checkConnection(endpoint, key: "candidate")
                precondition(ready)
            } catch {
                precondition(!ready)
            }
            precondition(server.frames.allSatisfy { object($0)["type"] as? String != "input_audio_buffer.append" })
            server.stop()
        }
        // 非流式一条龙服务商（如 Gemini）不需要 WebSocket 握手
        var geminiCfg = Config()
        geminiCfg.raw["live_asr"] = "gemini"
        geminiCfg.raw["final_asr"] = "gemini"
        try await SpeechDialects.checkConnection(Services.speech(geminiCfg, stage: .live)!, key: "candidate")
        print("PASS standard speech handshake without audio")
    }

    @MainActor static func xai() async throws {
        let server = try SocketServer(greeting: ["{\"type\":\"transcript.created\"}"]) { data, n in
            if object(data)["type"] as? String == "audio.done" { return ["{\"type\":\"transcript.done\"}"] }
            guard n == 1 else { return [] }
            return ["{\"type\":\"transcript.partial\",\"text\":\"Hello the\"}",
                    "{\"type\":\"transcript.partial\",\"is_final\":true,\"words\":\(words([("Hello", 0.1, 0.4), ("there.", 0.5, 0.9), ("Next", 1, 1.3)]))}",
                    "{\"type\":\"transcript.partial\",\"text\":\"one\"}",
                    "{\"type\":\"transcript.partial\",\"speech_final\":true,\"is_final\":true,\"words\":\(words([("Hello", 0, 0.4), ("there.", 0.5, 0.9), ("Next", 1, 1.3)]))}"]
        }
        let s = try Session("xai", server.url)
        s.source.send(tone(2.5))
        try await s.wait("两句") { s.finals.count == 2 }
        precondition(s.finals == ["Hello there.", "Next"])
        precondition(s.kinds("partial").map { $0["text"] as! String } == ["Hello the", "Next", "Next one"])
        precondition(s.kinds("final")[0]["start"] as? Double == 0.1 && s.kinds("final")[1]["end"] as? Double == 1.3)
        precondition(server.frames.map(\.count) == [32000, 32000, 16000])   // 连上之前攒的声音，每帧最多 1 秒
        s.source.finish()
        try await s.wait("收尾") { !s.source.isRunning }
        precondition(s.exit == nil)
        server.stop()
        print("PASS xAI")
    }

    @MainActor static func deepgram() async throws {
        func result(_ final: Bool, _ end: Bool, _ text: String, _ list: [(String, Double, Double)]) -> String {
            "{\"type\":\"Results\",\"is_final\":\(final),\"speech_final\":\(end),\"channel\":{\"alternatives\":[{\"transcript\":\"\(text)\",\"words\":\(words(list, key: "word", extra: ",\"punctuated_word\":\"\(list.last?.0.capitalized ?? "")\""))}]}}"
        }
        let server = try SocketServer { data, n in
            if object(data)["type"] as? String == "CloseStream" { return ["{\"type\":\"Metadata\"}"] }
            return n == 1 ? [result(false, false, "bom", []), result(true, false, "bom", [("bom", 0.2, 0.5)]),
                             result(true, true, "dia", [("dia", 0.6, 0.9)]), result(true, true, "", [])] : []
        }
        let s = try Session("deepgram", server.url, language: "pt")
        s.source.send(tone(1))
        try await s.wait("一句") { s.finals.count == 1 }
        precondition(s.finals == ["Bom Dia"] && s.kinds("ready").count == 1)
        s.source.finish()
        try await s.wait("收尾") { !s.source.isRunning }
        server.stop()
        print("PASS Deepgram")
    }

    @MainActor static func elevenlabs() async throws {
        let server = try SocketServer(greeting: ["{\"message_type\":\"session_started\",\"session_id\":\"x\"}"]) { data, n in
            let message = object(data)
            precondition(message["message_type"] as? String == "input_audio_chunk" && message["sample_rate"] as? Int == 16000)
            if message["commit"] as? Bool == true {
                return ["{\"message_type\":\"committed_transcript_with_timestamps\",\"text\":\"end\",\"words\":null}"]
            }
            precondition(Data(base64Encoded: message["audio_base_64"] as! String)!.count == 32000)
            return n == 1 ? ["{\"message_type\":\"partial_transcript\",\"text\":\"こんに\"}",
                             "{\"message_type\":\"committed_transcript\",\"text\":\"こんにちは\"}",
                             "{\"message_type\":\"committed_transcript_with_timestamps\",\"text\":\"こんにちは\",\"words\":[{\"text\":\"こん\",\"start\":0.1,\"end\":0.3,\"type\":\"word\"},{\"text\":\" \",\"type\":\"spacing\"},{\"text\":\"にちは\",\"start\":0.3,\"end\":0.8,\"type\":\"word\"}]}"] : []
        }
        let s = try Session("elevenlabs", server.url, language: "ja")
        s.source.send(tone(1))
        try await s.wait("一句") { s.finals.count == 1 }
        precondition(s.finals == ["こんにちは"] && s.kinds("final")[0]["end"] as? Double == 0.8)
        s.source.finish()
        try await s.wait("没带时间的最后一句") { s.finals.count == 2 }
        precondition(s.kinds("final")[1]["start"] as? Double == 0.8 && s.kinds("final")[1]["end"] as? Double == 1)
        server.stop()
        print("PASS ElevenLabs")
    }

    /// 和 test_library.py 的 TestFixes 用同一组例子，保证实时字幕和会后整理改法一样。
    @MainActor static func corrections() async throws {
        let fix = Corrections(["art": "Art", "hear late": "Hearlate", "小明": "晓明", "晓明": "错", "": "x"])
        precondition(fix.apply("start art, Hear  Late 小明") == "start Art, Hearlate 晓明")
        precondition(Corrections(["C++": "Cpp"]).apply("用c++写") == "用Cpp写")
        precondition(Corrections([:]).isEmpty && Corrections(["a": "$1"]).apply("a 😀 A") == "$1 😀 $1")
        final class Fake: CaptionSource {
            var onEvent: (([String: Any]) -> Void)?, onExit: ((Int32) -> Void)?
            var isRunning = true
            func start(language: String) throws {}
            func send(_ samples: [Float]) {}
            func finish() { onExit?(0) }
        }
        let fake = Fake(), source = CorrectedSource(fake, fix)
        var seen: [String] = [], code: Int32 = -1
        source.onEvent = { seen.append($0["text"] as? String ?? $0["t"] as! String) }
        source.onExit = { code = $0 }
        fake.onEvent?(["t": "ready"])
        fake.onEvent?(["t": "final", "text": "hear late", "start": 1.0])
        source.finish()
        precondition(seen == ["ready", "Hearlate"] && code == 0)
        print("PASS corrections")
    }

    @MainActor static func assemblyai() async throws {
        func turn(_ end: Bool, _ list: [(String, Double, Double)]) -> String {
            "{\"type\":\"Turn\",\"end_of_turn\":\(end),\"transcript\":\"\",\"words\":\(words(list))}"
        }
        let server = try SocketServer(greeting: ["{\"type\":\"Begin\",\"id\":\"x\"}"]) { data, n in
            if object(data)["type"] as? String == "Terminate" { return ["{\"type\":\"Termination\"}"] }
            return n == 1 ? [turn(false, [("One", 0, 400)]),
                             turn(true, [("One", 0, 400), ("two.", 4000, 4500), ("Three", 4600, 5000), ("four.", 5100, 5600)])] : []
        }
        let s = try Session("assemblyai", server.url)
        for _ in 0..<20 { s.source.send([Float](repeating: 0.1, count: 160)) }   // 每次只来 10 毫秒
        try await s.wait("一段") { s.finals.count == 2 }
        precondition(s.finals == ["One two.", "Three four."] && s.kinds("final")[1]["start"] as? Double == 4.6)
        precondition(server.frames.allSatisfy { $0.count >= 3200 })
        s.source.finish()
        try await s.wait("收尾") { !s.source.isRunning }
        server.stop()
        print("PASS AssemblyAI")
    }

    @MainActor static func soniox() async throws {
        func reply(_ list: [(String, Int, Int, Bool)], _ extra: String = "") -> String {
            let tokens = list.map { "{\"text\":\"\($0.0)\",\"start_ms\":\($0.1),\"end_ms\":\($0.2),\"is_final\":\($0.3)}" }
            return "{\"tokens\":[\(tokens.joined(separator: ","))]\(extra)}"
        }
        var sentAudio = false
        let server = try SocketServer { data, _ in
            let message = object(data)
            if message["type"] as? String == "ping" { return ["{\"type\":\"pong\",\"id\":1}"] }
            if message["model"] != nil {
                precondition(message["audio_format"] as? String == "pcm_s16le" && message["language_hints"] as? [String] == ["en"] && message["api_key"] == nil)
                return []
            }
            if data.isEmpty { return [reply([("bye", 3000, 3200, true)]), reply([], ",\"finished\":true")] }
            if sentAudio { return [] }
            sentAudio = true
            return [reply([("Hel", 100, 200, false)]),
                    reply([("Hel", 100, 200, true), ("lo", 200, 300, false)]),
                    reply([("lo", 200, 300, true), (" the", 400, 500, true), ("re", 500, 600, false)]),
                    reply([("re", 500, 600, true), (".", 600, 610, true), (" N", 1000, 1100, true), ("ext", 1100, 1200, false)]),
                    reply([("ext", 1100, 1200, true), ("<end>", 1200, 1200, true)])]
        }
        let s = try Session("soniox", server.url, language: "en")
        s.source.send(tone(1))
        try await s.wait("两句") { s.finals.count == 2 }
        precondition(s.finals == ["Hello there.", "Next"], "\(s.finals)")
        precondition(s.kinds("partial").map { $0["text"] as! String } == ["Hel", "Hello", "Hello there", "Next"], "\(s.kinds("partial"))")
        precondition(s.kinds("final")[0]["start"] as? Double == 0.1 && s.kinds("final")[1]["end"] as? Double == 1.2)
        s.source.finish()
        // 断开以后，最后一句还要排队回到主线程，得一起等
        try await s.wait("收尾") { !s.source.isRunning && s.finals.last == "bye" }
        server.stop()
        print("PASS Soniox")
    }

    @MainActor static func openai() async throws {
        var commits = 0
        let prefix = "conversation.item.input_audio_transcription"
        let server = try SocketServer(greeting: ["{\"type\":\"session.created\"}"]) { data, _ in
            let message = object(data)
            switch message["type"] as? String {
            case "session.update":
                let input = ((message["session"] as! [String: Any])["audio"] as! [String: Any])["input"] as! [String: Any]
                let t = input["transcription"] as! [String: Any]
                precondition(t["languages"] as? [String] == ["en"] && t["keywords"] as? [String] == ["a b"] && input["turn_detection"] is NSNull)
                return ["{\"type\":\"session.updated\"}"]
            case "input_audio_buffer.commit":
                commits += 1
                let id = "item_\(commits)"
                let committed = "{\"type\":\"input_audio_buffer.committed\",\"item_id\":\"\(id)\"}"
                let delta = "{\"type\":\"\(prefix).delta\",\"item_id\":\"\(id)\",\"delta\":\"draft \(commits)\"}"
                // 第二句先回来，第一句后回来，字幕仍要按说话先后出
                if commits == 1 { return [delta, committed] }
                return [delta, committed, "{\"type\":\"\(prefix).completed\",\"item_id\":\"item_2\",\"transcript\":\"second\"}",
                        "{\"type\":\"\(prefix).completed\",\"item_id\":\"item_1\",\"transcript\":\"first\"}"]
            default: return []
            }
        }
        let s = try Session("openai", server.url, language: "en", terms: ["a<b"])
        let quiet = [Float](repeating: 0.0003, count: 16000)
        s.source.send(quiet + tone(1.5) + quiet)
        try await s.wait("第一句草稿") { !s.kinds("partial").isEmpty }
        s.source.send(tone(1) + quiet)
        try await s.wait("两句") { s.finals.count == 2 }
        precondition(s.finals == ["first", "second"])
        let times = s.kinds("final").map { [$0["start"] as! Double, $0["end"] as! Double] }
        precondition(times[0][0] > 0.4 && times[0][1] < 3 && times[1][0] > 3 && times[1][1] < 4.9, "\(times)")
        let audio = server.frames.map(object).filter { $0["type"] as? String == "input_audio_buffer.append" }
            .reduce(0) { $0 + Data(base64Encoded: $1["audio"] as! String)!.count }
        precondition(audio > 24000 * 2 * 3 && audio < 24000 * 2 * 5)      // 24 kHz，去掉了大部分安静的声音
        s.source.finish()
        try await s.wait("没有要等的就直接断开") { !s.source.isRunning }
        server.stop()
        print("PASS OpenAI")
    }

    @MainActor static func refusals() async throws {
        let bad = try SocketServer(greeting: ["{\"type\":\"error\",\"error\":{\"code\":\"invalid_api_key\",\"message\":\"private\"}}"])
        let a = try Session("openai", bad.url)
        try await a.wait("密钥被拒") { a.exit != nil }
        precondition(a.exit == 401 && !a.source.isRunning)
        let closed = try HTTPServer([HTTPServer.status(402)])
        let b = try Session("deepgram", closed.url)
        try await b.wait("握手被拒") { b.exit != nil }
        precondition(b.exit == 402)
        // 中途断线：已经定下来的字要留住，并通知上层换别的来源
        let drop = try SocketServer(greeting: ["{\"type\":\"transcript.created\"}"]) { _, n in
            n == 1 ? ["{\"type\":\"transcript.partial\",\"is_final\":true,\"words\":\(words([("half", 0, 0.4)]))}"] : []
        }
        let c = try Session("xai", drop.url)
        c.source.send(tone(1))
        try await c.wait("小段") { !c.kinds("partial").isEmpty }
        drop.stop()
        try await c.wait("断线") { c.exit != nil }
        precondition(c.exit == 1 && c.finals == ["half"])
        bad.stop()
        print("PASS refused keys and dropped connections")
    }

    static func service(_ id: String, _ url: String, api: String = "openai", options: [String: Any] = [:]) -> LiveTranslator.Service {
        .init(endpoint: Endpoint(id: id, name: id, api: api, baseURL: url, keyService: "", env: "", keyOptional: false,
                                 model: id + "-model", options: options), key: "test-key")
    }

    static func translation() async throws {
        let openai = try HTTPServer([HTTPServer.status(400), HTTPServer.openAI("你", "好"), HTTPServer.openAI("<think>嗯", "</think>", "再见")])
        let t = LiveTranslator(services: [service("a", openai.url, options: ["fast": ["reasoning_effort": "none"], "limit_field": "max_completion_tokens"])],
                               target: "Japanese", meeting: "")
        t.glossary = "Demo"
        final class Parts: @unchecked Sendable { var list: [String] = [] }
        let parts = Parts()
        let first = try await t.translate("hello", context: ["before"]) { parts.list.append($0) }
        precondition(first == "你好" && parts.list == ["你", "你好"])
        let second = try await t.translate("bye", context: []) { parts.list.append($0) }
        precondition(second == "再见" && parts.list.last == "再见" && !parts.list.contains { $0.contains("think") })
        let sent = openai.requests
        // 第一次带可选参数被拒，去掉后重试；第二句记得不再带
        precondition(sent.map { $0.body["reasoning_effort"] != nil } == [true, false, false])
        precondition(sent.allSatisfy { $0.body["max_completion_tokens"] as? Int == 1024 && $0.head.contains("Bearer test-key") })
        let system = (sent[0].body["messages"] as! [[String: String]])[0]["content"]!
        precondition(system.contains("into Japanese") && system.contains("Demo") && !system.contains("Meeting context"))

        let claude = try HTTPServer([HTTPServer.stream([
            "{\"type\":\"message_start\",\"message\":{}}",
            "{\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"早\"}}",
            "{\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"上好\"}}", "{\"type\":\"message_stop\"}"])])
        let c = LiveTranslator(services: [service("c", claude.url, api: "anthropic", options: ["fast": ["thinking": ["type": "disabled"]]])],
                               target: "Chinese", meeting: "x")
        let morning = try await c.translate("morning", context: []) { _ in }
        precondition(morning == "早上好")
        let r = claude.requests[0]
        precondition(r.head.hasPrefix("POST /messages") && r.head.lowercased().contains("x-api-key: test-key") && r.body["system"] is String)
        precondition((r.body["messages"] as! [[String: String]]).count == 1)
        print("PASS streaming translation")
        try await privacy()
    }

    /// 号码不能发出去，译文里要还原。代号还没出完时不能露出半截。
    static func privacy() async throws {
        let file = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "tests/privacy_cases.json"))) as! [String: Any]
        for case let pair as [Any] in file["cases"] as! [Any] {
            var mask = NumberMask()
            let text = pair[0] as! String, hidden = mask.hide(text)
            precondition(hidden == pair[1] as? String ?? text, "\(text) → \(hidden)")
            precondition(mask.show(hidden) == text)
        }
        let server = try HTTPServer([HTTPServer.openAI("Call PHO", "NE_", "2 now"), HTTPServer.openAI("Call 13800138000 now")])
        let t = LiveTranslator(services: [service("p", server.url)], target: "English", meeting: "")
        t.hideNumbers = true
        t.localHosts = []
        final class Parts: @unchecked Sendable { var list: [String] = [] }
        let parts = Parts()
        let done = try await t.translate("打13800138000", context: ["邮箱 a@example.com"]) { parts.list.append($0) }
        precondition(done == "Call 13800138000 now" && parts.list == ["Call ", "Call ", "Call 13800138000 now"], "\(parts.list)")
        func asked(_ i: Int) -> String { (server.requests[i].body["messages"] as! [[String: String]])[1]["content"]! }
        precondition(!asked(0).contains("13800138000") && !asked(0).contains("a@example.com") && asked(0).contains("PHONE_"))
        t.localHosts = ["127.0.0.1", "localhost"]   // 本机模型不用遮
        _ = try await t.translate("打13800138000", context: []) { _ in }
        precondition(asked(1).contains("13800138000"))
        // 会议背景和词库也在提示词里，一样要遮。同一个号码用同一个代号，编号从邮箱开始
        for api in ["openai", "anthropic"] {
            let reply = try HTTPServer([api == "openai" ? HTTPServer.openAI("PHONE_2") : HTTPServer.status(500)])
            let all = LiveTranslator(services: [service("m", reply.url, api: api)], target: "English", meeting: "联系人电话 13800138000")
            all.glossary = "b@example.com"
            all.hideNumbers = true
            all.localHosts = []
            let text = try? await all.translate("打13800138000", context: []) { _ in }
            precondition(text == (api == "openai" ? "13800138000" : nil))
            let sent = String(data: try JSONSerialization.data(withJSONObject: reply.requests[0].body), encoding: .utf8)!
            precondition(!sent.contains("13800138000") && !sent.contains("b@example.com") && sent.contains("PHONE_") && sent.contains("EMAIL_"), sent)
        }
        print("PASS number masking")
    }

    static func fallback() async throws {
        let main = try HTTPServer([HTTPServer.status(500)]), spare = try HTTPServer([HTTPServer.openAI("备用")])
        let t = LiveTranslator(services: [service("main", main.url), service("spare", spare.url)], target: "Chinese", meeting: "")
        for _ in 0..<5 {
            let text = try await t.translate("x", context: []) { _ in }
            precondition(text == "备用")
        }
        // 连着失败 3 次后，一分钟内直接用备用的
        precondition(main.requests.count == 3 && spare.requests.count == 5)

        // 没说完就断了不算成功；跳转不跟着走
        let cut = try HTTPServer([HTTPServer.stream(["{\"choices\":[{\"delta\":{\"content\":\"半\"}}]}"]), HTTPServer.status(302, "Location: \(spare.url)/steal\r\n")])
        let u = LiveTranslator(services: [service("cut", cut.url)], target: "Chinese", meeting: "")
        for _ in 0..<2 {
            do {
                _ = try await u.translate("x", context: []) { _ in }
                fatalError("应该失败")
            } catch {}
        }
        precondition(spare.requests.count == 5)
        print("PASS fallback, truncated replies, redirects")
    }

    /// 免费路线的两种：谷歌的网页接口，和本机的 Hy-MT3（这里用脚本代替模型进程）。
    static func withoutKeys() async throws {
        func json(_ text: String) -> String { "HTTP/1.1 200 OK\r\nContent-Length: \(text.utf8.count)\r\nConnection: close\r\n\r\n\(text)" }
        let google = try HTTPServer([json(#"[[["打给 PHONE_1。","Call",null],["谢谢","Thanks",null]],null,"en"]"#), HTTPServer.status(429)])
        let t = LiveTranslator(services: [service("google", google.url + "/single", api: "google")], target: "Chinese", meeting: "机密背景",
                               languages: ("pt", "zh-Hant"))
        t.hideNumbers = true
        t.localHosts = []
        t.glossary = "机密词"
        let text = try await t.translate("Call 13800138000 & say 10%+", context: ["上一句"]) { _ in }
        precondition(text == "打给 13800138000。谢谢", text)
        let sent = google.requests[0]
        precondition(sent.head.hasPrefix("POST /single?client=gtx&sl=pt&tl=zh-TW&dt=t "), sent.head)
        precondition(sent.text == "q=Call%20PHONE_1%20%26%20say%2010%25%2B", sent.text)   // 只有这句话，号码遮住
        precondition(!t.translatesDrafts)
        // 被限流后先停一会儿，不接着发
        for _ in 0..<3 { if (try? await t.translate("x", context: []) { _ in }) != nil { fatalError("应该失败") } }
        precondition(google.requests.count == 2, "\(google.requests.count)")

        let model = try HTTPServer([HTTPServer.openAI("Ho", "la")])
        let folder = NSTemporaryDirectory() + "hymt-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        // 报出端口后等标准输入关掉，再留个记号
        try "sleep 0.3; echo '{\"port\": \(model.url.split(separator: ":").last!)}'; cat >/dev/null; echo \"$LLAMA_API_KEY\" >'\(folder)/closed'\n"
            .write(toFile: folder + "/fake.sh", atomically: true, encoding: .utf8)
        try "#!/bin/sh\nshift; exec /bin/sh \"$@\"\n".write(toFile: folder + "/python", atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder + "/python")
        var key = ""
        do {
            let local = LocalTranslation(python: folder + "/python", script: folder + "/fake.sh")!
            key = local.key
            let options = Services.translators["hymt"]!.raw
            let u = LiveTranslator(services: [service("hymt", "", api: "hymt", options: options)], target: "Spanish", meeting: "背景",
                                   languages: ("en", "es"), local: local)
            final class Parts: @unchecked Sendable { var list: [String] = [] }
            let parts = Parts()
            let hello = try await u.translate("Hello", context: ["before"]) { parts.list.append($0) }   // 等模型就绪再发
            precondition(hello == "Hola" && parts.list == ["Ho", "Hola"] && u.translatesDrafts)
            let body = model.requests[0]
            let messages = body.body["messages"] as! [[String: String]]
            precondition(body.head.hasPrefix("POST /v1/chat/completions") && body.head.contains("Bearer " + key))
            precondition(messages.count == 1 && messages[0]["content"]!.hasPrefix("Translate the following text into Spanish.")
                         && messages[0]["content"]!.hasSuffix("\n\nHello"), "\(messages)")
            let zh = LiveTranslator(services: [service("hymt", "", api: "hymt", options: options)], target: "", meeting: "",
                                    languages: ("en", "zh-Hant"), local: local)
            _ = try await zh.translate("Hello", context: []) { _ in }
            precondition((model.requests[1].body["messages"] as! [[String: String]])[0]["content"]!.hasPrefix("将以下文本翻译为繁体中文，"))
        }
        // 没人用了，进程要自己退出
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: folder + "/closed") { try await Task.sleep(for: .milliseconds(50)) }
        let closed = try String(contentsOfFile: folder + "/closed", encoding: .utf8)
        precondition(closed == key + "\n")
        // 模型没起来：报错，不能一直等
        try "exit 1\n".write(toFile: folder + "/fake.sh", atomically: true, encoding: .utf8)
        if (try? await LocalTranslation(python: folder + "/python", script: folder + "/fake.sh")!.address()) != nil { fatalError("应该失败") }
        print("PASS key-free translation")
    }

    @MainActor static func selection() throws {
        var c = Config.load()
        precondition(LiveSources.englishName("ja") == "Japanese" && LiveSources.englishName("zh-Hant").contains("繁"))
        setenv("OPENAI_API_KEY", "test-key", 1)
        setenv("GROQ_API_KEY", "test-key", 1)
        c.raw["live_asr"] = "openai"
        precondition(LiveSources.cloud(c, terms: [])?() is StreamingSTT)
        c.raw["live_asr"] = "groq"
        precondition((LiveSources.cloud(c, terms: ["Demo"])?() as? LiveWorker)?.cloud == true)
        c.raw["live_asr"] = "whisper"
        precondition(LiveSources.cloud(c, terms: []) == nil)
        c.raw["chat_provider"] = "groq"
        c.raw["fallback_provider"] = "openai"
        c.raw["fallback_model"] = "spare-model"
        precondition(LiveSources.fallback(c)?.model == "spare-model" && LiveSources.fallback(c)?.baseURL == "https://api.openai.com/v1")
        precondition(LiveSources.translator(c, language: "en", terms: []) != nil)
        c.raw["target_language"] = "en"
        precondition(LiveSources.translator(c, language: "en", terms: []) == nil)
        // 清单里每一家流式服务都要有对应的收发格式
        for p in Services.speechProviders {
            guard let stream = p.raw["stream"] as? String else { continue }
            precondition(SpeechDialects.make(endpoint(stream, p.text("base_url")), key: "k", language: "auto", terms: []) != nil, p.id)
        }
        print("PASS provider selection")
    }

    /// 真正的小程序只能在 macOS 26 以上跑，这里用脚本代替，查它怎样被选中、启动和收尾。
    /// 免费路线：识别和翻译都在本机，不挑云端服务。翻译和核对小程序用假的代替
    @MainActor static func freeRoute() async throws {
        var config = Config.load()
        for (key, value) in ["service_route": "free", "live_asr": "xai", "final_asr": "openai", "chat_provider": "openai",
                             "fallback_provider": "ollama", "fallback_model": "demo", "target_language": "zh-Hans"] {
            config.raw[key] = value
        }
        precondition(FreeRoute.on(config) && !FreeRoute.on(Config()))
        precondition(Services.speech(config, stage: .live)!.api == "system" && Services.speech(config, stage: .final)!.api == "system")
        precondition(Services.chat(config, role: .live) == nil && Services.chat(config, role: .summary) == nil)
        precondition(LiveSources.fallback(config) == nil && !Services.canTranslate(config))
        precondition(Services.translationName(config).contains("Apple") && Services.privacy(config).contains("都在这台 Mac 上完成"))
        // 翻译三选一：没选过是 Apple；谷歌和 Hy-MT3 只有选了才用，也不接备用服务商
        precondition(FreeTranslator.chosen(config) == .apple && Services.valid(config))
        precondition(Set(Services.translators.keys) == Set(FreeTranslator.allCases.map(\.rawValue)))
        precondition(Services.chatProviders.allSatisfy { Services.translators[$0.id] == nil })
        config.raw["free_translator"] = "google"
        precondition(Services.valid(config) && Services.privacy(config).contains("发给谷歌翻译"))
        let google = LiveSources.translator(config, language: "en", terms: []) as! CheckedTranslator
        precondition(!google.translatesDrafts && google.problem == nil && (google.engine as! LiveTranslator).hideNumbers == false)
        config.raw["free_translator"] = "hymt"   // 测试机上没装模型
        precondition(!LocalTranslation.installed && LiveSources.translator(config, language: "en", terms: []) == nil)
        precondition(FreeTranslator.hymt.problem(language: "en", target: "zh-Hans") != nil && Services.privacy(config).contains("都在这台 Mac 上完成"))
        config.raw["free_translator"] = "bing"
        precondition(!Services.valid(config))
        config.raw["free_translator"] = ""
        precondition(LiveSources.translator(config, language: "zh", terms: []) == nil)   // 不用翻

        let folder = NSTemporaryDirectory() + "free-\(UUID().uuidString)/"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder); unsetenv("MEETING_TRANSLATE_TOOL") }
        // 按请求里的 id 回话
        let head = """
        #!/bin/sh
        [ "$1" = list ] && { echo '{"languages":{"en":"installed","pt":"supported"}}'; exit; }
        while IFS= read -r line; do
          id=$(printf '%s' "$line" | sed 's/.*"id":\\([0-9]*\\).*/\\1/')
        """
        let replies = [
            "translate": """
              case "$line" in
                *NOPACK*) echo "{\\"id\\":$id,\\"source\\":\\"pt\\",\\"error\\":\\"not_installed\\"}" ;;
                *) echo "{\\"id\\":$id,\\"source\\":\\"en\\",\\"text\\":\\"译文\\"}" ;;
              esac
            done
            """,
            "check": """
              echo "{\\"id\\":$id,\\"warnings\\":[\\"折扣待核实\\"]}"
            done
            """,
        ]
        for (name, body) in replies {
            try (head + "\n" + body + "\n").write(toFile: folder + name, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder + name)
        }
        setenv("MEETING_TRANSLATE_TOOL", folder + "missing", 1)
        precondition(AppleTranslation.tool == nil && LiveSources.translator(config, language: "en", terms: []) == nil)
        precondition(AppleTranslation.problem(language: "en", target: "zh-Hans") != nil)
        setenv("MEETING_TRANSLATE_TOOL", folder + "translate", 1)
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 else {
            precondition(AppleTranslation.tool == nil)
            print("SKIP on-device translation (needs macOS 26)")
            return
        }
        precondition(AppleTranslation.problem(language: "en", target: "zh-Hans") == nil)
        precondition(AppleTranslation.problem(language: "pt", target: "zh-Hans")!.contains("语言包"))
        precondition(AppleTranslation.problem(language: "auto", target: "zh-Hans") == nil)

        config.raw["python"] = folder + "check"
        precondition(Config.set("python", folder + "check"))
        defer { precondition(Config.set("python", "")) }
        let translator = LiveSources.translator(config, language: "en", terms: []) as! CheckedTranslator
        final class Parts: @unchecked Sendable { var list: [String] = [] }
        let parts = Parts()
        for _ in 0..<2 {   // 同一个小进程接着用
            let text = try await translator.translate("hello", context: []) { parts.list.append($0) }
            precondition(text == "译文" && translator.problem == nil)
        }
        precondition(parts.list == ["译文", "译文"])
        do {
            _ = try await translator.translate("NOPACK", context: []) { _ in }
            preconditionFailure()
        } catch {}
        precondition(translator.problem?.contains("语言包") == true)
        let doubt = await translator.check("five percent off", "打五折")
        precondition(doubt == "折扣待核实", doubt)
        print("PASS free route uses only this Mac, reports missing language packs and flags doubtful lines")
    }

    @MainActor static func onThisMac() async throws {
        let tool = NSTemporaryDirectory() + "speech-\(UUID().uuidString)"
        let script = """
        #!/bin/sh
        [ "$1" = list ] && { echo '{"languages":{"en":"installed","pt":"supported"}}'; exit; }
        echo '{"t":"ready"}'
        head -c 64000 >/dev/null
        echo '{"t":"final","uid":0,"text":"'"$2 $MEETING_VOCAB"'","start":0.2,"end":0.8}'
        cat >/dev/null
        """
        try script.write(toFile: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool)
        defer { try? FileManager.default.removeItem(atPath: tool); unsetenv("MEETING_SPEECH_TOOL") }
        precondition(SystemSpeech.tool == nil && !SystemSpeech.ready("en"))
        setenv("MEETING_SPEECH_TOOL", tool, 1)
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 else {
            precondition(SystemSpeech.tool == nil)
            print("SKIP on-device recognition (needs macOS 26)")
            return
        }
        precondition(SystemSpeech.ready("en") && SystemSpeech.ready("auto") && !SystemSpeech.ready("pt") && !SystemSpeech.ready("th"))
        var c = Config.load()
        c.raw["live_asr"] = "system"
        precondition(LiveSources.cloud(c, terms: []) == nil)
        let router = LiveSources.router(c, language: "en", terms: ["Demo"])
        var finals: [String] = []
        router.onEvent = { if $0["t"] as? String == "final" { finals.append($0["text"] as? String ?? "") } }
        router.start()
        for _ in 0..<100 where router.state != "Mac 自带识别" { try await Task.sleep(for: .milliseconds(50)) }
        precondition(router.state == "Mac 自带识别", router.state)
        for _ in 0..<10 { router.send([Float](repeating: 0.1, count: 1600)) }
        for _ in 0..<100 where finals.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        precondition(finals == ["en Demo"], "\(finals)")
        router.finish()
        print("PASS on-device recognition")
    }

    @MainActor static func liveCalibratorHTTP() async throws {
        // 主服务失败时自动回退备用服务，且对云端脱敏号码后再还原
        let payload = #"{"items":[{"id":0,"source":"Call Hearlate at PHONE_1","zh":"致电 Hearlate PHONE_1","fixes":[{"wrong":"hear late","right":"Hearlate"}]}]}"#
        let escaped = payload.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let okBody = "{\"choices\":[{\"message\":{\"content\":\"\(escaped)\"}}]}"
        let okResp = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(okBody.utf8.count)\r\nConnection: close\r\n\r\n" + okBody
        let bad = try HTTPServer([HTTPServer.status(500)])
        let good = try HTTPServer([okResp])
        let e1 = Endpoint(id: "primary", name: "primary", api: "openai", baseURL: bad.url, keyService: "", env: "", keyOptional: true, model: "m1", options: [:])
        let e2 = Endpoint(id: "backup", name: "backup", api: "openai", baseURL: good.url, keyService: "", env: "", keyOptional: true, model: "m2", options: [:])
        let cal = LiveCalibrator(services: [.init(endpoint: e1, key: "k1"), .init(endpoint: e2, key: "k2")],
                                 target: "Simplified Chinese (简体中文)", meeting: "Product sync")
        cal.glossary = "Hearlate"
        cal.hideNumbers = true
        cal.localHosts = []   // 测试脱敏路径
        let out = try await cal.calibrate(
            [CalibrationInput(index: 0, source: "Call hear late at 13800138000", zh: "打给 hear late 13800138000")],
            context: [], translated: true, correctTerms: true, refineCaptions: true
        )
        precondition(bad.requests.count == 1 && good.requests.count == 1)
        precondition(!good.requests[0].text.contains("13800138000"))
        precondition(out.count == 1)
        precondition(out[0].source == "Call Hearlate at 13800138000", out[0].source)
        precondition(out[0].zh == "致电 Hearlate 13800138000", out[0].zh ?? "")
        precondition(out[0].fixes == [TermFix(wrong: "hear late", right: "Hearlate")])
        print("PASS live calibrator HTTP fallback and number masking")
    }
}
