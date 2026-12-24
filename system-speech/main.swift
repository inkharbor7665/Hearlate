// 用 Mac 自带的语音识别（macOS 26 起）。声音不离开这台电脑，不用密钥。
// 单独做成小程序：主程序要支持 macOS 14.4，而且它出错时不会带倒整个应用。
//
//   HearlateSpeech check <语言>          查语音包：{"status":"installed","locale":"pt-BR"}
//   HearlateSpeech list                  列出支持的语言：{"languages":{"en":"installed","pt":"supported"}}
//   HearlateSpeech install <语言>        下载语音包，边下边报 {"progress":0.4}
//   HearlateSpeech file <语言> <WAV>     认一个文件：{"language","sure","words":[{"text","start","end"}]}
//   HearlateSpeech live <语言>           从标准输入收 16kHz 单声道 float32，事件格式和 live_worker.py 一样
//
// file 和 live 的语言可以写 auto，在已经装好的几种里猜，sure 是猜的把握，0 到 1。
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
                      attributeOptions: [.audioTimeRange])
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

// MARK: - 猜语言

let pcm = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!

func buffer(_ samples: [Int16]) -> AVAudioPCMBuffer? {
    guard !samples.isEmpty, let out = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(samples.count)) else { return nil }
    out.frameLength = AVAudioFrameCount(samples.count)
    samples.withUnsafeBufferPointer { out.int16ChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
    return out
}

/// 系统识别要先定语言。没指定时，拿开头一小段让已装的几种语言各认一遍，挑把握最高的。
func guess(_ samples: [Int16]) async throws -> (language: String, score: Double) {
    let installed = Set(await SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) })
    let candidates = regions.filter { installed.contains($0.value) }.keys.sorted()
    guard candidates.count > 1 else {
        guard let only = candidates.first else { throw Stop(code: 4, message: "not installed") }
        return (only, (try? await confidence(only, samples)) ?? 0)
    }
    var best = (language: "", score: -1.0)
    for language in candidates {
        let score = (try? await confidence(language, samples)) ?? -1
        if verbose { FileHandle.standardError.write(Data("\(language) \(score)\n".utf8)) }
        if score > best.score { best = (language, score) }
    }
    guard best.score >= 0 else { throw Stop(code: 4, message: "not installed") }
    return best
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
    var language = language, sure: Double?
    if language == "auto" {
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path), commonFormat: .pcmFormatInt16, interleaved: true)
        guard file.processingFormat == pcm else { throw Stop(code: 2, message: "format") }
        let sample = try opening(file)
        guard !sample.isEmpty else { return emit(["words": [Any]()]) }
        let best = try await guess(sample)
        (language, sure) = (best.language, best.score)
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
        var all: [SpokenWord] = []
        for try await result in module.results where result.isFinal { all += words(result) }
        return all
    }
    let analyzer = SpeechAnalyzer(modules: [module])
    try await analyzer.setContext(hints())
    if let last = try await analyzer.analyzeSequence(from: file) {
        try await analyzer.finalizeAndFinish(through: last)
    } else {
        await analyzer.cancelAndFinishNow()
    }
    emit(["language": language, "sure": sure ?? 1, "words": loudness.clean(try await collected.value, atStart: true).map { ["text": $0.text, "start": $0.start, "end": $0.end] as [String: Any] }])
}

// MARK: - 实时

/// 系统自己会在英语等语言的句末定稿，中文不会，所以停顿时要叫它定稿。
actor Captions {
    private var builder = SentenceBuilder()
    private var draft = false
    private var turn = -1.0        // 最近一次停顿的时间，认到这里就收尾
    private var loudness = Loudness()

    func hear(_ samples: [Int16]) { loudness.feed(samples) }

    func paused(at end: Double) { turn = end }

    func add(_ result: SpeechTranscriber.Result) {
        let text = String(result.text.characters).trimmingCharacters(in: .whitespaces)
        guard result.isFinal else {
            guard !text.isEmpty else { return }
            draft = true
            emit(["t": "partial", "uid": 0, "text": SentenceBuilder.join(SentenceBuilder.text(builder.pending), text)])
            return
        }
        let ended = turn >= 0 && result.range.end.seconds >= turn - 0.5
        if ended { turn = -1 }
        send(builder.add(loudness.clean(words(result), atStart: builder.pending.isEmpty), turnEnd: ended))
        if ended { settleDraft() }
    }

    /// 定稿的要求已经处理完。前面没有收尾的，在这里收。
    func settle() {
        guard turn >= 0 else { return }
        turn = -1
        send(builder.flush())
        settleDraft()
    }

    /// 出过草稿，最后却没有字，要告诉界面把草稿收走。
    private func settleDraft() {
        guard draft else { return }
        draft = false
        emit(["t": "drop", "uid": 0])
    }

    func finish() { send(builder.flush()) }

    private func send(_ sentences: [[SpokenWord]]) {
        for sentence in sentences {
            guard let first = sentence.first, let last = sentence.last else { continue }
            draft = false
            emit(["t": "final", "uid": 0, "text": SentenceBuilder.text(sentence),
                  "start": (first.start * 100).rounded() / 100, "end": (last.end * 100).rounded() / 100])
        }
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

    let module = try await ready(try await locale(language), live: true)
    let analyzer = SpeechAnalyzer(modules: [module], options: .init(priority: .userInitiated, modelRetention: .processLifetime))
    try await analyzer.setContext(hints())
    let captions = Captions()
    let results = Task { for try await result in module.results { await captions.add(result) } }
    let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
    try await analyzer.start(inputSequence: stream)

    var detector = PauseDetector()
    func hear(_ samples: [Int16]) async {
        guard let sound = buffer(samples) else { return }
        await captions.hear(samples)
        input.yield(AnalyzerInput(buffer: sound))
        for case .pause(_, let end) in detector.feed(samples) {
            await captions.paused(at: end)
            Task {
                try? await analyzer.finalize(through: CMTime(seconds: end, preferredTimescale: 16000))
                try? await Task.sleep(for: .milliseconds(150))   // 等结果先到
                await captions.settle()
            }
        }
    }
    for samples in held { await hear(samples) }
    while let samples = await sound.next() { await hear(samples) }
    input.finish()
    try await analyzer.finalizeAndFinishThroughEndOfInput()
    try await results.value
    await captions.finish()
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
