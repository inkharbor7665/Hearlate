import Foundation

struct Glossary {
    let profiles: [String:String]
    let base: String
    init(_ config: Config) {
        profiles = config.raw["customer_glossaries"] as? [String:String] ?? [:]
        base = config.string("vocabulary")
    }
    func resolve(_ meeting: String, choice: String?, extra: String) -> [String] {
        let selected = choice.map { [$0] } ?? profiles.keys.sorted().filter {
            meeting.localizedCaseInsensitiveContains($0)
        }
        let values = [extra] + selected.filter { !$0.isEmpty }.flatMap { [$0, profiles[$0] ?? ""] } + [base]
        var seen = Set<String>()
        return Array(values.joined(separator:",").components(separatedBy: CharacterSet(charactersIn:",，;；\n"))
            .map { String($0.trimmingCharacters(in:.whitespacesAndNewlines).prefix(50)) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }.prefix(100))
    }
}
