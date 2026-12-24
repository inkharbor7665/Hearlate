// 从系统日历里找现在这场会，用来预填会议名，参会人的名字加进本场词表，识别时少认错。
// 只在本机读，不写日历。要用户同意后才读得到。
// 词表会随录音发给云端识别服务，所以把参会人名字加进词表前，界面上要说清楚。

import EventKit
import Foundation

struct CalendarMeeting: Equatable {
    let name: String
    let start: Date
    let end: Date
    /// 参会人的名字，不含用户自己。没有名字、只有邮箱的不要。
    let attendees: [String]
    /// 日程里带着会议链接或有别人参加，多半真是会议，不是提醒自己做事。
    let looksLikeMeeting: Bool
}

enum MeetingCalendar {
    /// 开始前 10 分钟到结束都算。同时有几场时，先挑像会议的，再挑开始时间离现在最近的。
    static func pick(_ events: [CalendarMeeting], now: Date) -> CalendarMeeting? {
        events.filter { $0.start.addingTimeInterval(-600) <= now && now < $0.end && !$0.name.isEmpty }
            .min { a, b in
                a.looksLikeMeeting != b.looksLikeMeeting ? a.looksLikeMeeting
                    : abs(a.start.timeIntervalSince(now)) < abs(b.start.timeIntervalSince(now))
            }
    }

    static var allowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    /// 请用户同意读日历。应用的 Info.plist 里没写用途说明时，系统会直接拒绝，所以先查。
    static func ask() async -> Bool {
        guard Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") != nil else { return false }
        return (try? await EKEventStore().requestFullAccessToEvents()) ?? false
    }

    /// 现在这场会。没同意过、日历里没有时为空，不会弹窗。
    static func current(now: Date = Date()) -> CalendarMeeting? {
        guard allowed else { return nil }
        let store = EKEventStore()
        let range = store.predicateForEvents(withStart: now.addingTimeInterval(-12 * 3600), end: now.addingTimeInterval(600), calendars: nil)
        return pick(store.events(matching: range).compactMap(meeting), now: now)
    }

    private static func meeting(_ event: EKEvent) -> CalendarMeeting? {
        let people = event.attendees ?? []
        guard !event.isAllDay, event.status != .canceled,
              people.first(where: \.isCurrentUser)?.participantStatus != .declined else { return nil }
        let others = people.filter { !$0.isCurrentUser && $0.participantType == .person }
        let text = [event.location, event.url?.absoluteString, event.notes].compactMap { $0 }.joined(separator: " ")
        return CalendarMeeting(name: (event.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines), start: event.startDate, end: event.endDate,
                               attendees: names(others.compactMap(\.name)), looksLikeMeeting: !others.isEmpty || hasLink(text))
    }

    static func names(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        return raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.contains("@") && seen.insert($0).inserted }
    }

    static func hasLink(_ text: String) -> Bool {
        ["zoom.us/", "teams.microsoft.com/", "teams.live.com/", "meet.google.com/", "webex.com/", "meeting.tencent.com/", "feishu.cn/", "larksuite.com/", "dingtalk.com/"]
            .contains { text.localizedCaseInsensitiveContains($0) }
    }
}
