import Foundation

/// 仅主线程访问。未定稿的声音以录音采样位置为坐标，切换时由新引擎重听。
/// 永远不根据云端同一连接内的词时间去重。
@MainActor
final class LiveRouting {
    enum Trouble: Equatable {
        case localInterrupted, unavailable, keyRejected, reconnecting
    }

    typealias SourceFactory = () -> CaptionSource
    private(set) var cloudFactory: SourceFactory?
    private(set) var localFactory: SourceFactory?   // 没装本机识别时为空，断线后只等云端重连
    private(set) var language: String
    var onEvent: (([String: Any]) -> Void)?
    var state = L("正在准备")
    var cloudName = L("云端")             // 显示给用户看的服务商名字
    var localName = L("本机 Whisper")
    private(set) var trouble: Trouble?
    var hasTrouble: Bool { trouble != nil }
    var keyIssue: Bool { trouble == .keyRejected }
    var troubleNotice: String? {
        switch trouble {
        case nil: nil
        case .localInterrupted: L("本机识别中断，录音继续")
        case .unavailable: L("识别不可用，录音继续")
        case .keyRejected: L("{0} 拒绝了密钥或余额不足，录音继续", cloudName)
        case .reconnecting: L("云端断线，正在重连，录音继续")
        }
    }
    private(set) var cloudUnavailable = false
    var isListening: Bool { cloud != nil || local != nil }
    private var cloud: CaptionSource?
    private var local: CaptionSource?
    private var active: CaptionSource?
    private var localReady = false
    private var stopped = false
    private var attempts = 0
    private var rejected = false
    private var localFailures = 0
    private var origin = 0
    private var sequence = 0
    private var total = 0
    private var committed = 0
    private var lastVoice = 0
    private var tail: [Float] = []
    private let limit = 16000 * 60

    init(language: String, cloud: SourceFactory?, local: SourceFactory?) {
        self.language = language
        cloudFactory = cloud
        localFactory = local
    }

    func start() {
        trouble = nil
        state = [cloudFactory.map { _ in L("连接云端") }, localFactory.map { _ in L("本机预热") }].compactMap { $0 }.joined(separator: " · ")
        warm()
        if cloudFactory == nil { useLocal() } else { connect() }
    }

    /// 会议中途换语言。时间接着往下排，还没定稿的那一段（最多一分钟）用新语言重听。
    func change(to next: LiveRouting) {
        guard !stopped else { return }
        language = next.language
        cloudFactory = next.cloudFactory
        localFactory = next.localFactory
        cloudName = next.cloudName
        localName = next.localName
        let old = [cloud, local]
        cloud = nil
        local = nil
        active = nil
        attempts = 0
        localFailures = 0
        rejected = false
        trouble = nil
        old.forEach { $0?.finish() }
        onEvent?(["t":"switch"])
        start()
    }

    private func warm() {
        guard !stopped, local == nil, localFailures < 3, let make = localFactory else { return }
        let w = make()
        local = w
        localReady = false
        w.onEvent = { [weak self, weak w] obj in
            guard let self, let w, self.local === w, !self.stopped else { return }
            if obj["t"] as? String == "ready" {
                self.localReady = true
                if self.active === w { self.trouble = nil; self.state = self.localName; self.forward(obj) }
            } else if self.active === w { self.forward(obj) }
        }
        w.onExit = { [weak self, weak w] _ in
            guard let self, let w, self.local === w, !self.stopped else { return }
            let wasActive = self.active === w
            self.local = nil
            self.localFailures += 1
            if wasActive { self.active = nil; self.trouble = .localInterrupted; self.state = L("本机识别中断 · 录音继续") }
            DispatchQueue.main.asyncAfter(deadline: .now()+1) { [weak self] in
                guard let self, !self.stopped else { return }
                self.warm()
                if wasActive && self.active == nil { self.useLocal() }
            }
        }
        do { try w.start(language: language) }
        catch { log("local start failed: \(errorCode(error))"); w.onExit?(1) }
    }

    func connect() {
        guard !stopped, cloud == nil, let make = cloudFactory else { return }
        let w = make()
        cloud = w
        w.onEvent = { [weak self, weak w] obj in
            guard let self, let w, self.cloud === w, !self.stopped else { return }
            if obj["t"] as? String == "ready" {
                self.cloudUnavailable = false
                self.trouble = nil
                self.state = self.cloudName
                let previous = self.active
                self.switchTo(w)
                if let previous, previous === self.local {
                    self.local = nil
                    previous.finish()
                    self.warm()
                }
                self.forward(obj)
            } else if self.active === w {
                self.attempts = 0
                self.forward(obj)
            }
        }
        w.onExit = { [weak self, weak w] code in
            guard let self, let w, self.cloud === w, !self.stopped else { return }
            self.rejected = [400, 401, 402, 403].contains(code)
            self.cloud = nil
            self.cloudUnavailable = true
            if self.active === w { self.active = nil }
            self.useLocal()
            self.attempts += 1
            // 没有本机识别顶着时重连要快：断线期间只留最近一分钟的声音补听
            let (first, most) = self.localFactory == nil ? (2, 20) : (8, 60)
            let delay = min(most, first * (1 << min(4, self.attempts - 1)))
            DispatchQueue.main.asyncAfter(deadline: .now()+Double(delay)) { [weak self] in self?.connect() }
        }
        do { try w.start(language: language) }
        catch { w.onExit?(1) }
    }

    private func useLocal() {
        guard let w = local else {
            if localFactory != nil || cloudFactory == nil {
                trouble = .unavailable
                state = L("识别不可用 · 录音继续")
            } else if rejected {
                trouble = .keyRejected
                state = L("{0} 拒绝了密钥或余额不足 · 录音继续", cloudName)
            } else {
                trouble = .reconnecting
                state = L("云端断线，正在重连 · 录音继续")
            }
            return
        }
        guard active !== w else { return }
        trouble = nil
        state = localReady ? localName : L("本机预热")
        switchTo(w)
        if localReady { forward(["t":"ready"]) }
    }

    private func switchTo(_ w: CaptionSource) {
        active = w
        sequence += 1
        // 尾部很长一段静音时保留说话结束处，不能只补最后几秒。
        origin = min(total, max(committed, total - tail.count))
        if lastVoice <= committed { origin = max(origin, total - 8000) }
        let count = total - origin
        log("caption source \(state), replay samples=\(count)")
        onEvent?(["t":"switch"])
        if count > 0 {
            for pos in stride(from: tail.count-count, to: tail.count, by: 16000) {
                w.send(Array(tail[pos..<min(pos+16000,tail.count)]))
            }
        }
    }

    func send(_ samples: [Float]) {
        guard !stopped else { return }
        total += samples.count
        if samples.contains(where: { abs($0) > 0.006 }) { lastVoice = total }
        tail.append(contentsOf: samples)
        if tail.count > limit + 32000 { tail.removeFirst(tail.count-limit) }
        active?.send(samples)
    }

    private func forward(_ event: [String: Any]) {
        var obj = event
        obj["uid"] = sequence
        let kind = event["t"] as? String
        if kind == "final" {
            let base = Double(origin)/16000
            for key in ["start","end"] { obj[key] = base + ((event[key] as? NSNumber)?.doubleValue ?? 0) }
            let seconds = obj["end"] as? Double ?? 0
            if seconds.isFinite, seconds >= 0, seconds <= Double(total)/16000 + 1 {
                committed = max(committed, min(total, Int(seconds*16000)))
            }
        }
        if kind == "final" || kind == "drop" { sequence += 1 }
        onEvent?(obj)
    }

    func finish() {
        stopped = true
        cloud?.finish()
        local?.finish()
        active = nil
        cloud = nil
        local = nil
        tail.removeAll()
    }
}
