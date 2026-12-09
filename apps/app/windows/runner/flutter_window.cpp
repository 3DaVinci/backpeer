#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool hidden)
    : project_(project), hidden_(hidden) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Значок создаётся до первого кадра: при `--hidden` окно не показывается,
  // а значок должен появиться сразу.
  tray_ = std::make_unique<Tray>(GetHandle());
  tray_->Attach(flutter_controller_->engine()->messenger());
  if (hidden_) {
    // Показать значок некому — при входе приложение не нужно: фоновые
    // процессы работают службами.
    if (!tray_->available()) PostQuitMessage(0);
  } else {
    flutter_controller_->engine()->SetNextFrameCallback([this]() {
      this->Show();
    });
  }

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending: без него при
  // `--hidden` Dart может не получить первый кадр и не обновит значок.
  // It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  // Значок убирается до уничтожения окна: его обработчик — это окно.
  tray_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Закрытие окна при значке только прячет его: работа идёт в фоновых
  // процессах, а значок остаётся (задача 5.6.2).
  if (tray_ && message == WM_CLOSE && tray_->available()) {
    ShowWindow(hwnd, SW_HIDE);
    return 0;
  }
  if (tray_ && message == kTrayQuitMessage) {
    // Сначала убираем значок, затем закрываем окно: обработчик значка —
    // это окно, и значок не должен пережить его.
    tray_.reset();
    DestroyWindow(hwnd);
    return 0;
  }
  if (tray_) {
    if (message == kTrayMessage) {
      tray_->OnMessage(wparam, lparam);
      return 0;
    }
    if (message != 0 && message == tray_->taskbar_created_message()) {
      tray_->ReAdd();
      return 0;
    }
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
