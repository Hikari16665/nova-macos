//
//  InputSource.swift
//  Squirrel
//
//  Created by Leo Liu on 5/10/24.
//

import Foundation
import InputMethodKit

final class SquirrelInstaller {
  enum InputMode: String, CaseIterable {
    static let primary = Self.hans
    case hans = "im.nova.inputmethod.NovaSquirrel.Hans"
    case hant = "im.nova.inputmethod.NovaSquirrel.Hant"
  }
  // 每次都重新读：注册、启用之后列表会变，缓存会让后面的核对看到旧状态。
  private var inputSources: [String: TISInputSource] {
    var inputSources = [String: TISInputSource]()
    let sourceList = TISCreateInputSourceList(nil, true).takeRetainedValue() as! [TISInputSource]
    for inputSource in sourceList {
      let sourceIDRef = TISGetInputSourceProperty(inputSource, kTISPropertyInputSourceID)
      guard let sourceID = unsafeBitCast(sourceIDRef, to: CFString?.self) as String? else { continue }
      // print("[DEBUG] Examining input source: \(sourceID)")
      inputSources[sourceID] = inputSource
    }
    return inputSources
  }

  func enabledModes() -> [InputMode] {
    var enabledModes = Set<InputMode>()
    for (mode, inputSource) in getInputSource(modes: InputMode.allCases) {
      if let enabled = getBool(for: inputSource, key: kTISPropertyInputSourceIsEnabled), enabled {
        enabledModes.insert(mode)
      }
      if enabledModes.count == InputMode.allCases.count {
        break
      }
    }
    return Array(enabledModes)
  }

  @discardableResult
  func register() -> Bool {
    // 每次都按当前路径重新登记，不因为 ID 已经登记过就跳过：
    // 换了安装位置（比如从 ~/Library 搬到 /Library）时，系统还记着旧路径，Nova 会选不上。
    // 重复登记同一路径没有副作用。
    let status = TISRegisterInputSource(SquirrelApp.appDir as CFURL)
    if status == noErr {
      print("Registered input source from \(SquirrelApp.appDir)")
    } else {
      print("Register input source failed (\(status)) from \(SquirrelApp.appDir)")
    }
    return status == noErr
  }

  // 系统输入法列表里有没有 Nova（任一模式）。
  func isListed() -> Bool {
    !getInputSource(modes: InputMode.allCases).isEmpty
  }

  // 每一行即时追加到日志目录的 nova-install.log，「导出日志」会带上；进程中途被杀也不丢。
  static func installLog(_ message: String) {
    let url = SquirrelApp.logDir.appending(component: "nova-install.log")
    try? FileManager.default.createDirectory(at: SquirrelApp.logDir, withIntermediateDirectories: true)
    let stamp = ISO8601DateFormatter().string(from: Date())
    let line = "\(stamp) \(message)\n"
    print(message)
    if let handle = try? FileHandle(forWritingTo: url) {
      handle.seekToEndOfFile()
      handle.write(Data(line.utf8))
      try? handle.close()
    } else {
      try? line.write(to: url, atomically: true, encoding: .utf8)
    }
  }

  // 安装包装完后的收尾（postinstall 在用户会话里放到后台跑）。
  // Installer.app 在 postinstall 之后还会登记 bundle、通知系统更新，这之后 Nova 可能从输入法列表里掉出去（#29）；
  // 命令行的 installer 没有这两步，所以 sudo installer 装不出这个问题。
  // 做法：等几秒补一次；安装器还开着就等它退出后再补一次。每次都核对列表里有没有 Nova，没有就重试。
  func finishInstall() {
    let log = Self.installLog
    func attempt(select: Bool) {
      for round in 1...4 {
        let registered = register()
        enable()
        if select { self.select() }
        Thread.sleep(forTimeInterval: 2)
        let listed = isListed()
        log("round \(round): register=\(registered) listed=\(listed) prefs=\(self.inEnabledPrefs()) enabled=\(enabledModes().map { $0.rawValue })")
        if listed && !enabledModes().isEmpty { return }
      }
    }
    log("finish-install start, listed=\(isListed())")
    Thread.sleep(forTimeInterval: 5)
    attempt(select: true)
    var waited = 0
    while Self.installerRunning() && waited < 900 {
      Thread.sleep(forTimeInterval: 1)
      waited += 1
    }
    Thread.sleep(forTimeInterval: 1)
    let listed = isListed()
    log("installer gone after \(waited)s, listed=\(listed)")
    // 只在 Nova 又掉了时才重新选中，免得用户已经切到别的输入法又被切回来。
    attempt(select: !listed)
    log("finish-install done, listed=\(isListed())")
  }

  // 用户的已启用输入法设置里有没有 Nova。第三方输入法记在 com.apple.inputsources 的
  // AppleEnabledThirdPartyInputSources（macOS 26 实测），旧系统可能记在 com.apple.HIToolbox 的 AppleEnabledInputSources，两处都看。
  // 不能只看 TIS 的 enabled 属性：刚装好、还没重新登录时，Nova 不在设置里也可能报 enabled=1。
  func inEnabledPrefs() -> Bool {
    let places = [("com.apple.inputsources", "AppleEnabledThirdPartyInputSources"),
                  ("com.apple.HIToolbox", "AppleEnabledInputSources")]
    for (domain, key) in places {
      CFPreferencesAppSynchronize(domain as CFString)
      guard let list = CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? [[String: Any]] else { continue }
      let found = list.contains { entry in
        entry.values.contains { ($0 as? String)?.hasPrefix("im.nova.inputmethod.NovaSquirrel") == true }
      }
      if found { return true }
    }
    return false
  }

  // 安装后第一次登录时跑一次（postinstall 放的一次性 LaunchAgent）。
  // macOS 要重新登录后才认新装的输入法；只注销不会自动把 Nova 加进列表，这里替用户加上并选中。
  // 结果追加到 nova-install.log。
  func loginSetup() {
    let log = Self.installLog
    log("login-setup start, prefs=\(inEnabledPrefs()) listed=\(isListed())")
    // 下面选中 Nova 以后、引导打开之前，别的 app 里第一次切到 Nova 不弹选打法的窗口（引导会问）。
    UserDefaults.standard.set(Date(), forKey: NovaGuideLauncher.openingKey)
    Thread.sleep(forTimeInterval: 3)
    for round in 1...6 {
      let registered = register()
      if !inEnabledPrefs() {
        // enable() 看到 TIS 报 enabled=1 会跳过，这里直接调；还不行就先关再开，逼系统写进设置。
        for (_, source) in getInputSource(modes: [.primary]) {
          var status = TISEnableInputSource(source)
          if round > 2 && !inEnabledPrefs() {
            TISDisableInputSource(source)
            status = TISEnableInputSource(source)
          }
          log("round \(round): enable status=\(status)")
        }
      }
      select()
      Thread.sleep(forTimeInterval: 2)
      let prefs = inEnabledPrefs()
      log("round \(round): register=\(registered) prefs=\(prefs) current=\(Self.currentInputSourceID() ?? "?")")
      if prefs { break }
    }
    log("login-setup done, prefs=\(inEnabledPrefs())")
    // 选好 Nova 以后打开使用引导：新装打开全部，升级只看新功能（NovaGuideLauncher.swift）。
    NovaGuideLauncher.afterLoginSetup(log: log)
  }

  // Installer.app 或命令行 installer 还在跑。
  static func installerRunning() -> Bool {
    // 按完整路径匹配：只认 -x 名字会误中别的 App 自带的同名进程（比如 Sparkle 的 Installer.xpc），一直等到超时。
    for path in ["^/System/Library/CoreServices/Installer.app/Contents/MacOS/Installer", "^/usr/sbin/installer"] {
      let task = Process()
      task.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
      task.arguments = ["-f", path]
      task.standardOutput = FileHandle.nullDevice
      task.standardError = FileHandle.nullDevice
      guard (try? task.run()) != nil else { continue }
      task.waitUntilExit()
      if task.terminationStatus == 0 { return true }
    }
    return false
  }

  func enable(modes: [InputMode] = []) {
    let enabledInputModes = enabledModes()
    if !enabledInputModes.isEmpty && modes.isEmpty {
      print("User already enabled Squirrel method(s): \(enabledInputModes.map { $0.rawValue })")
      // keep user's manually enabled input modes.
      return
    }
    let modesToEnable = modes.isEmpty ? [.primary] : modes
    for (mode, inputSource) in getInputSource(modes: modesToEnable) {
      if let enabled = getBool(for: inputSource, key: kTISPropertyInputSourceIsEnabled), !enabled {
        let error = TISEnableInputSource(inputSource)
        print("Enable \(error == noErr ? "succeeds" : "fails") for input source: \(mode.rawValue)")
      }
    }
  }

  func select(mode: InputMode? = nil) {
    let enabledInputModes = enabledModes()
    let modeToSelect = mode ?? .primary
    if !enabledInputModes.contains(modeToSelect) {
      if mode != nil {
        enable(modes: [modeToSelect])
      } else {
        print("Default method not enabled yet: \(modeToSelect.rawValue)")
        return
      }
    }
    for (mode, inputSource) in getInputSource(modes: [modeToSelect]) {
      if let enabled = getBool(for: inputSource, key: kTISPropertyInputSourceIsEnabled),
         let selectable = getBool(for: inputSource, key: kTISPropertyInputSourceIsSelectCapable),
         let selected = getBool(for: inputSource, key: kTISPropertyInputSourceIsSelected),
         enabled && selectable && !selected {
        let error = TISSelectInputSource(inputSource)
        print("Selection \(error == noErr ? "succeeds" : "fails") for input source: \(mode.rawValue)")
      } else {
        print("Failed to select \(mode.rawValue)")
      }
    }
  }

  static func currentInputSourceID() -> String? {
    let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
    let idRef = TISGetInputSourceProperty(source, kTISPropertyInputSourceID)
    return unsafeBitCast(idRef, to: CFString?.self) as String?
  }

  func disable(modes: [InputMode] = []) {
    let modesToDisable = modes.isEmpty ? InputMode.allCases : modes
    for (mode, inputSource) in getInputSource(modes: modesToDisable) {
      if let enabled = getBool(for: inputSource, key: kTISPropertyInputSourceIsEnabled), enabled {
        let error = TISDisableInputSource(inputSource)
        print("Disable \(error == noErr ? "succeeds" : "fails") for input source: \(mode.rawValue)")
      }
    }
  }

  private func getInputSource(modes: [InputMode]) -> [InputMode: TISInputSource] {
    var matchingSources = [InputMode: TISInputSource]()
    for mode in modes {
      if let inputSource = inputSources[mode.rawValue] {
        matchingSources[mode] = inputSource
      }
    }
    return matchingSources
  }

  private func getBool(for inputSource: TISInputSource, key: CFString!) -> Bool? {
    let enabledRef = TISGetInputSourceProperty(inputSource, key)
    guard let enabled = unsafeBitCast(enabledRef, to: CFBoolean?.self) else { return nil }
    return CFBooleanGetValue(enabled)
  }
}
