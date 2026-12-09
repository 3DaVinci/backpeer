import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    // Со значком приложение живёт без окна: его можно открыть из строки
    // меню. Без значка закрытие окна завершает приложение.
    return !mainWindowTrayAvailable
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  /// Щелчок по значку в Dock при спрятанном окне снова показывает окно.
  override func applicationShouldHandleReopen(
    _ sender: NSApplication, hasVisibleWindows flag: Bool
  ) -> Bool {
    if !flag {
      mainWindow?.showWindow()
    }
    return true
  }

  private var mainWindow: MainFlutterWindow? {
    NSApp.windows.first { $0 is MainFlutterWindow } as? MainFlutterWindow
  }

  private var mainWindowTrayAvailable: Bool {
    mainWindow?.tray?.available == true
  }
}
