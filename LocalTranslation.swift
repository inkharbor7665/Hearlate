// 本机的 Hy-MT3 翻译。模型在另一个进程里跑，见 local_translator.py 和 machine.py。

import Foundation

/// 开会时载入模型，没有人再用就关掉，把内存还回去。应用意外退出时管道会断，模型也跟着退出。
final class LocalTranslation: @unchecked Sendable {
    let key = UUID().uuidString
    private let process = Process()
    private let input = Pipe()
    private let opened: Task<URL, Error>
    private static weak var current: LocalTranslation?

    /// 本机地址不走系统代理。
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.connectionProxyDictionary = [:]
        c.timeoutIntervalForResource = 60
        return URLSession(configuration: c)
    }()

    static var installed: Bool {
        guard let preset = Services.translators["hymt"] else { return false }
        return ["server", "weights"].allSatisfy { FileManager.default.fileExists(atPath: Paths.appSupport + "/local-translation/" + preset.text($0)) }
    }

    /// 会议中途换语言时接着用同一个，不重新载入。
    @MainActor static func shared() -> LocalTranslation? {
        if let current, current.process.isRunning { return current }
        let new = LocalTranslation()
        current = new
        return new
    }

    init?(python: String = Paths.python, script: String = Paths.scripts + "/local_translator.py") {
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = ["-IBu", script]
        process.environment = ProcessInfo.processInfo.environment.merging(["LLAMA_API_KEY": key]) { $1 }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch {
            log("local translator failed to start: \(errorCode(error))")
            return nil
        }
        opened = Task { try await Self.port(output.fileHandleForReading) }
    }

    /// 载入完才有一行端口，没起来时管道直接关掉，读到的是空的。
    private static func port(_ output: FileHandle) async throws -> URL {
        let line: Data = await withCheckedContinuation { done in
            DispatchQueue.global().async {
                var line = Data()
                while !line.contains(0x0A) {
                    let more = output.availableData
                    guard !more.isEmpty else { break }
                    line.append(more)
                }
                done.resume(returning: line)
            }
        }
        guard let port = (try? JSONSerialization.jsonObject(with: line) as? [String: Any])?["port"] as? Int,
              let url = URL(string: "http://127.0.0.1:\(port)/v1") else {
            log("local translator did not load")
            throw URLError(.cannotConnectToHost)
        }
        log("local translator ready")
        return url
    }

    func address() async throws -> URL { try await opened.value }

    deinit { try? input.fileHandleForWriting.close() }
}
