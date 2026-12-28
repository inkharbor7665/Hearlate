// 有新版时提醒一声。只问 GitHub 最新的正式版是几号，不下载、不安装，也不发送任何会议内容。

import AppKit
import Observation

@MainActor @Observable
final class Updates {
    #if MEETING_TEST
    static var shared = Updates()   // 测试和预览要换成假的
    #else
    static let shared = Updates()
    #endif
    enum State: Equatable { case idle, latest, failed, available(String) }

    /// 只打开写死的下载页，不用网上返回的地址。
    static let page = URL(string: "https://github.com/inkharbor7665/Hearlate/releases/latest")!
    private nonisolated static let api = URL(string: "https://api.github.com/repos/inkharbor7665/Hearlate/releases/latest")!
    private static let interval = 24 * 3600.0

    private(set) var state = State.idle
    private(set) var checking = false
    private(set) var skipped = ""             // 用户关掉过提醒的版本，出更新的版本时再提醒
    private(set) var automatic = false
    @ObservationIgnored let current: String?  // 从源码直接跑时没有版本号，不检查
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let fetch: () async throws -> Data
    @ObservationIgnored private var timer: Timer?

    init(current: String? = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
         fetch: @escaping () async throws -> Data = Updates.ask) {
        self.current = current
        self.fetch = fetch
    }

    /// 主窗口和菜单里要提醒的版本。设置里一直能看到，不受「不再提醒」影响。
    var notice: String? {
        if automatic, case .available(let version) = state, version != skipped { return version }
        return nil
    }

    /// 启动时、在设置里开关时调用。打开着就马上查一次，以后每天查一次。
    func start() {
        let config = Config.load()
        automatic = config.raw["check_updates"] as? Bool ?? false
        skipped = config.string("skipped_update")
        timer?.invalidate()
        timer = nil
        onChange?()
        guard automatic, current != nil else { return }
        Task { await check() }
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.check() }
        }
        timer?.tolerance = 600
    }

    /// 自动检查没连上时不出声，留着上次的结果。自己点的才说没查成。
    func check(manual: Bool = false) async {
        guard let current, !checking else { return }
        checking = true
        defer { checking = false }
        do {
            let latest = try Self.latest(try await fetch())
            state = latest.flatMap { Self.newer($0, than: current) ? .available($0) : nil } ?? .latest
        } catch {
            log("update check: \(errorCode(error))")
            if manual { state = .failed }
        }
        onChange?()
    }

    func skip() {
        guard case .available(let version) = state else { return }
        skipped = version
        Config.set("skipped_update", version)
        onChange?()
    }

    func openPage() { NSWorkspace.shared.open(Self.page) }

    // MARK: 版本号

    /// 最新正式版的版本号。那次发布里没有 Mac 安装包时返回 nil，不提醒。
    nonisolated static func latest(_ data: Data) throws -> String? {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String, let assets = json["assets"] as? [[String: Any]] else { throw URLError(.cannotParseResponse) }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard numbers(version) != nil else { throw URLError(.cannotParseResponse) }
        return assets.contains { ($0["name"] as? String)?.hasSuffix("macOS-arm64.dmg") == true } ? version : nil
    }

    /// 按数字比，1.10 比 1.9 新，1.4 和 1.4.0 一样。
    nonisolated static func newer(_ a: String, than b: String) -> Bool {
        guard var x = numbers(a), var y = numbers(b) else { return false }
        while x.count < y.count { x.append(0) }
        while y.count < x.count { y.append(0) }
        return y.lexicographicallyPrecedes(x)
    }

    private nonisolated static func numbers(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        let found = parts.compactMap { $0.allSatisfy { ("0"..."9").contains($0) } ? Int($0) : nil }
        return (1...4).contains(parts.count) && found.count == parts.count ? found : nil
    }

    private nonisolated static func ask() async throws -> Data {
        var request = URLRequest(url: api, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Hearlate", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw NSError(domain: "GitHub", code: (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        return data
    }
}
