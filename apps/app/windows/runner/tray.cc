#include "tray.h"

#include <algorithm>
#include <cwchar>
#include <utility>

namespace {

std::wstring Widen(const std::string& text) {
  if (text.empty()) return std::wstring();
  const int size = MultiByteToWideChar(CP_UTF8, 0, text.data(),
                                       static_cast<int>(text.size()), nullptr, 0);
  if (size <= 0) return std::wstring();
  std::wstring result(static_cast<size_t>(size), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                      result.data(), size);
  return result;
}

const flutter::EncodableValue* Find(const flutter::EncodableMap& map,
                                    const char* key) {
  const auto it = map.find(flutter::EncodableValue(std::string(key)));
  return it == map.end() ? nullptr : &it->second;
}

}  // namespace

Tray::Tray(HWND window) : window_(window) {
  data_.cbSize = sizeof(NOTIFYICONDATAW);
  data_.hWnd = window_;
  data_.uID = 1;
  data_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  data_.uCallbackMessage = kTrayMessage;
  const wchar_t* title = L"Backpeer";
  std::wmemcpy(data_.szTip, title, std::wcslen(title));
  data_.szTip[std::wcslen(title)] = L'\0';
  icon_ = LoadTrayIcon(L"backpeer-tray");
  data_.hIcon = icon_;
  added_ = Shell_NotifyIconW(NIM_ADD, &data_) != FALSE;
  taskbar_created_ = RegisterWindowMessageW(L"TaskbarCreated");
}

Tray::~Tray() {
  Remove();
  for (const auto& item : icons_) {
    DestroyIcon(item.second);
  }
}

void Tray::Attach(flutter::BinaryMessenger* messenger) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "fs/tray", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) { OnMethodCall(call, std::move(result)); });
}

void Tray::OnMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (call.method_name() == "available") {
    // Проводник мог запуститься позже приложения — пробуем добавить значок
    // ещё раз, прежде чем сказать, что его нет.
    if (!added_) ReAdd();
    result->Success(flutter::EncodableValue(added_));
    return;
  }
  if (call.method_name() == "update") {
    if (const auto* args = call.arguments()) ApplyState(*args);
    result->Success();
    return;
  }
  result->NotImplemented();
}

void Tray::ApplyState(const flutter::EncodableValue& args) {
  const auto* map = std::get_if<flutter::EncodableMap>(&args);
  if (map == nullptr) return;

  if (const auto* value = Find(*map, "icon")) {
    if (const auto* name = std::get_if<std::string>(value)) SetIcon(*name);
  }
  if (const auto* value = Find(*map, "title")) {
    if (const auto* title = std::get_if<std::string>(value)) {
      SetTooltip(Widen(*title));
    }
  }

  if (const auto* value = Find(*map, "items")) {
    if (const auto* list = std::get_if<flutter::EncodableList>(value)) {
      std::vector<Entry> entries;
      entries.reserve(list->size());
      for (const auto& item : *list) {
        const auto* fields = std::get_if<flutter::EncodableMap>(&item);
        if (fields == nullptr) continue;
        Entry entry;
        if (const auto* id = Find(*fields, "id")) {
          if (const auto* text = std::get_if<std::string>(id)) entry.id = *text;
        }
        if (entry.id.empty()) continue;
        entry.separator = entry.id == "-";
        if (!entry.separator) {
          if (const auto* label = Find(*fields, "label")) {
            if (const auto* text = std::get_if<std::string>(label)) {
              entry.label = Widen(*text);
            }
          }
          if (const auto* enabled = Find(*fields, "enabled")) {
            if (const auto* flag = std::get_if<bool>(enabled)) {
              entry.enabled = *flag;
            }
          }
        }
        entries.push_back(std::move(entry));
      }
      entries_ = std::move(entries);
    }
  }
}

void Tray::SetIcon(const std::string& name) {
  const std::wstring wide = Widen(name);
  if (wide == icon_name_) return;
  HICON icon = LoadTrayIcon(wide);
  if (icon == nullptr) return;
  icon_ = icon;
  icon_name_ = wide;
  data_.hIcon = icon_;
  UpdateData();
}

void Tray::SetTooltip(const std::wstring& title) {
  const size_t max = sizeof(data_.szTip) / sizeof(wchar_t) - 1;
  const size_t size = std::min(title.size(), max);
  std::wmemcpy(data_.szTip, title.c_str(), size);
  data_.szTip[size] = L'\0';
  UpdateData();
}

void Tray::UpdateData() {
  if (!added_) return;
  data_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  Shell_NotifyIconW(NIM_MODIFY, &data_);
}

void Tray::ReAdd() {
  data_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  added_ = Shell_NotifyIconW(NIM_ADD, &data_) != FALSE;
}

void Tray::Remove() {
  if (!added_) return;
  Shell_NotifyIconW(NIM_DELETE, &data_);
  added_ = false;
}

void Tray::OnMessage(WPARAM wparam, LPARAM lparam) {
  (void)wparam;
  if (!added_) return;
  switch (LOWORD(lparam)) {
    case WM_LBUTTONUP:
    case WM_LBUTTONDBLCLK:
      ShowWindow(window_, SW_SHOWNORMAL);
      SetForegroundWindow(window_);
      break;
    case WM_RBUTTONUP:
    case WM_CONTEXTMENU:
      ShowMenu();
      break;
    default:
      break;
  }
}

void Tray::ShowMenu() {
  if (menu_open_) return;
  menu_open_ = true;
  HMENU menu = CreatePopupMenu();
  if (menu == nullptr) {
    menu_open_ = false;
    return;
  }
  std::map<UINT, std::string> actions;
  UINT command = 1;
  for (const auto& entry : entries_) {
    if (entry.separator) {
      AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
      actions[command++] = "-";
      continue;
    }
    const UINT flags = static_cast<UINT>(MF_STRING) |
                       (entry.enabled ? 0U : static_cast<UINT>(MF_GRAYED));
    AppendMenuW(menu, flags, command, entry.label.c_str());
    actions[command++] = entry.id;
  }
  if (entries_.empty()) {
    AppendMenuW(menu, MF_STRING, command, L"Backpeer");
    actions[command] = "open";
  }

  // Без SetForegroundWindow меню не закрывается по щелчку мимо него.
  SetForegroundWindow(window_);
  POINT point;
  GetCursorPos(&point);
  const UINT chosen = static_cast<UINT>(TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY, point.x, point.y,
      0, window_, nullptr));
  DestroyMenu(menu);
  menu_open_ = false;
  PostMessageW(window_, WM_NULL, 0, 0);
  if (chosen == 0) return;
  const auto it = actions.find(chosen);
  if (it != actions.end()) Invoke(it->second);
}

void Tray::Invoke(const std::string& id) {
  if (id == "open") {
    ShowWindow(window_, SW_SHOWNORMAL);
    SetForegroundWindow(window_);
    return;
  }
  if (id == "quit") {
    // Разрушение окна и значка — в оконной процедуре: иначе значок удалил
    // бы сам себя, пока его метод ещё выполняется.
    PostMessageW(window_, kTrayQuitMessage, 0, 0);
    return;
  }
  if (channel_ != nullptr) {
    channel_->InvokeMethod(
        "action", std::make_unique<flutter::EncodableValue>(id));
  }
}

HICON Tray::LoadTrayIcon(const std::wstring& name) {
  const auto cached = icons_.find(name);
  if (cached != icons_.end()) return cached->second;

  wchar_t executable[MAX_PATH];
  const DWORD length =
      GetModuleFileNameW(nullptr, executable, static_cast<DWORD>(MAX_PATH));
  if (length == 0 || length == static_cast<DWORD>(MAX_PATH)) {
    return nullptr;
  }
  std::wstring directory(executable, length);
  const size_t slash = directory.find_last_of(L"\\/");
  if (slash == std::wstring::npos) return nullptr;
  directory.resize(slash);

  const std::wstring path =
      directory + L"\\data\\icons\\" + name + L".ico";
  HICON icon = static_cast<HICON>(LoadImageW(
      nullptr, path.c_str(), IMAGE_ICON, GetSystemMetrics(SM_CXSMICON),
      GetSystemMetrics(SM_CYSMICON), LR_LOADFROMFILE));
  if (icon == nullptr) {
    // Запасной значок — общий системный; его нельзя DestroyIcon.
    return LoadIconW(nullptr, IDI_APPLICATION);
  }
  icons_[name] = icon;
  return icon;
}
