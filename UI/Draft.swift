// 会后草稿：给对方的跟进邮件，或给同事的情况说明。只写草稿，改好后自己复制去发。

import AppKit
import Observation
import SwiftUI

@MainActor @Observable
final class DraftModel: Identifiable {
    enum Kind: String { case email, update }

    let folder: String
    let kind: Kind
    var language = ""          // 空着时由后端决定：给对方的用对方的语言，给同事的用译文语言
    var instructions = ""
    var subject = "" { didSet { copied = "" } }
    var body = "" { didSet { copied = "" } }
    var meaning = ""
    var check: [String] = []   // 草稿里有、会议记录里没有的数字
    var busy = false
    var error: String?
    var copied = ""
    private var task: Task<Void, Never>?

    init(folder: String, kind: Kind) {
        self.folder = folder
        self.kind = kind
    }

    var title: String { kind == .email ? L("跟进邮件") : L("情况说明") }

    func write() {
        task?.cancel()
        busy = true
        error = nil
        copied = ""
        let wanted = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        let arguments = ["draft", folder, "--kind", kind.rawValue] + (language.isEmpty ? [] : ["--language", language])
            + (wanted.isEmpty ? [] : ["--instructions=" + wanted])
        task = Task {
            do {
                let result = try await Backend.run(arguments)
                guard !Task.isCancelled else { return }
                subject = result["subject"] as? String ?? ""
                body = result["body"] as? String ?? ""
                meaning = result["meaning"] as? String ?? ""
                check = result["check"] as? [String] ?? []
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
            busy = false
        }
    }

    func stop() { task?.cancel() }

    func copy(_ text: String, _ what: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = what
    }
}

struct DraftSheet: View {
    @Bindable var model: DraftModel
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if model.body.isEmpty {
                    if let error = model.error {
                        ContentUnavailableView {
                            Label(L("没有写出来"), systemImage: "exclamationmark.triangle")
                        } description: { Text(error) } actions: { Button(L("再试一次"), action: model.write) }
                    } else {
                        VStack(spacing: 10) { ProgressView(); Text(L("正在根据纪要写{0}…", model.title)).foregroundStyle(.secondary) }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else { draft }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 10) {
                Text(model.copied.isEmpty ? L("只写草稿，不会自动发送") : L("已复制{0}", model.copied)).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button(L("关闭"), action: close).keyboardShortcut(.cancelAction)
                if !model.body.isEmpty {
                    Button(L("复制标题")) { model.copy(model.subject, L("标题")) }
                    Button(L("复制正文")) { model.copy(model.body, L("正文")) }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(16)
        }
        .frame(width: 600, height: 560)
    }

    private var draft: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                TextField(L("补充要求"), text: $model.instructions, prompt: Text(L("补充要求，例如 语气正式一点"))).labelsHidden().textFieldStyle(.roundedBorder).onSubmit(model.write)
                Picker(L("语言"), selection: $model.language) {
                    Text(L("自动选语言")).tag("")
                    ForEach(Services.targets, id: \.code) { Text($0.name).tag($0.code) }
                }
                .labelsHidden().fixedSize()
                Button(L("重写"), action: model.write)
                if model.busy { ProgressView().controlSize(.small) }
            }
            .disabled(model.busy)
            if let error = model.error { warning(error) }
            if !model.check.isEmpty { warning(L("这些数字在会议记录里没找到，发之前请核对：{0}", model.check.joined(separator: L("、")))) }
            TextField(L("标题"), text: $model.subject).labelsHidden().textFieldStyle(.roundedBorder).font(.headline)
            TextEditor(text: $model.body).font(.body).lineSpacing(3).accessibilityLabel(L("正文"))
                .padding(6).overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.separator) }
            if !model.meaning.isEmpty {
                Text(L("上面的意思是")).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                ScrollView { Text(model.meaning).lineSpacing(3).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 150)
            }
        }
        .padding(20)
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Theme.caution)
    }
}
