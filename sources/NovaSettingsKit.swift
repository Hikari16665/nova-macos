//
//  NovaSettingsKit.swift
//  Squirrel
//
//  设置窗口用的 AppKit 小零件：文字、按钮、分隔线、链接，和每一页共用的 NovaSettingsPane（页内滚动、按内容定高）。
//  设置窗口不用 SwiftUI：macOS 26 起 SwiftUI 的 TabView 把页签收进「»」菜单，切页要重新排版、会卡，
//  可选中的 Text 内容变了也不重画。每一页只建一次，之后只改控件的值。
//

import AppKit

enum NovaUI {
  /// 窗口内容宽度、页边距。七个工具栏按钮在 680 宽时都放得下，不会收进「»」。
  static let windowWidth: CGFloat = 680
  static let inset: CGFloat = 20
  static var contentWidth: CGFloat { windowWidth - inset * 2 }

  static var bodyFont: NSFont { .systemFont(ofSize: NSFont.systemFontSize) }
  static var headlineFont: NSFont { .boldSystemFont(ofSize: NSFont.systemFontSize) }
  static var titleFont: NSFont { .boldSystemFont(ofSize: 17) }
  static var captionFont: NSFont { .systemFont(ofSize: NSFont.smallSystemFontSize) }
  static var calloutFont: NSFont { .systemFont(ofSize: 12) }

  /// 一行文字，不换行。
  static func label(_ text: String, font: NSFont = bodyFont, color: NSColor = .labelColor, selectable: Bool = false) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = font
    field.textColor = color
    field.isSelectable = selectable
    return field
  }

  /// 可换行的文字，按 width 折行（要给定宽度，fittingSize 才算得对）。
  static func wrapping(_ text: String, width: CGFloat, font: NSFont = bodyFont, color: NSColor = .secondaryLabelColor,
                       selectable: Bool = false) -> NSTextField {
    let field = NSTextField(wrappingLabelWithString: text)
    field.font = font
    field.textColor = color
    field.isSelectable = selectable
    field.preferredMaxLayoutWidth = width
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return field
  }

  static func headline(_ text: String) -> NSTextField { label(text, font: headlineFont) }

  static func button(_ title: String, _ block: @escaping (NSButton) -> Void) -> NSButton {
    let button = NSButton(title: title, target: nil, action: nil)
    button.bezelStyle = .rounded
    button.onAction { block($0 as! NSButton) }
    return button
  }

  static func checkbox(_ title: String, _ block: @escaping (Bool) -> Void) -> NSButton {
    let button = NSButton(checkboxWithTitle: title, target: nil, action: nil)
    button.onAction { block(($0 as! NSButton).state == .on) }
    return button
  }

  static func vstack(_ views: [NSView], spacing: CGFloat = 8) -> NSStackView {
    let stack = NSStackView(views: views)
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = spacing
    return stack
  }

  static func hstack(_ views: [NSView], spacing: CGFloat = 8, alignment: NSLayoutConstraint.Attribute = .firstBaseline) -> NSStackView {
    let stack = NSStackView(views: views)
    stack.orientation = .horizontal
    stack.alignment = alignment
    stack.spacing = spacing
    return stack
  }

  static func separator() -> NSBox {
    let box = NSBox()
    box.boxType = .separator
    return box
  }

  /// 撑开横排的空白。
  static func spacer() -> NSView {
    let view = NSView()
    view.setContentHuggingPriority(.init(1), for: .horizontal)
    view.setContentCompressionResistancePriority(.init(1), for: .horizontal)
    return view
  }

  static func fixedWidth(_ view: NSView, _ width: CGFloat) -> NSView {
    view.translatesAutoresizingMaskIntoConstraints = false
    view.widthAnchor.constraint(equalToConstant: width).isActive = true
    return view
  }

  static func link(_ title: String, _ url: String) -> NovaLinkButton { NovaLinkButton(title: title, url: url) }

  /// 把一栏内容放进滚动区（内容和滚动区同宽，从上往下排）。滚动区的高度由调用的一方定。
  static func scrolling(_ content: NSView) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.borderType = .noBorder
    let document = NovaFlippedView()
    document.translatesAutoresizingMaskIntoConstraints = false
    content.translatesAutoresizingMaskIntoConstraints = false
    document.addSubview(content)
    scroll.documentView = document
    let clip = scroll.contentView
    NSLayoutConstraint.activate([
      document.topAnchor.constraint(equalTo: clip.topAnchor),
      document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
      document.widthAnchor.constraint(equalTo: clip.widthAnchor),
      content.topAnchor.constraint(equalTo: document.topAnchor),
      content.leadingAnchor.constraint(equalTo: document.leadingAnchor),
      content.trailingAnchor.constraint(equalTo: document.trailingAnchor),
      content.bottomAnchor.constraint(equalTo: document.bottomAnchor)
    ])
    return scroll
  }

  static func symbol(_ name: String, color: NSColor, size: CGFloat = 12) -> NSImageView {
    let view = NSImageView()
    view.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: size, weight: .regular))
    view.contentTintColor = color
    return view
  }
}

extension NSStackView {
  /// 加一个和这一栏同宽的子视图（分隔线、列表、预览）。
  @discardableResult
  func addFullWidth(_ view: NSView) -> NSView {
    addArrangedSubview(view)
    view.translatesAutoresizingMaskIntoConstraints = false
    view.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    return view
  }
}

// 控件的动作用闭包写。目标对象挂在控件上，跟控件一起释放。
private final class NovaActionTarget: NSObject {
  let block: (NSControl) -> Void
  init(_ block: @escaping (NSControl) -> Void) { self.block = block }
  @objc func fire(_ sender: NSControl) { block(sender) }
}

private var novaActionKey: UInt8 = 0

extension NSControl {
  func onAction(_ block: @escaping (NSControl) -> Void) {
    let target = NovaActionTarget(block)
    objc_setAssociatedObject(self, &novaActionKey, target, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    self.target = target
    action = #selector(NovaActionTarget.fire(_:))
  }
}

/// 链接：蓝字，指上去是手形，点了用浏览器打开。
final class NovaLinkButton: NSButton {
  convenience init(title: String, url: String) {
    self.init(frame: .zero)
    isBordered = false
    setButtonType(.momentaryChange)
    attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: NSColor.linkColor, .font: NovaUI.bodyFont])
    toolTip = url
    lineBreakMode = .byTruncatingTail
    alignment = .left
    onAction { _ in if let link = URL(string: url) { NSWorkspace.shared.open(link) } }
  }

  override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// 圆角底色。颜色在 draw 里取，深浅色切换时跟着变。
final class NovaRoundedBox: NSView {
  var radius: CGFloat = 8
  var fill: () -> NSColor = { NSColor.secondaryLabelColor.withAlphaComponent(0.08) } {
    didSet { needsDisplay = true }
  }

  override func draw(_ dirtyRect: NSRect) {
    fill().setFill()
    NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
  }
}

private final class NovaFlippedView: NSView {
  override var isFlipped: Bool { true }
}

/// 设置的一页：内容放在页内滚动区里，窗口按内容的高度定高（NSTabViewController 按 preferredContentSize
/// 改窗口，顶边不动、带系统的动画），超过屏幕可用高度时页内滚动。内容变了调 refit()。
class NovaSettingsPane: NSViewController {
  let stack = NovaUI.vstack([], spacing: 12)
  /// 放进 NSTabViewController 的占位：视图是空的，只带这一页要的大小（见 NovaSettingsTabs）。
  let slot = NSViewController()
  private let scroll = NSScrollView()

  init(title: String) {
    super.init(nibName: nil, bundle: nil)
    self.title = title
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  /// 子类在这里往 stack 里放控件。只调一次。
  func build() {}

  override func loadView() {
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.borderType = .noBorder
    let document = NovaFlippedView()
    document.translatesAutoresizingMaskIntoConstraints = false
    stack.translatesAutoresizingMaskIntoConstraints = false
    document.addSubview(stack)
    scroll.documentView = document
    let clip = scroll.contentView
    NSLayoutConstraint.activate([
      document.topAnchor.constraint(equalTo: clip.topAnchor),
      document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
      document.widthAnchor.constraint(equalTo: clip.widthAnchor),
      stack.topAnchor.constraint(equalTo: document.topAnchor, constant: NovaUI.inset),
      stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: NovaUI.inset),
      stack.widthAnchor.constraint(equalToConstant: NovaUI.contentWidth),
      stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -NovaUI.inset)
    ])
    scroll.frame = NSRect(x: 0, y: 0, width: NovaUI.windowWidth, height: 300)
    view = scroll
    build()
    refit()
  }

  /// 窗口内容区最高多高：屏幕可用高度减去标题栏、工具栏，再留点边。
  private var maxHeight: CGFloat {
    let window = view.window ?? NovaSettingsWindow.shared.window
    var screen = (window?.screen ?? NSScreen.main)?.visibleFrame.height ?? 800
#if DEBUG
    // --settings-preview 用：NOVA_PREVIEW_SCREEN=600 假装屏幕可用高度只有 600，看页内滚动。
    if let fake = ProcessInfo.processInfo.environment["NOVA_PREVIEW_SCREEN"].flatMap(Double.init) { screen = fake }
#endif
    let chrome = window.map { $0.frame.height - $0.contentLayoutRect.height } ?? 90
    return max(240, screen - chrome - 40)
  }

  /// 每次打开窗口时调：各页按现在的设置、文件重新对一遍（插件、主题可能在别处改过），收起上次的提示，
  /// 按现在的屏幕重新定高。切页时不调。
  func willOpen() {
    refit()
  }

  /// 按内容重新算这一页要的高度。没变时不动，免得窗口白白重排。
  func refit() {
    guard isViewLoaded else { return }
    stack.layoutSubtreeIfNeeded()
    let height = min(ceil(stack.fittingSize.height) + NovaUI.inset * 2, maxHeight)
    let size = NSSize(width: NovaUI.windowWidth, height: height)
    // 只设在占位上：AppKit 会给设了 preferredContentSize 的视图控制器的视图加一条高度约束，
    // 设在一直留在窗口里的各页上，七条约束一起拽着窗口，窗口就不跟着切页变高矮了。
    if abs(slot.preferredContentSize.height - size.height) >= 1 || slot.preferredContentSize.width != size.width {
      slot.preferredContentSize = size
    }
  }
}

/// 设置窗口的页签控制器。NSTabView 切页时把旧页的视图从窗口里拿掉、把新页放进去，
/// 每次都要为整页重建排版约束（实测一次 40–80 毫秒，点着有顿挫）。所以页签里放的是空的占位（pane.slot，
/// 只带这一页的 preferredContentSize，窗口仍由系统按它带动画改高度），真正的各页一直留在窗口里，
/// 盖在上面，切页只改 isHidden。
final class NovaSettingsTabs: NSTabViewController {
  private(set) var panes = [NovaSettingsPane]()

  func add(_ pane: NovaSettingsPane, label: String, symbol: String) {
    _ = pane.view  // 先建好，切页时不再建。
    pane.slot.view = NSView(frame: NSRect(origin: .zero, size: pane.slot.preferredContentSize))
    let item = NSTabViewItem(viewController: pane.slot)
    item.label = label
    item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
    addTabViewItem(item)
    panes.append(pane)
  }

  /// 窗口建好以后，把各页放进窗口，盖在页签的占位上。
  func installPanes() {
    for pane in panes {
      pane.view.frame = view.bounds
      pane.view.autoresizingMask = [.width, .height]
      pane.view.isHidden = true
      view.addSubview(pane.view)
      // 藏着时也先排一次版，第一次切过去少排一些。插件列表的行高要等第一次画出来才算，第一次切到「插件」仍要几十毫秒。
      pane.view.layoutSubtreeIfNeeded()
    }
    showSelectedPane()
  }

  func willOpen() { panes.forEach { $0.willOpen() } }

  /// 选中那一页要的内容大小。
  var selectedSize: NSSize? { panes.indices.contains(selectedTabViewItemIndex) ? panes[selectedTabViewItemIndex].slot.preferredContentSize : nil }

  override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
    super.tabView(tabView, didSelect: tabViewItem)
    showSelectedPane()
  }

  func showSelectedPane() {
    let selected = selectedTabViewItemIndex
    for (index, pane) in panes.enumerated() where pane.view.isHidden != (index != selected) {
      pane.view.isHidden = index != selected
    }
  }
}
