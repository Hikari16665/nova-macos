//
//  PracticeTextView.swift
//  NovaGuide
//
//  引导的练习框。引导是单独的 app（不在 Nova 的进程里），系统像对别的 app 一样让 Nova 给它打字。
//  输入法往这个框里送字只走两个方法：setMarkedText（组字中，Nova 默认是一个全角空格占位，或内嵌的首选）
//  和 insertText（上屏）。这里接住 insertText 当作「上屏」，用不着辅助功能权限，也不联网。
//  粘贴走 replaceCharacters，不算上屏，所以练习只能真的打出来。
//
//  按键：app 自己的事件先经过本地监视器，再交给输入法，所以 Nova 吃掉的 Tab、[、数字键这里也看得到。
//  按下时框里有标记文字，就算「组字时按的」。
//

import AppKit

final class PracticeTextView: NSTextView {
  var onEvent: ((GuideEvent) -> Void)?

  override func insertText(_ string: Any, replacementRange: NSRange) {
    let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
    super.insertText(string, replacementRange: replacementRange)
    // 回车、Tab 这类控制字符不算上屏的字。
    let visible = text.trimmingCharacters(in: .controlCharacters)
    if !visible.isEmpty { onEvent?(.commit(visible)) }
  }

  func clear() {
    if hasMarkedText() { unmarkText() }
    string = ""
  }

  /// NSEvent → GuideKey（键名见 guide.json 的 keyNames）。按物理键位认，和键盘布局无关。
  static func guideKey(_ event: NSEvent) -> GuideKey? {
    let names: [UInt16: String] = [
      48: "tab", 49: "space", 36: "enter", 51: "backspace", 53: "escape",
      123: "left", 124: "right", 125: "down", 126: "up",
      33: "bracketleft", 30: "bracketright", 43: "comma", 47: "period", 41: "semicolon", 50: "grave"
    ]
    let digits: Set<UInt16> = [18, 19, 20, 21, 23, 22, 26, 28, 25]  // 1–9
    let key: String
    if let name = names[event.keyCode] {
      key = name
    } else if digits.contains(event.keyCode) {
      key = "digit"
    } else {
      return nil
    }
    var mods = Set<String>()
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    if flags.contains(.shift) { mods.insert("shift") }
    if flags.contains(.option) { mods.insert("alt") }
    if flags.contains(.control) { mods.insert("ctrl") }
    if flags.contains(.command) { mods.insert("cmd") }
    return GuideKey(mods: mods, key: key)
  }
}

/// 单按 Shift：Shift 按下、松开，中间没有别的键，也没有别的修饰键。
struct ShiftTapTracker {
  private var armed = false

  /// 返回 true：刚完成一次单按。
  mutating func flagsChanged(shift: Bool, otherMods: Bool) -> Bool {
    if otherMods {
      armed = false
      return false
    }
    if shift {
      armed = true
      return false
    }
    defer { armed = false }
    return armed
  }

  mutating func keyDown() { armed = false }
}
