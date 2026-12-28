// 免费路线：识别用 Mac 自带的，翻译从 FreeTranslator 里选，不写纪要，复制给用户自己的 AI 写。
// 这里是实时字幕那部分。会后整理那一份在 meeting_translate/machine.py。

import Foundation

enum FreeRoute {
    /// service_route 没写或为空，是用自己的密钥。
    static func on(_ config: Config) -> Bool { config.string("service_route") == "free" }
}

/// 免费路线能选的翻译，名字在 providers.json 的 translators 里。
/// 新增一种：这里加一个 case，machine.py 的 ENGINES 加一个函数，FreeRoutePane 里加它要设置的东西。
enum FreeTranslator: String, CaseIterable {
    case apple, google, hymt

    /// 没选过就用 Apple。别的两种只有用户主动选了才用。
    static func chosen(_ config: Config) -> FreeTranslator { FreeTranslator(rawValue: config.string("free_translator")) ?? .apple }

    var preset: Provider { Services.translators[rawValue] ?? Provider(id: rawValue, raw: [:]) }
    var name: String { preset.name }

    /// 现在翻不了的原因，能翻时返回 nil。
    func problem(language: String, target: String) -> String? {
        switch self {
        case .apple: AppleTranslation.problem(language: language, target: target)
        case .google: nil
        case .hymt: LocalTranslation.installed ? nil : L("还没安装本机翻译模型")
        }
    }

    /// 实时字幕的翻译器。用不了时返回 nil。
    @MainActor func live(_ config: Config, language: String, target: String) -> Translating? {
        var engine: LiveTranslator {
            let endpoint = Endpoint(id: rawValue, name: preset.text("name"), api: rawValue, baseURL: preset.text("base_url"),
                                    keyService: "", env: "", keyOptional: true, model: "", options: preset.raw)
            let made = LiveTranslator(services: [.init(endpoint: endpoint, key: "")], target: LiveSources.englishName(target),
                                      meeting: "", languages: (language, target), local: self == .hymt ? LocalTranslation.shared() : nil)
            made.hideNumbers = config.raw["hide_numbers"] as? Bool ?? false
            return made
        }
        let made: Translating? = switch self {
        case .apple: AppleTranslator(language: language, target: target)
        case .google: engine
        case .hymt: LocalTranslation.installed ? engine : nil
        }
        return made.map { CheckedTranslator($0, language: language, target: target) }
    }
}

/// 免费路线的实时字幕：用选中的那一种翻，定稿后核对数字、折扣和付款条件。
final class CheckedTranslator: Translating, @unchecked Sendable {
    let engine: Translating
    private let language: String, target: String
    private let checker: LineProcess
    var glossary: String {
        get { engine.glossary }
        set { engine.glossary = newValue }
    }
    var translatesDrafts: Bool { engine.translatesDrafts }
    /// 现在翻不了的原因，比如语言包还没下载。
    var problem: String? { (engine as? AppleTranslator)?.problem }

    init(_ engine: Translating, language: String, target: String) {
        self.engine = engine
        self.language = language
        self.target = target
        // 跟会后整理用同一套核对规则
        checker = LineProcess(executable: Paths.python, arguments: ["-IBu", Paths.scripts + "/hearlate.py", "check-lines"])
    }

    func translate(_ source: String, context: [String], onPartial: @escaping (String) -> Void) async throws -> String {
        try await engine.translate(source, context: context, onPartial: onPartial)
    }

    /// 这句译文哪里要对照原文，已经按界面语言写好。查不了时返回空，不挡着字幕。
    func check(_ source: String, _ translation: String) async -> String {
        guard source != translation,
              let reply = try? await checker.ask(["text": source, "zh": translation, "source_language": language,
                                                  "target_language": target], timeout: 3),
              let found = reply["warnings"] as? [String] else { return "" }
        return found.map { L($0) }.joined(separator: L("、"))
    }
}

/// Apple 的系统翻译。真正干活的是 system-translate 小程序。
enum AppleTranslation {
    /// 找不到小程序，或者系统太旧时返回 nil。
    static var tool: String? {
        guard #available(macOS 26, *) else { return nil }
        let path = Paths.env("MEETING_TRANSLATE_TOOL") ?? Bundle.main.bundlePath + "/Contents/MacOS/HearlateTranslate"
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    /// 能翻成 `target` 的原文语言：installed 可以直接用，supported 要先下载语言包。用不了时是空的。
    static func languages(to target: String) -> [String: String] {
        guard let tool else { return [:] }
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = ["list", target, Services.languages.map(\.code).joined(separator: ",")]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        // 不能用 waitUntilExit，理由见 Keychain.run
        let ended = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in ended.signal() }
        do { try p.run() } catch { return [:] }
        guard ended.wait(timeout: .now() + 10) == .success else { p.terminate(); return [:] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["languages"] as? [String: String] ?? [:]
    }

    /// 现在翻不了的原因，能翻时返回 nil。`language` 是会议语言，可以是 auto。
    static func problem(language: String, target: String) -> String? {
        if #unavailable(macOS 26) { return L("免费路线的翻译需要 macOS 26 或更新的系统") }
        if tool == nil { return L("应用里缺少翻译组件，请重新下载安装") }
        if Services.sameLanguage(language, target) { return nil }
        let found = languages(to: target)
        if language == "auto" {
            return found.values.contains("installed") ? nil : L("还没下载翻译语言包")
        }
        switch found[language] {
        case "installed": return nil
        case "supported": return missing(language, target)
        default: return L("Apple 翻译不支持{0}到{1}", Services.languageName(language), Services.languageName(target))
        }
    }

    static func missing(_ source: String, _ target: String) -> String {
        L("还没下载{0}到{1}的翻译语言包", Services.languageName(source), Services.languageName(target))
    }
}

/// 一个常驻的小进程：标准输入每行一个 JSON 请求，带着 id；标准输出每行一个结果，按 id 认。
/// 进程退出了，下一个请求会重新启动它。
final class LineProcess: @unchecked Sendable {
    private let executable: String, arguments: [String]
    private let lock = NSLock()
    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var waiting: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private var last = 0

    init(executable: String, arguments: [String]) {
        self.executable = executable
        self.arguments = arguments
    }

    deinit { stop() }

    func ask(_ request: [String: Any], timeout: TimeInterval) async throws -> [String: Any] {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            defer { lock.unlock() }
            do {
                if process?.isRunning != true { try start() }
                last += 1
                let id = last
                var data = try JSONSerialization.data(withJSONObject: request.merging(["id": id]) { $1 })
                data.append(0x0A)
                try input?.write(contentsOf: data)
                waiting[id] = continuation
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                    self?.finish(id, with: .failure(URLError(.timedOut)))
                }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    func stop() {
        lock.lock()
        let old = process, waiters = waiting
        (process, waiting, buffer) = (nil, [:], Data())
        try? input?.close()
        input = nil
        lock.unlock()
        if old?.isRunning == true { old?.terminate() }
        for waiter in waiters.values { waiter.resume(throwing: CancellationError()) }
    }

    /// 在锁里调用。
    private func start() throws {
        let p = Process(), into = Pipe(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["MEETING_UI_LANG"] = UILanguage.current.rawValue
        p.environment = environment
        p.standardInput = into
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        buffer = Data()
        out.fileHandleForReading.readabilityHandler = { [weak self, weak p] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                self?.ended(p)
            } else {
                self?.receive(data)
            }
        }
        try p.run()
        process = p
        input = into.fileHandleForWriting
    }

    private func receive(_ data: Data) {
        var found: [[String: Any]] = []
        lock.lock()
        buffer.append(data)
        while let end = buffer.firstIndex(of: 0x0A) {
            if let json = (try? JSONSerialization.jsonObject(with: buffer[buffer.startIndex..<end])) as? [String: Any] { found.append(json) }
            buffer = Data(buffer[buffer.index(after: end)...])
        }
        lock.unlock()
        for json in found {
            if let id = json["id"] as? Int { finish(id, with: .success(json)) }
        }
    }

    private func ended(_ old: Process?) {
        lock.lock()
        guard process === old else { lock.unlock(); return }
        let waiters = waiting
        (process, waiting, input) = (nil, [:], nil)
        lock.unlock()
        for waiter in waiters.values { waiter.resume(throwing: URLError(.networkConnectionLost)) }
    }

    private func finish(_ id: Int, with result: Result<[String: Any], Error>) {
        lock.lock()
        let waiter = waiting.removeValue(forKey: id)
        lock.unlock()
        waiter?.resume(with: result)
    }
}

/// Apple 翻译的实时字幕。没有术语表和上文可用，词库只帮识别。
final class AppleTranslator: Translating, @unchecked Sendable {
    var glossary = ""
    private let language: String, target: String
    private let helper: LineProcess
    private let lock = NSLock()
    private var trouble: String?

    /// 现在翻不了的原因，比如语言包还没下载。下一句翻成了就清掉。
    var problem: String? { lock.withLock { trouble } }

    init?(language: String, target: String) {
        guard let tool = AppleTranslation.tool else { return nil }
        self.language = language
        self.target = target
        helper = LineProcess(executable: tool, arguments: ["serve"])
    }

    func translate(_ source: String, context: [String], onPartial: @escaping (String) -> Void) async throws -> String {
        let reply = try await helper.ask(["source": language, "target": target, "text": source], timeout: 15)
        try Task.checkCancellation()
        if let text = reply["text"] as? String, !text.isEmpty {
            lock.withLock { trouble = nil }
            onPartial(text)
            return text
        }
        let from = reply["source"] as? String ?? language
        lock.withLock {
            switch reply["error"] as? String {
            case "not_installed": trouble = AppleTranslation.missing(from, target)
            case "unsupported": trouble = L("Apple 翻译不支持{0}到{1}", Services.languageName(from), Services.languageName(target))
            default: break
            }
        }
        throw URLError(.cannotParseResponse)
    }
}
