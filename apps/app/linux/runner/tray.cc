#include "tray.h"

#include <dlfcn.h>

#include <cstring>

// Функции AppIndicator, которые нужны значку. Объявлены здесь, а не из
// заголовков: библиотека загружается при запуске, заголовки для сборки
// не нужны.
typedef void* (*IndicatorNew)(const gchar* id, const gchar* icon, int category);
typedef void (*IndicatorSetStatus)(void* indicator, int status);
typedef void (*IndicatorSetMenu)(void* indicator, GtkMenu* menu);
typedef void (*IndicatorSetThemePath)(void* indicator, const gchar* path);
typedef void (*IndicatorSetTitle)(void* indicator, const gchar* title);
typedef void (*IndicatorSetLabel)(void* indicator, const gchar* label,
                                  const gchar* guide);
typedef void (*IndicatorSetIconFull)(void* indicator, const gchar* icon_name,
                                     const gchar* icon_desc);

// APP_INDICATOR_CATEGORY_APPLICATION_STATUS, APP_INDICATOR_STATUS_ACTIVE.
static const int kCategoryApplicationStatus = 0;
static const int kStatusActive = 1;

// Пункт меню в том виде, в каком его прислал Dart: по нему решается,
// пересобирать меню или только поменять подписи (скорость обмена меняется
// каждые пару секунд, а пересборка меню закрывает открытое меню).
typedef struct {
  gchar* id;
  gchar* label;
  gboolean enabled;
  gboolean separator;
  GtkWidget* widget;
} TrayEntry;

struct _Tray {
  GtkApplication* app;
  GtkWindow* window;
  void* library;
  void* indicator;
  IndicatorSetMenu set_menu;
  IndicatorSetTitle set_title;
  IndicatorSetLabel set_label;
  IndicatorSetIconFull set_icon;
  GtkWidget* menu;
  GPtrArray* entries;
  FlMethodChannel* channel;
  gchar* icon;
  gchar* title;
  gchar* label_text;
  // Хост значков StatusNotifierWatcher был в сеансе хотя бы раз. Нужен,
  // потому что при входе в систему приложение может запуститься раньше
  // расширения панели, а потом значок появится.
  gboolean seen_watcher;
  // Держим приложение, пока есть значок: закрытие окна не должно
  // завершать процесс, пока окно прячется в трей.
  gboolean held;
};

// Папка значков рядом с программой: <бандл>/data/icons.
static gchar* icon_dir() {
  g_autofree gchar* exe = g_file_read_link("/proc/self/exe", nullptr);
  if (exe == nullptr) return nullptr;
  g_autofree gchar* dir = g_path_get_dirname(exe);
  return g_build_filename(dir, "data", "icons", nullptr);
}

// Есть ли в сеансе хост значков StatusNotifierItem.
static gboolean has_watcher() {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GDBusConnection) bus =
      g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &error);
  if (bus == nullptr) {
    g_debug("tray: нет сеансовой шины: %s",
            error != nullptr ? error->message : "неизвестно");
    return FALSE;
  }
  g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
      bus, "org.freedesktop.DBus", "/org/freedesktop/DBus",
      "org.freedesktop.DBus", "NameHasOwner",
      g_variant_new("(s)", "org.kde.StatusNotifierWatcher"),
      G_VARIANT_TYPE("(b)"), G_DBUS_CALL_FLAGS_NONE, 1000, nullptr, &error);
  if (reply == nullptr) {
    g_debug("tray: NameHasOwner не ответил: %s",
            error != nullptr ? error->message : "неизвестно");
    return FALSE;
  }
  gboolean owned = FALSE;
  g_variant_get(reply, "(b)", &owned);
  return owned;
}

static void show_window(Tray* tray) {
  gtk_widget_show(GTK_WIDGET(tray->window));
  gtk_window_present(tray->window);
}

static void on_item(GtkMenuItem* item, gpointer user_data) {
  Tray* tray = static_cast<Tray*>(user_data);
  const gchar* id =
      static_cast<const gchar*>(g_object_get_data(G_OBJECT(item), "id"));
  if (g_strcmp0(id, "open") == 0) {
    show_window(tray);
    return;
  }
  if (g_strcmp0(id, "quit") == 0) {
    g_application_quit(G_APPLICATION(tray->app));
    return;
  }
  if (tray->channel != nullptr) {
    fl_method_channel_invoke_method(tray->channel, "action",
                                    fl_value_new_string(id), nullptr, nullptr,
                                    nullptr);
  }
}

static void entry_free(gpointer data) {
  TrayEntry* entry = static_cast<TrayEntry*>(data);
  g_free(entry->id);
  g_free(entry->label);
  g_free(entry);
}

static TrayEntry* entry_new(const gchar* id, const gchar* label,
                            gboolean enabled, gboolean separator) {
  TrayEntry* entry = g_new0(TrayEntry, 1);
  entry->id = g_strdup(id);
  entry->label = g_strdup(label);
  entry->enabled = enabled;
  entry->separator = separator;
  return entry;
}

static GtkWidget* add_item(Tray* tray, GtkWidget* menu, const gchar* id,
                           const gchar* label, gboolean enabled) {
  GtkWidget* item = gtk_menu_item_new_with_label(label);
  g_object_set_data_full(G_OBJECT(item), "id", g_strdup(id), g_free);
  gtk_widget_set_sensitive(item, enabled);
  g_signal_connect(item, "activate", G_CALLBACK(on_item), tray);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
  gtk_widget_show(item);
  return item;
}

static GtkWidget* add_separator(GtkWidget* menu) {
  GtkWidget* separator = gtk_separator_menu_item_new();
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), separator);
  gtk_widget_show(separator);
  return separator;
}

// Пункты из состояния Dart: строки состояния (`status`) и пункты меню.
static GPtrArray* parse_entries(FlValue* args) {
  GPtrArray* entries = g_ptr_array_new_with_free_func(entry_free);
  FlValue* status = fl_value_lookup_string(args, "status");
  if (status != nullptr && fl_value_get_type(status) == FL_VALUE_TYPE_STRING) {
    g_ptr_array_add(entries, entry_new("status", fl_value_get_string(status),
                                       FALSE, FALSE));
    g_ptr_array_add(entries, entry_new("-", "", TRUE, TRUE));
  }
  FlValue* items = fl_value_lookup_string(args, "items");
  if (items != nullptr && fl_value_get_type(items) == FL_VALUE_TYPE_LIST) {
    for (size_t i = 0; i < fl_value_get_length(items); i++) {
      FlValue* entry = fl_value_get_list_value(items, i);
      FlValue* id = fl_value_lookup_string(entry, "id");
      FlValue* label = fl_value_lookup_string(entry, "label");
      FlValue* enabled = fl_value_lookup_string(entry, "enabled");
      if (id == nullptr || label == nullptr) continue;
      if (fl_value_get_type(id) != FL_VALUE_TYPE_STRING ||
          fl_value_get_type(label) != FL_VALUE_TYPE_STRING) {
        continue;
      }
      const gchar* text = fl_value_get_string(id);
      if (g_strcmp0(text, "-") == 0) {
        g_ptr_array_add(entries, entry_new("-", "", TRUE, TRUE));
        continue;
      }
      g_ptr_array_add(entries,
                      entry_new(text, fl_value_get_string(label),
                                enabled == nullptr ||
                                    fl_value_get_type(enabled) !=
                                        FL_VALUE_TYPE_BOOL ||
                                    fl_value_get_bool(enabled),
                                FALSE));
    }
  }
  return entries;
}

// Совпадает ли состав меню: тогда можно поменять только подписи и не
// трогать dbusmenu (пересборка закрывает открытое меню).
static gboolean same_structure(GPtrArray* current, GPtrArray* next) {
  if (current == nullptr || current->len != next->len) return FALSE;
  for (guint i = 0; i < next->len; i++) {
    TrayEntry* a = static_cast<TrayEntry*>(g_ptr_array_index(current, i));
    TrayEntry* b = static_cast<TrayEntry*>(g_ptr_array_index(next, i));
    if (a->separator != b->separator || a->enabled != b->enabled ||
        g_strcmp0(a->id, b->id) != 0) {
      return FALSE;
    }
  }
  return TRUE;
}

// Меняет подписи на месте: скорость обмена обновляется, а меню остаётся
// прежним.
static void update_labels(Tray* tray, GPtrArray* next) {
  for (guint i = 0; i < next->len; i++) {
    TrayEntry* entry = static_cast<TrayEntry*>(g_ptr_array_index(next, i));
    if (entry->separator) continue;
    TrayEntry* current =
        static_cast<TrayEntry*>(g_ptr_array_index(tray->entries, i));
    if (g_strcmp0(current->label, entry->label) == 0) continue;
    gtk_menu_item_set_label(GTK_MENU_ITEM(current->widget), entry->label);
    g_free(current->label);
    current->label = g_strdup(entry->label);
  }
}

// Меню целиком заменяется новым: так проще, чем менять пункты на месте.
static void rebuild_menu(Tray* tray, GPtrArray* entries) {
  GtkWidget* menu = gtk_menu_new();
  for (guint i = 0; i < entries->len; i++) {
    TrayEntry* entry = static_cast<TrayEntry*>(g_ptr_array_index(entries, i));
    if (entry->separator) {
      entry->widget = add_separator(menu);
    } else {
      entry->widget =
          add_item(tray, menu, entry->id, entry->label, entry->enabled);
    }
  }
  // Меню забирает индикатор (ref_sink), прежнее он отпускает сам.
  tray->set_menu(tray->indicator, GTK_MENU(menu));
  tray->menu = menu;
  if (tray->entries != nullptr) g_ptr_array_free(tray->entries, TRUE);
  tray->entries = entries;
}

static void set_icon(Tray* tray, const gchar* icon) {
  if (tray->indicator == nullptr || tray->set_icon == nullptr) return;
  if (icon == nullptr || icon[0] == '\0') return;
  if (g_strcmp0(tray->icon, icon) == 0) return;
  g_free(tray->icon);
  tray->icon = g_strdup(icon);
  tray->set_icon(tray->indicator, icon, nullptr);
}

static void set_title(Tray* tray, const gchar* title) {
  if (tray->indicator == nullptr || tray->set_title == nullptr) return;
  if (title == nullptr || g_strcmp0(tray->title, title) == 0) return;
  g_free(tray->title);
  tray->title = g_strdup(title);
  tray->set_title(tray->indicator, title);
}

static void set_label(Tray* tray, const gchar* label) {
  if (tray->indicator == nullptr || tray->set_label == nullptr) return;
  const gchar* text = label == nullptr ? "" : label;
  if (g_strcmp0(tray->label_text, text) == 0) return;
  g_free(tray->label_text);
  tray->label_text = g_strdup(text);
  tray->set_label(tray->indicator, text, "");
}

// Состояние значка: подсказка, картинка, подпись рядом со значком (Ubuntu
// GNOME показывает её в панели) и меню.
static void set_state(Tray* tray, FlValue* args) {
  if (tray->indicator == nullptr) return;
  FlValue* icon = fl_value_lookup_string(args, "icon");
  if (icon != nullptr && fl_value_get_type(icon) == FL_VALUE_TYPE_STRING) {
    set_icon(tray, fl_value_get_string(icon));
  }
  FlValue* title = fl_value_lookup_string(args, "title");
  if (title != nullptr && fl_value_get_type(title) == FL_VALUE_TYPE_STRING) {
    set_title(tray, fl_value_get_string(title));
  }
  FlValue* label = fl_value_lookup_string(args, "label");
  if (label != nullptr && fl_value_get_type(label) == FL_VALUE_TYPE_STRING) {
    set_label(tray, fl_value_get_string(label));
  }
  GPtrArray* entries = parse_entries(args);
  if (same_structure(tray->entries, entries)) {
    update_labels(tray, entries);
    g_ptr_array_free(entries, TRUE);
  } else {
    rebuild_menu(tray, entries);
  }
}

static void on_call(FlMethodChannel* channel, FlMethodCall* call,
                    gpointer user_data) {
  Tray* tray = static_cast<Tray*>(user_data);
  const gchar* method = fl_method_call_get_name(call);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (strcmp(method, "available") == 0) {
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(
        fl_value_new_bool(tray_available(tray))));
  } else if (strcmp(method, "update") == 0) {
    FlValue* args = fl_method_call_get_args(call);
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      set_state(tray, args);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(call, response, nullptr);
}

Tray* tray_new(GtkApplication* app, GtkWindow* window) {
  Tray* tray = g_new0(Tray, 1);
  tray->app = app;
  tray->window = window;
  const char* names[] = {"libayatana-appindicator3.so.1",
                         "libappindicator3.so.1"};
  for (const char* name : names) {
    tray->library = dlopen(name, RTLD_LAZY | RTLD_LOCAL);
    if (tray->library != nullptr) break;
  }
  if (tray->library == nullptr) {
    g_debug("tray: нет libayatana-appindicator3/libappindicator3");
    return tray;
  }
  auto create =
      reinterpret_cast<IndicatorNew>(dlsym(tray->library, "app_indicator_new"));
  auto set_status = reinterpret_cast<IndicatorSetStatus>(
      dlsym(tray->library, "app_indicator_set_status"));
  auto set_theme_path = reinterpret_cast<IndicatorSetThemePath>(
      dlsym(tray->library, "app_indicator_set_icon_theme_path"));
  tray->set_title = reinterpret_cast<IndicatorSetTitle>(
      dlsym(tray->library, "app_indicator_set_title"));
  tray->set_label = reinterpret_cast<IndicatorSetLabel>(
      dlsym(tray->library, "app_indicator_set_label"));
  tray->set_icon = reinterpret_cast<IndicatorSetIconFull>(
      dlsym(tray->library, "app_indicator_set_icon_full"));
  tray->set_menu = reinterpret_cast<IndicatorSetMenu>(
      dlsym(tray->library, "app_indicator_set_menu"));
  if (create == nullptr || set_status == nullptr || tray->set_menu == nullptr) {
    g_debug("tray: библиотека значков без нужных функций");
    return tray;
  }
  tray->indicator =
      create(APPLICATION_ID, "backpeer-tray", kCategoryApplicationStatus);
  if (tray->indicator == nullptr) return tray;
  g_autofree gchar* icons = icon_dir();
  if (set_theme_path != nullptr && icons != nullptr) {
    set_theme_path(tray->indicator, icons);
  }
  if (tray->set_title != nullptr) {
    tray->set_title(tray->indicator, "Backpeer");
  }
  set_status(tray->indicator, kStatusActive);
  // Пока Dart не прислал меню: без меню значок не показывается.
  GtkWidget* menu = gtk_menu_new();
  add_item(tray, menu, "open", "Backpeer", TRUE);
  tray->set_menu(tray->indicator, GTK_MENU(menu));
  tray->menu = menu;
  tray->entries = nullptr;
  tray->seen_watcher = has_watcher();
  // Окно могут закрыть, а значок должен остаться: держим приложение, пока
  // значок существует. Без хоста значков закрытие окна завершает
  // приложение явно (`my_application.cc`).
  g_application_hold(G_APPLICATION(app));
  tray->held = TRUE;
  g_debug("tray: создан, хост значков: %s",
          tray->seen_watcher ? "есть" : "нет");
  return tray;
}

void tray_attach(Tray* tray, FlView* view) {
  FlEngine* engine = fl_view_get_engine(view);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  tray->channel = fl_method_channel_new(fl_engine_get_binary_messenger(engine),
                                        "fs/tray", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(tray->channel, on_call, tray,
                                            nullptr);
}

gboolean tray_available(Tray* tray) {
  if (tray == nullptr || tray->indicator == nullptr) return FALSE;
  // Хост значков мог появиться позже запуска приложения (расширение панели
  // загружается после входа в систему). Спрашиваем каждый раз, а увидев
  // один раз, считаем значок доступным и дальше.
  if (!tray->seen_watcher && has_watcher()) tray->seen_watcher = TRUE;
  return tray->seen_watcher;
}

void tray_free(Tray* tray) {
  if (tray == nullptr) return;
  g_clear_object(&tray->channel);
  if (tray->entries != nullptr) g_ptr_array_free(tray->entries, TRUE);
  g_free(tray->icon);
  g_free(tray->title);
  g_free(tray->label_text);
  if (tray->indicator != nullptr) g_object_unref(tray->indicator);
  // Библиотеку не выгружаем: на неё могут ссылаться типы GObject.
  if (tray->held) {
    g_application_release(G_APPLICATION(tray->app));
    tray->held = FALSE;
  }
  g_free(tray);
}
