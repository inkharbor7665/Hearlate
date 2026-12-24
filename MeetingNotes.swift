// 开会时随手记的话和标的重点。逐行追加到录音目录，会后由 meeting_translate/notes.py 并进纪要。
// 逐行追加，应用中途退出也不会丢前面记的。

import Foundation

enum MeetingNotes {
    static let file = "notes.jsonl"

    /// at 是开始录音后的秒数，text 为空表示只标重点。写不进去时返回 false，界面要告诉用户，别让他以为记上了。
    @discardableResult
    static func add(to directory: String, at: TimeInterval, text: String = "") -> Bool {
        let path = directory + "/" + file
        let item: [String: Any] = ["at": (max(0, at) * 100).rounded() / 100, "text": text.trimmingCharacters(in: .whitespacesAndNewlines)]
        guard var line = try? JSONSerialization.data(withJSONObject: item) else { return false }
        line.append(0x0A)
        if !FileManager.default.fileExists(atPath: path) {
            guard FileManager.default.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600]) else { return false }
        }
        guard let handle = FileHandle(forWritingAtPath: path) else { return false }
        defer { try? handle.close() }
        do {
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
            return true
        } catch { return false }
    }
}
