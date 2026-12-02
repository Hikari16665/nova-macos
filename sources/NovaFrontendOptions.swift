//
//  NovaFrontendOptions.swift
//  Squirrel
//
//  设置面板「选项」里由前端自己处理、不是 Rime 选项的开关，都默认关：
//  - 内嵌候选（nova-macos#26）：首选直接显示在输入框里，代替全角空格占位。等于 squirrel.yaml / nova.schema.yaml
//    的 style/inline_candidate，面板里没动过时照旧按 yaml，动过以后按面板。切换马上生效，不用重新加载设置。
//  - 大写锁定时单按 Shift 关大写、切中文（nova-macos#27，NovaCapsShift.swift）。
//  都记在 UserDefaults，和 NovaOptions 其他选择一样。
//

import AppKit

extension NovaOptions {
  private static let inlineCandidateKey = "NovaInlineCandidate"
  private static let capsShiftKey = "NovaCapsShiftToChinese"

  // nil：面板里没设过，按 yaml 的 style/inline_candidate。
  static var inlineCandidate: Bool? {
    get { UserDefaults.standard.object(forKey: inlineCandidateKey) == nil ? nil : UserDefaults.standard.bool(forKey: inlineCandidateKey) }
    set {
      UserDefaults.standard.set(newValue, forKey: inlineCandidateKey)
      NotificationCenter.default.post(name: changed, object: nil)
    }
  }

  static var capsShiftToChinese: Bool {
    get { UserDefaults.standard.bool(forKey: capsShiftKey) }
    set { UserDefaults.standard.set(newValue, forKey: capsShiftKey) }
  }
}

// 「选项」页底部的「输入框与按键」一栏。
final class NovaFrontendSection: NSStackView {
  private let inlineCandidate = NovaUI.checkbox("内嵌候选：首选直接显示在输入框里（代替全角空格占位）") { NovaOptions.inlineCandidate = $0 }
  private let capsShift = NovaUI.checkbox("大写锁定时单按 Shift：关掉大写锁定，切回中文") { NovaOptions.capsShiftToChinese = $0 }

  init() {
    super.init(frame: .zero)
    orientation = .vertical
    alignment = .leading
    spacing = 10
    addArrangedSubview(NovaUI.headline("输入框与按键"))
    addArrangedSubview(inlineCandidate)
    addArrangedSubview(capsShift)
    refresh()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  /// 按存着的值设勾。面板里没设过内嵌候选时，按 yaml 读出来的（候选面板里记着）。
  func refresh() {
    // 不用 NSApp.squirrelAppDelegate：--settings-preview 没有 app delegate，强转会崩。
    let yaml = (NSApp.delegate as? SquirrelApplicationDelegate)?.panel?.inlineCandidate ?? false
    inlineCandidate.state = (NovaOptions.inlineCandidate ?? yaml) ? .on : .off
    capsShift.state = NovaOptions.capsShiftToChinese ? .on : .off
  }
}
