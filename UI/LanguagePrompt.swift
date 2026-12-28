// 第一次打开时主窗口上方的语言入口。按钮写各语言自己的名字，看不懂中文也认得出。

import SwiftUI

struct LanguagePrompt: View {
    let choose: (UILanguage?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(L("界面语言") + " · Language · Idioma", systemImage: "globe").fontWeight(.medium)
                Spacer(minLength: 0)
                Button { choose(nil) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).help(L("关闭")).accessibilityLabel(L("关闭"))
            }
            HStack(spacing: 8) {
                ForEach([UILanguage.zhHans, .en, .es, .ptBR]) { language in
                    Button(language.nativeName) { choose(language) }
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}
