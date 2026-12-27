// 另开进程的实时识别：本机 Whisper，按句上传给没有流式接口的云端服务，或者 Mac 自带识别。
// 三种用同样的输入和事件格式，见 live_worker.py 开头。

import Foundation

final class LiveWorker: CaptionSource {
    var vocabulary = ""
    /// 按句上传给 live_asr 指定的服务。false 时用本机 Whisper。
    var cloud = false
    /// 改用 Mac 自带识别的小程序，不经过 Python。
    var system = false
    private var process: Process?
    private var stdin: FileHandle?
    private let writeQueue = DispatchQueue(label: "worker-write")
    private var buffer = Data()
    private var refused: Int32 = 0
    var onEvent: (([String: Any]) -> Void)?
    var onExit: ((Int32) -> Void)?

    func start(language: String) throws {
        let p = Process()
        if system {
            guard let tool = SystemSpeech.tool else { throw CocoaError(.executableNotLoadable) }
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = ["live", language]
        } else {
            p.executableURL = URL(fileURLWithPath: Paths.python)
            p.arguments = ["-IBu", Paths.scripts + "/live_worker.py", language] + (cloud ? ["--cloud"] : [])
        }
        var env = ProcessInfo.processInfo.environment
        env["HF_HUB_OFFLINE"] = "1"
        env["MEETING_VOCAB"] = vocabulary
        env["MEETING_UI_LANG"] = UILanguage.current.rawValue
        if !cloud {   // 本机识别用不到密钥
            for provider in Services.chatProviders + Services.speechProviders { env.removeValue(forKey: provider.text("env")) }
        }
        p.environment = env
        let inPipe = Pipe(), outPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        try? FileManager.default.createDirectory(atPath: Paths.logs, withIntermediateDirectories: true)
        let errPath = Paths.logs + (cloud ? "/cloud-worker-stderr.log" : "/worker-stderr.log")
        FileManager.default.createFile(atPath: errPath, contents: nil)
        p.standardError = FileHandle(forWritingAtPath: errPath)
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty else { h.readabilityHandler = nil; return }
            self?.consume(data)
        }
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self else { return }
                self.onExit?(self.refused > 0 ? self.refused : proc.terminationStatus)
            }
        }
        try p.run()
        process = p
        stdin = inPipe.fileHandleForWriting
        log("worker started pid=\(p.processIdentifier) cloud=\(cloud)")
    }

    private func consume(_ data: Data) {
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<nl]
            buffer.removeSubrange(buffer.startIndex...nl)
            guard let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            DispatchQueue.main.async {
                if event["t"] as? String == "refused" {
                    self.refused = (event["status"] as? NSNumber)?.int32Value ?? 0
                } else {
                    self.onEvent?(event)
                }
            }
        }
    }

    func send(_ samples: [Float]) {
        guard let stdin else { return }
        let data = samples.withUnsafeBufferPointer { Data(buffer: $0) }
        writeQueue.async { try? stdin.write(contentsOf: data) }
    }

    /// 关掉输入，让它把最后一句认完再自己退出。
    func finish() {
        let h = stdin
        stdin = nil
        writeQueue.async { try? h?.close() }
        let p = process
        DispatchQueue.global().asyncAfter(deadline: .now() + 15) { if p?.isRunning == true { p?.terminate() } }
    }

    var isRunning: Bool { process?.isRunning ?? false }
}

/// Mac 自带识别（macOS 26 起）。小程序的源码在 system-speech/，规则和 system.py 一致。
enum SystemSpeech {
    /// 找不到小程序，或者系统太旧时为空。
    static var tool: String? {
        let path = Paths.env("MEETING_SPEECH_TOOL") ?? Bundle.main.bundlePath + "/Contents/MacOS/HearlateSpeech"
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26,
              FileManager.default.isExecutableFile(atPath: path) else { return nil }
        return path
    }

    /// 支持的语言和状态：installed 已装，supported 要先下载。一般几十毫秒，最多等 2 秒。
    static func languages() -> [String: String] {
        guard let tool else { return [:] }
        let p = Process(), out = Pipe(), done = DispatchSemaphore(value: 0)
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = ["list"]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { _ in done.signal() }
        guard (try? p.run()) != nil else { return [:] }
        guard done.wait(timeout: .now() + 2) == .success else { p.terminate(); return [:] }
        let data = out.fileHandleForReading.readDataToEndOfFile()   // 只有几百字节，不会堵住管道
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return object?["languages"] as? [String: String] ?? [:]
    }

    /// 现在能不能用。没指定会议语言时，装了任何一种就能用，它会自己猜。
    static func ready(_ language: String) -> Bool {
        let known = languages()
        return language == "auto" ? known.values.contains("installed") : known[language] == "installed"
    }
}
