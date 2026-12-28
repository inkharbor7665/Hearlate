// 界面多语言：以中文原文作键，译文放在 meeting_translate/strings.*.json，缺译文时退回中文。

import Foundation
import Observation

enum UILanguage: String, CaseIterable, Identifiable, Sendable {
    case en = "en"
    case es = "es"
    case ptBR = "pt-BR"
    case zhHans = "zh-Hans"

    var id: String { rawValue }

    /// 界面语言选择器里的原生写法。
    var nativeName: String {
        switch self {
        case .en: "English"
        case .es: "Español"
        case .ptBR: "Português (BR)"
        case .zhHans: "简体中文"
        }
    }

    var locale: Locale {
        switch self {
        case .en: Locale(identifier: "en_US")
        case .es: Locale(identifier: "es")
        case .ptBR: Locale(identifier: "pt_BR")
        case .zhHans: Locale(identifier: "zh_CN")
        }
    }

    /// 第一次打开时选了这个界面语言，译文也换成它（葡萄牙语代码是 pt，不是 pt-BR）。
    var targetLanguage: String {
        self == .ptBR ? "pt" : rawValue
    }

    static let validSettings: Set<String> = ["auto", "en", "es", "pt-BR", "zh-Hans"]

    /// 无效的配置值按 auto 处理。
    static func setting(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return validSettings.contains(trimmed) ? trimmed : "auto"
    }

    /// 按系统首选语言顺序匹配：en*、es*、pt*、zh*，都不匹配时用英语。
    static func match(_ preferred: [String]) -> UILanguage {
        for tag in preferred {
            let lower = tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if lower == "en" || lower.hasPrefix("en-") || lower.hasPrefix("en_") { return .en }
            if lower == "es" || lower.hasPrefix("es-") || lower.hasPrefix("es_") { return .es }
            if lower == "pt" || lower.hasPrefix("pt-") || lower.hasPrefix("pt_") { return .ptBR }
            if lower == "zh" || lower.hasPrefix("zh-") || lower.hasPrefix("zh_") { return .zhHans }
        }
        return .en
    }

    /// 环境变量优先于配置；两者都为空、auto 或无效值时按系统语言匹配。
    /// 全新安装没有配置时默认简体中文，见 storedSetting。
    static func resolve(setting: String?, env: String? = nil, preferred: [String] = Locale.preferredLanguages) -> UILanguage {
        if let env {
            let trimmed = env.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                if let exact = UILanguage(rawValue: trimmed) { return exact }
                return match(preferred)
            }
        }
        if let setting {
            let trimmed = setting.trimmingCharacters(in: .whitespacesAndNewlines)
            if let exact = UILanguage(rawValue: trimmed) { return exact }
        }
        return match(preferred)
    }

    private static let lock = NSLock()
    private static var cachedSetting: String?

    /// 直接读 config.json 里的 ui_language，不经过 Config.load()，彻底避免与 Services 互相递归。
    /// 全新安装默认简体中文；以前就在用的人（有配置或会议存档）没写过 ui_language 时仍跟随系统。
    /// 和 i18n.py 的 _config_setting 一致。
    static func storedSetting(in home: String = Paths.appSupport) -> String {
        if Config.isNewInstall(in: home) { return zhHans.rawValue }
        guard let data = FileManager.default.contents(atPath: home + "/config.json"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let value = json["ui_language"] as? String else { return "auto" }
        return value
    }

    static func reloadFromConfig() {
        let value = storedSetting()
        lock.withLock { cachedSetting = value }
    }

    static func setCachedSetting(_ value: String?) {
        lock.withLock { cachedSetting = value ?? "auto" }
    }

    static var current: UILanguage {
        let env = Paths.env("MEETING_UI_LANG")
        if let env {
            let trimmed = env.trimmingCharacters(in: .whitespacesAndNewlines)
            if let exact = UILanguage(rawValue: trimmed) { return exact }
            if !trimmed.isEmpty { return match(Locale.preferredLanguages) }
        }
        let configured: String
        if let cached = lock.withLock({ cachedSetting }) {
            configured = cached
        } else {
            let value = storedSetting()
            lock.withLock { cachedSetting = value }
            configured = value
        }
        return resolve(setting: configured, env: nil)
    }
}

/// 通知 SwiftUI 界面立即切换语言。
@MainActor @Observable
final class AppLanguage {
    static let shared = AppLanguage()
    var version = 0
    /// 主窗口上方要不要显示语言入口。只有全新安装、还没选过语言时显示。
    var askLanguage = false

    var current: UILanguage {
        _ = version
        return UILanguage.current
    }

    func refresh() {
        UILanguage.reloadFromConfig()
        version += 1
    }
}

enum Strings {
    static let tables: [UILanguage: [String: String]] = {
        var out: [UILanguage: [String: String]] = [:]
        for lang in [UILanguage.en, .es, .ptBR] {
            let path = Paths.scripts + "/meeting_translate/strings.\(lang.rawValue).json"
            if let data = FileManager.default.contents(atPath: path),
               let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
                out[lang] = dict
            }
        }
        return out
    }()

    static func translate(_ key: String, language: UILanguage = UILanguage.current) -> String {
        guard language != .zhHans else { return key }
        return tables[language]?[key] ?? key
    }

    /// 替换 {0} {1} 等占位符，支持译文调换顺序；单遍扫描，避免参数里的 {1} 被二次替换。
    static func format(_ template: String, _ args: [String]) -> String {
        guard !args.isEmpty else { return template }
        var out = ""
        var i = template.startIndex
        while i < template.endIndex {
            if template[i] == "{",
               let next = template.index(i, offsetBy: 1, limitedBy: template.endIndex),
               let close = template[next...].firstIndex(of: "}"),
               let index = Int(template[next..<close]),
               args.indices.contains(index) {
                out += args[index]
                i = template.index(after: close)
            } else {
                out.append(template[i])
                i = template.index(after: i)
            }
        }
        return out
    }
}

func L(_ key: String) -> String {
    Strings.translate(key)
}

func L(_ key: String, _ args: CustomStringConvertible...) -> String {
    Strings.format(Strings.translate(key), args.map(\.description))
}

/// 仅用于显示时的格式转换，不改动存档里的数据和标识。
enum DisplayText {
    /// 内置发言人称呼只在显示时翻译，用户自己起的名字保持原样。
    static func speaker(_ raw: String) -> String {
        switch raw {
        case "我": return L("我")
        case "对方": return L("对方")
        case "现场": return L("现场")
        case "发言人": return L("发言人")
        default: break
        }
        if raw.hasPrefix("对方 ") {
            let tail = String(raw.dropFirst("对方 ".count))
            if !tail.isEmpty, tail.allSatisfy(\.isNumber) { return L("对方 {0}", tail) }
        }
        if raw.hasPrefix("现场 ") {
            let tail = String(raw.dropFirst("现场 ".count))
            if !tail.isEmpty, tail.allSatisfy(\.isNumber) { return L("现场 {0}", tail) }
        }
        if raw.hasPrefix("发言人 ") {
            let tail = String(raw.dropFirst("发言人 ".count))
            if !tail.isEmpty, tail.allSatisfy(\.isNumber) { return L("发言人 {0}", tail) }
        }
        return raw
    }

    /// 后端存档里的「待补：翻译、纪要」只在显示时翻译。
    static func pending(_ raw: String) -> String {
        let prefix = "待补："
        if UILanguage.current != .zhHans, raw.hasPrefix(prefix) {
            let items = raw.dropFirst(prefix.count).components(separatedBy: "、").map { item -> String in
                switch item {
                case "翻译": L("译文")
                case "纪要": L("纪要")
                default: item
                }
            }
            return L("待补：{0}", items.joined(separator: L("、")))
        }
        return raw == "待补" ? L("待补") : raw
    }

    /// 词元用量：中文沿用「万」，其他语言用 k。
    static func tokens(_ total: Int) -> String {
        if UILanguage.current == .zhHans {
            return total < 10000 ? L("{0} 个词元", total) : L("{0} 万个词元", String(format: "%.1f", Double(total) / 10000))
        }
        if total >= 1000 {
            return L("{0} 千个词元", String(format: "%.1f", Double(total) / 1000))
        }
        return total == 1 ? L("1 个词元") : L("{0} 个词元", total)
    }

    /// 会议列表里的年月分组标题。
    static func monthYear(_ date: Date, part: DateComponents) -> String {
        if UILanguage.current == .zhHans {
            return L("{0} 年 {1} 月", part.year ?? 0, part.month ?? 0)
        }
        let loc = UILanguage.current.locale
        let text = date.formatted(.dateTime.locale(loc).year().month(.wide))
        return text.prefix(1).uppercased(with: loc) + text.dropFirst()
    }
}
