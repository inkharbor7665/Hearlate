// 用 Mac 自带的语音识别（macOS 26 起）。声音不离开这台电脑，不用密钥。
// 单独做成小程序：主程序要支持 macOS 14.4，而且它出错时不会带倒整个应用。
//
//   HearlateSpeech check <语言>          查语音包：{"status":"installed","locale":"pt-BR"}
//   HearlateSpeech list                  列出支持的语言：{"languages":{"en":"installed","pt":"supported"}}
//   HearlateSpeech install <语言>        下载语音包，边下边报 {"progress":0.4}
//   HearlateSpeech file <语言> <WAV>     认一个文件：{"language","sure","scores","words":[{"text","start","end","sure"}]}
//   HearlateSpeech live <语言>           从标准输入收 16kHz 单声道 float32，事件格式和 live_worker.py 一样
//
// file 和 live 的语言可以写 auto，在已经装好的几种里猜，sure 是猜的把握，scores 是各种语言的把握，0 到 1。
// 词表放在环境变量 MEETING_VOCAB。退出码：2 用法不对，3 不支持这种语言，4 没装语音包，1 其他错误。

import AVFoundation
import CoreMedia
import Foundation
import Speech

struct Stop: Error {
    let code: Int32
    let message: String
}

func emit(_ object: [String: Any]) {
    guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else { return }
    data.append(0x0A)
    FileHandle.standardOutput.write(data)
}

/// 只写语言时系统选的地区每次可能不同，常用的几种写死。
let regions = [
    "en": "en-US", "pt": "pt-BR", "es": "es-ES", "fr": "fr-FR", "de": "de-DE", "it": "it-IT",
    "zh": "zh-CN", "ja": "ja-JP", "ko": "ko-KR", "hi": "hi-IN", "yue": "yue-CN",
]

func locale(_ language: String) async throws -> Locale {
    let wanted = Locale(identifier: regions[language] ?? language)
    guard SpeechTranscriber.isAvailable, let found = await SpeechTranscriber.supportedLocale(equivalentTo: wanted),
          found.language.languageCode == wanted.language.languageCode
    else { throw Stop(code: 3, message: "unsupported") }
    return found
}

func transcriber(_ locale: Locale, live: Bool) -> SpeechTranscriber {
    SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: live ? [.volatileResults, .fastResults] : [],
                      attributeOptions: [.audioTimeRange, .transcriptionConfidence])
}

/// 语音包由系统统一存放，各应用要先登记才能用，每个应用最多登记几种。别的应用装过的，登记一下就行，不用再下载。
func status(_ locale: Locale, _ module: SpeechTranscriber) async -> AssetInventory.Status {
    let now = await AssetInventory.status(forModules: [module])
    let name = locale.identifier(.bcp47)
    guard now != .installed, await SpeechTranscriber.installedLocales.contains(where: { $0.identifier(.bcp47) == name }) else { return now }
    let held = await AssetInventory.reservedLocales
    if held.count >= AssetInventory.maximumReservedLocales, let old = held.first { await AssetInventory.release(reservedLocale: old) }
    _ = try? await AssetInventory.reserve(locale: locale)
    return await AssetInventory.status(forModules: [module])
}

func ready(_ locale: Locale, live: Bool) async throws -> SpeechTranscriber {
    let module = transcriber(locale, live: live)
    guard await status(locale, module) == .installed else { throw Stop(code: 4, message: "not installed") }
    return module
}

func hints() -> AnalysisContext {
    let context = AnalysisContext()
    let words = (ProcessInfo.processInfo.environment["MEETING_VOCAB"] ?? "").split(whereSeparator: { ",，、\n".contains($0) })
        .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    if !words.isEmpty { context.contextualStrings[.general] = Array(words.prefix(100)) }
    return context
}

/// 每 30 毫秒的音量。系统识别碰到纯静音偶尔会冒出一两个字，对照音量去掉。
struct Loudness {
    private var levels: [Float] = []
    private var first = 0            // levels[0] 是第几帧
    private var rest: [Int16] = []

    mutating func feed(_ samples: [Int16]) {
        rest += samples
        var used = 0
        while rest.count - used >= PauseDetector.frame {
            var sum: Float = 0
            for x in rest[used..<used + PauseDetector.frame] { let v = Float(x) / 32768; sum += v * v }
            levels.append(10 * log10(sum / Float(PauseDetector.frame) + 1e-12))
            used += PauseDetector.frame
        }
        rest.removeFirst(used)
        if levels.count > 20000 { levels.removeFirst(10000); first += 10000 }   // 留最近 5 到 10 分钟
    }

    /// 说话再轻也在 -50 分贝以上。拿不到音量时当作有声音，宁可多留。
    func silent(_ word: SpokenWord) -> Bool {
        let a = max(0, Int(word.start / 0.03) - first), b = min(levels.count, Int(word.end / 0.03) + 1 - first)
        guard a < b, let peak = levels[a..<b].max() else { return false }
        return peak < -50
    }

    /// 去掉静音处冒出来的字。atStart 表示前面没有没说完的话，这时开头的标点也去掉。
    func clean(_ words: [SpokenWord], atStart: Bool) -> [SpokenWord] {
        let heard = words.filter { !silent($0) }
        return atStart ? Array(heard.drop { !$0.text.contains { $0.isLetter || $0.isNumber } }) : heard
    }
}

func words(_ result: SpeechTranscriber.Result) -> [SpokenWord] {
    result.text.runs.compactMap { run in
        let text = String(result.text[run.range].characters).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        let range = run.audioTimeRange ?? result.range
        return SpokenWord(text: text, start: range.start.seconds, end: range.end.seconds)
    }
}

/// 一个词的把握，0 到 1。
struct Mark { let start: Double, end: Double, sure: Double }

func confidences(_ result: SpeechTranscriber.Result) -> [Mark] {
    result.text.runs.compactMap { run in
        guard let sure = run.transcriptionConfidence, let range = run.audioTimeRange else { return nil }
        return Mark(start: range.start.seconds, end: range.end.seconds, sure: sure)
    }
}

// MARK: - 猜语言

let pcm = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!

func buffer(_ samples: [Int16]) -> AVAudioPCMBuffer? {
    guard !samples.isEmpty, let out = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(samples.count)) else { return nil }
    out.frameLength = AVAudioFrameCount(samples.count)
    samples.withUnsafeBufferPointer { out.int16ChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
    return out
}

func installedLanguages() async -> [String] {
    let installed = Set(await SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) })
    return regions.filter { installed.contains($0.value) }.keys.sorted()
}

/// 系统识别要先定语言。拿一小段让已装的几种语言各认一遍，返回各自的把握。
func scores(_ samples: [Int16]) async throws -> [String: Double] {
    let candidates = await installedLanguages()
    guard !candidates.isEmpty else { throw Stop(code: 4, message: "not installed") }
    let found = await withTaskGroup(of: (String, Double).self) { group in
        for language in candidates { group.addTask { (language, (try? await confidence(language, samples)) ?? -1) } }
        return await group.reduce(into: [String: Double]()) { $0[$1.0] = $1.1 }
    }
    note("scores \(found)")
    return found.filter { $0.value >= 0 }
}

/// 把握最高的一种。一样高时按字母顺序，免得每次不同。
func guess(_ samples: [Int16]) async throws -> (language: String, score: Double, all: [String: Double]) {
    let all = try await scores(samples)
    guard let best = all.sorted(by: { ($1.value, $0.key) < ($0.value, $1.key) }).first else {
        throw Stop(code: 4, message: "not installed")
    }
    return (best.key, best.value, all)
}

/// 平均把握，按每段字的时长加权。
func confidence(_ language: String, _ samples: [Int16]) async throws -> Double {
    let found = try await locale(language)
    let module = SpeechTranscriber(locale: found, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange, .transcriptionConfidence])
    guard await status(found, module) == .installed, let sound = buffer(samples) else { return -1 }
    let total = Task {
        var sum = 0.0, seconds = 0.0
        for try await result in module.results where result.isFinal {
            for run in result.text.runs {
                guard let sure = run.transcriptionConfidence, let range = run.audioTimeRange else { continue }
                sum += sure * range.duration.seconds
                seconds += range.duration.seconds
            }
        }
        return seconds > 0 ? sum / seconds : 0
    }
    let analyzer = SpeechAnalyzer(modules: [module])
    let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
    input.yield(AnalyzerInput(buffer: sound))
    input.finish()
    try await analyzer.start(inputSequence: stream)
    try await analyzer.finalizeAndFinishThroughEndOfInput()
    return try await total.value
}

let verbose = ProcessInfo.processInfo.environment["MEETING_SPEECH_VERBOSE"] != nil

/// 只在调试时写，平时不留任何内容。
func note(_ text: String) { if verbose { FileHandle.standardError.write(Data((text + "\n").utf8)) } }

/// 开头几秒里有人说话的部分，最多 12 秒。
func opening(_ file: AVAudioFile) throws -> [Int16] {
    var detector = PauseDetector(), speech: [Int16] = []
    while file.framePosition < file.length, speech.count < 12 * 16000 {
        guard let part = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16000) else { break }
        try file.read(into: part, frameCount: 16000)
        guard part.frameLength > 0, let data = part.int16ChannelData else { break }
        for case .speech(let heard) in detector.feed(Array(UnsafeBufferPointer(start: data[0], count: Int(part.frameLength)))) { speech += heard }
    }
    file.framePosition = 0
    return speech
}

// MARK: - 文件

func recognize(_ language: String, _ path: String) async throws {
    var language = language, sure: Double?, all: [String: Double] = [:]
    if language == "auto" {
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path), commonFormat: .pcmFormatInt16, interleaved: true)
        guard file.processingFormat == pcm else { throw Stop(code: 2, message: "format") }
        let sample = try opening(file)
        guard !sample.isEmpty else { return emit(["words": [Any]()]) }
        let best = try await guess(sample)
        (language, sure, all) = (best.language, best.score, best.all)
    }
    let module = try await ready(try await locale(language), live: false)
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    var loudness = Loudness()
    if let quiet = try? AVAudioFile(forReading: URL(fileURLWithPath: path), commonFormat: .pcmFormatInt16, interleaved: true), quiet.processingFormat == pcm {
        while quiet.framePosition < quiet.length, let part = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: 160000) {
            try quiet.read(into: part, frameCount: 160000)
            guard part.frameLength > 0 else { break }
            loudness.feed(Array(UnsafeBufferPointer(start: part.int16ChannelData![0], count: Int(part.frameLength))))
        }
    }
    let collected = Task {
        var found: [SpokenWord] = [], marks: [Mark] = []
        for try await result in module.results where result.isFinal {
            found += words(result)
            marks += confidences(result)
        }
        return (found, marks)
    }
    let analyzer = SpeechAnalyzer(modules: [module])
    try await analyzer.setContext(hints())
    if let last = try await analyzer.analyzeSequence(from: file) {
        try await analyzer.finalizeAndFinish(through: last)
    } else {
        await analyzer.cancelAndFinishNow()
    }
    let (found, marks) = try await collected.value
    // 开始时间一样的就是同一个词
    let known = Dictionary(marks.map { ($0.start, $0.sure) }, uniquingKeysWith: { a, _ in a })
    emit(["language": language, "sure": sure ?? 1, "scores": all, "words": loudness.clean(found, atStart: true).map {
        ["text": $0.text, "start": $0.start, "end": $0.end, "sure": known[$0.start] ?? 0] as [String: Any]
    }])
}

// MARK: - 实时

/// 边听边出字幕。
///
/// 系统自己会在英语等语言的句末定稿，中文不会，所以停顿时要叫它定稿。
/// 说的不是所选语言时，系统要么没有字，要么给几个把握很低的词。这时让已装的几种语言各认一遍，
/// 明显更像另一种就换过去，把那几秒重新认。把握低的句子先扣着，确认语言没错才放出去。
actor Listener {
    private struct Engine {
        let language: String
        let analyzer: SpeechAnalyzer
        let input: AsyncStream<AnalyzerInput>.Continuation
        let results: Task<Void, Error>
    }

    // 实测对的语言多在 0.85 以上，用别的语言硬听也能到 0.75。口音重、声音差时对的语言也会偏低，
    // 所以查过一次、确认语言没错之后，一分钟内放宽，不再每句都查
    private static let strict = 0.8, loose = 0.65, trust = 60.0
    static let switchTo = 0.7, lead = 0.1
    private static let keep = 60 * 16000

    private var engine: Engine?
    private var generation = 0       // 换过引擎后，旧引擎迟到的结果不要
    private var base = 0             // 当前引擎从第几个采样点开始听
    private var total = 0
    private var kept: [Int16] = []   // 最近一分钟的声音，换语言时重新认
    private var detector = PauseDetector()
    private var loudness = Loudness()
    private var builder = SentenceBuilder()
    private var draft = false
    private var turn = -1.0          // 最近一次停顿的时间，认到这里就收尾
    private var marks: [Mark] = []   // 每个词的把握
    private var held: [[SpokenWord]] = []
    private var choices = 1          // 装了几种语言，只有一种时没得换
    private var suspect: Double?     // 从这一句起没听懂
    private var unsure = 0.0         // 上次查语言后，又有几秒没听懂
    private var misses = 0           // 连着查了几次都没有更像的，多半是音乐或杂音，查得慢一点
    private var checking = false
    private var confirmed = -60.0    // 上次确认语言没错是在第几秒
    private var turns: [(start: Double, end: Double)] = []

    // MARK: 引擎

    private func make(_ language: String, _ number: Int) async throws -> Engine {
        let module = try await ready(try await locale(language), live: true)
        let analyzer = SpeechAnalyzer(modules: [module], options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        try await analyzer.setContext(hints())
        let results = Task { for try await result in module.results { self.add(result, number) } }
        let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: stream)
        return Engine(language: language, analyzer: analyzer, input: input, results: results)
    }

    func start(_ language: String) async throws {
        choices = await installedLanguages().count
        engine = try await make(language, generation)
    }

    private func change(to language: String, from start: Double) async {
        guard let new = try? await make(language, generation + 1), let old = engine else { return }
        // 从这里到换好为止不能等待，否则新来的声音会漏掉
        generation += 1
        engine = new
        base = max(total - kept.count, Int((start - 0.3) * 16000))
        for part in stride(from: kept.count - (total - base), to: kept.count, by: 16000) {
            if let sound = buffer(Array(kept[part..<min(part + 16000, kept.count)])) { new.input.yield(AnalyzerInput(buffer: sound)) }
        }
        let again = turns.filter { $0.end > start }
        builder = SentenceBuilder()
        (held, marks, turn, suspect, unsure, misses, confirmed) = ([], [], -1, nil, 0, 0, -Self.trust)
        settleDraft()
        emit(["t": "language", "language": language])
        note("switch to \(language) from \(start)")
        let number = generation
        Task {
            old.input.finish()
            await old.analyzer.cancelAndFinishNow()
        }
        Task { for t in again { await self.finalize(t, number, judge: false) } }
    }

    // MARK: 声音

    func hear(_ samples: [Int16]) {
        guard let engine, let sound = buffer(samples) else { return }
        total += samples.count
        kept += samples
        if kept.count > Self.keep + 160000 { kept.removeFirst(kept.count - Self.keep) }
        loudness.feed(samples)
        engine.input.yield(AnalyzerInput(buffer: sound))
        for case .pause(let start, let end) in detector.feed(samples) {
            turns.append((start, end))
            if turns.count > 40 { turns.removeFirst() }
            let number = generation
            Task { await self.finalize((start, end), number, judge: true) }
        }
    }

    private func finalize(_ t: (start: Double, end: Double), _ number: Int, judge: Bool) async {
        guard number == generation, let engine else { return }
        turn = max(turn, t.end)
        try? await engine.analyzer.finalize(through: CMTime(seconds: t.end - Double(base) / 16000, preferredTimescale: 16000))
        try? await Task.sleep(for: .milliseconds(150))   // 等结果先到
        guard number == generation else { return }
        settle(t.end)
        if judge { await self.judge(t) } else { release() }
    }

    func finish() async throws {
        while checking { try await Task.sleep(for: .milliseconds(50)) }
        guard let engine else { return }
        engine.input.finish()
        try await engine.analyzer.finalizeAndFinishThroughEndOfInput()
        try await engine.results.value
        send(builder.flush())
        release()
    }

    // MARK: 结果

    private func add(_ result: SpeechTranscriber.Result, _ number: Int) {
        guard number == generation else { return }
        let offset = Double(base) / 16000
        let text = String(result.text.characters).trimmingCharacters(in: .whitespaces)
        guard result.isFinal else {
            guard !text.isEmpty else { return }
            draft = true
            let before = held.flatMap { $0 } + builder.pending
            emit(["t": "partial", "uid": 0, "text": SentenceBuilder.join(SentenceBuilder.text(before), text)])
            return
        }
        marks += confidences(result).map { Mark(start: offset + $0.start, end: offset + $0.end, sure: $0.sure) }
        if marks.count > 2000 { marks.removeFirst(1000) }
        let found = words(result).map { SpokenWord(text: $0.text, start: offset + $0.start, end: offset + $0.end) }
        let ended = turn >= 0 && offset + result.range.end.seconds >= turn - 0.5
        if ended { turn = -1 }
        send(builder.add(loudness.clean(found, atStart: builder.pending.isEmpty), turnEnd: ended))
        if ended { settleDraft() }
    }

    /// 定稿的要求已经处理完。前面没有收尾的，在这里收。
    private func settle(_ end: Double) {
        guard turn >= 0, turn <= end else { return }
        turn = -1
        send(builder.flush())
        settleDraft()
    }

    /// 出过草稿，最后却没有字，要告诉界面把草稿收走。
    private func settleDraft() {
        guard draft, held.isEmpty else { return }
        draft = false
        emit(["t": "drop", "uid": 0])
    }

    private func send(_ sentences: [[SpokenWord]]) {
        for sentence in sentences where !sentence.isEmpty {
            if choices > 1, checking || !held.isEmpty || sure(sentence[0].start, sentence[sentence.count - 1].end) < good {
                held.append(sentence)
            } else {
                show(sentence)
            }
        }
    }

    private func release() {
        guard !checking else { return }
        held.forEach(show)
        held = []
        settleDraft()
    }

    private func show(_ sentence: [SpokenWord]) {
        guard let first = sentence.first, let last = sentence.last else { return }
        draft = false
        emit(["t": "final", "uid": 0, "text": SentenceBuilder.text(sentence),
              "start": (first.start * 100).rounded() / 100, "end": (last.end * 100).rounded() / 100])
    }

    // MARK: 语言

    /// 一句话的把握到这里就算听懂了。
    private var good: Double { Double(total) / 16000 - confirmed < Self.trust ? Self.loose : Self.strict }

    /// 这段时间里认出来的词平均有多大把握。认出来的字占不到一半时间，也算没听懂。
    private func sure(_ a: Double, _ b: Double) -> Double {
        let inside = marks.filter { $0.start < b && $0.end > a }
        let covered = inside.reduce(0) { $0 + $1.end - $1.start }
        guard covered > 0 else { return 0 }
        return inside.reduce(0) { $0 + $1.sure * ($1.end - $1.start) } / max(covered, 0.5 * (b - a))
    }

    private func judge(_ t: (start: Double, end: Double)) async {
        let length = t.end - t.start, now = sure(t.start, t.end)
        note(String(format: "%.1f-%.1f sure %.2f", t.start, t.end, now))
        guard choices > 1, let engine, !checking, length >= 1.2, now < good else {
            if now >= good { (suspect, unsure, misses) = (nil, 0, 0) }
            return release()
        }
        let start = suspect ?? t.start
        suspect = start
        unsure += length
        guard misses < 3 || unsure >= 10 else { return release() }
        checking = true
        unsure = 0
        // 只拿最近没听懂的 12 秒去查
        let first = max(total - kept.count, Int(max(start, t.end - 12) * 16000)), last = min(total, Int(t.end * 16000))
        let sample = first < last ? Array(kept[(kept.count - (total - first))..<(kept.count - (total - last))]) : []
        let found = (try? await scores(sample)) ?? [:]
        let own = found[engine.language] ?? 0
        if let best = found.max(by: { $0.value < $1.value }), best.key != engine.language,
           best.value >= Self.switchTo, best.value >= own + Self.lead {
            await change(to: best.key, from: max(start, Double(total - Self.keep) / 16000))
        } else {
            misses += 1
            if own >= Self.loose { (suspect, confirmed) = (nil, Double(total) / 16000) }
        }
        checking = false
        release()
    }
}

/// 从标准输入收声音，直到管道关闭。读管道会一直等，不能占用并发线程，所以单开一个。
func standardInput() -> AsyncStream<[Int16]> {
    let (stream, feed) = AsyncStream<[Int16]>.makeStream()
    Thread.detachNewThread {
        var rest = Data()
        while true {
            let data = FileHandle.standardInput.availableData
            if data.isEmpty { break }
            rest.append(data)
            let count = rest.count / 4
            guard count > 0 else { continue }
            feed.yield(rest.withUnsafeBytes { raw in
                (0..<count).map { Int16(max(-1, min(1, raw.loadUnaligned(fromByteOffset: $0 * 4, as: Float32.self))) * 32767) }
            })
            rest = Data(rest.dropFirst(count * 4))
        }
        feed.finish()
    }
    return stream
}

func listen(_ wanted: String) async throws {
    let installed = await SpeechTranscriber.installedLocales
    if wanted == "auto" {
        guard !installed.isEmpty else { throw Stop(code: 4, message: "not installed") }
    } else {
        _ = try await ready(try await locale(wanted), live: true)   // 用不了就早点退出
    }
    emit(["t": "ready"])
    var sound = standardInput().makeAsyncIterator()
    var language = wanted, held: [[Int16]] = []
    if wanted == "auto" {   // 听够 5 秒说话声再猜，猜完把前面的声音补认一遍
        var detector = PauseDetector(), speech: [Int16] = []
        while speech.count < 5 * 16000, let samples = await sound.next() {
            held.append(samples)
            for case .speech(let heard) in detector.feed(samples) { speech += heard }
        }
        guard !speech.isEmpty else { return }
        language = try await guess(speech).language
    }

    let listener = Listener()
    try await listener.start(language)
    for samples in held { await listener.hear(samples) }
    while let samples = await sound.next() { await listener.hear(samples) }
    try await listener.finish()
}

// MARK: - 语音包

func name(_ status: AssetInventory.Status) -> String {
    switch status {
    case .installed: return "installed"
    case .downloading: return "downloading"
    case .supported: return "supported"
    default: return "unsupported"
    }
}

func check(_ language: String) async throws {
    let found = try await locale(language)
    emit(["status": name(await status(found, transcriber(found, live: true))), "locale": found.identifier(.bcp47)])
}

/// 只看装没装，不登记。
func list() async throws {
    let installed = Set(await SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) })
    var languages: [String: String] = [:]
    for (language, region) in regions where await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: region)) != nil {
        languages[language] = installed.contains(region) ? "installed" : "supported"
    }
    emit(["languages": languages])
}

func install(_ language: String) async throws {
    let found = try await locale(language), module = transcriber(found, live: true)
    if await status(found, module) != .installed, let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
        let report = Task {
            while !Task.isCancelled {
                emit(["progress": (request.progress.fractionCompleted * 100).rounded() / 100])
                try await Task.sleep(for: .seconds(1))
            }
        }
        defer { report.cancel() }
        try await request.downloadAndInstall()
    }
    try await check(language)
}

@main struct Tool {
    static func main() async {
        let a = Array(CommandLine.arguments.dropFirst())
        do {
            switch (a.first, a.count) {
            case ("check", 2): try await check(a[1])
            case ("list", 1): try await list()
            case ("install", 2): try await install(a[1])
            case ("file", 3): try await recognize(a[1], a[2])
            case ("live", 2): try await listen(a[1])
            default: throw Stop(code: 2, message: "usage")
            }
        } catch let stop as Stop {
            emit(["error": stop.message])
            exit(stop.code)
        } catch {
            let e = error as NSError   // 只写错误代号，不写内容
            emit(["error": "\(e.domain) \(e.code)"])
            exit(1)
        }
    }
}
