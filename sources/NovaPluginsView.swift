//
//  NovaPluginsView.swift
//  Squirrel
//
//  插件在 app 里的一面：列出、导入、删除（NovaPluginStore），设置的「插件」页，
//  和老用户的一次性迁移（打法、辅助码的选择换成插件 id）。格式和校验见 NovaPlugins.swift、docs/plugins.md。
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class NovaPluginStore: ObservableObject {
  static let shared = NovaPluginStore()
  private static let generationKey = "NovaPluginsGen"

  static var builtinDir: URL? { Bundle.main.sharedSupportURL?.appendingPathComponent("plugins", isDirectory: true) }
  static var userDir: URL { SquirrelApp.userDir.appendingPathComponent("plugins", isDirectory: true) }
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

  /// 能用的插件（有问题的不算），按设置里的顺序。
  func usable(_ type: String) -> [NovaPlugin] { plugins.filter { $0.type == type && $0.usable } }

  func plugin(_ id: String, type: String) -> NovaPlugin? { usable(type).first { $0.id == id } }

  private func changed() {
    UserDefaults.standard.set(Self.generation + 1, forKey: Self.generationKey)
    reload()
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
    changed()
    message = "已删除「\(plugin.name)」。"
    messageIsError = false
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

// MARK: - 升级迁移

enum NovaPluginMigration {
  private static let doneKey = "NovaPluginsMigrated"

  /// 内置方案改成插件之前，打法存的是 zrm、flypy、mspy、sogou、quanpin，和插件 id 同名，原样保留；
  /// 辅助码存的是 zrm、flypy、moqi，换成 aux- 开头的插件 id（双拼和辅助码的插件共用一个 id 空间，
  /// 小鹤、自然码两边都有）。只做一次，做完记一个标记。词库的生成标记（NovaAuxStamp）不动：表的内容没变。
  static func run() {
    let defaults = UserDefaults.standard
    guard !defaults.bool(forKey: doneKey) else { return }
    let auxIDs = ["zrm": "aux-zrm", "flypy": "aux-flypy", "moqi": "aux-moqi"]
    if let old = defaults.string(forKey: "NovaAux"), let id = auxIDs[old] {
      defaults.set(id, forKey: "NovaAux")
    }
    defaults.set(true, forKey: doneKey)
  }
}

// MARK: - 设置的「插件」页

struct NovaPluginsTab: View {
  @ObservedObject private var store = NovaPluginStore.shared
  @State private var selection: String?

  private var selected: NovaPlugin? { store.plugins.first { $0.key == selection } }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("插件只含码表数据（双拼方案、辅助码），不带程序。导入的插件放在设置文件夹的 plugins 里，和内置的同名时用导入的。")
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
        Button("删除") { confirmDelete() }.disabled(selected == nil || selected?.builtin == true)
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
          Text(message)
            .foregroundColor(store.messageIsError ? .red : .secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
        .frame(maxHeight: 90)
      }
    }
    .padding(8)
    .onAppear { store.reload() }
  }

  private func section(_ title: String, _ items: [NovaPlugin]) -> some View {
    Section(title) {
      ForEach(items, id: \.key) { plugin in
        row(plugin).tag(plugin.key)
      }
    }
  }

  private func row(_ plugin: NovaPlugin) -> some View {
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
      ForEach(plugin.problems, id: \.self) { problem in
        Text(problem).font(.caption).foregroundColor(.red).fixedSize(horizontal: false, vertical: true)
      }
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

  private func confirmDelete() {
    guard let plugin = selected, !plugin.builtin else { return }
    let alert = NSAlert()
    alert.messageText = "删除插件「\(plugin.name)」？"
    alert.informativeText = plugin.overrides ? "删除后回到内置的同名方案。" : "正在用它的话，会换回自然码。"
    alert.addButton(withTitle: "删除")
    alert.addButton(withTitle: "取消")
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    store.delete(plugin)
    selection = nil
  }
}
