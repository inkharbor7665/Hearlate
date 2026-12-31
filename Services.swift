// 服务商和语言清单。providers.json、languages.json 和 Python 共用，选取规则与 providers.py 一致。

import Foundation

struct Provider: Identifiable {
    let id: String
    let raw: [String: Any]
    func text(_ key: String) -> String { raw[key] as? String ?? "" }
    var name: String { L(text("name")) }
    var keyOptional: Bool { raw["key_optional"] as? Bool ?? false }
    var onDevice: Bool { ["local", "system"].contains(text("api")) }
    var keyPage: URL? { URL(string: text("key_url")) }
    /// 本机服务和自定义服务没有默认模型，要用户自己选或填。
    func needsModel(_ field: String) -> Bool { text(field).isEmpty && !onDevice }
}

/// 服务路线。配置项 service_route 留空按自带 API，老配置的行为不变。取值和 providers.py 的 ROUTES 一致。
enum ServiceRoute: String, CaseIterable, Identifiable {
    case free, ownKeys = "own_keys"
    static var supportsFree: Bool { SystemSpeech.tool != nil }
    var id: String { rawValue }
    var title: String {
        switch self {
        case .free: L("免费")
        case .ownKeys: L("自带 API")
        }
    }
    /// 没有服务路线字段的旧配置沿用原来的服务。
    static func written(_ config: Config) -> ServiceRoute { ServiceRoute(rawValue: config.string("service_route")) ?? .ownKeys }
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

    /// 免费路线的翻译。用哪几种、怎么排见 FreeTranslator。
    static let translators: [String: Provider] = {
        let json = (try? JSONSerialization.jsonObject(with: file("providers.json"))) as? [String: [String: [String: Any]]]
        return Dictionary(uniqueKeysWithValues: (json?["translators"] ?? [:]).map { ($0, Provider(id: $0, raw: $1)) })
    }()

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

    private static let rawLanguages: [(code: String, name: String, english: String)] = {
        let json = (try? JSONSerialization.jsonObject(with: file("languages.json"))) as? [[String: String]] ?? []
        return json.compactMap { item in
            guard let code = item["code"], let name = item["name"] else { return nil }
            return (code, name, item["english"] ?? name)
        }
    }()

    static var languages: [(code: String, name: String)] {
        rawLanguages.map { ($0.code, languageName($0.code)) }
    }
    static var meetingLanguages: [(code: String, name: String)] {
        [(code: "auto", name: L("自动识别"))] + languages
    }
    /// 译文分简体和繁体，会议语言不分。
    static var targets: [(code: String, name: String)] {
        [(code: "zh-Hans", name: L("简体中文")), (code: "zh-Hant", name: L("繁体中文"))] + languages.filter { $0.code != "zh" }
    }

    static func languageName(_ code: String) -> String {
        switch code {
        case "auto": return L("自动识别")
        case "zh-Hans": return L("简体中文")
        case "zh-Hant": return L("繁体中文")
        default: break
        }
        guard let item = rawLanguages.first(where: { $0.code == code }) else { return code }
        switch UILanguage.current {
        case .zhHans: return item.name
        case .en: return item.english
        case .es, .ptBR:
            let loc = UILanguage.current.locale
            guard let localized = loc.localizedString(forLanguageCode: code), !localized.isEmpty else { return item.english }
            return localized.prefix(1).uppercased(with: loc) + localized.dropFirst()
        }
    }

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
        let id = FreeRoute.on(config) ? "system" : config.string(stage.rawValue + "_asr")
        return speechProviders.first { $0.id == id }
    }

    static func chat(_ config: Config, role: Role) -> Endpoint? {
        guard !FreeRoute.on(config), let p = chatProvider(config) else { return nil }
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
        let meetingCodes = Set(["auto"] + rawLanguages.map(\.code))
        let targetCodes = Set(["zh-Hans", "zh-Hant"] + rawLanguages.map(\.code).filter { $0 != "zh" })
        let routes = Set(ServiceRoute.allCases.map(\.rawValue) + [""])
        return routes.contains(config.string("service_route"))
            && meetingCodes.contains(config.language)
            && targetCodes.contains(config.string("target_language"))
            && speech.contains(config.liveASR) && speech.contains(config.string("final_asr"))
            && chat.contains(config.string("chat_provider")) && chat.contains(config.string("fallback_provider"))
            && (config.string("free_translator").isEmpty || FreeTranslator(rawValue: config.string("free_translator")) != nil)
            && ["chat_base_url", "stt_base_url"].allSatisfy { config.string($0).isEmpty || validAddress(config.string($0)) }
    }

    // MARK: 给界面用的说法

    /// 推荐的一条龙服务商：OpenAI，边说边出字。第二选择是阿里云百炼和 Google Gemini，更省钱，排在它后面。
    /// 花费依据见 docs/choose-service.md。第一家也是全新安装时默认选中的，见 Config.initLanguagesIfFirstLaunch。
    static let recommendedStandardIDs = ["openai"]

    /// 一条龙服务商：同一家同时提供语音识别、翻译和纪要，共用一把密钥且都有官方默认模型。
    /// 推荐的排在最前，其余支持一条龙的供应商排在后面。
    static let standardProviders: [Provider] = {
        let speechByID = Dictionary(uniqueKeysWithValues: speechProviders.map { ($0.id, $0) })
        let indexed = chatProviders.enumerated().filter { _, chat in
            guard let speech = speechByID[chat.id],
                  !chat.keyOptional, !speech.keyOptional,
                  !chat.text("base_url").isEmpty, !speech.text("base_url").isEmpty,
                  !chat.text("key_service").isEmpty, chat.text("key_service") == speech.text("key_service"),
                  !chat.needsModel("live_model"), !chat.needsModel("final_model"), !chat.needsModel("summary_model"),
                  !speech.needsModel("model"), !speech.needsModel("live_model")
            else { return false }
            return true
        }
        let priority = ["openai", "qwen", "gemini", "xai", "groq", "mistral"]
        return indexed.sorted { a, b in
            let ia = priority.firstIndex(of: a.element.id) ?? priority.count
            let ib = priority.firstIndex(of: b.element.id) ?? priority.count
            return ia != ib ? ia < ib : a.offset < b.offset
        }.map(\.element)
    }()

    static func isRecommendedStandard(_ id: String) -> Bool {
        recommendedStandardIDs.contains(id)
    }

    /// 如果当前配置属于「快速连接」（一条龙官方预设），返回对应的服务商。
    static func standardProvider(_ config: Config) -> Provider? {
        guard config.valid, !FreeRoute.on(config) else { return nil }
        let id = config.string("chat_provider")
        guard !id.isEmpty,
              config.liveASR == id, config.string("final_asr") == id,
              let provider = standardProviders.first(where: { $0.id == id }),
              ["chat_base_url", "stt_base_url", "chat_key_service", "keychain_service", "stt_model",
               "stt_live_model", "live_model", "final_model", "summary_model", "fallback_provider"]
                  .allSatisfy({ config.string($0).isEmpty })
        else { return nil }
        return provider
    }

    /// 只在两条识别路径和三种文字任务都使用同一家一条龙官方预设时合并密钥。
    static func standard(_ config: Config) -> Bool {
        standardProvider(config) != nil
    }

    /// 快速连接「粘贴并连接」时识别各家密钥前缀。没有固定前缀的返回空，按长度和字符校验。
    /// Google AI Studio 新建的密钥以 AQ. 开头，旧的以 AIza 开头。
    static func keyPrefixes(for providerID: String) -> [String] {
        switch providerID {
        case "xai": ["xai-"]
        case "openai", "qwen": ["sk-"]
        case "gemini": ["AIza", "AQ."]
        case "groq": ["gsk_"]
        default: []
        }
    }

    /// 剪贴板里的文字像不像这家服务商的密钥。
    static func looksLikeKey(_ text: String, providerID: String) -> String? {
        guard let key = Keychain.clean(text), key.count >= 16, !key.contains("://") else { return nil }
        let prefixes = keyPrefixes(for: providerID)
        return prefixes.isEmpty || prefixes.contains(where: key.hasPrefix) ? key : nil
    }

    /// 只看自己的密钥那条路线；免费路线的翻译见 FreeTranslator。
    static func canTranslate(_ config: Config) -> Bool {
        chat(config, role: .live).map { !$0.model.isEmpty && !$0.baseURL.isEmpty && hasKey($0) } ?? false
    }

    /// 会后整理和纪要用的模型也选好了。没有默认模型的服务可能只填了实时翻译那一个。
    static func canSummarize(_ config: Config) -> Bool {
        canTranslate(config) && [Role.final, .summary].allSatisfy { chat(config, role: $0)?.model.isEmpty == false }
    }

    /// 断网或没选云端时由谁识别，规则和 LiveSources.router 一致。`system` 是 Mac 自带识别现在能不能用。
    static func localName(_ config: Config, system: Bool) -> String? {
        if system, !Paths.localReady || speech(config, stage: .live)?.api == "system" { return L("Mac 自带识别") }
        return Paths.localReady ? L("本机 Whisper") : nil
    }
    static func recognitionName(_ config: Config, system: Bool) -> String {
        guard let live = speech(config, stage: .live) else { return "" }
        let local = localName(config, system: system)
        if live.onDevice || !hasKey(live) {
            let finalLocal = speech(config, stage: .final)?.onDevice == true
            let name = local ?? L("本机识别")
            return finalLocal ? L("{0}，声音不离开这台 Mac", name) : L("{0}（实时字幕）", name)
        }
        return local.map { L("{0}，断网时换成{1}", live.name, $0) } ?? live.name
    }

    static func translationName(_ config: Config) -> String {
        if FreeRoute.on(config) { return L("{0}，译成{1}", FreeTranslator.chosen(config).name, languageName(config.string("target_language"))) }
        return chat(config, role: .live).map { L("{0}，译成{1}", $0.name, languageName(config.string("target_language"))) } ?? ""
    }

    /// 开始录音前要让人知道的一句话：录什么、发给谁。
    static func privacy(_ config: Config) -> String {
        var sent: [String] = []
        if let s = speech(config, stage: .live), !s.onDevice, hasKey(s) { sent.append(L("实时声音会发给 {0} 识别", s.name)) }
        if let final = speech(config, stage: .final), !final.onDevice {
            sent.append(L("会后两路录音的语音片段会发给 {0} 识别", final.name))
        }
        let main = canTranslate(config) ? chat(config, role: .live) : nil
        let spare = LiveSources.fallback(config).flatMap { !$0.model.isEmpty && hasKey($0) ? $0 : nil }
        if let first = main ?? spare { sent.append(L("文字会发给 {0} 翻译和写纪要", first.name)) }
        if main != nil, let spare { sent.append(L("它出错时改发给 {0}", spare.name)) }
        if FreeRoute.on(config) {
            return FreeTranslator.chosen(config) == .google
                ? L("会录下你的麦克风和电脑里所有应用的声音，识别在这台 Mac 上完成，文字会发给谷歌翻译。请先取得参会者同意。")
                : L("会录下你的麦克风和电脑里所有应用的声音，识别和翻译都在这台 Mac 上完成。请先取得参会者同意。")
        }
        if sent.isEmpty { return L("会录下你的麦克风和电脑里所有应用的声音。请先取得参会者同意。") }
        return L("会录下你的麦克风和电脑里所有应用的声音，{0}。请先取得参会者同意。", sent.joined(separator: L("，")))
    }
}
