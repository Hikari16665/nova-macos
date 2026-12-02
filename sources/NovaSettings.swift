//
//  NovaSettings.swift
//  Squirrel
//
//  Nova 的设置面板：输入方式、开关、使用说明、高级（设置文件夹、重新加载）。Rime 的方案选单不再露出来（Nova 只有一个方案），
//  原来放在选单里的开关都在这里改。
//
//  面板里的选择记在 UserDefaults，是唯一的来源：每个会话建好时、面板里改了之后，都按它设 Rime 的选项
//  （SquirrelInputController.applyNovaOptions）。第一次切到 Nova 时自动打开面板，先选输入方式。
//  高级用户照旧可以在用户目录里写 nova.custom.yaml，「重新加载设置」之后生效。
//

import AppKit
import SwiftUI

enum NovaOptions {
  static let changed = Notification.Name("NovaOptionsChanged")
  private static let layoutKey = "NovaLayout"
  private static let chosenKey = "NovaLayoutChosen"

  // 输入方式：双拼方案都是插件（NovaPluginStore，内置的和导入的），只列开着的和正在用的（「插件」页里开关）。
  // 全拼是 Nova 自己的，总列出来，排在自然码、小鹤、微软、搜狗后面。
  // 设给 Rime 的是开关 zrm、quanpin 和会话属性 nova_layout（插件 id），见 all、properties。
  static let quanpin = (id: "quanpin", name: "全拼", hint: "可以只打声母，没打完也出候选")
  // 旧版的单选开关。lua 还认它们，这里一律设成关，免得和 nova_layout 打架。
  private static let legacyLayouts = ["flypy", "mspy", "sogou"]

  static var layouts: [(id: String, name: String, hint: String)] {
    let current = layout
    var list = NovaPluginStore.shared.choices("shuangpin", current: current)
      .map { (id: $0.id, name: $0.name, hint: $0.description) }
    if current == "zrm" && !list.contains(where: { $0.id == "zrm" }) {
      list.insert((id: "zrm", name: "自然码双拼", hint: "Nova 的原生方案"), at: 0)
    }
    let classic = ["zrm", "flypy", "mspy", "sogou"]
    let at = (list.lastIndex { classic.contains($0.id) }).map { $0 + 1 } ?? list.count
    list.insert(quanpin, at: at)
    return list
  }

  // 面板里的开关：Rime 选项名、说明。
  static let toggles: [(id: String, name: String)] = [
    ("full_shape", "全角字符"),
    ("ascii_punct", "中文状态下用英文标点"),
    ("english", "中英混输：打英文单词出英文（github、readme）"),
    ("quanpin_partial", "全拼补全：没打完也出候选"),
    ("sp_abbrev", "双拼简拼：只打一个声母也出字（l 出「了」，句末的 l 也算）"),
    ("last_alts", "始终列出最后一个词的备选：数字键直接选，不用先移过去"),
    ("fuzzy_zcs", "模糊音：平翘舌（zh/z、ch/c、sh/s）"),
    ("fuzzy_nasal", "模糊音：前后鼻音（an/ang、en/eng、in/ing、ian/iang、uan/uang）"),
    ("fuzzy_nl", "模糊音：n/l"),
    ("fuzzy_fh", "模糊音：f/h"),
    ("fuzzy_rl", "模糊音：r/l")
  ]

  // 只用来分组显示；模糊音和全拼补全都默认关，用户在设置里打开。
  private static let fuzzyToggles: Set<String> = ["fuzzy_zcs", "fuzzy_nasal", "fuzzy_nl", "fuzzy_fh", "fuzzy_rl"]

  static func isFuzzy(_ id: String) -> Bool { fuzzyToggles.contains(id) }

  /// 存着的打法，不管插件还在不在。
  static var storedLayout: String { UserDefaults.standard.string(forKey: layoutKey) ?? "zrm" }

  /// 现在的打法：存着的那个插件没了（删掉了、文件坏了）时用自然码。
  static var layout: String {
    get {
      let id = storedLayout
      if id == "zrm" || id == quanpin.id || NovaPluginStore.shared.plugin(id, type: "shuangpin") != nil { return id }
      return "zrm"
    }
    set {
      UserDefaults.standard.set(newValue, forKey: layoutKey)
      UserDefaults.standard.set(true, forKey: chosenKey)
      NotificationCenter.default.post(name: changed, object: nil)
    }
  }

  static var layoutChosen: Bool { UserDefaults.standard.bool(forKey: chosenKey) }

  // 没设过时默认开的开关。其余没设过就是关。
  private static let defaultOn: Set<String> = ["english"]

  static func toggle(_ id: String) -> Bool {
    let key = "NovaOption.\(id)"
    guard UserDefaults.standard.object(forKey: key) != nil else { return defaultOn.contains(id) }
    return UserDefaults.standard.bool(forKey: key)
  }

  static func setToggle(_ id: String, _ value: Bool) {
    UserDefaults.standard.set(value, forKey: "NovaOption.\(id)")
    NotificationCenter.default.post(name: changed, object: nil)
  }

  // 候选里的光标移动：每个动作从几组键里选一组，存在 NovaHotkey.<动作>，设给 Rime 的是 kb_<动作>_<预设>，
  // 见 lua/nova_hotkeys.lua。不提供 Control+←/→：macOS 用它切桌面。
  struct HotkeyAction {
    let id: String
    let name: String
    let presets: [(id: String, name: String)]
    let fallback: String
    // lua 认的全部预设（包括这里不提供的），没选的都设成假，Rime 才不会用 lua 里的默认。
    let rimePresets: [String]
  }

  static let hotkeyActions: [HotkeyAction] = [
    HotkeyAction(id: "letter", name: "移一个字母",
                 presets: [("plain", "← →"), ("alt", "⌥← ⌥→"), ("shift", "⇧← ⇧→")],
                 fallback: "plain", rimePresets: ["plain", "alt", "ctrl", "shift"]),
    HotkeyAction(id: "syllable", name: "移一个音节",
                 presets: [("plain", "← →"), ("alt", "⌥← ⌥→"), ("shift", "⇧← ⇧→")],
                 fallback: "alt", rimePresets: ["plain", "alt", "ctrl", "shift"]),
    HotkeyAction(id: "focus", name: "移到后一个 / 前一个词",
                 presets: [("tab", "Tab ⇧Tab"), ("plain", "→ ←"), ("alt", "⌥→ ⌥←"), ("shift", "⇧→ ⇧←")],
                 fallback: "tab", rimePresets: ["tab", "shift", "alt", "ctrl", "plain"]),
    HotkeyAction(id: "resize", name: "候选列中词组切分调整",
                 presets: [("brackets", "[ ]"), ("comma", ", .（这时 , . 不翻页）")],
                 fallback: "brackets", rimePresets: ["brackets", "comma", "shift"])
  ]

  // 几组方向键之间会撞：plain、alt、shift 是同一组键时不能分给两个动作。
  static func hotkey(_ action: String) -> String {
    guard let item = hotkeyActions.first(where: { $0.id == action }) else { return "" }
    let saved = UserDefaults.standard.string(forKey: "NovaHotkey.\(action)") ?? ""
    return item.presets.contains { $0.id == saved } ? saved : item.fallback
  }

  // 被别的动作占着时返回那个动作的名字，不改。
  @discardableResult
  static func setHotkey(_ action: String, _ preset: String) -> String? {
    if let other = hotkeyActions.first(where: { $0.id != action && hotkey($0.id) == preset }) {
      return other.name
    }
    UserDefaults.standard.set(preset, forKey: "NovaHotkey.\(action)")
    NotificationCenter.default.post(name: changed, object: nil)
    return nil
  }

  static func hotkeyName(_ action: String, _ preset: String) -> String {
    hotkeyActions.first { $0.id == action }?.presets.first { $0.id == preset }?.name ?? preset
  }

  // 要设给 Rime 的所有选项。单选组每一项都设，选中的为真。
  static var all: [(String, Bool)] {
    let current = layout
    let keys = hotkeyActions.flatMap { item in
      let chosen = hotkey(item.id)
      return item.rimePresets.map { ("kb_\(item.id)_\($0)", $0 == chosen) }
    }
    let layoutOptions = [("zrm", current == "zrm"), (quanpin.id, current == quanpin.id)] + legacyLayouts.map { ($0, false) }
    return layoutOptions + toggles.map { ($0.id, toggle($0.id)) } + keys
  }

  // 要设给 Rime 的会话属性：nova_layout 是双拼插件的 id（lua/nova_quanpin.lua 按它读 plugins/<id>/keys.tsv），
  // nova_layout_dir 是校验过的那份插件的文件夹（以 / 结尾，自然码、全拼时为空），
  // nova_plugins_gen 变了说明插件导入、删除过，lua 重读表。
  static var properties: [(String, String)] {
    let current = layout
    let dir = NovaPluginStore.shared.plugin(current, type: "shuangpin").map { $0.url.path + "/" } ?? ""
    return [("nova_layout", current), ("nova_layout_dir", current == "zrm" || current == quanpin.id ? "" : dir),
            ("nova_plugins_gen", String(NovaPluginStore.generation))]
  }
}

final class NovaSettingsWindow: NSObject, NSWindowDelegate {
  static let shared = NovaSettingsWindow()
  private var window: NSWindow?

  func show(tab: NovaSettingsView.Tab = .layout) {
    if window == nil {
      let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 520),
                            styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
      window.title = "Nova 设置"
      window.isReleasedWhenClosed = false
      window.delegate = self
      window.level = .floating
      self.window = window
    }
    let host = NSHostingView(rootView: NovaSettingsView(tab: tab))
    // 窗口大小由 fit(pageHeight:) 管，不让 SwiftUI 按内容去改窗口的最小/最大尺寸。
    host.sizingOptions = []
    window?.contentView = host
    window?.center()
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
  }

  /// 按当前页的内容高度调整窗口：顶边不动，最高到屏幕可用高度（再留点边），超出的在页内滚动。
  /// 切页时 SwiftUI 排版要走好几轮，每轮都报一次高度（文字换行前后会变）。
  /// 只记最后一次，等这一轮事件处理完再改窗口，一次切页只改一次。
  private var pendingHeight: CGFloat?

  func fit(pageHeight: CGFloat) {
    guard window != nil, pageHeight > 0 else { return }
    let scheduled = pendingHeight != nil
    pendingHeight = pageHeight
    if !scheduled { DispatchQueue.main.async { self.applyPendingHeight() } }
  }

  private func applyPendingHeight() {
    guard let window, let pageHeight = pendingHeight else { return }
    pendingHeight = nil
    let screen = (window.screen ?? NSScreen.main)?.visibleFrame.height ?? 800
    let height = min(max(NovaSettingsView.headerHeight + ceil(pageHeight), 260), min(760, screen - 60))
    let target = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 600, height: height))
    guard abs(target.height - window.frame.height) >= 1 else { return }
    var frame = window.frame
    frame.origin.y += frame.height - target.height
    frame.size = target.size
    // 不用 setFrame(_:display:animate: true)：它在主线程上同步跑完整段动画，动画期间界面卡住，
    // 而且每一帧都要让 SwiftUI 重新排版。改用 animator：动画交给系统合成，主线程不等。
    guard window.isVisible else { window.setFrame(frame, display: true); return }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.15
      context.allowsImplicitAnimation = true
      window.animator().setFrame(frame, display: true)
    }
  }

  // 第一次打开时没选就关掉，不算选过：以前这里会把默认的自然码记成「已选」，
  // 习惯全拼的用户直接关掉窗口后就一直在用双拼，打 nihao 出「你哈」还不知道为什么。
  // 现在关掉不记，Nova 下次启动（重新登录、重新加载）后第一次切过来会再问一次；同一次运行里不重复弹。
  func windowWillClose(_ notification: Notification) {}
}

struct NovaSettingsView: View {
  enum Tab: Hashable { case layout, options, appearance, plugins, help, advanced, about }
  @State var tab: Tab

  private static let titles: [(Tab, String)] = [
    (.layout, "输入方式"), (.options, "选项"), (.appearance, "外观"), (.plugins, "插件"),
    (.help, "使用说明"), (.advanced, "高级"), (.about, "关于")]

  /// 顶部页签栏（含分隔线）的高度，窗口按「页签栏 + 当前页内容」定高。
  static let headerHeight: CGFloat = 49
  /// 「插件」页的列表自己滚动，这一页用固定高度。
  static let pluginsHeight: CGFloat = 500

  // 不用 TabView：macOS 26 起它把页签画进工具栏，页签一多就收进右上角的「»」菜单，
  // 用户看不到有哪些页。改成固定在顶部的分段控件，七个页签始终全部显示。
  // 窗口高度跟着当前页的内容走（NovaSettingsWindow.fit），太长时页内滚动；
  // 页签栏不在滚动区里，切页时位置不变。以前窗口固定 600×560，内容比窗口高时会把页签栏顶上去。
  var body: some View {
    VStack(spacing: 0) {
      Picker("", selection: $tab) {
        ForEach(Self.titles, id: \.0) { item in Text(item.1).tag(item.0) }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .fixedSize()
      .frame(maxWidth: .infinity)
      .frame(height: Self.headerHeight - 1)
      Divider()
      if tab == .plugins {
        page.padding(16).frame(height: Self.pluginsHeight, alignment: .top)
      } else {
        ScrollView {
          page.padding(16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(GeometryReader { Color.clear.preference(key: PageHeightKey.self, value: $0.size.height) })
        }
      }
    }
    .frame(width: 600)
    .frame(maxHeight: .infinity, alignment: .top)
    .onPreferenceChange(PageHeightKey.self) { height in
      if tab != .plugins { NovaSettingsWindow.shared.fit(pageHeight: height) }
    }
    .onChange(of: tab) { if $0 == .plugins { NovaSettingsWindow.shared.fit(pageHeight: Self.pluginsHeight) } }
    .onAppear { if tab == .plugins { NovaSettingsWindow.shared.fit(pageHeight: Self.pluginsHeight) } }
  }

  @ViewBuilder private var page: some View {
    switch tab {
    case .layout: LayoutTab(tab: $tab)
    case .options: OptionsTab()
    case .appearance: NovaAppearanceTab()
    case .plugins: NovaPluginsTab()
    case .help: HelpTab()
    case .advanced: AdvancedTab()
    case .about: AboutTab()
    }
  }
}

private struct PageHeightKey: PreferenceKey {
  static var defaultValue: CGFloat = 0
  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

// 输入方式：打法（开着的双拼插件和全拼）、辅助码（开着的辅助码插件），更多方案在「插件」页打开。
// 两个列表跟着插件的导入、删除、开关刷新（NovaPluginStore 是 ObservableObject）。
private struct LayoutTab: View {
  @Binding var tab: NovaSettingsView.Tab
  @ObservedObject private var store = NovaPluginStore.shared
  @State private var layout = NovaOptions.layout
  private let firstRun = !NovaOptions.layoutChosen

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if firstRun {
        Text("欢迎使用 Nova").font(.title2).bold()
        Text("先选你习惯的打法。以后随时可以在菜单栏的 Nova 菜单 → 设置里改。")
          .foregroundColor(.secondary)
      }
      Text("打法").font(.headline)
      ScrollView {
        Picker("", selection: $layout) {
          ForEach(NovaOptions.layouts, id: \.id) { item in
            HStack {
              Text(item.name)
              if !item.hint.isEmpty { Text(item.hint).foregroundColor(.secondary) }
            }.tag(item.id)
          }
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      // 方案少时按行数定高，多了再滚动。
      .frame(height: min(CGFloat(NovaOptions.layouts.count) * 22 + 4, firstRun ? 150 : 200))
      .onChange(of: layout) { NovaOptions.layout = $0 }
      .onReceive(NotificationCenter.default.publisher(for: NovaOptions.changed)) { _ in layout = NovaOptions.layout }
      Text("试一下：选好后打「你好世界」。双拼和全拼学到的词互通，切换不会丢。键位记不住时，菜单栏的 Nova 菜单里有「双拼键位图」。")
        .foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
      Divider()
      NovaAuxSection()
      Divider()
      HStack {
        Button("管理插件…") { tab = .plugins }
        Text("更多方案在「插件」页打开").foregroundColor(.secondary)
      }
      Spacer()
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(8)
  }

}

// 双拼键位图窗口（issue #31）：从菜单栏 Nova 菜单的「双拼键位图」打开，浮在最前，换方案时跟着变。
// 不放在设置里：设置是改选项的地方，键位图是打字时对照着看的。
final class NovaKeymapWindow: NSObject {
  static let shared = NovaKeymapWindow()
  private var panel: NSPanel?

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
    if panel == nil {
      let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 200),
                          styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
      panel.title = "双拼键位图"
      panel.isReleasedWhenClosed = false
      panel.level = .floating
      panel.hidesOnDeactivate = false
      let host = NSHostingView(rootView: NovaKeymapPanelView())
      panel.contentView = host
      panel.setContentSize(host.fittingSize)
      panel.center()
      self.panel = panel
    }
    NSApp.activate(ignoringOtherApps: true)
    panel?.makeKeyAndOrderFront(nil)
  }
}

private struct NovaKeymapPanelView: View {
  @State private var current = NovaKeymapWindow.current

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let current {
        Text(current.name).font(.headline)
        NovaKeymapView(map: current.map)
        Text("键名旁的蓝字是这个键上的声母（和键名相同的不写），下面是韵母。")
          .font(.system(size: 11)).foregroundColor(.secondary)
      } else {
        Text("现在用的是全拼，没有键位图。").foregroundColor(.secondary)
      }
    }
    .padding(16)
    .fixedSize()
    .onReceive(NotificationCenter.default.publisher(for: NovaOptions.changed)) { _ in current = NovaKeymapWindow.current }
  }
}

// 双拼键位图（issue #31）：键名旁边是这个键上的声母（只画和键名不同的，如 v 上的 zh），下面是韵母。
// 零声母音节的写法单独列一行。; 键只在方案用到它时画。
private struct NovaKeymapView: View {
  let map: NovaKeymap
  private static let rows = ["qwertyuiop", "asdfghjkl;", "zxcvbnm"]

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      ForEach(Array(Self.rows.enumerated()), id: \.offset) { index, row in
        HStack(spacing: 3) {
          ForEach(row.map(String.init).filter { $0 != ";" || map.semicolon }, id: \.self) { key($0) }
        }
        .padding(.leading, CGFloat(index) * 14)
      }
      if !map.zero.isEmpty {
        Text("零声母：" + map.zero.map { "\($0.syllable) \($0.keys.joined(separator: "/"))" }.joined(separator: " · "))
          .font(.system(size: 11)).foregroundColor(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 2)
      }
    }
  }

  private func key(_ key: String) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .firstTextBaseline, spacing: 3) {
        Text(key.uppercased()).font(.system(size: 11, weight: .semibold))
        Text((map.initials[key] ?? []).joined(separator: " "))
          .font(.system(size: 10.5, weight: .semibold)).foregroundColor(.accentColor)
      }
      Text((map.finals[key] ?? []).joined(separator: " "))
        .font(.system(size: 9.5)).lineSpacing(-2).lineLimit(2).minimumScaleFactor(0.8)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 4).padding(.vertical, 3)
    .frame(width: 50, height: 42, alignment: .topLeading)
    .background(RoundedRectangle(cornerRadius: 5).fill(Color(NSColor.controlBackgroundColor)))
    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.35), lineWidth: 0.5))
  }
}

private struct OptionsTab: View {
  @State private var values = Dictionary(uniqueKeysWithValues: NovaOptions.toggles.map { ($0.id, NovaOptions.toggle($0.id)) })

  var body: some View {
      VStack(alignment: .leading, spacing: 12) {
        ForEach(NovaOptions.toggles.indices, id: \.self) { index in
          if NovaOptions.isFuzzy(NovaOptions.toggles[index].id)
            && (index == 0 || !NovaOptions.isFuzzy(NovaOptions.toggles[index - 1].id)) {
            Text("模糊音（全拼）").font(.headline).padding(.top, 4)
          }
          Toggle(NovaOptions.toggles[index].name, isOn: Binding(
            get: { values[NovaOptions.toggles[index].id] ?? false },
            set: {
              values[NovaOptions.toggles[index].id] = $0
              NovaOptions.setToggle(NovaOptions.toggles[index].id, $0)
            }))
        }
        Divider()
        NovaHotkeySection()
        Divider()
        Text("中英切换：单按 Shift。").foregroundColor(.secondary)
        Divider()
        NovaFrontendSection()
        Spacer()
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(8)
  }
}

// 候选里的光标移动：每个动作一个下拉菜单。两个动作不能用同一组键，被占着的选项变灰，
// 选了也不生效并提示。
private struct NovaHotkeySection: View {
  @State private var chosen = Dictionary(uniqueKeysWithValues: NovaOptions.hotkeyActions.map { ($0.id, NovaOptions.hotkey($0.id)) })
  @State private var warning = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("候选里的光标移动").font(.headline)
      ForEach(NovaOptions.hotkeyActions, id: \.id) { action in
        HStack {
          Text(action.name).frame(width: 190, alignment: .leading)
          NovaPopUp(items: action.presets.map { preset in
            (preset.id, preset.name,
             !NovaOptions.hotkeyActions.contains { $0.id != action.id && chosen[$0.id] == preset.id })
          }, selection: chosen[action.id] ?? action.fallback) { preset in
            if let other = NovaOptions.setHotkey(action.id, preset) {
              warning = "「\(NovaOptions.hotkeyName(action.id, preset))」已经用于「\(other)」，先给那一项换一组键。"
            } else {
              warning = ""
            }
            chosen[action.id] = NovaOptions.hotkey(action.id)
          }
          .frame(width: 220)
        }
      }
      if !warning.isEmpty { Text(warning).foregroundColor(.orange) }
      Text("光标停在拼音中间时，删字母、补字母都会按新拼音重新出字。")
        .foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
    }
  }
}

// 定宽下拉菜单。SwiftUI 的 Picker 按最长的选项定宽，几行对不齐，所以用 NSPopUpButton。
// items 是 (id, 显示名, 可选)，被别的动作占着的项变灰。
private struct NovaPopUp: NSViewRepresentable {
  let items: [(id: String, name: String, enabled: Bool)]
  let selection: String
  let onChange: (String) -> Void

  func makeNSView(context: Context) -> NSPopUpButton {
    let button = NSPopUpButton(frame: .zero, pullsDown: false)
    button.autoenablesItems = false
    button.target = context.coordinator
    button.action = #selector(Coordinator.changed(_:))
    return button
  }

  func updateNSView(_ button: NSPopUpButton, context: Context) {
    context.coordinator.parent = self
    button.removeAllItems()
    for item in items {
      button.addItem(withTitle: item.name)
      button.lastItem?.representedObject = item.id
      button.lastItem?.isEnabled = item.enabled || item.id == selection
    }
    if let index = items.firstIndex(where: { $0.id == selection }) { button.selectItem(at: index) }
  }

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  final class Coordinator: NSObject {
    var parent: NovaPopUp
    init(_ parent: NovaPopUp) { self.parent = parent }
    @objc func changed(_ button: NSPopUpButton) {
      guard let id = button.selectedItem?.representedObject as? String else { return }
      parent.onChange(id)
    }
  }
}

private struct HelpTab: View {
  private let sections: [(String, [(String, String)])] = [
    ("打字", [
      ("整句", "连着打，空格整句上屏。输入框里是首选整句，面板里是原始字母。"),
      ("没打完的音节", "全拼在设置 → 选项打开「全拼补全」后，可以只打一半：m、muq、zhon 都出候选，空格直接上屏补全结果。"),
      ("双拼简拼", "双拼在设置 → 选项打开「双拼简拼」后，单打一个声母也出字：l 出「了」，小鹤 iifjl 出「吃饭了」。再打一个键就变回完整音节。"),
      ("模糊音", "全拼支持平翘舌、前后鼻音、n/l、f/h、r/l，在设置 → 选项里可以打开。"),
      ("中英切换", "单按 Shift。以大写字母开头直接打英文。"),
      ("邮箱、网址", "照常打 abc@qq.com、www.x.cn，整段原样上屏。")
    ]),
    ("改错", [
      ("橙色、紫色的词", "紫色是 Nova 替你改过的词，橙色多是打错了键。备选在下面，按数字改；; 等于 1。"),
      ("最后一个词的备选", "在设置 → 选项打开「始终列出最后一个词的备选」后，正在打的最后一个词下面总有备选，数字键选它；这时橙色、紫色的词不再列备选，按 Tab 移过去改。"),
      ("移到某个词", "←/→ 逐个字母，⌥←/⌥→ 按音节跳，Tab 往后跳一个词，Shift+Tab 往前。焦点词是黄底。这些键可以在「选项」里换。"),
      ("换焦点词", "↓/↑ 换成下一个、上一个备选；-/= 或滚轮翻页。"),
      ("切分错了", "焦点词上按 [ 让出最后一个字给右边，按 ] 把右边第一个字并进来（可在「选项」里换成 , .）。"),
      ("打错键", "编码不成立时，卡住的那段显示成橙色字母，备选是改一个键后的写法。"),
      ("删掉学错的词", "焦点词上按 Shift+Delete 或 Control+K。")
    ]),
    ("快捷输入", [
      ("日期、时间、星期", "orq、osj、oxq"),
      ("表情", "obq"),
      ("符号", "o 加类别名，如 ofh、osx、ojt；也可以打 /fh、/sx。")
    ]),
    ("辅助码", [
      ("筛同音字", "音节后面打两个大写字母（形码），在同音字里筛出想要的字；也可以先按 ` 再打两个小写字母。"),
      ("全拼也能用", "全拼打完整个音节再接辅助码：niRE、ni`re 都是「你」。双拼也一样。"),
      ("换辅助码", "默认自然码形码，在「输入方式」页换。虎码、五笔、汉心等先在「插件」页打开，也可以导入别的。")
    ]),
    ("插件", [
      ("打开、关掉", "「插件」页里每个双拼方案、辅助码都有开关，打开的才出现在「输入方式」里。正在用的关不掉。"),
      ("导入", "双击 .novaplugin 文件，或在「插件」页点「导入插件…」。插件只含码表，不带程序。")
    ]),
    ("反馈问题", [
      ("导出日志", "设置 → 高级 →「导出日志」，桌面上会多一个「Nova-日志-日期.zip」，提 GitHub issue 时附上。"),
      ("zip 里有什么", "最近 7 天的日志（部署、加载、报错），和一份 info.txt：Nova 和 macOS 版本、芯片、内存、显示器、深浅色、双拼方案和各项设置、输入法状态。"),
      ("会抹掉的", "日志里出现的词和编码、家目录路径、机器名和用户名、installation id。"),
      ("不导出的", "用户词库、nova_picked、nova_pairs 和用户文件夹里的其他文件；按键和上屏的文字本来就不进日志。发之前可以先解压看一遍。")
    ]),
    ("颜色", [
      ("蓝", "有把握"),
      ("橙", "没把握，多在打错键时出现"),
      ("紫", "Nova 结合上下文改过的词，值得看一眼"),
      ("绿", "你选过的词，还能再改"),
      ("黄底", "当前焦点")
    ])
  ]

  var body: some View {
      VStack(alignment: .leading, spacing: 16) {
        // 使用引导：一步步带着打一遍（NovaGuideLauncher.swift）。
        HStack {
          Button("使用引导…") { NovaGuideLauncher.open() }
          Text("跟着例子亲手打一遍：整句、改错、辅助码、符号。").foregroundColor(.secondary)
        }
        ForEach(sections, id: \.0) { section in
          VStack(alignment: .leading, spacing: 6) {
            Text(section.0).font(.headline)
            ForEach(section.1, id: \.0) { row in
              HStack(alignment: .top, spacing: 12) {
                Text(row.0).frame(width: 110, alignment: .leading).foregroundColor(.secondary)
                Text(row.1).fixedSize(horizontal: false, vertical: true)
              }
            }
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(8)
  }
}

private struct AdvancedTab: View {
  @State private var exporting = false
  @State private var exportMessage = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      GroupBox("自定义") {
        VStack(alignment: .leading, spacing: 8) {
          Text("设置文件夹里的 nova.custom.yaml 可以覆盖方案的任何设置，nova_phrases.txt 是自定义短语。改完点「重新加载设置」。")
            .fixedSize(horizontal: false, vertical: true).foregroundColor(.secondary)
          HStack {
            Button("打开设置文件夹") { NSWorkspace.shared.open(SquirrelApp.userDir) }
            Button("重新加载设置") { NSApp.squirrelAppDelegate.deploy() }
            Button("打开日志") { NSWorkspace.shared.open(SquirrelApp.logDir) }
          }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
      }
      GroupBox("反馈问题") {
        VStack(alignment: .leading, spacing: 8) {
          Text("把最近 7 天的日志和系统信息（版本、显示器、各项设置）打成一个 zip 放到桌面。日志里出现的词、家目录路径和机器名会被抹掉；用户词库和打过的字不导出。发之前可以先解压看一遍。")
            .fixedSize(horizontal: false, vertical: true).foregroundColor(.secondary)
          HStack {
            Button("导出日志") { exportLogs() }.disabled(exporting)
          }
          if !exportMessage.isEmpty {
            Text(exportMessage).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
          }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
      }
      Spacer()
    }
    .padding(8)
  }

  // 日志一般只有几百 KB，直接在主线程做（要读 NSScreen），按钮按下到出结果不到一秒。
  private func exportLogs() {
    exporting = true
    defer { exporting = false }
    do {
      let result = try NovaLogExport.export()
      NSWorkspace.shared.activateFileViewerSelecting([result.zip])
      exportMessage = "已导出到桌面：\(result.zip.lastPathComponent)。提 GitHub issue 时把它拖进去作附件。"
    } catch {
      exportMessage = error.localizedDescription
    }
  }
}

// 关于（issue #32）：版本、链接、QQ 群、许可、致谢。Nova 自己不联网，也不检查更新：这里只有链接，
// 点了由浏览器打开；查新版本用 nova-update 脚本。
private struct AboutTab: View {
  private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
  private static let qq = "1130358110"
  private let links: [(name: String, url: String, note: String)] = [
    ("nova-macos", "https://github.com/nova-ime/nova-macos", "macOS 版：源码、下载、提问题"),
    ("nova-windows", "https://github.com/nova-ime/nova-windows", "Windows 版"),
    ("nova-update", "https://github.com/nova-ime/nova-update", "检查和下载新版本的脚本"),
    ("nova-model", "https://github.com/nova-ime/nova-model", "GPT-2 模型")
  ]
  private let credits: [(name: String, url: String, note: String)] = [
    ("Rime / librime", "https://github.com/rime/librime", "输入法引擎"),
    ("鼠须管", "https://github.com/rime/squirrel", "macOS 前端，Nova 从 1.1.2 分叉"),
    ("万象拼音", "https://github.com/amzxyz/rime-wanxiang", "词库和辅助码（CC-BY-4.0）"),
    ("uer/gpt2-chinese-cluecorpussmall", "https://huggingface.co/uer/gpt2-chinese-cluecorpussmall", "GPT-2 的初始模型"),
    ("ggml", "https://github.com/ggml-org/ggml", "在本机运行模型（MIT）"),
    ("jieba", "https://github.com/fxsjy/jieba", "分词词表（MIT）"),
    ("魔然", "https://github.com/rimeinn/rime-moran", "default.yaml 的底子"),
    ("雾凇拼音", "https://github.com/iDvel/rime-ice", "搜狗双拼键位、英文词库（GPL-3.0）")
  ]
  @State private var copied = false

  var body: some View {
      VStack(alignment: .leading, spacing: 14) {
        HStack(alignment: .center, spacing: 12) {
          Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 48, height: 48)
          VStack(alignment: .leading, spacing: 2) {
            Text("Nova 输入法").font(.title2).bold()
            Text("版本 \(version)").foregroundColor(.secondary).textSelection(.enabled)
          }
        }
        VStack(alignment: .leading, spacing: 4) {
          Text("更新").font(.headline)
          Text("Nova 不联网，也不会自己检查更新。想看有没有新版本，运行 nova-update 脚本，或者打开下载页。")
            .fixedSize(horizontal: false, vertical: true)
          HStack(spacing: 16) {
            Link("nova-update", destination: URL(string: "https://github.com/nova-ime/nova-update")!)
            Link("下载页（Releases）", destination: URL(string: "https://github.com/nova-ime/nova-macos/releases/latest")!)
          }
        }
        VStack(alignment: .leading, spacing: 4) {
          Text("链接").font(.headline)
          ForEach(links, id: \.name) { row($0) }
        }
        VStack(alignment: .leading, spacing: 4) {
          Text("交流").font(.headline)
          HStack(spacing: 8) {
            Text("QQ 群").frame(width: 230, alignment: .leading)
            Text(Self.qq).textSelection(.enabled)
            Button(copied ? "已复制" : "复制") {
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(Self.qq, forType: .string)
              copied = true
            }
          }
        }
        VStack(alignment: .leading, spacing: 4) {
          Text("许可").font(.headline)
          HStack(spacing: 4) {
            Text("Nova 以 GPL-3.0 发布，")
            Link("许可全文", destination: URL(string: "https://github.com/nova-ime/nova-macos/blob/master/LICENSE.txt")!)
          }
        }
        VStack(alignment: .leading, spacing: 4) {
          Text("致谢").font(.headline)
          ForEach(credits, id: \.name) { row($0) }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(8)
  }

  private func row(_ item: (name: String, url: String, note: String)) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Link(item.name, destination: URL(string: item.url)!)
        .frame(width: 230, alignment: .leading).lineLimit(1)
      Text(item.note).foregroundColor(.secondary)
    }
  }
}
