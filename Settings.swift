// 钥匙串读写，以及可选的本机识别安装。窗口在 UI/SettingsView.swift。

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
        // 不能用 waitUntilExit：它等的时候会处理别的界面事件，正在排版的窗口又排一次，应用就会崩溃或卡死
        let ended = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in ended.signal() }
        do { try p.run() } catch { return (-1, "") }
        if let input { try? inPipe.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
        try? inPipe.fileHandleForWriting.close()
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        ended.wait()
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

    /// 粘贴时常带上空格和换行，先去掉。中间还有空白或非 ASCII 字符的，不会是密钥。
    static func clean(_ text: String) -> String? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !key.isEmpty && key.count <= 2048 && key.unicodeScalars.allSatisfy { (33...126).contains($0.value) } ? key : nil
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
