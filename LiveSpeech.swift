// 边听边认的云端识别。连接、补发、心跳、断句各家共用，差别只在每家的「方言」里。
// 用流式接口的有 xAI、OpenAI、Deepgram、ElevenLabs、AssemblyAI、Soniox；其余服务商走 LiveWorker 按句上传。

import Foundation

/// 各种认字方式给出同样的事件：ready / partial / final / drop（格式见 live_worker.py 开头）。
protocol CaptionSource: AnyObject {
    var onEvent: (([String: Any]) -> Void)? { get set }
    /// 1 是连接断了；400 以上是服务拒绝时的 HTTP 状态码。
    var onExit: ((Int32) -> Void)? { get set }
    func start(language: String) throws
    func send(_ samples: [Float])
    func finish()
    var isRunning: Bool { get }
}

// MARK: - 改错词

/// 语音识别老是认错的名字，按用户给的对照表换成对的。规则和 fixes.py 一致：
/// 不分大小写，英文只换整个词，长的先换，换出来的字不再换第二遍。
struct Corrections {
    private let known: [String: String]
    private let pattern: NSRegularExpression?

    init(_ table: [String: String]) {
        var known: [String: String] = [:]
        for (wrong, right) in table where !Self.key(wrong).isEmpty {
            known[Self.key(wrong)] = right.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        self.known = known
        let parts = known.keys.sorted { ($0.count, $1) > ($1.count, $0) }.map { key -> String in
            let body = key.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "\\s+")
            func latin(_ c: Character?) -> Bool { c.map { $0.isASCII && ($0.isLetter || $0.isNumber) } ?? false }
            return (latin(key.first) ? "(?<![A-Za-z0-9])" : "") + body + (latin(key.last) ? "(?![A-Za-z0-9])" : "")
        }
        pattern = parts.isEmpty ? nil : try? NSRegularExpression(pattern: parts.joined(separator: "|"), options: .caseInsensitive)
    }

    var isEmpty: Bool { pattern == nil }

    func apply(_ text: String) -> String {
        guard let pattern else { return text }
        let out = NSMutableString(string: text)
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: out.length)).reversed() {
            if let right = known[Self.key(out.substring(with: match.range))] { out.replaceCharacters(in: match.range, with: right) }
        }
        return out as String
    }

    private static func key(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased() }
}

/// 给任何一种来源套上改错词，草稿和定稿都改。
final class CorrectedSource: CaptionSource {
    private let source: CaptionSource, corrections: Corrections
    init(_ source: CaptionSource, _ corrections: Corrections) {
        self.source = source
        self.corrections = corrections
    }
    var onEvent: (([String: Any]) -> Void)? {
        didSet {
            source.onEvent = onEvent.map { forward in
                { [corrections] event in
                    var event = event
                    if let text = event["text"] as? String { event["text"] = corrections.apply(text) }
                    forward(event)
                }
            }
        }
    }
    var onExit: ((Int32) -> Void)? {
        get { source.onExit }
        set { source.onExit = newValue }
    }
    func start(language: String) throws { try source.start(language: language) }
    func send(_ samples: [Float]) { source.send(samples) }
    func finish() { source.finish() }
    var isRunning: Bool { source.isRunning }
}

// MARK: - 方言

enum SpeechMessage {
    case ready
    /// 正在认的那一小段，随时会改。
    case partial(String)
    /// 定下来的词。turnEnd 表示对方停下来了。
    case words([SpokenWord], turnEnd: Bool)
    case restated([SpokenWord])
    case finished
    /// 服务给的错误代号。只取代号，不取正文，正文里可能有会议内容。
    case failed(String)
}

/// 一家服务的收发格式。一条连接用一个，可以存这条连接的状态。
protocol SpeechDialect: AnyObject {
    typealias Frame = URLSessionWebSocketTask.Message
    func request() -> URLRequest?
    /// 连上后先发的内容。
    func opening() -> [Frame]
    /// 有的服务连上就能收声音，不会另外发「准备好了」。
    var readyWhenOpen: Bool { get }
    /// 16 kHz 16 位单声道。
    func audio(_ pcm: Data) -> [Frame]
    /// 告诉服务声音发完了。返回 nil 表示没有要等的结果。
    func closing() -> [Frame]?
    func read(_ event: [String: Any]) -> [SpeechMessage]
    /// 没声音时也要发点东西，服务才不会断开。
    var keepAlive: Frame? { get }
}

extension SpeechDialect {
    func opening() -> [Frame] { [] }
    var readyWhenOpen: Bool { false }
    var keepAlive: Frame? { nil }
}

enum SpeechDialects {
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func make(_ endpoint: Endpoint, key: String, language: String, terms: [String]) -> SpeechDialect? {
        switch endpoint.options["stream"] as? String {
        case "xai": return XaiSpeech(endpoint, key, language, terms)
        case "openai": return OpenAISpeech(endpoint, key, language, terms)
        case "deepgram": return DeepgramSpeech(endpoint, key, language, terms)
        case "elevenlabs": return ElevenLabsSpeech(endpoint, key, language, terms)
        case "assemblyai": return AssemblyAISpeech(endpoint, key, language, terms)
        case "soniox": return SonioxSpeech(endpoint, key, language, terms)
        default: return nil
        }
    }

    /// REST 转写成功不代表流式实时通道可用。只等就绪事件，不开麦克风；非流式服务商无需检查。
    static func checkConnection(_ endpoint: Endpoint, key: String) async throws {
        guard let dialect = make(endpoint, key: key, language: "auto", terms: []) else { return }
        let failure = BackendError(message: L("实时识别未连接，请检查网络和语音权限后重试"))
        guard let request = dialect.request() else { throw failure }
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
        let socket = session.webSocketTask(with: request)
        let timeout = Task {
            try await Task.sleep(for: .seconds(10))
            socket.cancel()
        }
        defer {
            timeout.cancel()
            socket.cancel(with: .normalClosure, reason: nil)
            session.invalidateAndCancel()
        }
        socket.resume()
        do {
            for frame in dialect.opening() {
                try await withTaskCancellationHandler {
                    try await socket.send(frame)
                } onCancel: { socket.cancel() }
            }
            for _ in 0..<16 {
                let message = try await withTaskCancellationHandler {
                    try await socket.receive()
                } onCancel: { socket.cancel() }
                let data: Data
                switch message {
                case .data(let bytes): data = bytes
                case .string(let text): data = Data(text.utf8)
                @unknown default: throw failure
                }
                guard let event = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw failure }
                for parsed in dialect.read(event) {
                    switch parsed {
                    case .ready: return
                    case .failed: throw failure
                    default: break
                    }
                }
            }
            throw failure
        } catch { throw failure }
    }

    /// https 换成 wss。http 只会是本机地址，配置检查时已经拦过。
    static func request(_ endpoint: Endpoint, _ path: String, _ query: [(String, String)], _ headers: [String: String]) -> URLRequest? {
        guard var c = URLComponents(string: endpoint.baseURL + path) else { return nil }
        c.scheme = c.scheme == "http" ? "ws" : "wss"
        if !query.isEmpty { c.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) } }
        // 查询串里的加号会被当成空格，「C++」这样的词要自己转
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = c.url else { return nil }
        var request = URLRequest(url: url)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return request
    }

    static func json(_ object: [String: Any]) -> URLSessionWebSocketTask.Message {
        .string(String(decoding: (try? JSONSerialization.data(withJSONObject: object)) ?? Data(), as: UTF8.self))
    }

    static func words(_ any: Any?, _ names: [String]) -> [SpokenWord] {
        (any as? [[String: Any]] ?? []).compactMap { w in
            let text = names.lazy.compactMap { w[$0] as? String }.first ?? ""
            guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            let start = (w["start"] as? NSNumber)?.doubleValue ?? 0
            return SpokenWord(text: text, start: start, end: max(start, (w["end"] as? NSNumber)?.doubleValue ?? start))
        }
    }
}

final class XaiSpeech: SpeechDialect {
    /// REST 转写成功不代表实时通道可用。只等就绪事件，不开麦克风。
    static func checkConnection(_ endpoint: Endpoint, key: String) async throws {
        try await SpeechDialects.checkConnection(endpoint, key: key)
    }

    private let make: () -> URLRequest?
    init(_ e: Endpoint, _ key: String, _ language: String, _ terms: [String]) {
        var query = [("model", e.model), ("sample_rate", "16000"), ("encoding", "pcm"), ("interim_results", "true")]
        if language != "auto" { query.append(("language", language)) }
        query += terms.map { ("keyterm", $0) }
        make = { SpeechDialects.request(e, "/stt", query, ["Authorization": "Bearer " + key]) }
    }
    func request() -> URLRequest? { make() }
    func audio(_ pcm: Data) -> [Frame] { [.data(pcm)] }
    func closing() -> [Frame]? { [.string("{\"type\":\"audio.done\"}")] }

    func read(_ event: [String: Any]) -> [SpeechMessage] {
        switch event["type"] as? String {
        case "transcript.created": return [.ready]
        case "transcript.partial":
            let words = SpeechDialects.words(event["words"], ["text"])
            if event["speech_final"] as? Bool ?? false { return [.restated(words)] }
            if event["is_final"] as? Bool ?? false { return [.words(words, turnEnd: false), .partial("")] }
            return [.partial(event["text"] as? String ?? "")]
        case "transcript.done": return [.finished]
        case "error":
            let code = event["code"] ?? (event["error"] as? [String: Any])?["code"]
            return [.failed(code.map { "\($0)" } ?? "")]
        default: return []
        }
    }
}

final class DeepgramSpeech: SpeechDialect {
    private let make: () -> URLRequest?
    init(_ e: Endpoint, _ key: String, _ language: String, _ terms: [String]) {
        var query = [
            ("model", e.model), ("encoding", "linear16"), ("sample_rate", "16000"), ("channels", "1"),
            ("interim_results", "true"), ("smart_format", "true"), ("punctuate", "true"), ("endpointing", "400"),
            ("language", language == "auto" ? "multi" : language),
        ]
        query += terms.map { ("keyterm", $0) }
        make = { SpeechDialects.request(e, "/listen", query, ["Authorization": "Token " + key]) }
    }
    func request() -> URLRequest? { make() }
    var readyWhenOpen: Bool { true }
    var keepAlive: Frame? { .string("{\"type\":\"KeepAlive\"}") }
    func audio(_ pcm: Data) -> [Frame] { [.data(pcm)] }
    func closing() -> [Frame]? { [.string("{\"type\":\"CloseStream\"}")] }

    func read(_ event: [String: Any]) -> [SpeechMessage] {
        switch event["type"] as? String {
        case "Results":
            let best = ((event["channel"] as? [String: Any])?["alternatives"] as? [[String: Any]])?.first ?? [:]
            guard event["is_final"] as? Bool ?? false else { return [.partial(best["transcript"] as? String ?? "")] }
            let words = SpeechDialects.words(best["words"], ["punctuated_word", "word"])
            return [.words(words, turnEnd: event["speech_final"] as? Bool ?? false), .partial("")]
        case "Metadata": return [.finished]
        case "Error": return [.failed(event["code"] as? String ?? event["err_code"] as? String ?? "")]
        default: return []
        }
    }
}

final class ElevenLabsSpeech: SpeechDialect {
    private let make: () -> URLRequest?
    private var closed = false
    private var sent = 0, heard = 0.0     // 发了多少采样；上一句到第几秒
    init(_ e: Endpoint, _ key: String, _ language: String, _ terms: [String]) {
        var query = [
            ("model_id", e.model), ("audio_format", "pcm_16000"), ("commit_strategy", "vad"),
            ("vad_silence_threshold_secs", "0.6"), ("include_timestamps", "true"),
        ]
        if language != "auto" { query.append(("language_code", language)) }
        query += terms.map { ("keyterms", $0) }
        make = { SpeechDialects.request(e, "/speech-to-text/realtime", query, ["xi-api-key": key]) }
    }
    func request() -> URLRequest? { make() }

    private func chunk(_ pcm: Data, commit: Bool) -> Frame {
        SpeechDialects.json(["message_type": "input_audio_chunk", "audio_base_64": pcm.base64EncodedString(),
                             "commit": commit, "sample_rate": 16000])
    }
    func audio(_ pcm: Data) -> [Frame] {
        sent += pcm.count / 2
        return [chunk(pcm, commit: false)]
    }
    func closing() -> [Frame]? {
        closed = true
        return [chunk(Data(count: 3200), commit: true)]   // 0.1 秒静音，催它把最后一句定下来
    }

    func read(_ event: [String: Any]) -> [SpeechMessage] {
        switch event["message_type"] as? String ?? "" {
        case "session_started": return [.ready]
        case "partial_transcript": return [.partial(event["text"] as? String ?? "")]
        case "committed_transcript_with_timestamps":
            let items = (event["words"] as? [[String: Any]] ?? []).filter { $0["type"] as? String != "spacing" }
            var words = SpeechDialects.words(items, ["text"])
            let text = event["text"] as? String ?? "", now = Double(sent) / 16000
            if words.isEmpty, !text.isEmpty { words = [SpokenWord(text: text, start: min(heard, now), end: now)] }
            heard = words.last?.end ?? heard
            return [.words(words, turnEnd: true)] + (closed ? [.finished] : [])
        // 不带时间的那条是同一句话，跳过；词表、语言等通知用不上
        case "commit_throttled": return closed ? [.finished] : []
        case let type where type == "error" || type.hasSuffix("_error") || event["error"] != nil: return [.failed(type)]
        default: return []
        }
    }
}

/// 按连接时长计费，所以停止时一定要发 Terminate。
final class AssemblyAISpeech: SpeechDialect {
    private static let languages: Set<String> = [
        "zh", "en", "ja", "ko", "pt", "es", "fr", "de", "it", "nl", "ru", "tr", "ar", "hi", "vi",
    ]
    private let make: () -> URLRequest?
    init(_ e: Endpoint, _ key: String, _ language: String, _ terms: [String]) {
        // 流式和文件识别不在同一个地址
        let base = e.baseURL.replacingOccurrences(of: "https://api.", with: "https://streaming.").replacingOccurrences(of: "/v2", with: "")
        func list(_ items: [String]) -> String { String(decoding: (try? JSONEncoder().encode(items)) ?? Data(), as: UTF8.self) }
        var query = [("speech_model", e.model), ("sample_rate", "16000"), ("encoding", "pcm_s16le")]
        if Self.languages.contains(language) { query.append(("language_codes", list([language]))) }
        if !terms.isEmpty { query.append(("keyterms_prompt", list(terms))) }
        let stream = Endpoint(id: e.id, name: e.name, api: e.api, baseURL: base, keyService: "", env: "", keyOptional: false,
                              model: e.model, options: [:])
        make = { SpeechDialects.request(stream, "/v3/ws", query, ["Authorization": key]) }
    }
    func request() -> URLRequest? { make() }
    func audio(_ pcm: Data) -> [Frame] { [.data(pcm)] }
    func closing() -> [Frame]? { [.string("{\"type\":\"Terminate\"}")] }

    func read(_ event: [String: Any]) -> [SpeechMessage] {
        switch event["type"] as? String {
        case "Begin": return [.ready]
        case "Turn":
            let words = SpeechDialects.words(event["words"], ["text"]).map {
                SpokenWord(text: $0.text, start: $0.start / 1000, end: $0.end / 1000)   // 毫秒
            }
            return [event["end_of_turn"] as? Bool ?? false ? .words(words, turnEnd: true) : .partial(SentenceBuilder.text(words))]
        case "Termination": return [.finished]
        case "Error":
            let code = event["error_code"].map { "\($0)" } ?? ""
            return [.failed(["1008", "4001", "4002", "4003"].contains(code) ? "auth \(code)" : code)]
        default: return []
        }
    }
}

/// 给的是词的碎片：「Hel」「lo」「 world」。定下来的碎片先攒着，等下一个词开头了才知道这个词完了。
final class SonioxSpeech: SpeechDialect {
    private struct Token { let text: String; let start: Double; let end: Double }
    private let make: () -> URLRequest?
    private let setup: [String: Any]
    private var held: [Token] = []

    init(_ e: Endpoint, _ key: String, _ language: String, _ terms: [String]) {
        // 流式和文件识别不在同一个地址
        let base = e.baseURL.replacingOccurrences(of: "https://api.", with: "https://stt-rt.").replacingOccurrences(of: "/v1", with: "")
        let stream = Endpoint(id: e.id, name: e.name, api: e.api, baseURL: base, keyService: "", env: "", keyOptional: false,
                              model: e.model, options: [:])
        make = { SpeechDialects.request(stream, "/transcribe-websocket", [], ["Authorization": "Bearer " + key]) }
        var setup: [String: Any] = ["model": e.model, "audio_format": "pcm_s16le", "num_channels": 1, "sample_rate": 16000,
                                    "enable_endpoint_detection": true, "max_endpoint_delay_ms": 1000]
        if language != "auto" { setup["language_hints"] = [language] }
        if !terms.isEmpty { setup["context"] = ["terms": terms] }
        self.setup = setup
    }
    func request() -> URLRequest? { make() }
    /// 它不说自己准备好了，但准备好之后才会回 ping。
    func opening() -> [Frame] { [SpeechDialects.json(setup), .string("{\"type\":\"ping\",\"id\":1}")] }
    func audio(_ pcm: Data) -> [Frame] { [.data(pcm)] }
    func closing() -> [Frame]? { [.string("")] }
    var keepAlive: Frame? { .string("{\"type\":\"keepalive\"}") }

    func read(_ event: [String: Any]) -> [SpeechMessage] {
        if let code = event["error_code"] as? Int {
            return [.failed([401, 402, 403].contains(code) ? "auth \(code)" : "\(event["error_type"] ?? code)")]
        }
        if event["type"] as? String == "pong" { return [.ready] }
        var out: [SpeechMessage] = [], draft: [Token] = [], settled = false
        for item in event["tokens"] as? [[String: Any]] ?? [] {
            let text = item["text"] as? String ?? "", final = item["is_final"] as? Bool ?? false
            if text == "<end>" {
                out.append(.words(Self.words(held), turnEnd: true))
                (held, settled) = ([], false)
                continue
            }
            let start = ((item["start_ms"] as? NSNumber)?.doubleValue ?? 0) / 1000
            let token = Token(text: text, start: start, end: max(start, ((item["end_ms"] as? NSNumber)?.doubleValue ?? 0) / 1000))
            if final { held.append(token); settled = true } else { draft.append(token) }
        }
        let finished = event["finished"] as? Bool ?? false
        if finished {
            out.append(.words(Self.words(held), turnEnd: true))
            held = []
        } else if settled {
            let groups = Self.groups(held)
            held = groups.last ?? []
            let ready = Self.words(Array(groups.dropLast().joined()))
            if !ready.isEmpty { out.append(.words(ready, turnEnd: false)) }
        }
        let rest = SentenceBuilder.text(Self.words(held + draft))
        if !rest.isEmpty { out.append(.partial(rest)) }
        return finished ? out + [.finished] : out
    }

    /// 同一个词的碎片归到一起。规则和 speech.py 的 glue 一致。
    private static func groups(_ tokens: [Token]) -> [[Token]] {
        var out: [[Token]] = []
        for t in tokens {
            guard let first = t.text.first else { continue }
            if let end = out.last?.last?.text.last, !first.isWhitespace, !end.isWhitespace, !SentenceBuilder.startsAlone(first) {
                out[out.count - 1].append(t)
            } else {
                out.append([t])
            }
        }
        return out
    }

    private static func words(_ tokens: [Token]) -> [SpokenWord] {
        groups(tokens).map { SpokenWord(text: $0.map(\.text).joined().trimmingCharacters(in: .whitespaces), start: $0[0].start, end: $0[$0.count - 1].end) }
            .filter { !$0.text.isEmpty }
    }
}

/// gpt-live-transcribe 不会自己判断停顿，也不给时间：由本机判断一句说完了没有，时间也用本机记的。
/// 没人说话时不发声音，既省钱，也不会把静音认成字。
final class OpenAISpeech: SpeechDialect {
    private struct Turn { let start: Double; let end: Double; var id: String? }
    private let make: () -> URLRequest?
    private let setup: [String: Any]
    private var detector = PauseDetector()
    private var upsampler = Upsampler()
    private var turns: [Turn] = []            // 已经说完、在等结果的句子，按说话先后
    private var drafts: [(id: String, text: String)] = []
    private var done: [String: String] = [:]  // 结果可能不按先后回来，先存着
    private var closed = false

    init(_ e: Endpoint, _ key: String, _ language: String, _ terms: [String]) {
        make = { SpeechDialects.request(e, "/realtime", [("intent", "transcription")], ["Authorization": "Bearer " + key]) }
        var transcription: [String: Any] = ["model": e.model, "delay": "low"]
        if language != "auto" { transcription["languages"] = [language] }
        let bad = CharacterSet(charactersIn: "<>\r\n")
        let words = terms.map { $0.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: .whitespaces) }
        if !words.isEmpty { transcription["keywords"] = words.filter { !$0.isEmpty } }
        setup = ["type": "session.update", "session": ["type": "transcription", "audio": ["input": [
            "format": ["type": "audio/pcm", "rate": 24000], "transcription": transcription, "turn_detection": NSNull(),
        ] as [String: Any]]] as [String: Any]]
    }

    func request() -> URLRequest? { make() }
    func opening() -> [Frame] { [SpeechDialects.json(setup)] }

    func audio(_ pcm: Data) -> [Frame] {
        let samples = pcm.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        return detector.feed(samples).flatMap(frames)
    }

    private func frames(_ action: PauseDetector.Action) -> [Frame] {
        switch action {
        case .speech(let samples):
            let data = upsampler.convert(samples).withUnsafeBufferPointer { Data(buffer: $0) }
            return [SpeechDialects.json(["type": "input_audio_buffer.append", "audio": data.base64EncodedString()])]
        case .pause(let start, let end):
            turns.append(Turn(start: start, end: end))
            return [.string("{\"type\":\"input_audio_buffer.commit\"}")]
        }
    }

    func closing() -> [Frame]? {
        closed = true
        let last = detector.end().flatMap(frames)
        return turns.isEmpty ? nil : last
    }

    func read(_ event: [String: Any]) -> [SpeechMessage] {
        let id = event["item_id"] as? String ?? ""
        switch event["type"] as? String {
        case "session.updated", "transcription_session.updated": return [.ready]
        case "input_audio_buffer.committed":
            if let i = turns.firstIndex(where: { $0.id == nil }) { turns[i].id = id }
            return settle()
        case "conversation.item.input_audio_transcription.delta":
            let piece = event["delta"] as? String ?? ""
            if let i = drafts.firstIndex(where: { $0.id == id }) { drafts[i].text += piece } else { drafts.append((id, piece)) }
            return [draft()]
        case "conversation.item.input_audio_transcription.completed":
            done[id] = event["transcript"] as? String ?? ""
            return settle()
        case "conversation.item.input_audio_transcription.failed":
            done[id] = ""    // 这一句认不出来不影响后面的，会后整理会重新识别
            return settle()
        case "error":
            let error = event["error"] as? [String: Any] ?? [:]
            return [.failed(error["code"] as? String ?? error["type"] as? String ?? "")]
        default: return []
        }
    }

    private func draft() -> SpeechMessage {
        .partial(drafts.reduce("") { SentenceBuilder.join($0, $1.text) })
    }

    private func settle() -> [SpeechMessage] {
        var out: [SpeechMessage] = []
        while let turn = turns.first, let id = turn.id, let text = done.removeValue(forKey: id) {
            turns.removeFirst()
            drafts.removeAll { $0.id == id }
            let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            out.append(.words(empty ? [] : [SpokenWord(text: text, start: turn.start, end: turn.end)], turnEnd: true))
        }
        guard !out.isEmpty else { return [] }
        if !drafts.isEmpty { out.append(draft()) }
        if closed, turns.isEmpty { out.append(.finished) }
        return out
    }
}

// MARK: - 本机判断停顿

/// 16 kHz 转 24 kHz，直线插值。每两个采样变三个，跨段时接得上。
struct Upsampler {
    private var last: Float = 0
    private var odd: Int16?

    mutating func convert(_ samples: [Int16]) -> [Int16] {
        let input = (odd.map { [$0] } ?? []) + samples
        odd = input.count % 2 == 1 ? input.last : nil
        var out: [Int16] = []
        out.reserveCapacity(input.count * 3 / 2)
        for i in stride(from: 0, to: input.count - 1, by: 2) {
            let a = Float(input[i]), b = Float(input[i + 1])
            out += [Int16(last), Int16(last + (a - last) * 2 / 3), Int16(a + (b - a) / 3)].map(\.littleEndian)
            last = b
        }
        return out
    }
}

// MARK: - 连接

/// 一条到识别服务的连接。断了就结束，由 LiveRouting 决定重连还是换成本机识别，并补上漏掉的声音。
final class StreamingSTT: NSObject, CaptionSource, URLSessionWebSocketDelegate {
    var onEvent: (([String: Any]) -> Void)?
    var onExit: ((Int32) -> Void)?
    private let name: String
    private let makeDialect: (String) -> SpeechDialect?
    private var dialect: SpeechDialect?
    private let q = DispatchQueue(label: "streaming-stt")
    private var session: URLSession?      // 会一直抓着 self，结束时要作废
    private var task: URLSessionWebSocketTask?
    private var ready = false
    private var finishing = false
    private var stopped = false
    private var backlog = Data()          // 还没发出去的声音（16 位整数）
    private var totalSamples = 0          // 收到的声音总长，就是录音时间
    private var offset = 0.0              // 这条连接的第 0 秒是录音的第几秒
    private var uid = 1
    private var sentences = SentenceBuilder()
    private var partialShown = false
    private static let maxBacklog = 16000 * 2 * 60   // 没连上时最多攒 60 秒声音

    init(name: String, dialect: @escaping (_ language: String) -> SpeechDialect?) {
        self.name = name
        makeDialect = dialect
    }

    func start(language: String) throws {
        guard let dialect = makeDialect(language), let request = dialect.request() else { throw URLError(.badURL) }
        q.sync {
            self.dialect = dialect
            let queue = OperationQueue()
            queue.underlyingQueue = q
            queue.maxConcurrentOperationCount = 1
            let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: queue)
            let task = session.webSocketTask(with: request)
            task.maximumMessageSize = 4 << 20
            self.session = session
            self.task = task
            task.resume()
            receive(task)
            q.asyncAfter(deadline: .now() + 6) { [weak self] in
                guard let self, !self.ready, !self.stopped, !self.finishing else { return }
                log("stt \(self.name): connect timeout")
                self.failed()
            }
        }
        log("stt started \(name) lang=\(language)")
    }

    var isRunning: Bool { q.sync { !stopped && task != nil } }

    func send(_ samples: [Float]) {
        let data = samples.map { Int16(max(-1, min(1, $0)) * 32767).littleEndian }.withUnsafeBufferPointer { Data(buffer: $0) }
        q.async {
            guard !self.stopped, !self.finishing else { return }
            self.totalSamples += samples.count
            self.backlog.append(data)
            if self.ready {
                self.flushBacklog()
            } else if self.backlog.count > Self.maxBacklog {
                self.backlog.removeFirst(self.backlog.count - Self.maxBacklog)
            }
        }
    }

    /// 停止收声音，等服务把最后一句认完（最多 15 秒）再断开。
    func finish() {
        q.async {
            guard !self.stopped, !self.finishing else { return }
            self.finishing = true
            guard self.ready else { self.done(); return }
            self.flushBacklog()
            guard let frames = self.dialect?.closing() else { self.done(); return }
            self.transmit(frames)
            self.q.asyncAfter(deadline: .now() + 15) { self.done() }
        }
    }

    // MARK: 以下都在 q 上跑

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        guard !stopped, let dialect else { return }
        transmit(dialect.opening())
        if dialect.readyWhenOpen { handle(.ready) }
    }

    /// 不跟着跳转走，免得把密钥带到别的地址。
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    private func receive(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self, !self.stopped else { return }
            switch result {
            case .success(let message):
                var data = Data()
                if case .string(let s) = message { data = Data(s.utf8) } else if case .data(let d) = message { data = d }
                if let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                    for m in self.dialect?.read(event) ?? [] where !self.stopped { self.handle(m) }
                }
                if !self.stopped { self.receive(task) }
            case .failure(let error):
                if self.finishing { self.done(); return }
                log("stt \(self.name): \(errorCode(error, task.response))")
                self.failed((task.response as? HTTPURLResponse)?.statusCode ?? 0)
            }
        }
    }

    private func handle(_ message: SpeechMessage) {
        switch message {
        case .ready:
            guard !ready else { return }
            ready = true
            offset = Double(totalSamples - backlog.count / 2) / 16000
            emit(["t": "ready"])
            flushBacklog()
            heartbeat()
        case .partial(let text): showPartial(text)
        case .words(let words, let turnEnd):
            sentences.add(words, turnEnd: turnEnd).forEach(emitFinal)
            if turnEnd { dropPartial() }
        case .restated(let words):
            sentences.restate(words).forEach(emitFinal)
            dropPartial()
        case .finished:
            if finishing { done() } else { failed() }
        case .failed(let code):
            log("stt \(name): error event \(code.prefix(60))")
            if finishing { done(); return }
            // 密钥和余额问题重连也没用，让界面说清楚
            let refused = ["auth", "api_key", "quota", "insufficient", "billing", "terms"].contains { code.lowercased().contains($0) }
            failed(refused ? 401 : 0)
        }
    }

    /// 每 8 秒确认一次连接还在。只靠收不到消息判断不行，没人说话时本来就没有消息。
    private func heartbeat() {
        q.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, !self.stopped, !self.finishing, let task = self.task else { return }
            if let frame = self.dialect?.keepAlive { self.transmit([frame]) }
            var answered = false
            task.sendPing { [weak self] error in
                guard let self, !answered else { return }
                answered = true
                if error != nil { self.failed() } else { self.heartbeat() }
            }
            self.q.asyncAfter(deadline: .now() + 5) { [weak self] in
                guard !answered else { return }
                answered = true
                self?.failed()
            }
        }
    }

    private func transmit(_ frames: [URLSessionWebSocketTask.Message]) {
        for frame in frames {
            task?.send(frame) { [weak self] error in if error != nil { self?.failed() } }
        }
    }

    /// 每次发 0.1 到 1 秒。太碎的话有的服务会拒收，一次一小片也浪费流量。
    private func flushBacklog() {
        while backlog.count >= (finishing ? 1 : 3200), !stopped {
            let n = min(backlog.count, 32000)   // 每次最多 1 秒
            let chunk = Data(backlog.prefix(n))
            backlog.removeFirst(n)
            transmit(dialect?.audio(chunk) ?? [])
        }
    }

    private func failed(_ status: Int = 0) {
        guard !stopped else { return }
        if finishing { done(); return }
        close(.goingAway)
        let exit = onExit
        DispatchQueue.main.async { exit?(status >= 400 ? Int32(status) : 1) }
    }

    private func done() {
        guard !stopped else { return }
        close(.normalClosure)
        log("stt finished \(name)")
    }

    private func close(_ code: URLSessionWebSocketTask.CloseCode) {
        stopped = true
        ready = false
        sentences.flush().forEach(emitFinal)
        dropPartial()
        task?.cancel(with: code, reason: nil)
        task = nil
        session?.finishTasksAndInvalidate()
        session = nil
    }

    private func emitFinal(_ words: [SpokenWord]) {
        let text = SentenceBuilder.text(words)
        guard !text.isEmpty, let first = words.first, let last = words.last else { return }
        let start = first.start + offset, end = max(last.end + offset, start + 0.1)
        emit(["t": "final", "uid": uid, "text": text, "start": (start * 100).rounded() / 100, "end": (end * 100).rounded() / 100])
        uid += 1
        partialShown = false
    }

    private func showPartial(_ interim: String) {
        let text = SentenceBuilder.join(SentenceBuilder.text(sentences.pending), interim)
        guard !text.isEmpty else { return }
        emit(["t": "partial", "uid": uid, "text": text])
        partialShown = true
    }

    private func dropPartial() {
        guard partialShown else { return }
        emit(["t": "drop", "uid": uid])
        uid += 1
        partialShown = false
    }

    private func emit(_ event: [String: Any]) {
        let send = onEvent
        DispatchQueue.main.async { send?(event) }
    }
}
