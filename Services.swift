// 服务商和语言清单。providers.json、languages.json 和 Python 共用，选取规则与 providers.py 一致。

import Foundation

struct Provider: Identifiable {
    let id: String
    let raw: [String: Any]
    func text(_ key: String) -> String { raw[key] as? String ?? "" }
    var name: String { text("name") }
    var keyOptional: Bool { raw["key_optional"] as? Bool ?? false }
    var onDevice: Bool { ["local", "system"].contains(text("api")) }
    var keyPage: URL? { URL(string: text("key_url")) }
    /// 本机服务和自定义服务没有默认模型，要用户自己选或填。
    func needsModel(_ field: String) -> Bool { text(field).isEmpty && !onDevice }
}

/// 一次调用需要的参数。不含密钥，可以写进日志。
struct Endpoint {
    let id, name, api, baseURL, keyService, env: String
    let keyOptional: Bool
    let model: String
    let options: [String: Any]
    /// 在这台 Mac 上识别，没有地址、密钥和模型。
    var onDevice: Bool { ["local", "system"].contains(api) }
}

enum Services {
    enum Role: String { case live, final, summary }
    enum Stage: String { case live, final }

    private static func file(_ name: String) -> Data {
        FileManager.default.contents(atPath: Paths.scripts + "/meeting_translate/" + name) ?? Data()
    }

    static let (chatProviders, speechProviders): ([Provider], [Provider]) = {
        let data = file("providers.json")
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: [String: [String: Any]]] ?? [:]
        // 界面按文件里写的先后排列，解析后的字典不保留顺序，回原文里找位置
        let text = String(data: data, encoding: .utf8) ?? ""
        let split = text.range(of: "\"speech\": {")?.lowerBound ?? text.endIndex
        func list(_ kind: String, _ part: Substring) -> [Provider] {
            (json[kind] ?? [:]).map { id, raw in (part.range(of: "\"\(id)\": {")?.lowerBound ?? part.endIndex, Provider(id: id, raw: raw)) }
                .sorted { $0.0 < $1.0 }.map(\.1)
        }
        return (list("chat", text[..<split]), list("speech", text[split...]))
    }()

    static let languages: [(code: String, name: String)] = {
        let json = (try? JSONSerialization.jsonObject(with: file("languages.json"))) as? [[String: String]] ?? []
        return json.compactMap { item in item["code"].flatMap { code in item["name"].map { (code, $0) } } }
    }()
    static let meetingLanguages = [(code: "auto", name: "自动识别")] + languages
    /// 译文分简体和繁体，会议语言不分。
    static let targets = [(code: "zh-Hans", name: "简体中文"), (code: "zh-Hant", name: "繁体中文")] + languages.filter { $0.code != "zh" }

    static func languageName(_ code: String) -> String { (meetingLanguages + targets).first { $0.code == code }?.name ?? code }

    /// 会议语言和译文语言一样时不用翻。
    static func sameLanguage(_ source: String, _ target: String) -> Bool {
        source == target || (source == "zh" && target == "zh-Hans")
    }

    static func chatProvider(_ config: Config) -> Provider? {
        let name = config.string("chat_provider")
        let host = URL(string: config.chatBaseURL)?.host
        let id = !name.isEmpty ? name : host == nil ? "deepseek"
            : chatProviders.first { URL(string: $0.text("base_url"))?.host == host }?.id ?? "custom"
        return chatProviders.first { $0.id == id }
    }

    static func speechProvider(_ config: Config, stage: Stage) -> Provider? {
        speechProviders.first { $0.id == config.string(stage.rawValue + "_asr") }
    }

    static func chat(_ config: Config, role: Role) -> Endpoint? {
        guard let p = chatProvider(config) else { return nil }
        func pick(_ key: String, _ preset: String) -> String { config.string(key).isEmpty ? p.text(preset) : config.string(key) }
        return Endpoint(id: p.id, name: p.name, api: p.raw["api"] as? String ?? "openai",
                        baseURL: trim(pick("chat_base_url", "base_url")), keyService: pick("chat_key_service", "key_service"),
                        env: p.text("env"), keyOptional: p.keyOptional,
                        model: pick(role.rawValue + "_model", role.rawValue + "_model"),
                        options: p.raw.filter { ["limit_field", "fast", "deep"].contains($0.key) })
    }

    static func speech(_ config: Config, stage: Stage) -> Endpoint? {
        guard let p = speechProvider(config, stage: stage) else { return nil }
        let live = stage == .live
        var model = config.string(live ? "stt_live_model" : "stt_model")
        if live, model.isEmpty, p.text("model") == p.text("live_model"), config.string("final_asr") == p.id { model = config.sttModel }
        // 自定义地址只属于一家，免得把别家的密钥发过去
        let stages = [config.string("final_asr"), config.string("live_asr")]
        let owner = stages.contains("custom") ? "custom" : stages.first { !["whisper", "system"].contains($0) }
        let own = config.string("stt_base_url")
        let service = p.id == "xai" ? config.keychainService : ""
        return Endpoint(id: p.id, name: p.name, api: p.text("api"),
                        baseURL: trim(!own.isEmpty && owner == p.id ? own : p.text("base_url")),
                        keyService: service.isEmpty ? p.text("key_service") : service, env: p.text("env"),
                        keyOptional: p.keyOptional, model: model.isEmpty ? p.text(live ? "live_model" : "model") : model,
                        options: p.raw.filter { ["timing", "hints", "upload", "diarize", "stream"].contains($0.key) })
    }

    private static func trim(_ url: String) -> String { url.hasSuffix("/") ? String(url.dropLast()) : url }

    static func key(_ endpoint: Endpoint) -> String? { Keychain.read(service: endpoint.keyService, env: endpoint.env) }
    static func hasKey(_ endpoint: Endpoint) -> Bool {
        endpoint.keyOptional || Keychain.has(service: endpoint.keyService, env: endpoint.env)
    }

    /// 密钥和会议内容会发到这个地址，只许 HTTPS。本机服务可以用 HTTP。
    static func validAddress(_ text: String) -> Bool {
        guard let url = URL(string: text), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return false }
        return url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1", "::1"].contains(host))
    }

    static func valid(_ config: Config) -> Bool {
        let speech = Set(speechProviders.map(\.id)), chat = Set(chatProviders.map(\.id) + [""])
        return meetingLanguages.contains { $0.code == config.language }
            && targets.contains { $0.code == config.string("target_language") }
            && speech.contains(config.liveASR) && speech.contains(config.string("final_asr"))
            && chat.contains(config.string("chat_provider")) && chat.contains(config.string("fallback_provider"))
            && ["chat_base_url", "stt_base_url"].allSatisfy { config.string($0).isEmpty || validAddress(config.string($0)) }
    }

    // MARK: 给界面用的说法

    static func canTranslate(_ config: Config) -> Bool {
        chat(config, role: .live).map { !$0.model.isEmpty && !$0.baseURL.isEmpty && hasKey($0) } ?? false
    }

    /// 断网或没选云端时由谁识别，规则和 LiveSources.router 一致。`system` 是 Mac 自带识别现在能不能用。
    static func localName(_ config: Config, system: Bool) -> String? {
        if system, !Paths.localReady || speech(config, stage: .live)?.api == "system" { return "Mac 自带识别" }
        return Paths.localReady ? "本机 Whisper" : nil
    }
    static func recognitionName(_ config: Config, system: Bool) -> String {
        guard let live = speech(config, stage: .live) else { return "" }
        let local = localName(config, system: system)
        if live.onDevice || !hasKey(live) {
            let finalLocal = speech(config, stage: .final)?.onDevice == true
            return (local ?? "本机识别") + (finalLocal ? "，声音不离开这台 Mac" : "（实时字幕）")
        }
        return live.name + (local.map { "，断网时换成\($0)" } ?? "")
    }

    static func translationName(_ config: Config) -> String {
        chat(config, role: .live).map { "\($0.name)，译成\(languageName(config.string("target_language")))" } ?? ""
    }

    /// 开始录音前要让人知道的一句话：录什么、发给谁。
    static func privacy(_ config: Config) -> String {
        var sent: [String] = []
        if let s = speech(config, stage: .live), !s.onDevice, hasKey(s) { sent.append("实时声音会发给 \(s.name) 识别") }
        if let final = speech(config, stage: .final), !final.onDevice {
            sent.append("会后两路录音的语音片段会发给 \(final.name) 识别")
        }
        let main = canTranslate(config) ? chat(config, role: .live) : nil
        let spare = LiveSources.fallback(config).flatMap { !$0.model.isEmpty && hasKey($0) ? $0 : nil }
        if let first = main ?? spare { sent.append("文字会发给 \(first.name) 翻译") }
        if main != nil, let spare { sent.append("它出错时改发给 \(spare.name)") }
        return "会录下你的麦克风和电脑里所有应用的声音" + (sent.isEmpty ? "。" : "，" + sent.joined(separator: "，") + "。") + "请先取得参会者同意。"
    }
}
