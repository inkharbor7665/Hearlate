// 断句和判断停顿。应用和 system-speech 小程序共用，所以这里不能引用别的文件。

import Foundation

// MARK: - 断句

/// 时间从这条连接的第 0 秒算起。OpenAI 不给词的时间，一整句当一个词。
struct SpokenWord: Equatable {
    let text: String
    let start: Double
    let end: Double
}

/// 云端每隔几秒把一小段定下来，常常断在半句话中间。这里按顺序攒起来：
/// 碰到句号、问号先出一句拿去翻译；一口气说超过 20 秒也切一次；对方停下来时把剩下的收尾。
struct SentenceBuilder {
    private(set) var pending: [SpokenWord] = []
    private var wordsSinceTurn = 0

    mutating func add(_ words: [SpokenWord], turnEnd: Bool) -> [[SpokenWord]] {
        pending += words
        wordsSinceTurn += words.count
        if turnEnd {
            wordsSinceTurn = 0
            return flush()
        }
        var cut = pending.lastIndex { Self.endsSentence($0.text) } ?? -1
        if cut < 0, let first = pending.first, let last = pending.last, last.end - first.start > 20 {
            cut = pending.lastIndex { $0.text.hasSuffix(",") || $0.text.hasSuffix("，") } ?? pending.count - 1
        }
        guard cut >= 0 else { return [] }
        defer { pending.removeFirst(cut + 1) }
        return [Array(pending[...cut])]
    }

    /// xAI 在对方停下来时把整句重发一遍。各小段一般都已经收到，收个尾就行；
    /// 只有一个小段都没收到时才用重发的整句。（不能按时间去重：它定稿时会改词的时间。）
    mutating func restate(_ words: [SpokenWord]) -> [[SpokenWord]] {
        if wordsSinceTurn == 0 { pending = words }
        wordsSinceTurn = 0
        return flush()
    }

    /// 有的服务等对方停下来才给一大段，按句号分成几条，免得一条字幕占满屏幕。
    mutating func flush() -> [[SpokenWord]] {
        var out: [[SpokenWord]] = [], current: [SpokenWord] = []
        for word in pending {
            current.append(word)
            if Self.endsSentence(word.text), word.end - current[0].start >= 4 {
                out.append(current)
                current = []
            }
        }
        pending = []
        return current.isEmpty ? out : out + [current]
    }

    static func text(_ words: [SpokenWord]) -> String { words.reduce("") { join($0, $1.text) } }

    private static let noSpaceBefore = Set(",.;:!?…%)]}»”’。，、；：！？）")

    /// 中文、日文、泰文的字之间不加空格。规则和 text.py 一致。
    private static func unspaced(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x0E00...0x0E7F).contains(v) || (0x3000...0x30FF).contains(v)
            || (0x3400...0x9FFF).contains(v) || (0xFF00...0xFFEF).contains(v)
    }

    /// 中文、日文、泰文的字自己就是一个词，标点除外。
    static func startsAlone(_ c: Character) -> Bool { unspaced(c) && !noSpaceBefore.contains(c) }

    static func join(_ a: String, _ b: String) -> String {
        let x = a.trimmingCharacters(in: .whitespaces), y = b.trimmingCharacters(in: .whitespaces)
        guard let last = x.last, let first = y.first else { return x + y }
        return noSpaceBefore.contains(first) || (unspaced(last) && unspaced(first)) ? x + y : x + " " + y
    }

    private static func endsSentence(_ text: String) -> Bool {
        let s = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'”’) "))
        if s.hasSuffix("...") || s.hasSuffix("…") { return false }
        return [".", "?", "!", "。", "？", "！"].contains { s.hasSuffix($0) }
    }
}

// MARK: - 停顿

/// 按音量判断有没有人在说话，规则和 live.py 一致：底噪之上 12 分贝算说话，停 0.6 秒算一句说完。
struct PauseDetector {
    enum Action: Equatable {
        case speech([Int16])
        case pause(start: Double, end: Double)
    }
    static let frame = 480                        // 30 毫秒
    private static let quiet = 0.6, soft = 12.0, hard = 20.0
    private var rest: [Int16] = []
    private var position = 0                      // 已经判断过的采样点
    private var levels: [Float] = []              // 最近 10 秒每一帧的音量
    private var recent: [Bool] = []
    private var before: [[Int16]] = []            // 开口前的一小段，免得吃掉第一个字
    private var start: Int?
    private var lastVoice = 0

    mutating func feed(_ samples: [Int16]) -> [Action] {
        rest += samples
        var out: [Action] = [], speech: [Int16] = []
        var used = 0
        while rest.count - used >= Self.frame {
            let part = Array(rest[used..<used + Self.frame])
            used += Self.frame
            let voice = isVoice(part)
            position += Self.frame
            recent.append(voice)
            if recent.count > 5 { recent.removeFirst() }
            let speaking = recent.filter { $0 }.count >= 3
            if let begun = start {
                speech += part
                if speaking { lastVoice = position }
                let silence = Double(position - lastVoice) / 16000, length = Double(position - begun) / 16000
                if silence >= Self.quiet || (length >= Self.soft && silence >= 0.12) || length >= Self.hard {
                    out += [.speech(speech), finish(begun)]
                    speech = []
                    if length >= Self.hard { start = position; lastVoice = position }
                }
            } else {
                before.append(part)
                if before.count > 15 { before.removeFirst() }
                if speaking {
                    start = position - before.count * Self.frame
                    lastVoice = position
                    speech = before.flatMap { $0 }
                    before = []
                }
            }
        }
        rest.removeFirst(used)
        if !speech.isEmpty { out.append(.speech(speech)) }
        return out
    }

    /// 声音发完了，把说到一半的那句也算说完。
    mutating func end() -> [Action] {
        guard let begun = start, lastVoice > begun else { return [] }
        return [finish(begun)]
    }

    private mutating func finish(_ begun: Int) -> Action {
        start = nil
        recent = []
        return .pause(start: Double(begun) / 16000, end: Double(min(position, lastVoice + 4000)) / 16000)
    }

    private mutating func isVoice(_ part: [Int16]) -> Bool {
        let power = part.reduce(Float(0)) { $0 + pow(Float($1) / 32768, 2) } / Float(part.count)
        let level = 10 * log10(power + 1e-12)
        var threshold: Float = -45
        if levels.count > 30 {
            let noise = levels.sorted()[Int(Double(levels.count - 1) * 0.15)]
            threshold = min(max(-48, noise + 12), -32)
        }
        levels.append(level)
        if levels.count > 333 { levels.removeFirst() }
        return level > threshold
    }
}
