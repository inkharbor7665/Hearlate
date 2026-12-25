// 有人在说话，字幕却一直没有字：多半是会议语言选错了。各家识别服务碰到这种情况都不报错，要自己看。

import Foundation

struct CaptionWatch {
    /// 说话声累计这么多秒还没有字，才提醒。停顿不算在内。
    static let limit = 20.0
    private var detector = PauseDetector()
    private var voiced = 0

    /// 送进识别的声音也送一份到这里。
    mutating func hear(_ samples: [Float]) {
        for case .speech(let heard) in detector.feed(samples.map { Int16(max(-1, min(1, $0)) * 32767) }) { voiced += heard.count }
    }

    /// 识别送来的事件也送一份到这里。草稿和定稿都算出字了，换了识别来源就重新数。
    mutating func see(_ event: [String: Any]) {
        switch event["t"] as? String {
        case "partial", "final": if !(event["text"] as? String ?? "").isEmpty { voiced = 0 }
        case "switch", "ready", "language": voiced = 0
        default: break
        }
    }

    /// 要不要提醒用户检查会议语言。出字以后自己变回 false。
    var stuck: Bool { Double(voiced) / 16000 >= Self.limit }
}
