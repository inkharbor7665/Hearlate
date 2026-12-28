// 一场会议在界面上的样子。Controller 只写这里，字幕窗、回看窗和主窗口都从这里读。

import Foundation
import Observation

/// 字幕窗的外观，存在 config.json 里。
@MainActor @Observable
final class CaptionPrefs {
    static let sizes = 14...40
    var size: Int { didSet { save("caption_size", size) } }
    var opacity: Int { didSet { save("caption_opacity", opacity) } }
    var original: Bool { didSet { save("caption_original", original) } }
    var highlight: Bool { didSet { save("caption_highlight", highlight) } }
    var compact: Bool { didSet { save("compact", compact) } }
    var hideFromShare: Bool { didSet { save("hide_from_share", hideFromShare) } }
    var captionCalibration: Bool { didSet { save("caption_calibration", captionCalibration) } }
    var aiTermCorrection: Bool { didSet { save("ai_term_correction", aiTermCorrection) } }

    init() {
        let raw = Config.load().raw
        func number(_ key: String, _ fallback: Int, _ range: ClosedRange<Int>) -> Int {
            min(range.upperBound, max(range.lowerBound, (raw[key] as? NSNumber)?.intValue ?? fallback))
        }
        size = number("caption_size", 22, Self.sizes)
        opacity = number("caption_opacity", 90, 40...100)
        original = raw["caption_original"] as? Bool ?? true
        highlight = raw["caption_highlight"] as? Bool ?? true
        compact = raw["compact"] as? Bool ?? false
        hideFromShare = raw["hide_from_share"] as? Bool ?? false
        captionCalibration = raw["caption_calibration"] as? Bool ?? true
        aiTermCorrection = raw["ai_term_correction"] as? Bool ?? true
    }

    func resize(by step: Int) { size = min(Self.sizes.upperBound, max(Self.sizes.lowerBound, size + step)) }

    private func save(_ key: String, _ value: Any) { Config.set(key, value) }
}

@MainActor @Observable
final class LiveState {
    struct Row: Identifiable, Equatable {
        enum Kind { case done, draft, waiting, untranslated }
        let id: Int
        var text: String
        var kind: Kind
        var check = ""             // 要对照原文核对的地方
        var source = ""            // 要核对时，原文摆在译文旁边
        var calibrated = false     // 已通过二次自动校准
    }

    struct Action: Identifiable {
        let id = UUID()
        let title: String
        let run: () -> Void
        init(_ title: String, _ run: @escaping () -> Void) { self.title = title; self.run = run }
    }

    /// 没有字幕可显示时，字幕窗里的一条说明。
    struct Message {
        enum Tone { case plain, question, busy, good, problem }
        var title: String
        var detail = ""
        var tone = Tone.plain
        var actions: [Action] = []
    }

    var recording = false
    var room = false               // 线下会议，字幕来自麦克风
    var ready = false              // 识别已经就绪，在等人说话
    var seconds = 0
    var level = 0
    var engine = ""
    var languages = ""
    var assisted = false     // 有翻译服务，能用会中帮手与实时纪要
    var translated = true          // 中文会议只显示原文
    var rows: [Row] = []
    var source = ""
    var notice: Notice?
    var message: Message?
    var lines: [FinalLine] = []    // 本场已定稿的全部字幕
    var termFixes: [TermFix] = []  // 本场自动纠正过的专有名词
    var finalizing: String?        // 会后整理进行到哪一步

    struct Notice: Equatable { var text: String; var settings = false; var stop = false; var language = false; var symbol: String? }   // 有 symbol 的是好消息，不用警告的样子
}
