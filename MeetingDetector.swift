// 发现有会议软件在用麦克风时提醒录音，用完了提醒结束。只看哪个应用在用麦克风，不听内容，也不需要额外授权。

import AppKit
import CoreAudio
import Foundation

/// 判断规则单独放，方便测试。每隔几秒告诉它一次现在谁在用麦克风。
struct MeetingWatch {
    enum Change: Equatable {
        case began(String)
        case ended(String)
    }

    /// 开着这么久才算开会，免得试一下麦克风也提醒。
    static let settle = 8.0
    /// 这两个常用来发语音消息，一条最长约一分钟，等久一点再算。
    static let chats: Set = ["微信", "WhatsApp"]
    static let settleChat = 65.0
    /// 停这么久才算结束。会中重连、换耳机时会断一小会儿。
    static let gone = 20.0

    /// 浏览器内部标识，判断时按此常量比较，显示时再翻译。
    static let browser = "浏览器"
    /// 应用编号的开头 → 名字。浏览器分不清是哪个网站，只说「浏览器」。
    static let apps: [(prefix: String, name: String)] = [
        ("us.zoom.", "Zoom"), ("com.microsoft.teams", "Teams"), ("com.cisco.webex", "Webex"), ("Cisco-Systems.Spark", "Webex"),
        ("com.tencent.meeting", "腾讯会议"), ("com.tencent.WeWorkMac", "企业微信"), ("com.tencent.xinWeChat", "微信"),
        ("com.alibaba.DingTalkMac", "钉钉"), ("com.electron.lark", "飞书"), ("com.bytedance.macos.feishu", "飞书"), ("com.larksuite.", "Lark"),
        ("com.apple.FaceTime", "FaceTime"), ("com.skype.", "Skype"), ("com.hnc.Discord", "Discord"), ("com.tinyspeck.slackmacgap", "Slack"),
        ("net.whatsapp.WhatsApp", "WhatsApp"),
        ("com.google.Chrome", browser), ("com.apple.WebKit", browser), ("com.apple.Safari", browser), ("com.microsoft.edgemac", browser),
        ("org.mozilla.firefox", browser), ("company.thebrowser.", browser), ("com.brave.Browser", browser),
    ]

    static func displayName(_ raw: String) -> String {
        switch raw {
        case "浏览器": L("浏览器")
        case "腾讯会议": L("腾讯会议")
        case "企业微信": L("企业微信")
        case "微信": L("微信")
        case "钉钉": L("钉钉")
        case "飞书": L("飞书")
        default: raw
        }
    }

    static func name(_ bundle: String) -> String? {
        apps.first { bundle.lowercased().hasPrefix($0.prefix.lowercased()) }?.name
    }

    private(set) var current: String?
    private var candidate: (name: String, since: Double)?
    private var missingSince: Double?

    /// using 是正在用麦克风的应用编号，now 是秒。
    mutating func update(using bundles: [String], now: Double) -> Change? {
        let names = bundles.compactMap(Self.name)
        if let current {
            if names.contains(current) { missingSince = nil; return nil }
            let since = missingSince ?? now
            missingSince = since
            guard now - since >= Self.gone else { return nil }
            self.current = nil
            missingSince = nil
            return .ended(current)
        }
        // 会议软件优先于浏览器
        guard let name = names.first(where: { $0 != Self.browser }) ?? names.first else { candidate = nil; return nil }
        if candidate?.name != name { candidate = (name, now) }
        guard let candidate, now - candidate.since >= (Self.chats.contains(name) ? Self.settleChat : Self.settle) else { return nil }
        current = name
        self.candidate = nil
        return .began(name)
    }
}

@MainActor
final class MeetingDetector {
    var onChange: ((MeetingWatch.Change) -> Void)?
    /// 正在开会的应用名字，没有时为空。
    var current: String? { watch.current }
    private var watch = MeetingWatch()
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let change = self.watch.update(using: Self.usingMicrophone(), now: ProcessInfo.processInfo.systemUptime) { self.onChange?(change) }
            }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        watch = MeetingWatch()
    }

    /// 正在用麦克风的应用，不含自己。
    static func usingMicrophone() -> [String] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &processes) == noErr else { return [] }
        return processes.compactMap { process in
            guard number(process, kAudioProcessPropertyIsRunningInput) == 1,
                  number(process, kAudioProcessPropertyPID) != UInt32(ProcessInfo.processInfo.processIdentifier) else { return nil }
            return bundle(process)
        }
    }

    private static func number(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32 {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : 0
    }

    private static func bundle(_ object: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        let text = value.takeRetainedValue() as String
        return text.isEmpty ? nil : text
    }
}
