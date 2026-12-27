// 本机商务核对页。示例页面没有会议接口，真实页面也只能按列表中的编号读取存档。
import SwiftUI
import WebKit

struct ReviewPage: NSViewRepresentable {
    let library: LibraryModel
    let demo: Bool
    var initial: String? = nil

    func makeCoordinator() -> Bridge { Bridge(library, first: initial) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        // 页面加载前注入应用当前的界面语言，商务核对页和示例页都跟随应用语言
        let lang = UILanguage.current.rawValue
        let script = WKUserScript(source: "window.__hearlateUiLang = \"\(lang)\";", injectionTime: .atDocumentStart, forMainFrameOnly: true)
        config.userContentController.addUserScript(script)
        if !demo {
            config.userContentController.addScriptMessageHandler(context.coordinator, contentWorld: .page, name: "review")
        }
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        var folder = URL(fileURLWithPath: Paths.scripts, isDirectory: true)
        #if MEETING_TEST
        folder = folder.appendingPathComponent("windows", isDirectory: true)
        #endif
        let root = folder.appendingPathComponent("review", isDirectory: true)
        view.loadFileURL(root.appendingPathComponent("index.html"), allowingReadAccessTo: root)
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {}

    static func dismantleNSView(_ view: WKWebView, coordinator: Bridge) {
        coordinator.player.stop()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "review", contentWorld: .page)
        view.stopLoading()
    }

    @MainActor final class Bridge: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
        private let library: LibraryModel
        private let meetings: [MeetingBrief]
        let player = Player()
        init(_ library: LibraryModel, first: String?) {
            self.library = library
            meetings = library.meetings.filter { $0.folder == first } + library.meetings.filter { $0.folder != first }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.request.url?.isFileURL == true, action.navigationType == .other,
                  action.targetFrame?.isMainFrame == true else { return .cancel }
            return .allow
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                                   replyHandler: @escaping (Any?, String?) -> Void) {
            guard message.frameInfo.isMainFrame, let args = message.body as? [String: Any] else {
                replyHandler(nil, L("无效请求")); return
            }
            Task { @MainActor in
                do { replyHandler(try await handle(args), nil) }
                catch { replyHandler(nil, L("会议不可用")) }
            }
        }

        func handle(_ args: [String: Any]) async throws -> Any {
            let error = BackendError(message: L("找不到会议"))
            guard let op = args["op"] as? String else { throw error }
            func label(_ i: Int) -> [String: String] {
                let m = meetings[i]
                let date = m.started.formatted(.dateTime.locale(UILanguage.current.locale).year().month().day())
                return ["id": String(i), "name": m.name, "date": date]
            }
            if op == "list" { return meetings.indices.map(label) }
            if op == "stop" { player.stop(); return true }
            guard let key = args["id"] as? String, let i = Int(key), meetings.indices.contains(i) else { throw error }
            let meeting = meetings[i]
            switch op {
            case "read":
                let result = try await Backend.run(["show", meeting.folder])
                guard let data = result["meeting"] as? [String: Any] else { throw error }
                let names = data["speakers"] as? [String: String] ?? [:]
                let sourceLang = data["language"] as? String ?? ""
                let targetLang = data["target_language"] as? String ?? ""
                let rows = (data["paragraphs"] as? [[String:Any]] ?? []).map { line -> [String: Any] in
                    let speaker = line["speaker"] as? String ?? ""
                    return ["s": line["start"] ?? 0, "who": DisplayText.speaker(names[speaker] ?? speaker), "text": line["text"] ?? "",
                            "zh": line["zh"] ?? "", "warnings": line["warnings"] ?? "", "sourceLang": sourceLang, "targetLang": targetLang]
                }
                var response: [String: Any] = label(i)
                response["language"] = sourceLang
                response["target_language"] = targetLang
                response["rows"] = rows
                response["summary"] = data["summary"] ?? ""
                response["todos"] = data["todos"] ?? []
                return response
            case "play":
                guard let sec = (args["sec"] as? NSNumber)?.doubleValue, sec >= 0, sec.isFinite else { throw error }
                player.stop()
                player.open(meeting.folder + "/录音.m4a")
                guard !player.failed else { throw error }
                player.jump(sec)
                return true
            case "mark":
                guard let id = args["key"] as? String, let done = args["done"] as? Bool,
                      id.range(of: #"^[a-f0-9]{10}(-[0-9]+)?$"#, options: .regularExpression) != nil else { throw error }
                _ = try await Backend.run(["todo-done", meeting.folder, id] + (done ? [] : ["--undo"]))
                library.todos.load()
                return true
            default: throw error
            }
        }
    }
}
