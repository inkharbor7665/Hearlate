// 全局快捷键。用系统的热键登记，不监听键盘，所以不需要辅助功能授权。

import AppKit
import Carbon.HIToolbox

/// 一组按键，存进配置时写成「control+option+M」这样。
struct KeyCombo: Equatable {
    let key: UInt32
    let modifiers: NSEvent.ModifierFlags
    let label: String

    private static let names: [(flag: NSEvent.ModifierFlags, word: String, symbol: String, carbon: Int)] = [
        (.control, "control", "⌃", controlKey), (.option, "option", "⌥", optionKey),
        (.shift, "shift", "⇧", shiftKey), (.command, "command", "⌘", cmdKey),
    ]
    private static let keys: [String: Int] = [
        "A": kVK_ANSI_A, "B": kVK_ANSI_B, "C": kVK_ANSI_C, "D": kVK_ANSI_D, "E": kVK_ANSI_E, "F": kVK_ANSI_F, "G": kVK_ANSI_G,
        "H": kVK_ANSI_H, "I": kVK_ANSI_I, "J": kVK_ANSI_J, "K": kVK_ANSI_K, "L": kVK_ANSI_L, "M": kVK_ANSI_M, "N": kVK_ANSI_N,
        "O": kVK_ANSI_O, "P": kVK_ANSI_P, "Q": kVK_ANSI_Q, "R": kVK_ANSI_R, "S": kVK_ANSI_S, "T": kVK_ANSI_T, "U": kVK_ANSI_U,
        "V": kVK_ANSI_V, "W": kVK_ANSI_W, "X": kVK_ANSI_X, "Y": kVK_ANSI_Y, "Z": kVK_ANSI_Z,
        "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6,
        "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9, "Space": kVK_Space,
        "F1": kVK_F1, "F2": kVK_F2, "F3": kVK_F3, "F4": kVK_F4, "F5": kVK_F5, "F6": kVK_F6,
        "F7": kVK_F7, "F8": kVK_F8, "F9": kVK_F9, "F10": kVK_F10, "F11": kVK_F11, "F12": kVK_F12,
    ]

    /// 认不出，或者会抢走平常打字的按键时返回空：除了 F 键，至少要带 control、option、command 里的一个。
    init?(_ text: String) {
        var flags: NSEvent.ModifierFlags = []
        var key: (String, Int)?
        for part in text.split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if let name = Self.names.first(where: { $0.word == part.lowercased() }) {
                flags.insert(name.flag)
            } else if key == nil, let code = Self.keys.first(where: { $0.key.lowercased() == part.lowercased() }) {
                key = (code.key, code.value)
            } else {
                return nil
            }
        }
        guard let key else { return nil }
        let isFunction = key.0.count > 1 && key.0.hasPrefix("F")
        guard isFunction || !flags.isDisjoint(with: [.control, .option, .command]) else { return nil }
        (self.key, modifiers, label) = (UInt32(key.1), flags, key.0)
    }

    /// 从按键事件得到，给设置里「按下想用的快捷键」用。
    init?(_ event: NSEvent) {
        guard let key = Self.keys.first(where: { $0.value == Int(event.keyCode) })?.key else { return nil }
        let words = Self.names.filter { event.modifierFlags.contains($0.flag) }.map(\.word)
        self.init((words + [key]).joined(separator: "+"))
    }

    var text: String { (Self.names.filter { modifiers.contains($0.flag) }.map(\.word) + [label]).joined(separator: "+") }
    /// 给人看的写法，比如 ⌃⌥M。
    var symbols: String { Self.names.filter { modifiers.contains($0.flag) }.map(\.symbol).joined() + label }
    var carbon: UInt32 { UInt32(Self.names.filter { modifiers.contains($0.flag) }.reduce(0) { $0 | $1.carbon }) }
}

@MainActor
final class HotKeys {
    static let shared = HotKeys()
    private var registered: [UInt32: (ref: EventHotKeyRef, action: () -> Void)] = [:]
    private var names: [String: UInt32] = [:]
    private var next: UInt32 = 1
    private var handler: EventHandlerRef?

    /// 同一个名字再登记会换掉原来的；combo 为空表示取消。返回 false 表示这组键被别的应用占了。
    @discardableResult func set(_ name: String, _ combo: KeyCombo?, action: @escaping () -> Void) -> Bool {
        if let id = names.removeValue(forKey: name), let old = registered.removeValue(forKey: id) { UnregisterEventHotKey(old.ref) }
        guard let combo else { return true }
        install()
        let id = next
        next += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(combo.key, combo.carbon, EventHotKeyID(signature: 0x4845_4152, id: id), GetEventDispatcherTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        registered[id] = (ref, action)
        names[name] = id
        return true
    }

    fileprivate func fire(_ id: UInt32) { registered[id]?.action() }

    private func install() {
        guard handler == nil else { return }
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let number = id.id
            MainActor.assumeIsolated { HotKeys.shared.fire(number) }
            return noErr
        }, 1, &kind, nil, &handler)
    }
}
