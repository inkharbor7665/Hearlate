import Foundation

enum Paths {
    static func env(_ key: String) -> String? {
        guard let value = ProcessInfo.processInfo.environment[key], !value.isEmpty else { return nil }
        return value
    }

    static let appSupport = URL(fileURLWithPath:
        ((env("MEETING_HOME") ?? "~/Library/Application Support/Hearlate") as NSString)
            .expandingTildeInPath, isDirectory: true).standardizedFileURL.path
    static let recordings = appSupport + "/录制中"
    static let config = appSupport + "/config.json"
    static let logs = resolve(env("MEETING_LOG_DIR") ?? "Logs")
    /// 配置里填了解释器就用它，留空则用应用自带的。
    static var python: String {
        let value = Config.load().string("python")
        return value.isEmpty ? (Bundle.main.resourcePath ?? "") + "/python/bin/python3.12" : resolve(value)
    }
    /// 本机识别能不能用。用自己的 Python 时，依赖由用户保证。目录名见 config.local_packages。
    static var localReady: Bool {
        FileManager.default.fileExists(atPath:
            Config.load().string("python").isEmpty ? appSupport + "/local-asr/python3.12" : python)
    }

    static func resolve(_ value: String) -> String {
        let path = (value as NSString).expandingTildeInPath
        let base = URL(fileURLWithPath: appSupport, isDirectory: true)
        return URL(fileURLWithPath: path, relativeTo: base).standardizedFileURL.path
    }

    #if MEETING_TEST
    static let scripts = FileManager.default.currentDirectoryPath
    #else
    static let scripts = (Bundle.main.resourcePath ?? "") + "/py"
    #endif

    static func status(for dir: String) -> String {
        appSupport + "/status/" + (dir as NSString).lastPathComponent + ".json"
    }
}

let languageChoices: [(code: String, name: String)] = [
    ("auto", "自动识别"), ("pt", "葡萄牙语"), ("en", "英语"), ("es", "西班牙语"), ("zh", "中文"),
]

struct Config {
    private static func read(_ path: String) -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    static let defaults = read(Paths.scripts + "/meeting_translate/defaults.json") ?? [:]
    var raw: [String: Any] = defaults
    var valid = true
    func string(_ key: String) -> String { raw[key] as? String ?? "" }
    var language: String { string("language") }
    var liveASR: String { string("live_asr") }
    var sttModel: String { string("stt_model") }
    var keychainService: String { string("keychain_service") }
    var chatBaseURL: String { string("chat_base_url") }
    var chatKeyService: String { string("chat_key_service") }
    var liveModel: String { string("live_model") }
    var outputDir: String { Paths.resolve(Paths.env("MEETING_OUTPUT_DIR") ?? string("output_dir")) }

    static func load() -> Config {
        var c = Config()
        if FileManager.default.fileExists(atPath: Paths.config) {
            guard let values = read(Paths.config) else { return Config(valid: false) }
            c.raw.merge(values) { _, value in value }
        }
        for (key, defaultValue) in defaults {
            if let text = defaultValue as? String {
                guard let value = c.raw[key] as? String,
                      text.isEmpty || !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { return Config(valid: false) }
            } else if defaultValue is Bool {
                guard let number = c.raw[key] as? NSNumber,
                      CFGetTypeID(number) == CFBooleanGetTypeID() else { return Config(valid: false) }
            }
        }
        guard !defaults.isEmpty, languageChoices.contains(where: { $0.code == c.language }),
              ["whisper", "xai"].contains(c.liveASR),
              ["whisper", "xai"].contains(c.string("final_asr")),
              c.raw["customer_glossaries"] is [String: String],
              let url = URL(string: c.chatBaseURL), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil
        else { return Config(valid: false) }
        return c
    }

    @discardableResult static func set(_ key: String, _ value: Any) -> Bool {
        var c = load()
        guard c.valid else { return false }
        c.raw[key] = value
        do {
            try FileManager.default.createDirectory(atPath: Paths.appSupport, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: c.raw, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: URL(fileURLWithPath: Paths.config), options: .atomic)
            return true
        } catch {
            log("config save failed")
            return false
        }
    }
}
