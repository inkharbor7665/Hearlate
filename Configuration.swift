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
        return c.checked()
    }

    private func checked() -> Config {
        let c = self
        for (key, defaultValue) in Self.defaults {
            if key == "ui_language" { continue }   // 界面语言无效时按 auto 处理，不能因此开不了会
            if let text = defaultValue as? String {
                guard let value = c.raw[key] as? String,
                      text.isEmpty || !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { return Config(valid: false) }
            } else if defaultValue is Bool {
                guard let number = c.raw[key] as? NSNumber,
                      CFGetTypeID(number) == CFBooleanGetTypeID() else { return Config(valid: false) }
            }
        }
        guard !Self.defaults.isEmpty, c.raw["customer_glossaries"] is [String: String], c.raw["replacements"] is [String: String], Services.valid(c)
        else { return Config(valid: false) }
        return c
    }

    @discardableResult static func set(_ key: String, _ value: Any) -> Bool {
        var c = load()
        guard c.valid else { return false }
        c.raw[key] = value
        guard c.checked().valid else { return false }   // 无效的值不落盘，免得应用下次打不开配置
        do {
            try FileManager.default.createDirectory(atPath: Paths.appSupport, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: c.raw, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: URL(fileURLWithPath: Paths.config), options: .atomic)
            if key == "ui_language" { UILanguage.setCachedSetting(value as? String) }
            return true
        } catch {
            log("config save failed")
            return false
        }
    }

    /// 全新安装：既没有 config.json，也没有会议存档。
    static func isNewInstall(in home: String = Paths.appSupport) -> Bool {
        !FileManager.default.fileExists(atPath: home + "/config.json") && !hasExistingArchives(in: home)
    }

    /// 全新安装时写下默认语言：界面和译文都是简体中文，主窗口再给一次换语言的机会。
    /// 服务商选中推荐的第一家。老用户一个字都不写，界面、译文语言和服务商保持原样。和 config.py 的 init_first_run 一致。
    @discardableResult static func initLanguagesIfFirstLaunch(
        in home: String = Paths.appSupport, supportsFree: Bool = ServiceRoute.supportsFree,
        legacyChat: @autoclosure () -> Bool = Keychain.has(service: "hearlate-chat", env: "DEEPSEEK_API_KEY")
    ) -> Bool {
        guard isNewInstall(in: home) else { return false }
        var values: [String: Any] = ["ui_language": "zh-Hans", "target_language": "zh-Hans", "choose_language": true]
        if !legacyChat() {
            for key in ["live_asr", "final_asr", "chat_provider"] { values[key] = Services.recommendedStandardIDs[0] }
            values["service_route"] = (supportsFree ? ServiceRoute.free : .ownKeys).rawValue
        }
        do {
            try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: URL(fileURLWithPath: home + "/config.json"), options: .atomic)
            return true
        } catch {
            log("first-launch config write failed")
            return false
        }
    }

    static func hasExistingArchives(in home: String = Paths.appSupport) -> Bool {
        let fm = FileManager.default
        var folders = [home + "/Archives", home + "/录制中"]
        if home == Paths.appSupport, let custom = Paths.env("MEETING_OUTPUT_DIR") {
            let resolved = Paths.resolve(custom)
            if !folders.contains(resolved) { folders.append(resolved) }
        }
        return folders.contains { dir in
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { return false }
            return items.contains { !$0.hasPrefix(".") }
        }
    }
}
