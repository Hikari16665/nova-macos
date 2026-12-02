//
//  NovaPluginsView.swift
//  Squirrel
//
//  插件在 app 里的一面：列出、导入、删除、开关（NovaPluginStore）和设置的「插件」页。
//  格式、校验、开关的默认值和老用户的迁移见 NovaPlugins.swift、docs/plugins.md。
//

import AppKit
import Combine
import UniformTypeIdentifiers

final class NovaPluginStore: ObservableObject {
  static let shared = NovaPluginStore()
  private static let generationKey = "NovaPluginsGen"

  static var builtinDir: URL? { Bundle.main.sharedSupportURL?.appendingPathComponent("plugins", isDirectory: true) }
  static var userDir: URL { SquirrelApp.userDir.appendingPathComponent("plugins", isDirectory: true) }
  static var switches: NovaPluginSwitches { NovaPluginSwitches(defaults: .standard) }
  /// 插件列表、开关变了（导入、删除、开关）。设置里的「输入方式」按它刷新。
  static let didChange = Notification.Name("NovaPluginsChanged")
  static var novaVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0" }

  /// 导入、删除一次加一。设给 Rime 的会话属性 nova_plugins_gen，lua/nova_quanpin.lua 看到变了就重读双拼表。
  static var generation: Int { UserDefaults.standard.integer(forKey: generationKey) }

  @Published private(set) var plugins = [NovaPlugin]()
  @Published private(set) var importing = false
  /// 上一次导入、删除的结果，显示在「插件」页。
  @Published var message: String?
  @Published var messageIsError = false

  private let queue = DispatchQueue(label: "im.nova.plugins")

  init() { reload() }

  func reload() {
    plugins = NovaPlugins.scan(builtin: Self.builtinDir, user: Self.userDir, novaVersion: Self.novaVersion)
  }

  /// 能用的插件（有问题的不算），按设置里的顺序，不管开关。
  func usable(_ type: String) -> [NovaPlugin] { plugins.filter { $0.type == type && $0.usable } }

  func plugin(_ id: String, type: String) -> NovaPlugin? { usable(type).first { $0.id == id } }

  func isEnabled(_ plugin: NovaPlugin) -> Bool { Self.switches.isEnabled(plugin.id, builtin: plugin.builtin) }

  /// 「输入方式」里列出的：能用而且开着的，外加正在用的那个（关不掉，也总要列出来）。
  func choices(_ type: String, current: String) -> [NovaPlugin] {
    usable(type).filter { isEnabled($0) || $0.id == current }
  }

  /// 正在用的插件：打法或辅助码选的就是它（换辅助码编译中时，要换成的那个也算）。
  func inUse(_ plugin: NovaPlugin) -> Bool {
    switch plugin.type {
    case "shuangpin", "table": return NovaOptions.layout == plugin.id
    case "aux": return NovaAux.scheme == plugin.id || (NovaAuxBuilder.shared.running && NovaAuxBuilder.shared.target == plugin.id)
    default: return false
    }
  }

  /// 打开或关掉一个插件。正在用的关不掉，返回 false。
  @discardableResult
  func setEnabled(_ plugin: NovaPlugin, _ on: Bool) -> Bool {
    if !on && inUse(plugin) { return false }
    Self.switches.set(plugin.id, on)
    objectWillChange.send()
    NotificationCenter.default.post(name: Self.didChange, object: nil)
    if ["dict", "hook", "keymap", "phrase", "algebra"].contains(plugin.type) {
      NotificationCenter.default.post(name: NovaOptions.changed, object: nil)
    }
    if plugin.type == "theme" {
      NovaThemes.reload()
    }
    return true
  }

  private func changed() {
    UserDefaults.standard.set(Self.generation + 1, forKey: Self.generationKey)
    reload()
    NotificationCenter.default.post(name: Self.didChange, object: nil)
    NotificationCenter.default.post(name: NovaOptions.changed, object: nil)
    NovaThemes.reload()
  }

  func importPlugin(_ url: URL) {
    importing = true
    let builtins = plugins.filter(\.builtin)
    queue.async {
      let shared = Bundle.main.sharedSupportURL
      let syllables = shared.flatMap { NovaPlugins.loadSyllables($0.appendingPathComponent("nova_quanpin.txt")) }
      let result = Result {
        try NovaPlugins.importPlugin(from: url, user: Self.userDir, builtins: builtins, syllables: syllables,
                                     base: Self.loadBase, novaVersion: Self.novaVersion)
      }
      DispatchQueue.main.async {
        self.importing = false
        switch result {
        case .success(let (plugin, warnings)):
          // 导入的插件默认开着（重新导入以前关掉的也一样）。
          Self.switches.set(plugin.id, true)
          self.changed()
          self.message = "已导入「\(plugin.name)」（\(plugin.typeName)）。" + (warnings.isEmpty ? "" : "\n" + warnings.joined(separator: "\n"))
          self.messageIsError = false
          // 正在用的辅助码换了新版：按新表重新生成词库。
          if plugin.type == "aux" && plugin.id == NovaAux.scheme && plugin.id != NovaAux.native {
            NovaAuxBuilder.shared.switchTo(plugin.id)
          }
        case .failure(let error):
          self.message = "没有导入 \(url.lastPathComponent)：\n" + error.localizedDescription
          self.messageIsError = true
        }
      }
    }
  }

  func delete(_ plugin: NovaPlugin) {
    do {
      try NovaPlugins.delete(plugin)
    } catch {
      message = "删除失败：\(error.localizedDescription)"
      messageIsError = true
      return
    }
    message = "已删除「\(plugin.name)」。"
    messageIsError = false
    if !plugins.contains(where: { $0.builtin && $0.id == plugin.id }) { Self.switches.forget(plugin.id) }
    changed()
    // 正在用的被删了：有同 id 的内置插件就回到内置的，没有就回到自然码。
    if (plugin.type == "shuangpin" || plugin.type == "table")
        && NovaOptions.storedLayout == plugin.id && self.plugin(plugin.id, type: plugin.type) == nil {
      NovaOptions.layout = "zrm"
    }
    if plugin.type == "aux" && NovaAux.scheme == plugin.id {
      NovaAuxBuilder.shared.switchTo(self.plugin(plugin.id, type: "aux") == nil ? NovaAux.native : plugin.id)
    }
  }

  /// 辅助码覆盖率按 app 自带的词条表算（nova_wx.base.xz，解压后约 39 MB）。
  private static func loadBase() -> NovaBaseChars? {
    let url = NovaAux.dataDir.appendingPathComponent("nova_wx.base.xz")
    guard let packed = try? Data(contentsOf: url),
          let base = try? (packed as NSData).decompressed(using: .lzma) as Data else { return nil }
    return NovaBaseChars(base: base)
  }
}

// MARK: - 设置的「插件」页

// 列表按双拼方案、辅助码、其他分组，每行一个开关。插件导入、删除、开关，打法、辅助码换了（正在用的那个关不掉），
// 都马上刷新；选中的行按 plugin.key 保留。底部的状态行可选中，每次直接改 stringValue。
final class NovaPluginsPane: NovaSettingsPane, NSTableViewDataSource, NSTableViewDelegate {
  private enum Row {
    case header(String)
    case plugin(NovaPlugin)
  }

  private let store = NovaPluginStore.shared
  private var rows = [Row]()
  private let table = NSTableView()
  private var selectedKey: String?
  /// 等确认删除的插件。确认框是挂在设置窗口上的 sheet，一次只有一个；
  /// NSAlert.runModal 在输入法进程里不会到最前面，点几下就叠几个。
  private var pendingDelete: NovaPlugin?
  private var importButton: NSButton?
  private var deleteButton: NSButton?
  private let spinner = NSProgressIndicator()
  private let checking = NovaUI.label("正在校验…", color: .secondaryLabelColor)
  private let message = NovaUI.wrapping("", width: NovaUI.contentWidth - 4, selectable: true)
  private let messageScroll: NSScrollView
  private var messageHeight: NSLayoutConstraint?
  private var subscriptions = Set<AnyCancellable>()
  private var observers = [NSObjectProtocol]()
  private var scheduled = false
  private static let textWidth = NovaUI.contentWidth - 110
  private var shownSignature = [String]()

  /// 一行画出来要用到的全部内容，比较它决定要不要重载列表。
  private static func signature(_ row: Row) -> String {
    switch row {
    case .header(let title): return "#" + title
    case .plugin(let plugin):
      let store = NovaPluginStore.shared
      return [plugin.key, plugin.name, plugin.version, plugin.author, plugin.license, plugin.source,
              String(plugin.overrides), String(plugin.usable && store.inUse(plugin)), String(store.isEnabled(plugin))]
        .joined(separator: "\u{1f}") + plugin.problems.joined(separator: "\u{1f}")
    }
  }

  override init(title: String) {
    messageScroll = NovaUI.scrolling(message)
    super.init(title: title)
  }

  private var selected: NovaPlugin? { store.plugins.first { $0.key == selectedKey } }

  override func build() {
    stack.spacing = 12
    stack.addArrangedSubview(NovaUI.wrapping(
      "插件只含码表数据（双拼方案、形码方案、辅助码、词库），不带程序。打开的插件出现在「输入方式」里，词库插件即时生效。导入的插件放在设置文件夹的 plugins 里，和内置的同名时用导入的。",
      width: NovaUI.contentWidth))

    let column = NSTableColumn(identifier: .init("plugin"))
    column.resizingMask = .autoresizingMask
    table.addTableColumn(column)
    table.headerView = nil
    table.usesAutomaticRowHeights = true
    table.floatsGroupRows = false
    table.style = .inset
    table.intercellSpacing = NSSize(width: 0, height: 2)
    table.gridStyleMask = .solidHorizontalGridLineMask
    table.gridColor = .separatorColor.withAlphaComponent(0.35)
    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    table.dataSource = self
    table.delegate = self
    let list = NSScrollView()
    list.documentView = table
    list.hasVerticalScroller = true
    list.autohidesScrollers = true
    list.borderType = .bezelBorder
    stack.addFullWidth(list)
    list.heightAnchor.constraint(equalToConstant: 400).isActive = true

    spinner.style = .spinning
    spinner.controlSize = .small
    spinner.isDisplayedWhenStopped = false
    let importButton = NovaUI.button("导入插件…") { [weak self] _ in self?.choose() }
    let deleteButton = NovaUI.button("删除") { [weak self] _ in self?.confirmDelete() }
    let folder = NovaUI.button("打开插件文件夹") { _ in
      try? FileManager.default.createDirectory(at: NovaPluginStore.userDir, withIntermediateDirectories: true)
      NSWorkspace.shared.open(NovaPluginStore.userDir)
    }
    self.importButton = importButton
    self.deleteButton = deleteButton
    stack.addFullWidth(NovaUI.hstack([importButton, deleteButton, spinner, checking, NovaUI.spacer(), folder], alignment: .centerY))

    stack.addFullWidth(messageScroll)
    messageHeight = messageScroll.heightAnchor.constraint(equalToConstant: 0)
    messageHeight?.isActive = true
    messageScroll.isHidden = true

    refresh()
    // @Published 在改值之前发通知：下一轮主线程再读，连着改几个值也只刷新一次。
    store.objectWillChange.sink { [weak self] _ in self?.scheduleRefresh() }.store(in: &subscriptions)
    // 正在用的插件关不掉：换辅助码编译中、编完，「正在使用」跟着变。进度每 0.1 秒一次，不跟。
    let builder = NovaAuxBuilder.shared
    builder.$running.dropFirst().sink { [weak self] _ in self?.scheduleRefresh() }.store(in: &subscriptions)
    builder.$target.dropFirst().sink { [weak self] _ in self?.scheduleRefresh() }.store(in: &subscriptions)
    for name in [NovaOptions.changed, NovaAux.changed, NovaPluginStore.didChange] {
      observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        self?.scheduleRefresh()
      })
    }
  }

  private func scheduleRefresh() {
    guard !scheduled else { return }
    scheduled = true
    DispatchQueue.main.async {
      self.scheduled = false
      self.refresh()
    }
  }

  private func refresh() {
    let plugins = store.plugins
    var rows = [Row]()
    let knownTypes: Set<String> = ["shuangpin", "table", "aux", "dict", "theme", "keymap", "phrase", "hook", "algebra"]
    let alwaysShow: Set<String> = ["双拼方案", "形码方案", "辅助码", "词库"]
    let groups: [(String, [NovaPlugin])] = [
      ("双拼方案", plugins.filter { $0.type == "shuangpin" }),
      ("形码方案", plugins.filter { $0.type == "table" }),
      ("辅助码", plugins.filter { $0.type == "aux" }),
      ("词库", plugins.filter { $0.type == "dict" }),
      ("主题", plugins.filter { $0.type == "theme" }),
      ("键位映射", plugins.filter { $0.type == "keymap" }),
      ("短语", plugins.filter { $0.type == "phrase" }),
      ("规则", plugins.filter { $0.type == "algebra" }),
      ("Lua 钩子", plugins.filter { $0.type == "hook" }),
      ("其他", plugins.filter { !knownTypes.contains($0.type) })
    ]
    for (title, items) in groups where !items.isEmpty || alwaysShow.contains(title) {
      rows.append(.header(title))
      rows += items.map { .plugin($0) }
    }
    // 行的内容没变（只是别的设置变了）就不重载列表：重载要重新算每一行的高度。
    let signature = rows.map(Self.signature)
    if signature != shownSignature {
      shownSignature = signature
      self.rows = rows
      table.reloadData()
    }
    let key = selectedKey
    if let key, let index = rows.firstIndex(where: { if case .plugin(let plugin) = $0 { plugin.key == key } else { false } }) {
      table.selectRowIndexes([index], byExtendingSelection: false)
    } else {
      selectedKey = nil
      table.deselectAll(nil)
    }
    updateControls()
  }

  private func updateControls() {
    importButton?.isEnabled = !store.importing
    deleteButton?.isEnabled = selected.map { !$0.builtin } == true && pendingDelete == nil
    checking.isHidden = !store.importing
    if store.importing { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    let text = store.message ?? ""
    // 选中过的文字在字段编辑器里：先收起，不然改了 stringValue 还显示旧的。
    if message.currentEditor() != nil { message.abortEditing() }
    if message.stringValue != text { message.stringValue = text }
    message.textColor = store.messageIsError ? .systemRed : .secondaryLabelColor
    let height = text.isEmpty ? 0 : min(ceil(message.fittingSize.height), 90)
    if messageScroll.isHidden != text.isEmpty || messageHeight?.constant != height {
      messageScroll.isHidden = text.isEmpty
      messageHeight?.constant = height
      refit()
    }
  }

  // MARK: 列表

  func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

  func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
    if case .header = rows[row] { return true }
    return false
  }

  func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
    if case .plugin = rows[row] { return true }
    return false
  }

  func tableViewSelectionDidChange(_ notification: Notification) {
    let row = table.selectedRow
    if row >= 0, case .plugin(let plugin) = rows[row] { selectedKey = plugin.key } else { selectedKey = nil }
    updateControls()
  }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    switch rows[row] {
    case .header(let title):
      let cell = NSTableCellView()
      let label = NovaUI.label(title, font: NovaUI.headlineFont, color: .secondaryLabelColor)
      label.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(label)
      NSLayoutConstraint.activate([
        label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
        label.topAnchor.constraint(equalTo: cell.topAnchor, constant: 12),
        label.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -4)
      ])
      return cell
    case .plugin(let plugin):
      return cell(plugin)
    }
  }

  private func cell(_ plugin: NovaPlugin) -> NSView {
    let inUse = plugin.usable && store.inUse(plugin)
    let small = NovaUI.captionFont
    var title: [NSView] = [NovaUI.label(plugin.name, font: NovaUI.headlineFont),
                           NovaUI.label(plugin.builtin ? "内置" : plugin.overrides ? "已导入，替换内置" : "已导入",
                                        font: small, color: .secondaryLabelColor)]
    if !plugin.version.isEmpty { title.append(NovaUI.label(plugin.version, font: small, color: .secondaryLabelColor)) }
    var lines: [NSView] = [NovaUI.hstack(title, spacing: 6),
                           NovaUI.label("作者：\(plugin.author)　许可：\(plugin.license)", font: small, color: .secondaryLabelColor)]
    if !plugin.source.isEmpty {
      let source = NovaUI.wrapping("来源：\(plugin.source)", width: Self.textWidth, font: small)
      source.maximumNumberOfLines = 2
      source.lineBreakMode = .byTruncatingTail
      lines.append(source)
    }
    if inUse { lines.append(NovaUI.label("正在使用，先在「输入方式」里换一个再关", font: small, color: .secondaryLabelColor)) }
    lines += plugin.problems.map { NovaUI.wrapping($0, width: Self.textWidth, font: small, color: .systemRed) }

    let toggle = NSSwitch()
    toggle.controlSize = .small
    toggle.state = inUse || store.isEnabled(plugin) ? .on : .off
    toggle.isEnabled = !inUse && plugin.usable
    toggle.onAction { [weak self] control in
      let on = (control as? NSSwitch)?.state == .on
      // 正在用的关不掉：setEnabled 返回 false 时按实际状态重画。
      if !(self?.store.setEnabled(plugin, on) ?? false) { self?.scheduleRefresh() }
    }
    let row = NovaUI.hstack([NovaUI.vstack(lines, spacing: 3), NovaUI.spacer(), toggle], spacing: 14, alignment: .centerY)
    row.translatesAutoresizingMaskIntoConstraints = false
    let cell = NSTableCellView()
    cell.addSubview(row)
    NSLayoutConstraint.activate([
      row.topAnchor.constraint(equalTo: cell.topAnchor, constant: 8),
      row.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -8),
      row.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
      row.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8)
    ])
    return cell
  }

  // MARK: 导入、删除

  private func confirmDelete() {
    guard pendingDelete == nil, let plugin = selected, !plugin.builtin, let window = view.window else { return }
    pendingDelete = plugin
    updateControls()
    let alert = NSAlert()
    alert.messageText = "删除插件「\(plugin.name)」？"
    alert.informativeText = plugin.overrides ? "删除后回到内置的同名方案。" : "正在用它的话，会换回自然码。"
    alert.addButton(withTitle: "删除").hasDestructiveAction = true
    alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
    alert.beginSheetModal(for: window) { [weak self] response in
      guard let self else { return }
      self.pendingDelete = nil
      if response == .alertFirstButtonReturn {
        self.store.delete(plugin)
        self.selectedKey = nil
      }
      self.scheduleRefresh()
    }
  }

  private func choose() {
    let panel = NSOpenPanel()
    panel.title = "导入插件"
    panel.message = "选 .novaplugin 文件，或者解开后的插件文件夹。"
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = true
    panel.allowedContentTypes = [UTType(filenameExtension: "novaplugin"), .zip, .folder].compactMap { $0 }
    NSApp.activate(ignoringOtherApps: true)
    guard panel.runModal() == .OK else { return }
    for url in panel.urls { store.importPlugin(url) }
  }
}
