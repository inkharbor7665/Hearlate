// 把会议待办放进 Mac 的「提醒事项」，手机上也能看到。只新增，不改也不删用户已有的提醒。

import EventKit
import Foundation

struct MeetingTodo: Equatable {
    let folder: String      // 会议的存档文件夹
    let id: String          // hearlate.py 给的编号
    let text: String
    let meeting: String

    /// 写在提醒的网址栏里，用来认出是不是已经放过。只有文件夹名和编号，不含本机路径。
    var link: URL? {
        var c = URLComponents()
        c.scheme = "hearlate"
        c.host = "todo"
        c.queryItems = [URLQueryItem(name: "meeting", value: (folder as NSString).lastPathComponent), URLQueryItem(name: "id", value: id)]
        return c.url
    }
}

enum TodoReminders {
    enum Failure: LocalizedError {
        case denied, noList
        var errorDescription: String? {
            switch self {
            case .denied: return L("没有「提醒事项」的权限。请在系统设置的「隐私与安全性」里允许 Hearlate")
            case .noList: return L("「提醒事项」里没有能写入的列表，请先建一个")
            }
        }
    }

    /// 还没放过的才放，重复点不会放两份。同一批里重复的也只放一次。
    static func fresh(_ todos: [MeetingTodo], existing: Set<URL>) -> [MeetingTodo] {
        var seen = existing
        return todos.filter { todo in todo.link.map { seen.insert($0).inserted } ?? false }
    }

    /// 放进默认列表，返回新放了几条。第一次用时系统会问用户同不同意。
    static func add(_ todos: [MeetingTodo]) async throws -> Int {
        guard Bundle.main.object(forInfoDictionaryKey: "NSRemindersFullAccessUsageDescription") != nil else { throw Failure.denied }
        let store = EKEventStore()
        guard (try? await store.requestFullAccessToReminders()) == true else { throw Failure.denied }
        guard let list = store.defaultCalendarForNewReminders() else { throw Failure.noList }
        // 用户可能把提醒挪到了别的列表，所以每个列表都看；做完的也算放过，不再放回来
        let existing: Set<URL> = await withCheckedContinuation { done in
            store.fetchReminders(matching: store.predicateForReminders(in: nil)) { found in
                done.resume(returning: Set((found ?? []).compactMap(\.url).filter { $0.scheme == "hearlate" }))
            }
        }
        let new = fresh(todos, existing: existing)
        for todo in new {
            let reminder = EKReminder(eventStore: store)
            reminder.title = todo.text
            reminder.notes = L("来自会议：{0}", todo.meeting)
            reminder.url = todo.link
            reminder.calendar = list
            try store.save(reminder, commit: false)
        }
        if !new.isEmpty { try store.commit() }
        return new.count
    }
}
