import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow, NSWindowDelegate {
  private(set) var flutterViewController: FlutterViewController!
  private(set) var tray: TrayController?

  // `--hidden`: запуск при входе — только значок в строке меню.
  private let startHidden = CommandLine.arguments.contains("--hidden")

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.flutterViewController = flutterViewController
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // Пока значок не создан, окно прозрачно: при `--hidden` оно не должно
    // мелькнуть до того, как мы его спрячем.
    if startHidden {
      self.alphaValue = 0
    }

    super.awakeFromNib()
    self.delegate = self

    self.tray = TrayController(
      window: self, controller: flutterViewController)
    if startHidden {
      if self.tray?.available == true {
        self.orderOut(nil)
        self.alphaValue = 1
        // Окно могло быть показано уже после awakeFromNib; прячем ещё раз.
        DispatchQueue.main.async { [weak self] in
          self?.orderOut(nil)
        }
      } else {
        // Значка нет — при входе приложение не нужно: фоновые процессы
        // работают службами. Завершаем после запуска приложения.
        DispatchQueue.main.async {
          NSApp.terminate(nil)
        }
      }
    }
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    guard tray?.available == true else { return true }
    // Со значком закрытие окна только прячет его: работа идёт в фоновых
    // процессах, а значок остаётся (задача 5.6.2).
    sender.orderOut(nil)
    return false
  }

  func showWindow() {
    alphaValue = 1
    if isMiniaturized {
      deminiaturize(nil)
    }
    makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
}

private struct TrayEntry {
  let id: String
  let label: String
  let enabled: Bool
  let separator: Bool
}

/// Значок в строке меню macOS: тот же канал `fs/tray`, что на Linux и
/// Windows. Состояние — символ SF Symbols, скорость — подпись рядом со
/// значком, подсказка — полный текст, меню — строки служб и пункты.
final class TrayController: NSObject {
  private static let symbols: [String: String] = [
    "backpeer-tray": "checkmark.circle",
    "backpeer-tray-active": "arrow.up.arrow.down.circle",
    "backpeer-tray-attention": "exclamationmark.triangle",
    "backpeer-tray-paused": "pause.circle",
  ]

  private let window: MainFlutterWindow
  private let statusItem: NSStatusItem
  private let channel: FlutterMethodChannel
  private var entries: [TrayEntry] = []
  private var menuItems: [NSMenuItem] = []
  private var currentIcon = ""

  var available: Bool { statusItem.button != nil }

  init(window: MainFlutterWindow, controller: FlutterViewController) {
    self.window = window
    self.statusItem = NSStatusBar.system.statusItem(
      withLength: NSStatusItem.variableLength)
    self.channel = FlutterMethodChannel(
      name: "fs/tray",
      binaryMessenger: controller.engine.binaryMessenger)
    super.init()

    guard let button = statusItem.button else { return }
    button.imagePosition = .imageLeading
    button.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    setIcon("backpeer-tray")
    button.toolTip = "Backpeer"
    rebuildMenu([
      TrayEntry(id: "open", label: "Backpeer", enabled: true, separator: false)
    ])
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  private func handle(
    _ call: FlutterMethodCall, result: @escaping FlutterResult
  ) {
    switch call.method {
    case "available":
      result(available)
    case "update":
      if let args = call.arguments as? [String: Any] {
        apply(args)
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func apply(_ args: [String: Any]) {
    if let label = args["label"] as? String {
      statusItem.button?.title = label
    }
    if let title = args["title"] as? String {
      statusItem.button?.toolTip = title
    }
    if let icon = args["icon"] as? String {
      setIcon(icon)
    }
    let rawItems = args["items"] as? [[String: Any]] ?? []
    let next = rawItems.compactMap { raw -> TrayEntry? in
      guard let id = raw["id"] as? String else { return nil }
      if id == "-" {
        return TrayEntry(id: "-", label: "", enabled: true, separator: true)
      }
      guard let label = raw["label"] as? String else { return nil }
      return TrayEntry(
        id: id, label: label, enabled: (raw["enabled"] as? Bool) ?? true,
        separator: false)
    }
    updateMenu(next)
  }

  private func setIcon(_ name: String) {
    guard name != currentIcon, statusItem.button != nil else { return }
    let symbol = Self.symbols[name] ?? "checkmark.circle"
    guard let image = NSImage(
      systemSymbolName: symbol, accessibilityDescription: "Backpeer")
    else { return }
    image.isTemplate = true
    statusItem.button?.image = image
    currentIcon = name
  }

  /// Подписи меняются каждые пару секунд (скорость) — обновляем их на
  /// месте, чтобы не пересоздавать открытое меню.
  private func updateMenu(_ next: [TrayEntry]) {
    let same = entries.count == next.count && zip(entries, next).allSatisfy {
      pair in
      pair.0.id == pair.1.id &&
        pair.0.separator == pair.1.separator &&
        pair.0.enabled == pair.1.enabled
    }
    if same {
      for (index, entry) in next.enumerated() where !entry.separator {
        menuItems[index].title = entry.label
        menuItems[index].isEnabled = entry.enabled
      }
      entries = next
      return
    }
    rebuildMenu(next)
  }

  private func rebuildMenu(_ next: [TrayEntry]) {
    let menu = NSMenu()
    menu.autoenablesItems = false
    menuItems = next.map { entry in
      if entry.separator {
        return NSMenuItem.separator()
      }
      let item = NSMenuItem(
        title: entry.label, action: #selector(onItem(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = entry.id
      item.isEnabled = entry.enabled
      return item
    }
    for item in menuItems {
      menu.addItem(item)
    }
    statusItem.menu = menu
    entries = next
  }

  @objc private func onItem(_ sender: NSMenuItem) {
    guard let id = sender.representedObject as? String else { return }
    switch id {
    case "open":
      window.showWindow()
    case "quit":
      // Завершается только интерфейс: агент и хранитель — службы ОС.
      NSApp.terminate(nil)
    default:
      channel.invokeMethod("action", arguments: id)
    }
  }
}
