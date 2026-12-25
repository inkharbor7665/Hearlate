// 设置窗口：填密钥、检查密钥、安装可选的本机识别。

import AppKit
import Foundation

// MARK: - 钥匙串

/// 读写都经过系统的 security 命令，这样 Python 脚本读取时系统不会弹窗。
enum Keychain {
    /// 开发和测试时用 MEETING_KEYCHAIN 指定临时钥匙串，不碰个人钥匙串。
    private static var file: [String] { Paths.env("MEETING_KEYCHAIN").map { [$0] } ?? [] }

    private static func run(_ arguments: [String], input: String? = nil) -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = arguments
        let outPipe = Pipe(), inPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return (-1, "") }
        if let input { try? inPipe.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
        try? inPipe.fileHandleForWriting.close()
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    static func read(service: String, env: String = "") -> String? {
        if !env.isEmpty, let key = Paths.env(env) { return key }
        let result = run(["find-generic-password", "-s", service, "-w"] + file)
        let key = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.status == 0 && !key.isEmpty ? key : nil
    }

    /// 只看有没有，不取出密钥。
    static func has(service: String, env: String = "") -> Bool {
        (!env.isEmpty && Paths.env(env) != nil) || run(["find-generic-password", "-s", service] + file).status == 0
    }

    /// 密钥走标准输入，不会出现在进程参数里。存完读回来核对。
    static func save(_ key: String, service: String) -> Bool {
        let names = [NSUserName(), service] + file
        guard !names.contains(where: { $0.contains { "\"\\\n\r".contains($0) } }) else { return false }
        let hex = key.utf8.map { String(format: "%02x", $0) }.joined()
        let target = file.map { " \"\($0)\"" }.joined()
        let command = "add-generic-password -U -a \"\(names[0])\" -s \"\(service)\" -X \(hex)\(target)\n"
        return run(["-i"], input: command).status == 0 && read(service: service) == key
    }

    static func remove(service: String) {
        _ = run(["delete-generic-password", "-s", service] + file)
    }
}

// MARK: - 需要用户填的密钥

/// 一家服务一项。增加服务商时往列表里加，窗口会自动多出一行。
struct KeyField {
    let title: String
    let service: String    // 钥匙串服务名
    let env: String        // 可以代替钥匙串的环境变量
    let site: URL?         // 在哪里获取密钥
    let check: URL?        // 带上密钥访问，返回 2xx 说明能用

    var saved: Bool { Keychain.has(service: service, env: env) }

    static func list(_ config: Config) -> [KeyField] {
        let base = config.chatBaseURL.hasSuffix("/") ? String(config.chatBaseURL.dropLast()) : config.chatBaseURL
        let host = URL(string: base)?.host ?? ""
        let deepseek = host == "api.deepseek.com"
        return [
            KeyField(title: "xAI：听懂对方说的话", service: config.keychainService, env: "XAI_API_KEY",
                     site: URL(string: "https://console.x.ai/team/default/api-keys"),
                     check: URL(string: "https://api.x.ai/v1/api-key")),
            KeyField(title: (deepseek ? "DeepSeek" : host) + "：翻成中文、写纪要", service: config.chatKeyService,
                     env: "DEEPSEEK_API_KEY",
                     site: deepseek ? URL(string: "https://platform.deepseek.com/api_keys") : nil,
                     check: URL(string: base + "/models")),
        ]
    }

    /// 粘贴时常带上空格和换行，先去掉。中间还有空白或非 ASCII 字符的，不会是密钥。
    static func clean(_ text: String) -> String? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !key.isEmpty && key.count <= 2048 && key.unicodeScalars.allSatisfy { (33...126).contains($0.value) } ? key : nil
    }

    static func verdict(_ status: Int) -> (text: String, good: Bool) {
        switch status {
        case 200..<300: return ("✓ 可以用", true)
        case 400, 401: return ("密钥无效，请重新复制（HTTP \(status)）", false)
        case 402: return ("密钥有效，但余额不足", false)
        case 403: return ("这个密钥没有权限（HTTP 403）", false)
        case 429: return ("请求太频繁或额度用完，请稍后再试", false)
        default: return ("已保存，服务暂时没法确认（HTTP \(status)）", false)
        }
    }

    func verify(session: URLSession) async -> (text: String, good: Bool) {
        guard let check, let key = Keychain.read(service: service, env: env) else { return ("未填写", false) }
        var request = URLRequest(url: check, timeoutInterval: 12)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        do {
            let (_, response) = try await session.data(for: request)
            return Self.verdict((response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            log("key check failed: \(errorCode(error))")
            return ("已保存，但连不上服务，没能检查", false)
        }
    }
}

// MARK: - 安装本机识别

/// 在后台运行 install_local.py。它把进度逐行写进文件，这里每秒读最后一行。
@MainActor
final class LocalInstaller {
    private var process: Process?
    private var timer: Timer?
    private let output = Paths.logs + "/local-install-stdout.log"
    var onChange: ((String) -> Void)?
    var running: Bool { process != nil }

    func start() {
        guard process == nil else { return }
        try? FileManager.default.createDirectory(atPath: Paths.logs, withIntermediateDirectories: true)
        let errors = Paths.logs + "/local-install-stderr.log"
        for path in [output, errors] { FileManager.default.createFile(atPath: path, contents: nil) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: Paths.python)
        p.arguments = ["-IBu", Paths.scripts + "/install_local.py"]
        p.standardOutput = FileHandle(forWritingAtPath: output)
        p.standardError = FileHandle(forWritingAtPath: errors)
        do { try p.run() } catch {
            log("local install failed to start: \(errorCode(error))")
            onChange?("没能开始安装，请重新下载应用")
            return
        }
        process = p
        onChange?("正在准备…")
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    private func poll() {
        guard let p = process else { return }
        let text = (try? String(contentsOfFile: output, encoding: .utf8)) ?? ""
        var last = text.split(separator: "\n").last.map(String.init)
        if !p.isRunning {
            timer?.invalidate()
            process = nil
            log("local install exit=\(p.terminationStatus)")
            // 正常结束时最后一行是结果。停在进度上说明进程被中断了
            if p.terminationStatus != 0, last?.hasPrefix("正在") ?? true { last = "没装成，请重试" }
        }
        if let last { onChange?(last) }
    }
}

// MARK: - 窗口

@MainActor
final class SettingsWindow: NSObject {
    struct Row {
        let field: KeyField
        let input: NSSecureTextField
        let status: NSTextField
        let remove: NSButton
    }

    private var window: NSWindow?
    private(set) var rows: [Row] = []
    private static let intro = "填好下面的密钥就能开始会议。用你自己的账号，费用由服务商按用量收取。"
    private let notice = NSTextField(wrappingLabelWithString: SettingsWindow.intro)
    let saveButton = NSButton(title: "保存并检查", target: nil, action: nil)
    private let localStatus = NSTextField(wrappingLabelWithString: "")
    private let localButton = NSButton(title: "安装", target: nil, action: nil)
    private let installer = LocalInstaller()
    private let session: URLSession
    private let width: CGFloat = 440

    init(session: URLSession = URLSession(configuration: .ephemeral)) {
        self.session = session
        super.init()
    }

    /// 有办法把声音变成文字，才能开会：xAI 密钥或本机识别，有一样就行。
    static func canRecognize(_ config: Config) -> Bool {
        Paths.localReady || (config.liveASR == "xai" && Keychain.has(service: config.keychainService, env: "XAI_API_KEY"))
    }

    func show(_ message: String? = nil) {
        if window == nil { build() }
        notice.stringValue = message ?? Self.intro
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(rows.first { !$0.field.saved }?.input)
    }

    func build() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 22, right: 24)
        stack.widthAnchor.constraint(equalToConstant: width + 48).isActive = true
        notice.font = .systemFont(ofSize: 13)
        notice.preferredMaxLayoutWidth = width
        stack.addArrangedSubview(notice)
        stack.setCustomSpacing(18, after: notice)

        rows = KeyField.list(Config.load()).enumerated().map { index, field in
            let title = NSTextField(labelWithString: field.title)
            title.font = .systemFont(ofSize: 13, weight: .semibold)
            let get = NSButton(title: "获取密钥 ↗", target: self, action: #selector(openSite(_:)))
            get.isHidden = field.site == nil
            let remove = NSButton(title: "移除", target: self, action: #selector(removeKey(_:)))
            for button in [get, remove] {
                button.isBordered = false
                button.contentTintColor = .linkColor
                button.font = .systemFont(ofSize: 12)
                button.tag = index
            }
            let spacer = NSView()
            spacer.setContentHuggingPriority(.init(1), for: .horizontal)
            let head = NSStackView(views: [title, spacer, remove, get])
            head.widthAnchor.constraint(equalToConstant: width).isActive = true
            let input = NSSecureTextField()
            input.widthAnchor.constraint(equalToConstant: width).isActive = true
            input.setAccessibilityLabel(field.title)
            let status = NSTextField(wrappingLabelWithString: "")
            status.font = .systemFont(ofSize: 12)
            status.preferredMaxLayoutWidth = width
            for view in [head, input, status] { stack.addArrangedSubview(view) }
            stack.setCustomSpacing(4, after: input)
            stack.setCustomSpacing(16, after: status)
            return Row(field: field, input: input, status: status, remove: remove)
        }

        saveButton.target = self
        saveButton.action = #selector(save)
        saveButton.keyEquivalent = "\r"
        let safe = NSTextField(wrappingLabelWithString: "密钥只存在这台 Mac 的钥匙串里，只发给对应的服务。")
        safe.font = .systemFont(ofSize: 11)
        safe.textColor = .secondaryLabelColor
        safe.preferredMaxLayoutWidth = width
        for view in [saveButton, safe] { stack.addArrangedSubview(view) }
        stack.setCustomSpacing(18, after: safe)

        let line = NSBox()
        line.boxType = .separator
        line.widthAnchor.constraint(equalToConstant: width).isActive = true
        stack.addArrangedSubview(line)
        stack.setCustomSpacing(16, after: line)
        let title = NSTextField(labelWithString: "本机识别（可选）")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        localStatus.font = .systemFont(ofSize: 12)
        localStatus.textColor = .secondaryLabelColor
        localStatus.preferredMaxLayoutWidth = width
        localButton.target = self
        localButton.action = #selector(installLocal)
        for view in [title, localStatus, localButton] { stack.addArrangedSubview(view) }
        installer.onChange = { [weak self] text in
            guard let self else { return }
            self.localStatus.stringValue = text
            self.localButton.isEnabled = !self.installer.running
            self.localButton.isHidden = Paths.localReady
            self.fit()
        }

        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Hearlate 设置"
        w.isReleasedWhenClosed = false
        w.contentView = stack
        window = w
        refresh()
        w.center()
    }

    var view: NSView? { window?.contentView }

    private func refresh() {
        for row in rows { showSaved(row) }
        if !installer.running {
            localStatus.stringValue = !Config.load().string("python").isEmpty
                ? "正在使用 config.json 里指定的 Python，识别组件由你自己维护。"
                : Paths.localReady ? "已装好。断网时自动接着出字幕，没有 xAI 密钥也能开会。"
                : "装好后，断网时能接着出字幕，也可以完全不用 xAI。约下载 2 GB，占用约 3 GB。"
            localButton.isHidden = Paths.localReady
        }
        fit()
    }

    private func showSaved(_ row: Row) {
        let saved = row.field.saved
        row.input.placeholderString = saved ? "已保存，不改就留空" : "粘贴密钥"
        row.remove.isHidden = !saved
        report(row, saved ? "已保存" : "未填写", nil)
    }

    private func report(_ row: Row, _ text: String, _ good: Bool?) {
        row.status.stringValue = text
        row.status.textColor = good.map { $0 ? .systemGreen : .systemOrange } ?? .secondaryLabelColor
    }

    /// 文字多一行少一行时，窗口跟着变，标题栏位置不动。
    private func fit() {
        guard let window, let content = window.contentView else { return }
        content.layoutSubtreeIfNeeded()
        let top = window.frame.maxY
        window.setContentSize(content.fittingSize)
        window.setFrameTopLeftPoint(NSPoint(x: window.frame.minX, y: top))
    }

    @objc private func openSite(_ sender: NSButton) {
        if let site = rows[sender.tag].field.site { NSWorkspace.shared.open(site) }
    }

    @objc private func removeKey(_ sender: NSButton) {
        Keychain.remove(service: rows[sender.tag].field.service)
        showSaved(rows[sender.tag])
        fit()
    }

    @objc private func save() {
        saveButton.isEnabled = false
        Task {
            for row in rows {
                let text = row.input.stringValue
                if !text.isEmpty {
                    guard let key = KeyField.clean(text) else {
                        report(row, "这不像密钥，里面有空格或中文，请重新复制", false)
                        continue
                    }
                    guard Keychain.save(key, service: row.field.service) else {
                        report(row, "没能存进钥匙串，请解锁钥匙串后重试", false)
                        continue
                    }
                    row.input.stringValue = ""
                    showSaved(row)
                }
                guard row.field.saved else { continue }
                report(row, "正在检查…", nil)
                let result = await row.field.verify(session: session)
                report(row, result.text, result.good)
            }
            saveButton.isEnabled = true
            fit()
        }
    }

    @objc private func installLocal() {
        localButton.isEnabled = false
        installer.start()
    }
}
