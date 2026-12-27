// 录音本身出了问题：存不进磁盘、磁盘快满、麦克风断了或没声音。只决定该不该提醒、怎么说，由 Controller 显示。

import Foundation

struct RecordingWatch {
    /// 时间都是开始录音后的秒数。
    struct Health {
        var room = false               // 线下会议，麦克风是唯一的声音来源
        var failure: Error?            // 录音写不进磁盘的原因
        var lost = 0                   // 一共有多少秒没存下来
        var free: Int64?               // 磁盘还剩多少字节，查不到时为空
        var micBehind = 0.0            // 麦克风有几秒没送来声音了
        var micSince: Double?          // 麦克风是第几秒接上的，没接上时为空
        var micHeard: Double?          // 最近一次听到麦克风有声音是第几秒
    }

    struct Notice: Equatable {
        var text: String
        var seconds: Double            // 显示多久
        var good = false               // 问题已经好了
    }

    /// 两路录音每秒 64 KB。
    static let bytesPerSecond: Int64 = 64000
    static let lowSpace: Int64 = 500_000_000
    static let micGone = 5.0           // 蓝牙耳机接上要两三秒，这么久没声音才算断了
    static let micQuiet = 20.0         // 接上以后这么久一点声音都没有，多半是静音或选错了
    static let again = 300.0           // 不要紧的问题隔 5 分钟再提醒，免得一直占着字幕窗

    private enum Problem { case unsaved, mic, quiet, space }
    private var told: [Problem: Double] = [:]

    /// 现在要不要提醒。声音正在丢的一直提醒，其余的说一次，过一阵还没好再说。
    mutating func check(at now: Double, _ h: Health) -> Notice? {
        if let failure = h.failure {
            told[.unsaved] = now
            return Notice(text: Self.isFull(failure) ? L("磁盘满了，声音没有存下来。请马上腾出空间，腾出后会接着录")
                : L("录音写不进磁盘，声音没有存下来。请检查存放录音的磁盘"), seconds: 2)
        }
        if told.removeValue(forKey: .unsaved) != nil {
            let lost = max(1, h.lost)
            return Notice(text: lost == 1 ? L("录音又能存了，接着录。前面有 1 秒没存下来")
                : L("录音又能存了，接着录。前面有 {0} 秒没存下来", lost), seconds: 4, good: true)
        }

        if h.micBehind >= Self.micGone {
            if h.room {
                told[.mic] = now
                return Notice(text: L("麦克风断了，会议没有录上，字幕也停了。正在重连，请检查麦克风"), seconds: 2)
            }
            if let notice = remind(.mic, now, L("麦克风没有接上，你说的话没有录上。正在重连，请检查麦克风。对方的声音照常在录")) { return notice }
        } else if told.removeValue(forKey: .mic) != nil {
            return Notice(text: L("麦克风接上了"), seconds: 4, good: true)
        }

        // 线下会议一开始就没声音时，字幕窗自己会提醒
        if h.micBehind < Self.micGone, let since = h.micSince, now - since >= Self.micQuiet, (h.micHeard ?? -1) < since, !(h.room && h.micHeard == nil) {
            if let notice = remind(.quiet, now, L("没听到你的麦克风，你说的话可能没录上。请看看是不是静音了、麦克风选对没有")) { return notice }
        } else {
            told[.quiet] = nil
        }

        if let free = h.free, free < Self.lowSpace {
            return remind(.space, now, L("磁盘只剩 {0} MB，大约还能录 {1}。请清理一下", free / 1_000_000, Self.length(free / Self.bytesPerSecond)))
        }
        told[.space] = nil
        return nil
    }

    private mutating func remind(_ problem: Problem, _ now: Double, _ text: String) -> Notice? {
        if let last = told[problem], now - last < Self.again { return nil }
        told[problem] = now
        return Notice(text: text, seconds: 20)
    }

    static func length(_ seconds: Int64) -> String {
        let minutes = seconds / 60
        if minutes < 60 { return minutes == 1 ? L("1 分钟") : L("{0} 分钟", minutes) }
        return L("{0} 小时 {1} 分钟", minutes / 60, minutes % 60)
    }

    static func isFull(_ error: Error) -> Bool {
        let e = error as NSError
        if e.domain == NSCocoaErrorDomain, e.code == NSFileWriteOutOfSpaceError { return true }
        if e.domain == NSPOSIXErrorDomain { return [ENOSPC, EDQUOT].contains(Int32(e.code)) }
        return (e.userInfo[NSUnderlyingErrorKey] as? Error).map(isFull) ?? false
    }

    /// 这个文件夹所在的磁盘还能写多少。算上系统可以自动清掉的，有的外接磁盘查不到那一项，取大的。
    static func free(at path: String) -> Int64? {
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        let sizes = [values?.volumeAvailableCapacity.map(Int64.init), values?.volumeAvailableCapacityForImportantUsage].compactMap { $0 }
        return sizes.max()
    }
}
