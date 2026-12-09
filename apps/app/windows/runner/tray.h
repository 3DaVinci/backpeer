#ifndef RUNNER_TRAY_H_
#define RUNNER_TRAY_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <shellapi.h>

#include <map>
#include <memory>
#include <string>
#include <vector>

// Сообщение от значка в трее (Windows): нажатия и всплывающее меню.
constexpr UINT kTrayMessage = WM_APP + 1;
// Просьба значка завершить приложение: обрабатывается окном, а не значком,
// чтобы не удалять значок внутри его же обработчика.
constexpr UINT kTrayQuitMessage = WM_APP + 2;

// Значок в трее (задача 5.6.2) на Windows: Shell_NotifyIcon и своё меню.
// Канал `fs/tray` тот же, что на Linux: `available` и `update`
// {icon, title, label, items}; `label` в панели задач не показывается —
// скорость видна в подсказке и в меню. «Открыть окно» и «Завершить
// приложение» значок выполняет сам, остальные пункты уходят в Dart
// событием `action`.
class Tray {
 public:
  explicit Tray(HWND window);
  ~Tray();

  Tray(const Tray&) = delete;
  Tray& operator=(const Tray&) = delete;

  // Канал для движка; зовётся из FlutterWindow::OnCreate.
  void Attach(flutter::BinaryMessenger* messenger);

  bool available() const { return added_; }

  // Обработка kTrayMessage из оконной процедуры.
  void OnMessage(WPARAM wparam, LPARAM lparam);

  // Проводник перезапустился (TaskbarCreated) — значок надо добавить снова.
  void ReAdd();

  // Сообщение TaskbarCreated, зарегистрированное в системе.
  UINT taskbar_created_message() const { return taskbar_created_; }

  // Убирает значок; зовётся из деструктора и при завершении приложения.
  void Remove();

 private:
  struct Entry {
    std::string id;
    std::wstring label;
    bool enabled = true;
    bool separator = false;
  };

  void OnMethodCall(const flutter::MethodCall<flutter::EncodableValue>& call,
                    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                        result);
  void ApplyState(const flutter::EncodableValue& args);
  void SetIcon(const std::string& name);
  void SetTooltip(const std::wstring& title);
  void ShowMenu();
  void Invoke(const std::string& id);
  void UpdateData();
  HICON LoadTrayIcon(const std::wstring& name);

  HWND window_;
  bool added_ = false;
  bool menu_open_ = false;
  UINT taskbar_created_ = 0;
  NOTIFYICONDATAW data_{};
  HICON icon_ = nullptr;
  std::wstring icon_name_;
  std::map<std::wstring, HICON> icons_;
  std::vector<Entry> entries_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_TRAY_H_
