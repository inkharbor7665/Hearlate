// 用系统的 Translation 框架翻译（macOS 26 起）。文字不离开这台电脑，不用密钥。
// 单独做成小程序：主程序要支持 macOS 14.4，实时字幕（Swift）和会后整理（Python）也共用这一份。
//
//   HearlateTranslate list <译文语言> <语言,语言…>  哪些原文语言能翻：{"languages":{"en":"installed","pt":"supported"}}
//                                                supported 是语言包还没下载，下载要在应用里点
//   HearlateTranslate serve                      标准输入每行一个请求，按顺序每行回一个结果，读到结尾就退出：
//     请求 {"id":1,"source":"pt","target":"zh-Hans","text":"…"}，source 可以是 auto
//     结果 {"id":1,"source":"pt","text":"…"}
//       或 {"id":1,"source":"pt","error":"not_installed"|"unsupported"|"failed"}
// 退出码：2 用法不对。

import Foundation
import NaturalLanguage
import Translation

func emit(_ object: [String: Any]) {
    guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else { return }
    data.append(0x0A)
    FileHandle.standardOutput.write(data)
}

/// 「zh-Hans」和「zh」是一种写法，「zh-Hant」是另一种。
func family(_ code: String) -> String {
    let parts = code.split(separator: "-")
    guard let base = parts.first.map(String.init) else { return code }
    return base == "zh" ? (parts.contains("Hant") || parts.contains("TW") ? "zh-Hant" : "zh-Hans") : base
}

/// 猜一句话是什么语言。定了会议语言时，要很有把握、句子够长，才改用猜到的：
/// 葡语和西语很像，短句容易认串。
func detect(_ text: String, wanted: String, last: String?) -> String? {
    let recognizer = NLLanguageRecognizer()
    recognizer.languageConstraints = [.english, .spanish, .portuguese, .french, .german, .italian, .japanese, .korean,
                                      .simplifiedChinese, .traditionalChinese, .russian, .dutch, .polish, .turkish,
                                      .arabic, .hindi, .thai, .vietnamese, .indonesian]
    recognizer.processString(text)
    let found = recognizer.languageHypotheses(withMaximum: 1).first
    let heard = found.map { family($0.key.rawValue) }
    let sure = found?.value ?? 0
    if wanted != "auto" {
        guard let heard, heard != family(wanted), sure >= 0.9, text.count >= 20 else { return wanted }
        return heard
    }
    // 自动识别：没把握时沿用上一句的
    if let heard, sure >= 0.6 || last == nil { return heard }
    return last
}

actor Translator {
    private var sessions: [String: TranslationSession] = [:]
    private var last: String?

    func answer(_ request: [String: Any]) async -> [String: Any] {
        let id = request["id"] ?? 0
        guard let text = request["text"] as? String, let target = request["target"] as? String,
              let wanted = request["source"] as? String else { return ["id": id, "error": "failed"] }
        let echo: [String: Any] = ["id": id, "text": text, "source": wanted]
        guard text.contains(where: { $0.isLetter }), let source = detect(text, wanted: wanted, last: last) else { return echo }
        last = source
        guard family(source) != family(target) else { return ["id": id, "text": text, "source": source] }
        let key = source + ">" + target
        do {
            let session = sessions[key] ?? TranslationSession(installedSource: .init(identifier: source),
                                                              target: .init(identifier: target))
            sessions[key] = session
            let result = try await session.translate(text)
            return ["id": id, "text": result.targetText, "source": source]
        } catch {
            sessions[key] = nil   // 语言包可能刚下载好，下次重新建
            if TranslationError.nothingToTranslate ~= error || TranslationError.unableToIdentifyLanguage ~= error {
                return echo
            }
            let reason: String
            if TranslationError.notInstalled ~= error {
                reason = "not_installed"
            } else if TranslationError.unsupportedLanguagePairing ~= error || TranslationError.unsupportedSourceLanguage ~= error
                        || TranslationError.unsupportedTargetLanguage ~= error {
                reason = "unsupported"
            } else {
                reason = "failed"
            }
            return ["id": id, "source": source, "error": reason]
        }
    }
}

/// 读管道会一直等，不能占用并发线程，所以单开一个。
func standardInput() -> AsyncStream<Data> {
    let (stream, feed) = AsyncStream<Data>.makeStream()
    Thread.detachNewThread {
        var rest = Data()
        while true {
            let data = FileHandle.standardInput.availableData
            if data.isEmpty { break }
            rest.append(data)
            while let end = rest.firstIndex(of: 0x0A) {
                feed.yield(Data(rest[rest.startIndex..<end]))
                rest = Data(rest[rest.index(after: end)...])
            }
        }
        if !rest.isEmpty { feed.yield(rest) }
        feed.finish()
    }
    return stream
}

func list(_ target: String, _ sources: [String]) async {
    let availability = LanguageAvailability()
    var found: [String: String] = [:]
    for source in sources where family(source) != family(target) {
        switch await availability.status(from: .init(identifier: source), to: .init(identifier: target)) {
        case .installed: found[source] = "installed"
        case .supported: found[source] = "supported"
        default: break
        }
    }
    emit(["languages": found])
}

@main struct Tool {
    static func main() async {
        let a = Array(CommandLine.arguments.dropFirst())
        switch (a.first, a.count) {
        case ("list", 3):
            await list(a[1], a[2].split(separator: ",").map(String.init))
        case ("serve", 1):
            let translator = Translator()
            for await line in standardInput() {
                guard let request = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
                emit(await translator.answer(request))
            }
        default:
            emit(["error": "usage"])
            exit(2)
        }
    }
}
