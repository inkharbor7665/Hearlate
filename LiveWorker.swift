// Python 实时识别进程：本机 Whisper，或者按句上传给没有流式接口的云端服务。

import Foundation

final class LiveWorker: CaptionSource {
    var vocabulary = ""
    /// 按句上传给 live_asr 指定的服务。false 时用本机 Whisper。
    var cloud = false
    private var process: Process?
    private var stdin: FileHandle?
    private let writeQueue = DispatchQueue(label: "worker-write")
    private var buffer = Data()
    private var refused: Int32 = 0
    var onEvent: (([String: Any]) -> Void)?
    var onExit: ((Int32) -> Void)?

    func start(language: String) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: Paths.python)
        p.arguments = ["-IBu", Paths.scripts + "/live_worker.py", language] + (cloud ? ["--cloud"] : [])
        var env = ProcessInfo.processInfo.environment
        env["HF_HUB_OFFLINE"] = "1"
        env["MEETING_VOCAB"] = vocabulary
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
