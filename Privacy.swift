// 发给云端模型前遮住手机号、邮箱、证件号和银行卡号，回来再换回原文。
// 规则和 meeting_translate/privacy.py 一致，两边用 tests/privacy_cases.json 一起测。
// 只认得出格式固定的号码，姓名和地址遮不住；用云端识别时，声音本身也照样会上传。

import Foundation

/// 一次请求用一个。同一个号码始终换成同一个代号，模型才知道说的是同一个。
struct NumberMask {
    private static let digits = "零〇一二三四五六七八九幺"
    // 按顺序试，前面的优先
    private static let rules: [(kind: String, pattern: NSRegularExpression)] = [
        ("EMAIL", "[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\\.[A-Za-z0-9-]+)*\\.[A-Za-z]{2,}"),
        ("ID", "(?<![0-9A-Za-z])[0-9]{17}[0-9Xx](?![0-9A-Za-z])"),
        ("CARD", "(?<![0-9A-Za-z.+-])[0-9](?:[ -]?[0-9]){12,18}(?![0-9A-Za-z])"),
        ("PHONE", "(?<![0-9A-Za-z.])\\+[0-9]{1,3}(?:[ .()-]{0,2}[0-9]){7,12}(?![0-9A-Za-z])"),
        ("PHONE", "(?<![0-9A-Za-z.-])1[3-9][0-9](?:[ -]?[0-9]{4}){2}(?![0-9A-Za-z])"),
        ("PHONE", "(?<![0-9A-Za-z.-])(?:\\([0-9]{3}\\) ?|[0-9]{3}[.-])[0-9]{3}[.-][0-9]{4}(?![0-9A-Za-z])"),
        ("PHONE", "(?<![\(digits)])[\(digits)]{11}(?![\(digits)])"),
    ].map { ($0.0, try! NSRegularExpression(pattern: $0.1)) }
    private static let token = try! NSRegularExpression(pattern: "(?:EMAIL|ID|CARD|PHONE)_([0-9]+)")
    private static let unfinished = try! NSRegularExpression(pattern: "[A-Z]+(?:_[0-9]*)?$")

    private var tokens: [String: String] = [:]   // 原文 → 代号
    private var last = 0

    mutating func hide(_ text: String) -> String {
        // 原文里本来就有的代号不能再用，否则换回来时会弄错
        Self.replace(Self.token, in: text) { last = max(last, Int($0.dropFirst(($0 as NSString).range(of: "_").location + 1)) ?? 0); return $0 }
        var text = text
        for (kind, pattern) in Self.rules {
            text = Self.replace(pattern, in: text) { found in
                if kind == "ID", !Self.isID(found) { return found }
                if kind == "CARD", !Self.isCard(found) { return found }
                if let known = tokens[found] { return known }
                last += 1
                tokens[found] = "\(kind)_\(last)"
                return "\(kind)_\(last)"
            }
        }
        return text
    }

    /// partial：译文还没出完，末尾可能是半个代号，先不显示。
    func show(_ text: String, partial: Bool = false) -> String {
        guard !tokens.isEmpty else { return text }
        let back = Dictionary(uniqueKeysWithValues: tokens.map { ($1, $0) })
        var text = text
        if partial { text = Self.replace(Self.unfinished, in: text) { _ in "" } }
        return Self.replace(Self.token, in: text) { back[$0] ?? $0 }
    }

    @discardableResult
    private static func replace(_ pattern: NSRegularExpression, in text: String, _ swap: (String) -> String) -> String {
        let whole = text as NSString
        var out = "", end = 0
        for m in pattern.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            out += whole.substring(with: NSRange(location: end, length: m.range.location - end)) + swap(whole.substring(with: m.range))
            end = m.range.location + m.range.length
        }
        return out + whole.substring(from: end)
    }

    /// 中国身份证号：第 7 到 14 位是生日，最后一位是校验码。
    private static func isID(_ text: String) -> Bool {
        let c = Array(text.uppercased()), n = c.prefix(17).compactMap(\.wholeNumberValue)
        let date = DateComponents(calendar: Calendar(identifier: .gregorian), year: n[6...9].reduce(0) { $0 * 10 + $1 },
                                  month: n[10] * 10 + n[11], day: n[12] * 10 + n[13])
        guard date.isValidDate else { return false }
        let total = n.enumerated().reduce(0) { $0 + $1.element * ((1 << (17 - $1.offset)) % 11) }
        return Array("10X98765432")[total % 11] == c[17]
    }

    /// 银行卡号的校验（Luhn）。
    private static func isCard(_ text: String) -> Bool {
        let n = text.compactMap(\.wholeNumberValue)
        let total = n.reversed().enumerated().reduce(0) { sum, d in
            let v = d.offset % 2 == 1 ? d.element * 2 : d.element
            return sum + v / 10 + v % 10
        }
        return n[0] != 0 && total % 10 == 0
    }
}
