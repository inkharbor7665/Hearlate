// Hearlate（会议翻译）：开会时录下「对方的声音」（电脑里播放的声音）和「我的声音」（麦克风），
// 对方说的话用云端识别、本机 Whisper 备用，再翻成设定的语言，显示在悬浮小窗口里。
// 录音结束后，后台运行 finalize.py 生成双语全文和中文纪要。

import AppKit
import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation

// MARK: - 路径和日志

#if MEETING_TEST
func log(_ message: String) { print(message) }
#else
let logQueue = DispatchQueue(label: "log")
func log(_ message: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
    logQueue.async {
        try? FileManager.default.createDirectory(atPath: Paths.logs, withIntermediateDirectories: true)
        let path = Paths.logs + "/app.log"
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        let file = FileHandle(forWritingAtPath: path)
        try? file?.append(Data(line.utf8))
        try? file?.close()
    }
}

#endif

extension FileHandle {
    /// 写到末尾。写不进去（多半是磁盘满了）时退回原来的长度，不留半截内容。
    /// 开着会时不要用 write(_:)、seek(toFileOffset:) 这些老方法：一出错应用就直接退出，接都接不住。
    func append(_ data: Data) throws {
        let end = try seekToEnd()
        do { try write(contentsOf: data) } catch {
            try? truncate(atOffset: end)
            throw error
        }
    }
}

/// 写进日志的错误码。不写服务返回的正文，里面可能有会议内容。
func errorCode(_ error: Error, _ response: URLResponse? = nil) -> String {
    let e = error as NSError
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    return "\(e.domain) \(e.code)" + (status >= 400 ? " HTTP \(status)" : "")
}

// MARK: - 时间

let timebase: mach_timebase_info_data_t = {
    var info = mach_timebase_info_data_t()
    mach_timebase_info(&info)
    return info
}()

func hostSeconds(_ ticks: UInt64) -> Double {
    Double(ticks) * Double(timebase.numer) / Double(timebase.denom) / 1e9
}

/// 从 start 到 now 过了几秒，now 更早时是负数。电脑睡着的时间不算。
func hostSeconds(from start: UInt64, to now: UInt64) -> Double {
    now >= start ? hostSeconds(now - start) : -hostSeconds(start - now)
}

// MARK: - 转成 16kHz 单声道

final class Resampler {
    let input: AVAudioFormat
    let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    let converter: AVAudioConverter

    init?(from input: AVAudioFormat) {
        self.input = input
        guard let c = AVAudioConverter(from: input, to: output) else { return nil }
        c.downmix = true
        converter = c
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let cap = AVAudioFrameCount(Double(buffer.frameLength) * 16000 / input.sampleRate + 64)
        guard let out = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: cap) else { return [] }
        var given = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let ch = out.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: ch[0], count: Int(out.frameLength)))
    }
}

// MARK: - 按时间对齐写 wav

/// 每一路声音都按「开始录音以来过了多少秒」落盘：中间没收到声音的地方补静音，
/// 这样我和对方两路的时间轴始终对得上。
/// 磁盘写不进去时，时间和字幕照常往下走，隔几秒再试。能写以后，没存下来的那段也补成静音。
// 设置回调后，所有可变状态仅在 Controller.writeQueue 上访问。
final class AlignedWriter: @unchecked Sendable {
    let path: String
    let handle: FileHandle
    let startHost: UInt64
    var clock: () -> UInt64 = mach_absolute_time
    private(set) var position: Int64 = 0    // 时间轴走到第几个采样
    private(set) var written: Int64 = 0     // 文件里有多少个采样，写不进去时会落后
    private(set) var lost: Int64 = 0        // 没存下来、已经补成静音的采样数
    private(set) var failure: Error?        // 现在写不进去的原因
    private(set) var level: Float = 0       // 最近一块的音量，给界面显示
    private(set) var heardAt: Double?       // 最近一次听到声音是第几秒
    // 按采样位置合并连续缺口。实际收到的静音和静音键不算缺失。
    private(set) var gaps: [Range<Int64>] = []
    private var retryAt: Int64 = 0
    private var checkpoint: Int64 = 0
    private(set) var closed = false
    var onSamples: (([Float]) -> Void)?
    var heardAnything: Bool { heardAt != nil }

    private static let headerBytes = 44
    private static let retryEvery: Int64 = 16000 * 5
    private static let block = 16000 * 60   // 补静音时一次最多一分钟，断得再久也不占内存

    init?(path: String, startHost: UInt64) {
        self.path = path
        self.startHost = startHost
        guard FileManager.default.createFile(atPath: path, contents: nil), let h = FileHandle(forWritingAtPath: path),
              (try? h.append(AlignedWriter.header(dataBytes: 0))) != nil else { return nil }
        handle = h
    }

    static func header(dataBytes: UInt32) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append("RIFF".data(using: .ascii)!); u32(36 + dataBytes)
        d.append("WAVE".data(using: .ascii)!)
        d.append("fmt ".data(using: .ascii)!); u32(16); u16(1); u16(1); u32(16000); u32(32000); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(dataBytes)
        return d
    }

    /// 开始录音后过了几秒。
    var now: Double { max(0, hostSeconds(from: startHost, to: clock())) }
    /// 已经有几秒没收到声音了。正常录着时不到半秒。
    var behind: Double { max(0, now - Double(position) / 16000) }

    func append(_ samples: [Float], hostTime: UInt64) {
        guard !closed, !samples.isEmpty else { return }
        let at = hostSeconds(from: startHost, to: hostTime)
        // 声音不会来自以后。时间戳不对时不补，免得凭空多出一大段静音
        if at <= now + 1 {
            var gap = Int64(at * 16000) - position
            if gap > 800 {   // 断了 50 毫秒以上就补静音
                markInterruption(until: position + gap)
                while gap > 0 {
                    let n = min(gap, Int64(Self.block))
                    put([Float](repeating: 0, count: Int(n)))
                    gap -= n
                }
            }
        }
        level = sqrt(samples.reduce(0) { $0 + min(1, $1 * $1) } / Float(samples.count))
        if level > 0.0005 { heardAt = Double(position) / 16000 }
        put(samples)
    }

    private func markMissing(until end: Int64) {
        if let last = gaps.last, position <= last.upperBound {
            gaps[gaps.count - 1] = last.lowerBound..<max(last.upperBound, end)
        } else {
            gaps.append(position..<end)
        }
    }

    // 启动设备需要时间，首包等 5 秒。之后只标出至少 1 秒的断流，避免时钟抖动造成误报。
    private func markInterruption(until end: Int64) {
        if end - position >= (position == 0 ? 80000 : 16000) { markMissing(until: end) }
    }

    var gapSeconds: [[Double]] {
        gaps.map { [Double($0.lowerBound) / 16000, Double($0.upperBound) / 16000] }
    }

    private func put(_ samples: [Float]) {
        if failure == nil || position >= retryAt { save(samples) }
        if failure != nil { markMissing(until: position + Int64(samples.count)) }
        position += Int64(samples.count)
        onSamples?(samples)
    }

    private func save(_ samples: [Float]) {
        let pcm = samples.map { Int16(max(-1, min(1, $0)) * 32767).littleEndian }
        do {
            if written < position {   // 之前没存下来的那段，把文件拉长，系统会填零，也就是静音
                try handle.truncate(atOffset: UInt64(Self.headerBytes) + UInt64(position) * 2)
                lost += position - written
                written = position
            }
            try handle.append(pcm.withUnsafeBufferPointer { Data(buffer: $0) })
            written += Int64(samples.count)
            if failure != nil { log("recording resumed \((path as NSString).lastPathComponent) lost=\(lost / 16000)s") }
            failure = nil
        } catch {
            if failure == nil { log("recording not saved \((path as NSString).lastPathComponent) \(errorCode(error))") }
            failure = error
            retryAt = position + Self.retryEvery
        }
        guard failure == nil, written - checkpoint >= 160000 else { return }
        checkpoint = written
        writeHeader()
    }

    /// 文件头里的长度只是给别的播放器看的，写不进去也不要紧，会后按文件实际大小读。
    private func writeHeader() {
        guard (try? handle.seek(toOffset: 0)) != nil else { return }
        try? handle.write(contentsOf: Self.header(dataBytes: UInt32(clamping: written * 2)))
    }

    func close(endingAt end: UInt64? = nil) {
        guard !closed else { return }
        if let end {
            markInterruption(until: Int64((hostSeconds(from: startHost, to: end) * 16000).rounded()))
        }
        closed = true
        writeHeader()
        try? handle.close()
        let unsaved = lost + position - written
        if unsaved > 0 { log("recording \((path as NSString).lastPathComponent) has \(unsaved / 16000)s not saved") }
    }
}

// MARK: - 录电脑里的声音（对方说话）

final class SystemAudioTap {
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "system-tap", qos: .userInteractive)
    private var resampler: Resampler?
    var onSamples: (([Float], UInt64) -> Void)?

    func start() throws {
        let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        desc.uuid = UUID()
        desc.muteBehavior = .unmuted
        desc.isPrivate = true
        desc.name = "Hearlate"
        var err = AudioHardwareCreateProcessTap(desc, &tapID)
        guard err == noErr else { throw fail(L("创建系统声音采集失败"), err) }

        var addr = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        err = AudioObjectGetPropertyData(tapID, &addr, 0, nil, &size, &asbd)
        guard err == noErr, let format = AVAudioFormat(streamDescription: &asbd) else {
            throw fail(L("读不到系统声音的格式"), err)
        }
        resampler = Resampler(from: format)
        log("tap format \(format)")

        // 只放采集点，不挂真实设备：这样蓝牙耳机不会被拉进来，也不会把它切到通话音质。
        let dict: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Hearlate 采集",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [] as [Any],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: desc.uuid.uuidString,
            ]],
        ]
        err = AudioHardwareCreateAggregateDevice(dict as CFDictionary, &aggregateID)
        guard err == noErr else { throw fail(L("创建采集设备失败"), err) }

        let need = format.isInterleaved ? 1 : Int(format.channelCount)
        let bytesPerFrame = format.streamDescription.pointee.mBytesPerFrame
        err = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { [weak self] _, input, inputTime, _, _ in
            guard let self, let resampler = self.resampler else { return }
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard list.count >= need, bytesPerFrame > 0 else { return }
            // 采集点的数据排在最后几块
            let first = list[list.count - need]
            let frames = first.mDataByteSize / bytesPerFrame
            guard frames > 0, let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
            pcm.frameLength = frames
            let dst = UnsafeMutableAudioBufferListPointer(pcm.mutableAudioBufferList)
            for i in 0..<need {
                let src = list[list.count - need + i]
                guard let s = src.mData, let d = dst[i].mData else { continue }
                memcpy(d, s, Int(min(src.mDataByteSize, dst[i].mDataByteSize)))
            }
            let host = inputTime.pointee.mHostTime
            self.onSamples?(resampler.convert(pcm), host != 0 ? host : mach_absolute_time())
        }
        guard err == noErr else { throw fail(L("挂接采集回调失败"), err) }
        err = AudioDeviceStart(aggregateID, procID)
        guard err == noErr else { throw fail(L("系统声音采集启动失败"), err) }
        log("system tap started")
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        queue.sync {}
    }

    private func fail(_ what: String, _ err: OSStatus) -> NSError {
        log("\(what) OSStatus=\(err)")
        return NSError(domain: "tap", code: Int(err), userInfo: [NSLocalizedDescriptionKey: L("{0}（错误码 {1}）", what, err)])
    }
}

// MARK: - 录麦克风（我说话）

/// 能送来声音的输入。平时是 AVAudioEngine，测试时换成假的。
protocol MicInput: AnyObject {
    /// changed 在主线程上调用，表示插拔了耳机或换了麦克风，这个输入已经停了。
    func start(_ onSamples: @escaping ([Float], UInt64) -> Void, changed: @escaping () -> Void) throws
    func stop()
}

final class EngineInput: MicInput {
    private let engine = AVAudioEngine()
    private var observer: NSObjectProtocol?

    func start(_ onSamples: @escaping ([Float], UInt64) -> Void, changed: @escaping () -> Void) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0, let resampler = Resampler(from: format) else {
            throw NSError(domain: "mic", code: 1, userInfo: [NSLocalizedDescriptionKey: L("找不到麦克风")])
        }
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, when in
            onSamples(resampler.convert(buffer), when.isHostTimeValid ? when.hostTime : mach_absolute_time())
        }
        engine.prepare()
        do { try engine.start() } catch {
            stop()
            throw error
        }
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { _ in changed() }
        log("mic started \(format)")
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}

/// 中途插拔耳机、换麦克风时，引擎会停，要重新接上。刚换完那一下常常接不上，隔一会儿再试，直到接上或者停止录音。
/// 除了 onSamples，都在主线程上用。
final class MicCapture {
    var onSamples: (([Float], UInt64) -> Void)?
    private(set) var connectedAt: UInt64?   // 什么时候接上的，没接上时为空
    private let make: () -> MicInput
    private let waits: [Double]
    private var input: MicInput?
    private var round = 0                   // 停止或重连后，之前排着的重试和迟到的通知都不算数

    init(waits: [Double] = [0.5, 1, 2, 5], make: @escaping () -> MicInput = { EngineInput() }) {
        self.waits = waits
        self.make = make
    }

    /// 接不上就报错，不会自己重试。要接着试就调 keepTrying。
    func start() throws {
        let input = make(), id = round
        try input.start({ [weak self] samples, host in self?.onSamples?(samples, host) }, changed: { [weak self] in
            guard let self, self.round == id else { return }
            log("mic configuration changed, restarting")
            self.restart()
        })
        self.input = input
        connectedAt = mach_absolute_time()
    }

    func restart() {
        stop()
        do { try start() } catch {
            log("mic restart failed, will keep trying: \(errorCode(error))")
            keepTrying()
        }
    }

    func keepTrying(_ tries: Int = 0) {
        let id = round
        DispatchQueue.main.asyncAfter(deadline: .now() + waits[min(tries, waits.count - 1)]) { [weak self] in
            guard let self, self.round == id, self.input == nil else { return }
            do {
                try self.start()
                log("mic connected after \(tries + 1) more tries")
            } catch { self.keepTrying(tries + 1) }
        }
    }

    func stop() {
        round += 1
        input?.stop()
        input = nil
        connectedAt = nil
    }
}

// MARK: - 一场会议的字幕状态

struct FinalLine: Equatable {
    let uid: Int
    var source: String
    var zh: String?
    let start: Double
    let end: Double
    var draft = ""          // 定稿前已经翻出来的草稿，正式译文到之前先顶着
    var check = ""          // 译文里要对照原文核对的地方
    var calibrated = false  // 已通过二次自动校准
    var fixes: [TermFix] = []
}

// MARK: - 主控

@MainActor
final class Controller: NSObject, NSApplicationDelegate {
    // 界面，见 UI/ControllerUI.swift
    let live = LiveState()
    let prefs = CaptionPrefs()
    let start = StartModel()
    let library = LibraryModel()
    let transcript = TranscriptModel()
    var panel: CaptionPanel?
    var transcriptPanel: TranscriptPanel?
    var mainWindow: AppWindow?
    var startWindow: AppWindow?
    lazy var settings = SettingsWindow(prefs: prefs)
    var flashUntil = Date.distantPast
    var statusItem: NSStatusItem!
    var startItem: NSMenuItem!
    var finalizeItem: NSMenuItem!
    var openResultItem: NSMenuItem!
    var retryItem: NSMenuItem!
    var historyItem: NSMenuItem?
    var markItem: NSMenuItem?
    var compactItem: NSMenuItem?
    var hideShareItem: NSMenuItem?
    var updateItem: NSMenuItem?
    let languageMenu = NSMenu()

    // 录音
    var recording = false
    var recordingDir = ""
    var startedAt = Date()
    var tap: SystemAudioTap?
    var mic: MicCapture?
    var systemWriter: AlignedWriter?
    var micWriter: AlignedWriter?
    let writeQueue = DispatchQueue(label: "audio-write", qos: .userInitiated)
    var worker: LiveRouting?
    var terms: [String] = []
    var selectedGlossary: String?
    var extraTerms = ""
    var sessionID = UUID()
    var nextCommit = 0
    var finalTasks: [Int:Task<Void, Never>] = [:]
    var pendingResults: [Int:String] = [:]
    var streaming: [Int:String] = [:]
    var draftToken = UUID()
    var pendingMeetings: [String] = []
    private var unsavedMetadata: [String: [String: Any]] = [:]
    var uiTimer: Timer?
    var liveLog: FileHandle?
    var language = "auto"
    var watch = CaptionWatch()          // 有人说话却一直没字
    var recordingWatch = RecordingWatch()   // 录音存不下来、麦克风断了
    var freeSpace: Int64?
    var spaceCheckedAt = Date.distantPast
    var nextRoom = false                // 准备页上选了线下会议，开始录音时用掉
    var room = false
    var languageFine = false            // 用户说过语言没选错，这场不再提醒

    // 字幕
    var translator: Translating?
    var calibrator: LiveCalibrating?
    var fuzzyGlossary = FuzzyGlossary([])
    var sessionFixes: [String: String] = [:]
    var sessionCorrections = Corrections([:])
    var calibratedUpTo = 0
    var calibrateTask: Task<Void, Never>?
    var calibrateTimer: Timer?
    var finals: [FinalLine] = []
    var finalQueue: [Int] = []          // finals 里待翻译的下标
    var partialUID = 0
    var partialText = ""
    var partialZh = ""
    var partialTask: Task<Void, Never>?
    var workerReady = false

    // 会后整理
    var finalizingDir: String?
    var finalizeTimer: Timer?

    // 提醒录音
    let detector = MeetingDetector()
    var meetingGone: String?            // 录音还在继续，但这个会议软件已经不用麦克风了
    var lastResultFolder: String?

    /// 已经在运行时，再点应用图标也要有反应。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showLibrary()
        return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        umask(0o077)
        signal(SIGPIPE, SIG_IGN)
        Config.initLanguagesIfFirstLaunch()
        AppLanguage.shared.askLanguage = Config.load().raw["choose_language"] as? Bool == true
        try? FileManager.default.createDirectory(atPath: Paths.recordings, withIntermediateDirectories: true)
        buildWindow()
        buildMainMenu()
        buildStatusItem()
        refreshRetryItem()
        watchForMeetings()
        Updates.shared.onChange = { [weak self] in self?.refreshUpdateItem() }
        Updates.shared.start()
        log("launched")
        // 测试用：open -a Hearlate --args --autostart 名称 --autostop 秒数
        let args = CommandLine.arguments
        // 菜单栏图标不显眼，打开应用就把主窗口送到眼前，里面能直接开会，也会列出还缺什么
        if !args.contains("--autostart") { showLibrary() }
        if let i = args.firstIndex(of: "--autostart") {
            let name = i + 1 < args.count ? args[i + 1] : L("测试")
            if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
                startMeeting(name: name)
            } else {
                AVCaptureDevice.requestAccess(for: .audio) { _ in
                    DispatchQueue.main.async { self.startMeeting(name: name) }
                }
            }
            if let j = args.firstIndex(of: "--autostop"), j + 1 < args.count, let secs = Double(args[j + 1]) {
                DispatchQueue.main.asyncAfter(deadline: .now() + secs) { self.stopMeeting() }
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard recording else { return .terminateNow }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L("正在录会议")
        alert.informativeText = L("退出前先结束这场会议，录音会保存并在后台整理。")
        alert.addButton(withTitle: L("结束会议并退出"))
        alert.addButton(withTitle: L("取消"))
        if alert.runModal() == .alertFirstButtonReturn {
            stopMeeting()
            return .terminateNow
        }
        return .terminateCancel
    }

    // MARK: 开始 / 结束

    @objc func toggleMeeting() {
        if recording { stopMeeting() } else { showStart() }
    }

    func startMeeting(name: String) {
        let config = Config.load()
        guard config.valid else {
            say(L("没有开始录音"), L("config.json 里有无效的内容，改好之后再开始。"), .problem)
            return
        }
        guard FileManager.default.isExecutableFile(atPath: Paths.python) else {
            say(L("没有开始录音"), L("应用里缺少 Python 组件，请重新下载安装，或检查 config.json 里的 python。"), .problem)
            return
        }
        guard SettingsWindow.canRecognize(config) else {
            showStart()
            return
        }
        language = config.language
        terms = Glossary(config).resolve(name, choice: selectedGlossary, extra: extraTerms)
        selectedGlossary = nil
        extraTerms = ""
        translator = LiveSources.translator(config, language: language, terms: terms)
        calibrator = LiveSources.calibrator(config, terms: terms)
        fuzzyGlossary = FuzzyGlossary(terms)

        let stamp = DateFormatter()
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        startedAt = Date()
        recordingDir = Paths.recordings + "/" + stamp.string(from: startedAt) + "-" + String(UUID().uuidString.prefix(6))
        try? FileManager.default.createDirectory(atPath: recordingDir, withIntermediateDirectories: true)
        room = nextRoom
        nextRoom = false
        guard writeMeta(["local_audio": Services.speech(config, stage: .final)?.onDevice == true, "name": name, "started": ISO8601DateFormatter().string(from: startedAt), "language": language, "vocabulary": terms.joined(separator: ", ")]
            .merging(room ? ["source": "room"] : [:]) { $1 }) else {
            cleanupAfterFailedStart()
            say(L("没有开始录音"), L("录音文件建不了，请检查磁盘空间和文件夹权限：{0}", Paths.recordings), .problem)
            return
        }
        FileManager.default.createFile(atPath: recordingDir + "/live.jsonl", contents: nil)
        liveLog = FileHandle(forWritingAtPath: recordingDir + "/live.jsonl")

        let startHost = mach_absolute_time()
        guard let sw = AlignedWriter(path: recordingDir + "/system.wav", startHost: startHost),
              let mw = AlignedWriter(path: recordingDir + "/mic.wav", startHost: startHost) else {
            cleanupAfterFailedStart()
            say(L("没有开始录音"), L("录音文件建不了，请检查磁盘空间和文件夹权限：{0}", Paths.recordings), .problem)
            return
        }
        systemWriter = sw
        micWriter = mw

        resetCaptions()
        startWorker(config)
        watch = CaptionWatch()
        languageFine = false
        (room ? mw : sw).onSamples = {   // 线下会议听麦克风
            [weak self, weak router = worker] samples in
            DispatchQueue.main.async {
                guard let router else { return }
                router.send(samples)
                self?.watch.hear(samples)
            }
        }

        let tap = SystemAudioTap()
        tap.onSamples = { [weak self] samples, host in
            guard let self else { return }
            self.writeQueue.async { sw.append(samples, hostTime: host) }
        }
        let mic = MicCapture()
        mic.onSamples = { [weak self] samples, host in
            guard let self else { return }
            self.writeQueue.async { mw.append(samples, hostTime: host) }
        }
        do {
            try tap.start()
        } catch where room {
            log("system tap failed \(errorCode(error))")   // 线下会议主要靠麦克风，电脑里的声音录不到也继续
        } catch {
            cleanupAfterFailedStart()
            say(L("录不了电脑里的声音"), L("{0}。请在系统设置的「录屏与系统录音」里打开 Hearlate，再重新开始。", error.localizedDescription), .problem,
                [.init(L("打开系统设置")) { [start] in start.openPrivacy("Privacy_AudioCapture") }])
            return
        }
        do {
            try mic.start()
        } catch where room {
            tap.stop()
            cleanupAfterFailedStart()
            say(L("麦克风打不开"), L("{0}。线下会议要用麦克风，检查好之后再重新开始。", error.localizedDescription), .problem)
            return
        } catch {
            log("mic failed, will keep trying: \(errorCode(error))")   // 没麦克风也继续：对方的声音才是关键
            mic.keepTrying()
        }
        self.tap = tap
        self.mic = mic
        recording = true
        recordingWatch = RecordingWatch()
        freeSpace = nil
        spaceCheckedAt = .distantPast
        meetingStarted(config)
        uiTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.watchRecording()
                self?.tick()
            }
        }
        log("meeting started lang=\(language)")
    }

    /// 录音存不下来、麦克风断了，都用字幕窗里现成的那行提示说出来。
    func watchRecording() {
        guard recording, let systemWriter, let micWriter else { return }
        if Date().timeIntervalSince(spaceCheckedAt) >= 30 {   // 查剩余空间可能要等磁盘，不占主线程
            spaceCheckedAt = Date()
            let dir = recordingDir
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let free = RecordingWatch.free(at: dir)
                DispatchQueue.main.async { self?.freeSpace = free }
            }
        }
        var health = RecordingWatch.Health(room: room, free: freeSpace)
        let now = writeQueue.sync {
            health.failure = systemWriter.failure ?? micWriter.failure
            health.lost = Int(max(systemWriter.lost, micWriter.lost) / 16000)
            health.micBehind = micWriter.behind
            health.micHeard = micWriter.heardAt
            return micWriter.now
        }
        health.micSince = mic?.connectedAt.map { max(0, hostSeconds(from: micWriter.startHost, to: $0)) }
        // 看着接上了却一直没送来声音，重新接一次
        if let since = health.micSince, health.micBehind >= 10, now - since >= 10 {
            log("mic sends nothing, restarting")
            mic?.restart()
        }
        guard Date() > flashUntil, let notice = recordingWatch.check(at: now, health) else { return }
        flash(notice.text, symbol: notice.good ? "checkmark.circle.fill" : nil)
        flashUntil = Date().addingTimeInterval(notice.seconds)
    }

    func cleanupAfterFailedStart() {
        tap?.stop()
        worker?.finish()
        writeQueue.sync {
            systemWriter?.close()
            micWriter?.close()
        }
        systemWriter = nil
        micWriter = nil
        try? liveLog?.close()
        liveLog = nil
        try? FileManager.default.removeItem(atPath: recordingDir)   // 刚建的空目录，里面没有声音
    }

    func startWorker(_ config: Config) {
        let router = LiveSources.router(config, language: language, terms: terms)
        let id = sessionID
        router.onEvent = { [weak self] event in
            guard let self, self.sessionID == id else { return }
            self.handle(event)
        }
        worker = router
        router.start()
    }

    func stopMeeting() {
        guard recording else { return }
        let endedAt = mach_absolute_time()
        recording = false
        uiTimer?.invalidate()
        uiTimer = nil
        tap?.stop()
        mic?.stop()
        tap = nil
        mic = nil
        let (heard, gaps) = writeQueue.sync {
            systemWriter?.close(endingAt: endedAt)
            micWriter?.close(endingAt: endedAt)
            var gaps = [String: [[Double]]]()
            if let sw = systemWriter, !sw.gaps.isEmpty, !room || sw.heardAnything {
                gaps["system"] = sw.gapSeconds
            }
            if let mw = micWriter, !mw.gaps.isEmpty { gaps["mic"] = mw.gapSeconds }
            return (systemWriter?.heardAnything ?? false, gaps)
        }
        systemWriter = nil
        micWriter = nil
        let offline = worker?.cloudUnavailable ?? false
        worker?.finish()
        worker = nil
        cancelTranslations()
        flushUnfinished()
        try? liveLog?.close()
        liveLog = nil
        partialTask?.cancel()
        translator = nil   // 本机翻译模型这时退出，把内存留给会后整理
        calibrator = nil

        var meta = readMeta(recordingDir)
        meta["ended"] = ISO8601DateFormatter().string(from: Date())
        meta["duration_sec"] = Int(Date().timeIntervalSince(startedAt))
        meta["system_audio_heard"] = heard
        meta["cloud_unavailable"] = offline
        if !gaps.isEmpty { meta["recording_gaps"] = gaps }
        meetingEnded()
        guard saveEndMetadata(meta, in: recordingDir) else { return }
        log("meeting stopped duration=\(Int(Date().timeIntervalSince(startedAt)))s heard=\(heard)")
        runFinalize(recordingDir)
    }

    // 结束时磁盘仍然写不进去，先把缺失时段留在内存里，下次整理这场时再写。
    func saveEndMetadata(_ meta: [String: Any], in dir: String) -> Bool {
        guard writeMeta(meta, in: dir) else {
            unsavedMetadata[dir] = meta
            if finalizingDir == nil { pendingMeetings.removeAll() }
            refreshRetryItem()
            say(L("录音信息未保存"), L("请腾出磁盘空间，在退出前点「重新整理」，以保留录音缺失时段。"), .problem)
            return false
        }
        unsavedMetadata[dir] = nil
        return true
    }

    func retryEndMetadata(in dir: String) -> Bool {
        guard let meta = unsavedMetadata[dir] else { return true }
        return saveEndMetadata(meta, in: dir)
    }

    @discardableResult func writeMeta(_ meta: [String: Any], in dir: String? = nil) -> Bool {
        do {
            let data = try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted])
            try data.write(to: URL(fileURLWithPath: (dir ?? recordingDir) + "/meta.json"), options: .atomic)
            return true
        } catch {
            log("meeting metadata not saved " + errorCode(error))
            return false
        }
    }

    func readMeta(_ dir: String) -> [String: Any] {
        guard let data = FileManager.default.contents(atPath: dir + "/meta.json"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return json
    }

    // MARK: 字幕

    func clearPartial() {
        draftToken = UUID()
        partialTask?.cancel()
        partialTask = nil
        partialText = ""
        partialZh = ""
        partialUID = 0
    }

    func cancelTranslations() {
        sessionID = UUID()
        clearPartial()
        calibrateTimer?.invalidate()
        calibrateTimer = nil
        calibrateTask?.cancel()
        calibrateTask = nil
        for task in finalTasks.values { task.cancel() }
        finalTasks.removeAll()
        finalQueue.removeAll()
        streaming.removeAll()
    }

    func resetCaptions() {
        cancelTranslations()
        live.lines = []
        live.rows = []
        live.source = ""
        live.termFixes = []
        finals = []
        pendingResults = [:]
        nextCommit = 0
        calibratedUpTo = 0
        sessionFixes = [:]
        sessionCorrections = Corrections([:])
        workerReady = false
    }

    func handle(_ event: [String: Any]) {
        guard recording else { return }
        watch.see(event)
        let uid = event["uid"] as? Int ?? 0
        switch event["t"] as? String {
        case "switch":
            clearPartial()
            workerReady = false
            render()
        case "ready":
            workerReady = true
            live.ready = true
        case "language":
            if let code = event["language"] as? String { heardLanguage(code) }
        case "partial":
            if partialUID != uid { clearPartial() }
            partialUID = uid
            let raw = event["text"] as? String ?? ""
            partialText = prefs.aiTermCorrection ? sessionCorrections.apply(raw) : raw
            render()
            requestPartial()
        case "final":
            let rawText = event["text"] as? String ?? ""
            let draft = partialUID == uid ? partialZh : ""
            if partialUID == uid { clearPartial() }
            guard !rawText.isEmpty else { return }
            var text = rawText
            var instantFixes: [TermFix] = []
            if prefs.aiTermCorrection {
                text = sessionCorrections.apply(text)
                let fuzzy = fuzzyGlossary.apply(text)
                text = fuzzy.text
                instantFixes = fuzzy.fixes
                if !instantFixes.isEmpty { recordTermFixes(instantFixes) }
            }
            finals.append(FinalLine(uid: uid, source: text, zh: nil, start: event["start"] as? Double ?? 0,
                                    end: event["end"] as? Double ?? 0, draft: draft, fixes: instantFixes))
            finalQueue.append(finals.count-1)
            render()
            drainFinals()
        case "drop":
            if partialUID == uid { clearPartial(); render() }
        default: break
        }
    }

    func context(before index: Int) -> [String] {
        Array(finals.prefix(index).suffix(2).map { $0.source })
    }

    func requestPartial() {
        guard let translator, translator.translatesDrafts, partialTask == nil, partialText.count >= 4 else { return }
        let source = partialText
        let token = UUID()
        draftToken = token
        let ctx = context(before: finals.count)
        partialTask = Task { [weak self] in
            do {
                let whole = try await translator.translate(source, context: ctx) { text in
                    Task { @MainActor in
                        guard let self, self.draftToken == token, self.recording else { return }
                        // 每次都从头流式返回。比已显示的短时先不换，免得字幕缩回去再长出来
                        guard text.count >= self.partialZh.count else { return }
                        self.partialZh = text
                        self.render()
                    }
                }
                if let self, self.draftToken == token, self.recording { self.partialZh = whole; self.render() }
            } catch {
                if !Task.isCancelled { log("partial translate error \(error.localizedDescription)") }
            }
            guard let self, self.draftToken == token, self.recording else { return }
            self.partialTask = nil
            if self.partialText != source { self.requestPartial() }
        }
    }

    // 两路并发。一个槽按顺序补齐，另一个优先处理最新一句。提交和历史始终按原顺序。
    func drainFinals() {
        while finalTasks.count < 2, !finalQueue.isEmpty {
            let i = finalTasks.isEmpty || finalQueue.first == nextCommit ? finalQueue.removeFirst() : finalQueue.removeLast()
            guard let translator else {
                pendingResults[i] = ""
                commitReady()
                continue
            }
            let line = finals[i], ctx = context(before:i), id = sessionID
            let started = Date()
            finalTasks[i] = Task { [weak self] in
                var result = ""
                do {
                    result = try await translator.translate(line.source, context:ctx) { text in
                        Task { @MainActor in
                            guard let self, self.sessionID == id, self.finalTasks[i] != nil else { return }
                            self.streaming[i] = text
                            if self.nextCommit == i { self.render() }
                        }
                    }
                    log(String(format:"final translate %.2fs", Date().timeIntervalSince(started)))
                    let doubt = await translator.check(line.source, result)
                    if let self, self.sessionID == id, i < self.finals.count { self.finals[i].check = doubt }
                } catch {
                    if !Task.isCancelled { log("final translate error \(error.localizedDescription)") }
                }
                guard let self, self.sessionID == id, self.recording else { return }
                self.finalTasks[i] = nil
                self.streaming[i] = nil
                self.pendingResults[i] = result
                self.commitReady()
                self.drainFinals()
            }
        }
    }

    func flushUnfinished() {
        for i in nextCommit..<finals.count where pendingResults[i] == nil { pendingResults[i] = "" }
        commitReady()
    }

    func commitReady() {
        var added = false
        while nextCommit < finals.count, let zh = pendingResults.removeValue(forKey:nextCommit) {
            finals[nextCommit].zh = zh
            writeLive(finals[nextCommit], zh: zh)
            nextCommit += 1
            added = true
        }
        live.lines = finals
        render()
        if added {
            scheduleCalibration()
            transcript.minutes.noteLines(count: nextCommit)
        }
    }

    func writeLive(_ line: FinalLine, zh: String, calibrated: Bool = false) {
        var obj: [String: Any] = ["uid": line.uid, "start": line.start, "end": line.end, "text": line.source, "zh": zh]
        if calibrated { obj["calibrated"] = true }
        if var data = try? JSONSerialization.data(withJSONObject: obj) {
            data.append(0x0A)
            try? liveLog?.append(data)   // 只给会中帮手和实时纪要用，存不下就算了，会后会重新识别
        }
    }

    // MARK: 字幕二次校准与 AI 专有名词自动纠错

    func scheduleCalibration() {
        guard recording, calibrator != nil, prefs.captionCalibration || prefs.aiTermCorrection else { return }
        guard calibrateTask == nil else { return }
        let pending = nextCommit - calibratedUpTo
        guard pending > 0 else { return }
        calibrateTimer?.invalidate()
        calibrateTimer = nil
        if pending >= 2 {
            runCalibration()
        } else {
            calibrateTimer = Timer.scheduledTimer(withTimeInterval: 3.5, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.runCalibration() }
            }
        }
    }

    func runCalibration() {
        calibrateTimer?.invalidate()
        calibrateTimer = nil
        guard recording, calibrateTask == nil, let calibrator,
              prefs.captionCalibration || prefs.aiTermCorrection else { return }
        let start = calibratedUpTo
        let end = min(nextCommit, start + 4)
        guard end > start else { return }

        let translated = live.translated || translator != nil
        let inputs = (start..<end).map { i in
            CalibrationInput(index: i, source: finals[i].source, zh: finals[i].zh ?? "")
        }
        let prior = Array(finals.prefix(start).suffix(2).map { $0.source })
        let id = sessionID
        let correctTerms = prefs.aiTermCorrection
        let refineCaptions = prefs.captionCalibration
        let activeTranslator = translator

        calibrateTask = Task { [weak self] in
            var results: [CalibrationItem] = []
            do {
                results = try await calibrator.calibrate(inputs, context: prior, translated: translated,
                                                         correctTerms: correctTerms, refineCaptions: refineCaptions)
            } catch {
                if !Task.isCancelled { log("caption calibration error \(error.localizedDescription)") }
            }
            guard let self, self.sessionID == id, self.recording else { return }
            self.calibratedUpTo = max(self.calibratedUpTo, end)
            var changed = false
            for item in results where item.index >= start && item.index < end && item.index < self.finals.count {
                let i = item.index
                var line = self.finals[i]
                let oldSource = line.source
                let oldZh = line.zh ?? ""
                if !item.source.isEmpty { line.source = item.source }
                if translated, let newZh = item.zh, !newZh.isEmpty { line.zh = newZh }
                line.calibrated = true
                if !item.fixes.isEmpty {
                    let existing = Set(line.fixes.map(\.id))
                    line.fixes.append(contentsOf: item.fixes.filter { !existing.contains($0.id) })
                    self.recordTermFixes(item.fixes)
                }
                let updated = line.source != oldSource || (line.zh ?? "") != oldZh
                if updated, translated, let activeTranslator {
                    line.check = await activeTranslator.check(line.source, line.zh ?? "")
                }
                guard self.sessionID == id, self.recording, i < self.finals.count else { return }
                self.finals[i] = line
                if updated {
                    self.writeLive(line, zh: line.zh ?? "", calibrated: true)
                    changed = true
                } else {
                    changed = true
                }
            }
            if changed {
                self.live.lines = self.finals
                self.render()
            }
            self.calibrateTask = nil
            self.scheduleCalibration()
        }
    }

    func recordTermFixes(_ fixes: [TermFix]) {
        var added = false
        for fix in fixes {
            let key = fix.wrong.trimmingCharacters(in: .whitespacesAndNewlines)
            let val = fix.right.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !val.isEmpty, key != val else { continue }
            if sessionFixes[key] == nil {
                sessionFixes[key] = val
                added = true
            }
            if !live.termFixes.contains(where: { $0.id == fix.id }) {
                live.termFixes.append(TermFix(wrong: key, right: val))
            }
        }
        guard added else { return }
        sessionCorrections = Corrections(sessionFixes)
        if !recordingDir.isEmpty,
           let data = try? JSONSerialization.data(withJSONObject: sessionFixes, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: recordingDir + "/live_fixes.json"), options: .atomic)
        }
    }

    func rememberTermFix(_ fix: TermFix) {
        var table = Config.load().raw["replacements"] as? [String: String] ?? [:]
        table[fix.wrong] = fix.right
        if Config.set("replacements", table) {
            settings.model.reload()
        }
    }

    // MARK: 会后整理

    func runFinalize(_ dir: String) {
        if finalizingDir != nil {
            if dir != finalizingDir && !pendingMeetings.contains(dir) { pendingMeetings.append(dir) }
            refreshRetryItem()
            say(L("录音已保存"), L("上一场整理完，会自动接着整理这一场。"))
            return
        }
        guard retryEndMetadata(in: dir) else { return }
        guard Config.load().valid else {
            say(L("录音已保存，还没整理"), L("config.json 里有无效的内容，改好之后在菜单里点「重新整理」。"), .problem)
            return
        }
        let localOnly = readMeta(dir)["local_audio"] as? Bool == true
        var confirmed: String?
        if localOnly, let service = Services.speech(Config.load(), stage: .final), !service.onDevice {
            let alert = NSAlert()
            alert.messageText = L("会后识别已从本机改为 {0}", service.name)
            alert.informativeText = L("继续会把这场会议两路录音中的语音片段交给该服务。取消会保留录音，可切回本机再整理。")
            alert.addButton(withTitle: L("保留录音，稍后整理"))
            alert.addButton(withTitle: L("同意发送并整理"))
            guard alert.runModal() == .alertSecondButtonReturn else {
                pendingMeetings.removeAll()  // 文件仍在录制目录，全部恢复为可手动重试
                refreshRetryItem()
                return
            }
            confirmed = service.id
        }
        finalizingDir = dir
        let p = Process()
        p.executableURL = URL(fileURLWithPath: Paths.python)
        p.arguments = ["-IBu", Paths.scripts + "/finalize.py", dir]
        var env = ProcessInfo.processInfo.environment
        env["HF_HUB_OFFLINE"] = "1"
        env["MEETING_AUDIO_APPROVED"] = confirmed
        env["MEETING_UI_LANG"] = UILanguage.current.rawValue
        p.environment = env
        // 输出写文件、不用管道：这样就算关掉本程序，整理也能在后台跑完
        try? FileManager.default.createDirectory(atPath: Paths.logs, withIntermediateDirectories: true)
        let out = Paths.logs + "/finalize-stdout.log"
        FileManager.default.createFile(atPath: out, contents: nil)
        p.standardOutput = FileHandle(forWritingAtPath: out)
        p.standardError = FileHandle(forWritingAtPath: out)
        do {
            try p.run()
        } catch {
            finalizingDir = nil
            say(L("录音已保存，还没整理"), L("整理程序没能启动：{0}", error.localizedDescription), .problem)
            return
        }
        finalizing(L("准备中"))
        finalizeTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollFinalize(process: p) }
        }
    }

    func pollFinalize(process: Process) {
        guard let dir = finalizingDir else { return }
        var status: [String: Any] = [:]
        if let data = FileManager.default.contents(atPath: Paths.status(for: dir)),
           let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { status = j }
        let state = status["state"] as? String ?? "running"
        let msg = status["message"] as? String ?? L("正在整理…")
        if process.isRunning {   // 状态文件可能还是上一次失败留下的，以进程是否结束为准
            if live.finalizing != msg { finalizing(msg) }
            return
        }
        finalizeTimer?.invalidate()
        finalizeTimer = nil
        finalizingDir = nil
        live.finalizing = nil
        updateStatusIcon()
        if process.terminationStatus == 2 {
            finalizeItem.title = L("这场会议已在后台整理")
        } else if state == "done", let folder = status["folder"] as? String {
            lastResultFolder = folder
            openResultItem.isHidden = false
            finalizeItem.title = L("上一场会议已整理好")
            finalized(folder)
            log("finalize done")
        } else {
            finalizeItem.title = L("上一场会议整理失败（录音还在）")
            let detail = status["message"] as? String ?? L("整理程序意外退出")
            finalizeFailed(detail, folder: status["folder"] as? String)
            log("finalize failed exit=\(process.terminationStatus)")
        }
        refreshRetryItem()
        if !pendingMeetings.isEmpty { runFinalize(pendingMeetings.removeFirst()) }
    }

    /// 录完但没整理成功的会议（比如断网、整理时关机）
    func unfinishedDirs() -> [String] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: Paths.recordings) else { return [] }
        return names.sorted().map { Paths.recordings + "/" + $0 }.filter { dir in
            guard dir != recordingDir || !recording, dir != finalizingDir, !pendingMeetings.contains(dir) else { return false }
            guard fm.fileExists(atPath: dir + "/system.wav") || fm.fileExists(atPath: dir + "/mic.wav") else { return false }
            if let data = fm.contents(atPath: Paths.status(for: dir)),
               let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               j["state"] as? String == "done" { return false }
            return true
        }
    }

    func refreshRetryItem() {
        let n = unfinishedDirs().count
        retryItem.isHidden = n == 0
        retryItem.title = n == 1 ? L("重新整理没整理完的会议（1 场）") : L("重新整理没整理完的会议（{0} 场）", n)
        start.unfinished = n
    }

    @objc func retryUnfinished() {
        let dirs = unfinishedDirs()
        guard finalizingDir == nil, let dir = dirs.first else { return }
        pendingMeetings.append(contentsOf: dirs.dropFirst())
        runFinalize(dir)
    }
}

#if !MEETING_TEST
@main
struct Main {
    static func main() {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            let controller = Controller()
            app.delegate = controller
            withExtendedLifetime(controller) { app.run() }
        }
    }
}
#endif
