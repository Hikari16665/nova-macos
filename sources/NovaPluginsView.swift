//
//  NovaPluginsView.swift
//  Squirrel
//
//  插件在 app 里的一面：列出、导入、删除、开关（NovaPluginStore）和设置的「插件」页。
//  格式、校验、开关的默认值和老用户的迁移见 NovaPlugins.swift、docs/plugins.md。
//

import AppKit
import SwiftUI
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
    case "shuangpin": return NovaOptions.layout == plugin.id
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
    return true
  }

  private func changed() {
    UserDefaults.standard.set(Self.generation + 1, forKey: Self.generationKey)
    reload()
    NotificationCenter.default.post(name: Self.didChange, object: nil)
    NotificationCenter.default.post(name: NovaOptions.changed, object: nil)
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
    if plugin.type == "shuangpin" && NovaOptions.storedLayout == plugin.id && self.plugin(plugin.id, type: "shuangpin") == nil {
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

struct NovaPluginsTab: View {
  @ObservedObject private var store = NovaPluginStore.shared
  @ObservedObject private var builder = NovaAuxBuilder.shared
  @State private var selection: String?
  /// 等确认删除的插件。用 SwiftUI 的 alert：在设置窗口上弹成 sheet，一次只有一个；
  /// NSAlert.runModal 在输入法进程里不会到最前面，点几下就叠几个。
  @State private var pendingDelete: NovaPlugin?

  private var selected: NovaPlugin? { store.plugins.first { $0.key == selection } }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("插件只含码表数据（双拼方案、辅助码），不带程序。打开的插件出现在「输入方式」里。导入的插件放在设置文件夹的 plugins 里，和内置的同名时用导入的。")
        .foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
      List(selection: $selection) {
        section("双拼方案", store.plugins.filter { $0.type == "shuangpin" })
        section("辅助码", store.plugins.filter { $0.type == "aux" })
        let other = store.plugins.filter { $0.type != "shuangpin" && $0.type != "aux" }
        if !other.isEmpty { section("其他", other) }
      }
      .frame(minHeight: 260)
      HStack {
        Button("导入插件…") { choose() }.disabled(store.importing)
        Button("删除") { pendingDelete = selected }
          .disabled(selected == nil || selected?.builtin == true || pendingDelete != nil)
        if store.importing {
          ProgressView().controlSize(.small)
          Text("正在校验…").foregroundColor(.secondary)
        }
        Spacer()
        Button("打开插件文件夹") {
          try? FileManager.default.createDirectory(at: NovaPluginStore.userDir, withIntermediateDirectories: true)
          NSWorkspace.shared.open(NovaPluginStore.userDir)
        }
      }
      if let message = store.message {
        ScrollView {
          // 用 AppKit 的 NSTextField：SwiftUI 可选中的 Text 在 macOS 上内容变了不重绘（删除后还显示「已导入…」）。
          StatusLabel(text: message, isError: store.messageIsError)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 90)
      }
    }
    .padding(8)
    .onAppear { store.reload() }
    .alert("删除插件「\(pendingDelete?.name ?? "")」？", isPresented: Binding(
      get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
    ), presenting: pendingDelete) { plugin in
      Button("删除", role: .destructive) {
        store.delete(plugin)
        selection = nil
        pendingDelete = nil
      }
      Button("取消", role: .cancel) { pendingDelete = nil }
    } message: { plugin in
      Text(plugin.overrides ? "删除后回到内置的同名方案。" : "正在用它的话，会换回自然码。")
    }
  }

  private func section(_ title: String, _ items: [NovaPlugin]) -> some View {
    Section(title) {
      ForEach(items, id: \.key) { plugin in
        row(plugin).tag(plugin.key)
      }
    }
  }

  private func row(_ plugin: NovaPlugin) -> some View {
    let inUse = plugin.usable && store.inUse(plugin)
    return HStack(alignment: .top, spacing: 10) {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(plugin.name).bold()
          Text(plugin.builtin ? "内置" : plugin.overrides ? "已导入，替换内置" : "已导入")
            .font(.caption).foregroundColor(.secondary)
          if !plugin.version.isEmpty { Text(plugin.version).font(.caption).foregroundColor(.secondary) }
        }
        Text("作者：\(plugin.author)　许可：\(plugin.license)").font(.caption).foregroundColor(.secondary)
        if !plugin.source.isEmpty {
          Text("来源：\(plugin.source)").font(.caption).foregroundColor(.secondary).lineLimit(2)
        }
        if inUse {
          Text("正在使用，先在「输入方式」里换一个再关").font(.caption).foregroundColor(.secondary)
        }
        ForEach(plugin.problems, id: \.self) { problem in
          Text(problem).font(.caption).foregroundColor(.red).fixedSize(horizontal: false, vertical: true)
        }
      }
      Spacer()
      Toggle("", isOn: Binding(get: { inUse || store.isEnabled(plugin) }, set: { store.setEnabled(plugin, $0) }))
        .toggleStyle(.switch)
        .labelsHidden()
        .disabled(inUse || !plugin.usable)
    }
    .padding(.vertical, 2)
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

/// 插件页底部的状态行：可选中、可换行，每次更新都直接改 stringValue。
private struct StatusLabel: NSViewRepresentable {
  let text: String
  let isError: Bool

  func makeNSView(context: Context) -> NSTextField {
    let field = NSTextField(wrappingLabelWithString: text)
    field.isSelectable = true
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return field
  }

  func updateNSView(_ field: NSTextField, context: Context) {
    if field.stringValue != text { field.stringValue = text }
    field.textColor = isError ? .systemRed : .secondaryLabelColor
  }
}
