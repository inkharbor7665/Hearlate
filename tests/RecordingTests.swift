// 录音这一层：两路对齐、磁盘写不进去、麦克风断了重连、什么时候提醒。
// 声音、时间和麦克风都是假的，不碰真的麦克风，也不需要录音权限。

import AppKit
import AVFoundation
import Foundation

final class FakeInput: MicInput {
    var works: Bool
    var running = false
    private var send: (([Float], UInt64) -> Void)?
    private var changed: (() -> Void)?
    init(_ works: Bool) { self.works = works }
    func start(_ onSamples: @escaping ([Float], UInt64) -> Void, changed: @escaping () -> Void) throws {
        guard works else { throw NSError(domain: "mic", code: 1) }
        (send, self.changed, running) = (onSamples, changed, true)
    }
    func stop() { running = false }
    func speak(_ samples: [Float]) { send?(samples, 0) }
    func unplug() { changed?() }
}

@main struct RecordingTests {
    static let home = Paths.appSupport
    static let base: UInt64 = 1 << 50

    /// 开始录音后第几秒，换成系统的计时单位。
    static func ticks(_ seconds: Double) -> UInt64 {
        base + UInt64(seconds * 1e9 * Double(timebase.denom) / Double(timebase.numer))
    }

    final class Clock { var now = 0.0 }

    static func writer(_ name: String, _ clock: Clock) -> AlignedWriter {
        let w = AlignedWriter(path: home + "/" + name, startHost: base)!
        w.clock = { ticks(clock.now) }
        return w
    }

    /// 从第 at 秒开始送 seconds 秒的声音，每次 0.1 秒，和真的录音一样一小块一小块来。
    static func feed(_ w: AlignedWriter, _ clock: Clock, at: Double, seconds: Double, value: Float) {
        for i in 0..<Int((seconds * 10).rounded()) {
            let t = at + Double(i) / 10
            clock.now = t + 0.1
            w.append([Float](repeating: value, count: 1600), hostTime: ticks(t))
        }
    }

    static func size(_ w: AlignedWriter) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: w.path))?[.size] as? NSNumber)?.int64Value ?? -1
    }

    /// 文件里第几秒的那个采样。
    static func sample(_ w: AlignedWriter, _ second: Double) -> Int16 {
        let h = FileHandle(forReadingAtPath: w.path)!
        defer { try? h.close() }
        try! h.seek(toOffset: 44 + UInt64(second * 16000) * 2)
        return try! h.read(upToCount: 2)!.withUnsafeBytes { Int16(littleEndian: $0.loadUnaligned(as: Int16.self)) }
    }

    static func headerSeconds(_ w: AlignedWriter) -> Double {
        let d = FileManager.default.contents(atPath: w.path)!
        return Double(d[40..<44].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }) / 32000
    }

    /// 让这个进程写不了超过这么大的文件，用来模拟磁盘写满。传空就恢复。
    static func limitFileSize(_ bytes: Int64?) {
        var limit = rlimit()
        precondition(getrlimit(RLIMIT_FSIZE, &limit) == 0)
        limit.rlim_cur = bytes.map { rlim_t($0) } ?? limit.rlim_max
        precondition(setrlimit(RLIMIT_FSIZE, &limit) == 0)
    }

    @MainActor static func main() async throws {
        _ = NSApplication.shared
        precondition(Paths.env("MEETING_HOME") != nil, "Run via tests/run.sh with an isolated MEETING_HOME")
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        alignment()
        failures()
        resampling()
        try await microphone()
        reminders()
        try metadataRetry()
        try await onScreen()
        multilingualReminders()
    }

    static func alignment() {
        let clock = Clock()
        let theirs = writer("system.wav", clock), mine = writer("mic.wav", clock)
        feed(theirs, clock, at: 0, seconds: 12, value: 0.5)
        // 应用这时被强制退出的话，文件头里也已经有前 10 秒的长度
        precondition(headerSeconds(theirs) >= 10 && !theirs.closed)
        feed(mine, clock, at: 0, seconds: 2, value: 0.25)
        feed(mine, clock, at: 5, seconds: 7, value: 0.25)   // 中间换耳机，断了 3 秒
        precondition(theirs.position == 192000 && mine.position == 192000)
        precondition(sample(mine, 1.9) == 8191 && sample(mine, 2.1) == 0 && sample(mine, 4.9) == 0 && sample(mine, 5.01) == 8191)
        precondition(theirs.gaps.isEmpty && mine.gapSeconds == [[2, 5]])
        precondition(mine.lost == 0)   // 本来就没收到的不算没存下来
        // 晚到不超过 50 毫秒是正常抖动，不补
        clock.now = 12.2
        mine.append([Float](repeating: 0.25, count: 1600), hostTime: ticks(12.04))
        precondition(mine.position == 193600)
        // 时间戳跑到以后去了，不能凭空补出一大段
        mine.append([Float](repeating: 0.25, count: 1600), hostTime: ticks(500))
        precondition(mine.position == 195200)
        theirs.close()
        mine.close()
        mine.close()
        precondition(headerSeconds(theirs) == 12 && headerSeconds(mine) == 12.2 && size(mine) == 44 + 195200 * 2)
        mine.append([0.1], hostTime: ticks(13))
        precondition(mine.position == 195200)   // 结束以后来的不要

        // 断了一个多小时再接上，时间还是对得上；补的静音一段一段送，不一次占满内存
        let long = writer("long.wav", clock)
        var biggest = 0, heard: Int64 = 0
        long.onSamples = { biggest = max(biggest, $0.count); heard += Int64($0.count) }
        feed(long, clock, at: 0, seconds: 1, value: 0.5)
        clock.now = 3700
        precondition(long.behind == 3699)
        feed(long, clock, at: 3700, seconds: 1, value: 0.5)
        precondition(long.position == 3701 * 16000 && heard == long.position && biggest <= 16000 * 60 && long.behind < 0.01)
        precondition(sample(long, 1800) == 0 && sample(long, 3700.5) == 16383)
        long.close()
        precondition(long.gapSeconds == [[1, 3700]])
        try? FileManager.default.removeItem(atPath: long.path)

        // 响度和最近一次听到声音的时间
        let quiet = writer("quiet.wav", clock)
        feed(quiet, clock, at: 0, seconds: 3, value: 0)
        precondition(!quiet.heardAnything && quiet.level == 0)
        feed(quiet, clock, at: 3, seconds: 1, value: 0.1)
        precondition(quiet.heardAnything && abs(quiet.heardAt! - 3.9) < 0.01 && abs(quiet.level - 0.1) < 0.001)
        quiet.close(endingAt: ticks(4.2))
        precondition(quiet.gaps.isEmpty)

        // 一直静音不是断流。设备断开没再接上，仍要标出缺失的尾段。
        let tail = writer("tail.wav", clock)
        feed(tail, clock, at: 0, seconds: 8, value: 0)
        tail.close(endingAt: ticks(14))
        precondition(tail.gapSeconds == [[8, 14]])
        let never = writer("never.wav", clock)
        never.close(endingAt: ticks(9))
        precondition(never.gapSeconds == [[0, 9]])
        print("PASS capture gaps include disconnected tails but not silence or timing jitter")
        print("PASS two tracks stay aligned across gaps, late buffers and bad timestamps")
    }

    static func failures() {
        signal(SIGXFSZ, SIG_IGN)
        let clock = Clock(), w = writer("full.wav", clock)
        var heard = 0
        w.onSamples = { heard += $0.count }
        feed(w, clock, at: 0, seconds: 2, value: 0.5)
        limitFileSize(size(w) + 1001)   // 只够写进去半截，还是单数字节
        feed(w, clock, at: 2, seconds: 3, value: 0.5)
        precondition(w.failure != nil && w.written == 32000 && size(w) == 44 + 64000)   // 不留半截
        precondition(w.position == 80000 && heard == 80000)                             // 字幕照常收到声音，时间照走
        limitFileSize(nil)
        feed(w, clock, at: 5, seconds: 1.9, value: 0.5)
        precondition(w.failure != nil && size(w) == 44 + 64000)                         // 还没到再试的时候
        feed(w, clock, at: 6.9, seconds: 1.1, value: 0.5)
        precondition(w.failure == nil && w.position == 128000 && w.written == 128000 && size(w) == 44 + 256000)
        precondition(abs(Double(w.lost) / 16000 - 5) < 0.2)
        precondition(w.gapSeconds == [[2, 7]])
        precondition(sample(w, 1.9) == 16383 && sample(w, 2.1) == 0 && sample(w, 6.8) == 0 && sample(w, 7.9) == 16383)
        w.close()
        precondition(headerSeconds(w) == 8)

        // 到结束都没腾出空间：能正常收尾，前面录的还在
        let stuck = writer("stuck.wav", clock)
        feed(stuck, clock, at: 0, seconds: 1, value: 0.5)
        limitFileSize(size(stuck))
        feed(stuck, clock, at: 1, seconds: 12, value: 0.5)
        precondition(stuck.failure != nil && stuck.position == 13 * 16000)
        stuck.close(endingAt: ticks(17))
        precondition(stuck.gapSeconds == [[1, 17]])
        precondition(size(stuck) == 44 + 32000 && headerSeconds(stuck) == 1)

        // 字幕记录、日志和随手记也一样，写不进去时原来的内容不动
        let path = home + "/live.jsonl"
        FileManager.default.createFile(atPath: path, contents: Data("{\"a\":1}\n".utf8))
        let file = FileHandle(forWritingAtPath: path)!
        limitFileSize(10)
        precondition((try? file.append(Data("{\"text\":\"交期\"}\n".utf8))) == nil)
        precondition(!MeetingNotes.add(to: home, at: 1, text: "一句比较长的笔记"))
        // 连文件头都写不进去时，一开始就要报出来
        precondition(AlignedWriter(path: home + "/none.wav", startHost: base) == nil)
        limitFileSize(nil)
        precondition((try? file.append(Data("{\"b\":2}\n".utf8))) != nil)
        precondition(FileManager.default.contents(atPath: path) == Data("{\"a\":1}\n{\"b\":2}\n".utf8))
        precondition(AlignedWriter(path: home + "/no such folder/x.wav", startHost: base) == nil)
        print("PASS a failed write never crashes, keeps what is saved and resumes in place")
    }

    static func resampling() {
        let stereo = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 2, interleaved: false)!
        let r = Resampler(from: stereo)!
        var out: [Float] = []
        for block in 0..<50 {
            let b = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 4800)!
            b.frameLength = 4800
            for i in 0..<4800 {
                let v = Float(sin(Double(block * 4800 + i) * 2 * .pi * 440 / 48000)) * 0.5
                b.floatChannelData![0][i] = v
                b.floatChannelData![1][i] = v
            }
            out += r.convert(b)
        }
        // 5 秒进，5 秒出；音量不变，440 Hz 还是 440 Hz
        precondition(abs(out.count - 80000) < 200)
        let middle = Array(out[16000..<64000])
        precondition(abs(middle.max()! - 0.5) < 0.02)
        let crossings = zip(middle, middle.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
        precondition(abs(crossings - 1320) <= 2)
        print("PASS resampling keeps length, level and pitch")
    }

    @MainActor static func microphone() async throws {
        var plan: [FakeInput] = []
        var made: [FakeInput] = []
        func capture(_ works: [Bool]) -> MicCapture {
            plan = works.map(FakeInput.init)
            made = []
            return MicCapture(waits: [0.02, 0.02]) {
                let next = plan.isEmpty ? FakeInput(false) : plan.removeFirst()
                made.append(next)
                return next
            }
        }
        func pause(_ ms: Int) async throws { try await Task.sleep(for: .milliseconds(ms)) }

        // 试音用的 start：接不上就报错，不会在后台一直试
        var mic = capture([false, true])
        precondition((try? mic.start()) == nil && mic.connectedAt == nil)
        try await pause(80)
        precondition(made.count == 1)
        // 开会时会接着试，插上麦克风就接上
        mic.keepTrying()
        try await pause(80)
        precondition(made.count == 2 && made[1].running && mic.connectedAt != nil)
        mic.stop()
        precondition(!made[1].running && mic.connectedAt == nil)

        // 换耳机：旧的停掉，头两次接不上，第三次接上，声音接着来
        mic = capture([true, false, false, true])
        var got: [Float] = []
        mic.onSamples = { samples, _ in got += samples }
        try mic.start()
        made[0].speak([1])
        made[0].unplug()
        precondition(!made[0].running && mic.connectedAt == nil)
        try await pause(150)
        precondition(made.count == 4 && made[3].running && mic.connectedAt != nil)
        made[3].speak([2])
        precondition(got == [1, 2])
        // 旧耳机迟到的通知不能把新的也断掉
        made[0].unplug()
        precondition(made.count == 4 && made[3].running)
        // 正在重试时会议结束了，不能又自己接上
        plan = [FakeInput(false), FakeInput(true)]
        made[3].unplug()
        mic.stop()
        try await pause(80)
        precondition(made.count == 5 && !made.contains { $0.running })
        print("PASS microphone reconnects after a device change and stops when told")
    }

    static func reminders() {
        let full = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        let broken = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EIO))])
        let nested = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))])
        precondition(RecordingWatch.isFull(full) && RecordingWatch.isFull(nested) && !RecordingWatch.isFull(broken))
        precondition(RecordingWatch.free(at: home)! > 0 && RecordingWatch.free(at: "/no/such/folder") == nil)

        // 一切正常时不出声
        var watch = RecordingWatch()
        var ok = RecordingWatch.Health(free: 50_000_000_000, micBehind: 0.2, micSince: 0, micHeard: 3)
        for t in stride(from: 0.0, to: 3600, by: 60) { precondition(watch.check(at: t, ok) == nil) }

        // 声音正在丢：一直提醒，好了再说一声
        var h = ok
        h.failure = full
        precondition(watch.check(at: 10, h)!.text.contains("磁盘满了") && watch.check(at: 12, h) != nil)
        h.failure = broken
        precondition(watch.check(at: 14, h)!.text.contains("写不进磁盘"))
        ok.lost = 7
        let back = watch.check(at: 16, ok)!
        precondition(back.good && back.text.contains("7 秒") && watch.check(at: 26, ok) == nil)

        // 麦克风：短暂断开不提醒，久了说一次，隔 5 分钟还没好再说，接上了报个信
        h = ok
        (h.micBehind, h.micSince) = (3, nil)
        precondition(watch.check(at: 100, h) == nil)
        h.micBehind = 6
        precondition(watch.check(at: 103, h)!.text.contains("你说的话没有录上") && watch.check(at: 124, h) == nil && watch.check(at: 404, h) != nil)
        precondition(watch.check(at: 410, ok)?.good == true && watch.check(at: 415, ok) == nil)
        // 线下会议全靠麦克风，要一直提醒
        h.room = true
        precondition(watch.check(at: 500, h)!.text.contains("会议没有录上") && watch.check(at: 502, h) != nil)

        // 接上了却一点声音都没有。换过麦克风的，要看换了以后有没有声音
        watch = RecordingWatch()
        h = RecordingWatch.Health(micSince: 0)
        precondition(watch.check(at: 19, h) == nil && watch.check(at: 20, h)!.text.contains("没听到你的麦克风") && watch.check(at: 41, h) == nil)
        h.micHeard = 45
        precondition(watch.check(at: 46, h) == nil)
        h.micSince = 100
        precondition(watch.check(at: 119, h) == nil && watch.check(at: 121, h) != nil)
        h.micHeard = 122
        precondition(watch.check(at: 145, h) == nil)
        watch = RecordingWatch()
        precondition(watch.check(at: 30, .init(room: true, micSince: 0)) == nil)   // 这种由字幕窗自己提醒

        // 磁盘快满了：说清楚还能录多久。麦克风没接上也不能漏掉这一条
        watch = RecordingWatch()
        h = RecordingWatch.Health(free: 460_800_000, micBehind: 9)
        precondition(watch.check(at: 9, h)!.text.contains("麦克风"))
        precondition(watch.check(at: 30, h)!.text.contains("只剩 460 MB，大约还能录 2 小时 0 分钟"))
        precondition(RecordingWatch.length(1799) == "29 分钟")
        print("PASS reminders appear when sound is being lost and do not nag otherwise")
    }

    @MainActor static func metadataRetry() throws {
        let c = Controller()
        c.retryItem = NSMenuItem()
        let dir = home + "/metadata"
        let gaps = ["mic": [[2.0, 5.0]]]
        // 模拟结束时无法原子写入，重试时另一场会议已开始，不能把两场信息混在一起。
        precondition(!c.saveEndMetadata(["recording_gaps": gaps], in: dir))
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        c.recordingDir = home
        precondition(c.retryEndMetadata(in: dir))
        precondition(c.readMeta(dir)["recording_gaps"] as? [String: [[Double]]] == gaps)
        precondition(c.readMeta(home)["recording_gaps"] == nil)
        precondition(c.writeMeta(["name": "changed"], in: dir))
        precondition(c.retryEndMetadata(in: dir) && c.readMeta(dir)["name"] as? String == "changed")
        print("PASS missing intervals survive a metadata write retry in the right meeting")
    }

    /// 整条线连起来：出了问题，字幕窗那行提示真的会变。
    @MainActor static func onScreen() async throws {
        signal(SIGXFSZ, SIG_IGN)
        let c = Controller(), clock = Clock()
        c.recordingDir = home + "/meeting"
        try FileManager.default.createDirectory(atPath: c.recordingDir, withIntermediateDirectories: true)
        let theirs = writer("meeting/system.wav", clock), mine = writer("meeting/mic.wav", clock)
        (c.systemWriter, c.micWriter) = (theirs, mine)
        c.language = "zh"             // 不用翻译，免得别的提示混进来
        c.recording = true
        c.spaceCheckedAt = .distantFuture
        func pass() { c.flashUntil = .distantPast; c.startedAt = Date().addingTimeInterval(-clock.now); c.watchRecording(); c.tick() }

        feed(theirs, clock, at: 0, seconds: 1, value: 0.5)
        feed(mine, clock, at: 0, seconds: 1, value: 0.5)
        pass()
        precondition(c.live.notice == nil)
        feed(theirs, clock, at: 1, seconds: 8, value: 0.5)   // 只有对方的声音还在来
        pass()
        precondition(c.live.notice!.text.contains("你说的话没有录上") && c.live.notice!.symbol == nil)
        c.tick()
        precondition(c.live.notice != nil)                    // 显示期间不会被别的刷掉
        feed(mine, clock, at: 9, seconds: 0.5, value: 0.5)
        pass()
        precondition(c.live.notice!.text == "麦克风接上了" && c.live.notice!.symbol != nil)

        limitFileSize(size(theirs))
        feed(theirs, clock, at: 9, seconds: 1, value: 0.5)
        pass()
        precondition(c.live.notice!.text.contains("声音没有存下来"))
        limitFileSize(nil)
        feed(theirs, clock, at: 10, seconds: 6, value: 0.5)
        feed(mine, clock, at: 15.5, seconds: 0.5, value: 0.5)
        pass()
        precondition(c.live.notice!.text.contains("录音又能存了"))
        clock.now += 1                                        // 提示每秒更新一次
        pass()
        precondition(c.live.notice == nil)

        // 看着接上了却一直没送来声音，会自动重新接
        var made: [FakeInput] = []
        let mic = MicCapture(waits: [0.02]) { made.append(FakeInput(true)); return made.last! }
        try mic.start()
        c.mic = mic
        let silent = AlignedWriter(path: home + "/meeting/mic2.wav", startHost: mach_absolute_time())!
        let later = silent.startHost + UInt64(12e9 * Double(timebase.denom) / Double(timebase.numer))
        silent.clock = { later }
        c.micWriter = silent
        pass()
        precondition(made.count == 2 && !made[0].running && made[1].running)
        mic.stop()

        // 查剩余空间不占主线程，查到以后记下来
        c.spaceCheckedAt = .distantPast
        pass()
        try await Task.sleep(for: .milliseconds(500))
        precondition(c.freeSpace! > 0)
        c.recording = false
        [theirs, mine, silent].forEach { $0.close() }
        print("PASS caption window shows recording problems and clears them")
    }

    /// 录音提醒在四种界面语言下都能正常触发，且不包含未翻译的汉字。
    static func multilingualReminders() {
        let prev = Paths.env("MEETING_UI_LANG")
        defer {
            if let prev { setenv("MEETING_UI_LANG", prev, 1) } else { unsetenv("MEETING_UI_LANG") }
        }
        let full = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        let hasCJK: (String) -> Bool = { $0.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) } }
        for (code, diskWord, micWord, spaceWord) in [
            ("en", "Disk is full", "Microphone", "MB"),
            ("es", "Disco lleno", "Micrófono", "MB"),
            ("pt-BR", "Disco cheio", "Microfone", "MB"),
            ("zh-Hans", "磁盘满了", "麦克风", "MB"),
        ] {
            setenv("MEETING_UI_LANG", code, 1)
            var watch = RecordingWatch()
            var h = RecordingWatch.Health(free: 50_000_000_000, micBehind: 0.2, micSince: 0, micHeard: 3)
            h.failure = full
            let diskNotice = watch.check(at: 10, h)!
            precondition(diskNotice.text.contains(diskWord), "\(code): \(diskNotice.text)")
            h.failure = nil
            h.lost = 1
            let resumed = watch.check(at: 12, h)!
            precondition(resumed.good && !resumed.text.isEmpty, "\(code): \(resumed.text)")
            h.micBehind = 6
            let micNotice = watch.check(at: 20, h)!
            precondition(micNotice.text.contains(micWord), "\(code): \(micNotice.text)")
            h.micBehind = 0.1
            let micBack = watch.check(at: 25, h)!
            precondition(micBack.good && micBack.text.contains(micWord), "\(code): \(micBack.text)")
            h.free = 460_800_000
            let spaceNotice = watch.check(at: 30, h)!
            precondition(spaceNotice.text.contains("460") && spaceNotice.text.contains(spaceWord), "\(code): \(spaceNotice.text)")
            if code != "zh-Hans" {
                for text in [diskNotice.text, resumed.text, micNotice.text, micBack.text, spaceNotice.text, RecordingWatch.length(60), RecordingWatch.length(7200)] {
                    precondition(!hasCJK(text), "未翻译的汉字 [\(code)]: \(text)")
                }
            }
        }
        print("PASS recording reminders work in en, es, pt-BR, zh-Hans")
    }
}
