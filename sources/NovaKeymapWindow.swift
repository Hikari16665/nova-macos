//
//  NovaKeymapWindow.swift
//  Squirrel
//
//  双拼键位图（issue #31）：菜单栏 Nova 菜单的「双拼键位图」打开的浮动小窗（AppKit）。
//

import AppKit

// 双拼键位图窗口（issue #31）：从菜单栏 Nova 菜单的「双拼键位图」打开，浮在最前，换方案时跟着变。
// 不放在设置里：设置是改选项的地方，键位图是打字时对照着看的。
final class NovaKeymapWindow: NSObject {
  static let shared = NovaKeymapWindow()
  private var panel: NSPanel?
  private var content: NovaKeymapPanelView?
  private var observers = [NSObjectProtocol]()

  /// 当前打法的键位图；全拼或找不到插件时为 nil。
  static var current: (name: String, map: NovaKeymap)? {
    let layout = NovaOptions.layout
    guard layout != NovaOptions.quanpin.id,
          let plugin = NovaPluginStore.shared.plugin(layout, type: "shuangpin"),
          let map = NovaKeymap.load(plugin.url) else { return nil }
    let name = NovaOptions.layouts.first { $0.id == layout }?.name ?? layout
    return (name, map)
  }

  func show() {
    let panel = prepare()
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKeyAndOrderFront(nil)
  }

  /// 建好面板，不显示。--settings-preview keymap 也用它。
  @discardableResult
  func prepare() -> NSPanel {
    if let panel { return panel }
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 200),
                        styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
    panel.title = "双拼键位图"
    panel.isReleasedWhenClosed = false
    panel.level = .floating
    panel.hidesOnDeactivate = false
    let content = NovaKeymapPanelView()
    panel.contentView = content
    self.content = content
    self.panel = panel
    update()
    panel.center()
    for name in [NovaOptions.changed, NovaPluginStore.didChange] {
      observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        self?.update()
      })
    }
    return panel
  }

  // 换了方案：重画，按新内容改面板大小，左上角不动。
  private func update() {
    guard let panel, let content else { return }
    content.show(Self.current)
    content.layoutSubtreeIfNeeded()
    let size = content.fittingSize
    var frame = panel.frameRect(forContentRect: NSRect(origin: .zero, size: size))
    frame.origin = NSPoint(x: panel.frame.minX, y: panel.frame.maxY - frame.height)
    panel.setFrame(frame, display: true)
  }
}

private final class NovaKeymapPanelView: NSView {
  private let stack = NovaUI.vstack([], spacing: 10)

  init() {
    super.init(frame: .zero)
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: topAnchor, constant: 16), stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16), stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16)
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  func show(_ current: (name: String, map: NovaKeymap)?) {
    stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
    guard let current else {
      stack.addArrangedSubview(NovaUI.label("现在用的是全拼，没有键位图。", color: .secondaryLabelColor))
      return
    }
    let keys = NovaKeymapView(map: current.map)
    keys.setContentCompressionResistancePriority(.required, for: .horizontal)
    keys.setContentCompressionResistancePriority(.required, for: .vertical)
    stack.addArrangedSubview(NovaUI.headline(current.name))
    stack.addArrangedSubview(keys)
    let small = NSFont.systemFont(ofSize: 11)
    if !current.map.zero.isEmpty {
      let zero = "零声母：" + current.map.zero.map { "\($0.syllable) \($0.keys.joined(separator: "/"))" }.joined(separator: " · ")
      stack.addArrangedSubview(NovaUI.wrapping(zero, width: keys.intrinsicContentSize.width, font: small))
      stack.setCustomSpacing(5, after: keys)
    }
    stack.addArrangedSubview(NovaUI.wrapping("键名旁的蓝字是这个键上的声母（和键名相同的不写），下面是韵母。",
                                             width: keys.intrinsicContentSize.width, font: small))
  }
}

// 双拼键位图（issue #31）：键名旁边是这个键上的声母（只画和键名不同的，如 v 上的 zh），下面是韵母。
// ; 键只在方案用到它时画。整张图在 draw 里画，颜色用系统的语义色，深浅色都对。
private final class NovaKeymapView: NSView {
  private let map: NovaKeymap
  private let rows: [[String]]
  private static let key = NSSize(width: 50, height: 42)
  private static let gap: CGFloat = 3
  private static let indent: CGFloat = 14
  private static let nameFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
  private static let initialFont = NSFont.systemFont(ofSize: 10.5, weight: .semibold)

  init(map: NovaKeymap) {
    self.map = map
    rows = ["qwertyuiop", "asdfghjkl;", "zxcvbnm"].map { $0.map(String.init).filter { $0 != ";" || map.semicolon } }
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override var isFlipped: Bool { true }

  override var intrinsicContentSize: NSSize {
    var width: CGFloat = 0
    for (index, row) in rows.enumerated() {
      let count = CGFloat(row.count)
      let rowWidth: CGFloat = CGFloat(index) * Self.indent + count * Self.key.width + (count - 1) * Self.gap
      width = max(width, rowWidth)
    }
    let count = CGFloat(rows.count)
    return NSSize(width: width, height: count * Self.key.height + (count - 1) * Self.gap)
  }

  override func draw(_ dirtyRect: NSRect) {
    let name: [NSAttributedString.Key: Any] = [.font: Self.nameFont, .foregroundColor: NSColor.labelColor]
    let initial: [NSAttributedString.Key: Any] = [.font: Self.initialFont, .foregroundColor: NSColor.controlAccentColor]
    for (index, row) in rows.enumerated() {
      for (column, key) in row.enumerated() {
        let rect = NSRect(x: CGFloat(index) * Self.indent + CGFloat(column) * (Self.key.width + Self.gap),
                          y: CGFloat(index) * (Self.key.height + Self.gap), width: Self.key.width, height: Self.key.height)
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.25, dy: 0.25), xRadius: 5, yRadius: 5)
        NSColor.controlBackgroundColor.setFill()
        path.fill()
        NSColor.secondaryLabelColor.withAlphaComponent(0.35).setStroke()
        path.lineWidth = 0.5
        path.stroke()
        let title = NSAttributedString(string: key.uppercased(), attributes: name)
        title.draw(at: NSPoint(x: rect.minX + 4, y: rect.minY + 3))
        let initials = (map.initials[key] ?? []).joined(separator: " ")
        if !initials.isEmpty {
          let text = NSAttributedString(string: initials, attributes: initial)
          // 声母和键名基线对齐。
          let baseline = Self.nameFont.ascender - Self.initialFont.ascender
          text.draw(at: NSPoint(x: rect.minX + 4 + title.size().width + 3, y: rect.minY + 3 + baseline))
        }
        drawFinals((map.finals[key] ?? []).joined(separator: " "),
                   in: NSRect(x: rect.minX + 4, y: rect.minY + 3 + title.size().height, width: rect.width - 8,
                              height: rect.maxY - 3 - (rect.minY + 3 + title.size().height)))
      }
    }
  }

  // 韵母最多两行，放不下时字号最多缩到 80%。
  private func drawFinals(_ text: String, in rect: NSRect) {
    guard !text.isEmpty else { return }
    var size: CGFloat = 9.5
    var string = NSAttributedString()
    let style = NSMutableParagraphStyle()
    style.lineSpacing = -2
    style.lineBreakMode = .byWordWrapping
    while true {
      string = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.labelColor,
                                                             .paragraphStyle: style])
      let needed = string.boundingRect(with: NSSize(width: rect.width, height: 1000), options: [.usesLineFragmentOrigin]).height
      if needed <= rect.height + 0.5 || size <= 9.5 * 0.8 { break }
      size -= 0.25
    }
    string.draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
  }
}
