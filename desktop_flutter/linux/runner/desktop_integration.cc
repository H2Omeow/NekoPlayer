#include "desktop_integration.h"
#include "../../native/overlay_canvas.h"

#include <algorithm>
#include <cmath>
#include <dlfcn.h>
#include <gio/gio.h>
#include <string>
#include <unistd.h>
#include <vector>

struct DesktopIntegration {
  FlMethodChannel* channel = nullptr;
  GtkWindow* main_window = nullptr;
  GtkWidget* lyrics_window = nullptr;
  OverlayCanvas canvas;
  std::vector<uint32_t> composed;
  double lyrics_opacity = 1;
  gboolean lyrics_visible = FALSE;
  gboolean lyrics_locked = FALSE;
  GDBusConnection* bus = nullptr;
  GDBusNodeInfo* node = nullptr;
  guint owner = 0;
  guint root_registration = 0;
  guint player_registration = 0;
  std::string track_id = "/org/mpris/MediaPlayer2/TrackList/NoTrack";
  std::string title = "NekoPlayer";
  std::string artist;
  std::string album;
  std::string loop = "None";
  gboolean playing = FALSE;
  gboolean has_track = FALSE;
  gboolean shuffle = FALSE;
  gint64 position = 0;
  gint64 duration = 0;
  double volume = .75;
  double rate = 1;
  gboolean positioning = FALSE;
  gboolean layer_shell = FALSE;
  gboolean x11 = FALSE;
  gboolean dragging_lyrics = FALSE;
  gboolean has_lyrics_position = FALSE;
  double lyrics_x = 0;
  double lyrics_y = 0;
  double drag_origin_x = 0;
  double drag_origin_y = 0;
  double drag_press_x = 0;
  double drag_press_y = 0;
  GObject* tray = nullptr;
  gboolean indicator = FALSE;
  gboolean indicator_connected = FALSE;
  GtkWidget* tray_menu = nullptr;
  gboolean tray_show_enabled = TRUE;
  gboolean tray_playback_enabled = TRUE;
  gboolean tray_volume_enabled = TRUE;
  gboolean tray_lyrics_enabled = TRUE;
  std::string tray_tooltip_text = "NekoPlayer — 点击显示播放器";
  std::string tray_show_text = "显示播放器";
  std::string tray_toggle_text = "播放 / 暂停";
  std::string tray_previous_text = "上一首";
  std::string tray_next_text = "下一首";
  std::string tray_lyrics_text = "桌面歌词";
  std::string tray_volume_text = "音量";
  std::string tray_quit_text = "退出";
  std::string lyrics_window_title = "NekoPlayer 桌面歌词";
  gulong close_handler = 0;
  gboolean close_to_tray = FALSE;
  gboolean quitting = FALSE;
  gboolean notification_action = FALSE;
};

static const char* introspection = R"xml(
<node>
 <interface name="org.mpris.MediaPlayer2">
  <method name="Raise"/>
  <property name="CanQuit" type="b" access="read"/>
  <property name="CanRaise" type="b" access="read"/>
  <property name="HasTrackList" type="b" access="read"/>
  <property name="Identity" type="s" access="read"/>
  <property name="DesktopEntry" type="s" access="read"/>
  <property name="SupportedUriSchemes" type="as" access="read"/>
  <property name="SupportedMimeTypes" type="as" access="read"/>
 </interface>
 <interface name="org.mpris.MediaPlayer2.Player">
  <method name="Next"/><method name="Previous"/><method name="Pause"/>
  <method name="PlayPause"/><method name="Stop"/><method name="Play"/>
  <method name="Seek"><arg name="Offset" type="x" direction="in"/></method>
  <method name="SetPosition"><arg name="TrackId" type="o" direction="in"/><arg name="Position" type="x" direction="in"/></method>
  <signal name="Seeked"><arg name="Position" type="x"/></signal>
  <property name="PlaybackStatus" type="s" access="read"/>
  <property name="LoopStatus" type="s" access="readwrite"/>
  <property name="Rate" type="d" access="readwrite"/>
  <property name="Shuffle" type="b" access="readwrite"/>
  <property name="Metadata" type="a{sv}" access="read"/>
  <property name="Volume" type="d" access="readwrite"/>
  <property name="Position" type="x" access="read"/>
  <property name="MinimumRate" type="d" access="read"/>
  <property name="MaximumRate" type="d" access="read"/>
  <property name="CanGoNext" type="b" access="read"/>
  <property name="CanGoPrevious" type="b" access="read"/>
  <property name="CanPlay" type="b" access="read"/>
  <property name="CanPause" type="b" access="read"/>
  <property name="CanSeek" type="b" access="read"/>
  <property name="CanControl" type="b" access="read"/>
 </interface>
</node>)xml";

static void action(DesktopIntegration* self, const char* name, FlValue* value = nullptr) {
  g_autoptr(FlValue) arguments = fl_value_new_map();
  fl_value_set_string_take(arguments, "action", fl_value_new_string(name));
  if (value != nullptr) fl_value_set_string_take(arguments, "value", value);
  fl_method_channel_invoke_method(self->channel, "action", arguments, nullptr, nullptr, nullptr);
}

#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
struct IndicatorApi {
  GObject* (*create)(const gchar*, const gchar*, int) = nullptr;
  void (*status)(GObject*, int) = nullptr;
  void (*menu)(GObject*, GtkMenu*) = nullptr;
  void (*icon)(GObject*, const gchar*) = nullptr;
  void (*icon_full)(GObject*, const gchar*, const gchar*) = nullptr;
};

static const IndicatorApi& indicator_api() {
  static const IndicatorApi api = [] {
    for (const auto* name : {"libayatana-appindicator3.so.1", "libappindicator3.so.1"}) {
      void* module = dlopen(name, RTLD_NOW | RTLD_LOCAL);
      if (module == nullptr) continue;
      IndicatorApi loaded;
      loaded.create = reinterpret_cast<decltype(loaded.create)>(dlsym(module, "app_indicator_new"));
      loaded.status = reinterpret_cast<decltype(loaded.status)>(dlsym(module, "app_indicator_set_status"));
      loaded.menu = reinterpret_cast<decltype(loaded.menu)>(dlsym(module, "app_indicator_set_menu"));
      loaded.icon = reinterpret_cast<decltype(loaded.icon)>(dlsym(module, "app_indicator_set_icon"));
      loaded.icon_full = reinterpret_cast<decltype(loaded.icon_full)>(dlsym(module, "app_indicator_set_icon_full"));
      if (loaded.create != nullptr && loaded.status != nullptr && loaded.menu != nullptr) return loaded;
      dlclose(module);
    }
    return IndicatorApi{};
  }();
  return api;
}

// gtk-layer-shell is optional at compile time: load it at runtime so the
// packaged app still starts on systems without it. Under Wayland it gives the
// lyrics overlay a real always-on-top, positionable, transparent surface
// instead of an ordinary toplevel window.
struct LayerShellApi {
  gboolean (*is_supported)() = nullptr;
  gboolean (*init_for_window)(GtkWindow*) = nullptr;
  void (*set_namespace)(GtkWindow*, const gchar*) = nullptr;
  void (*set_layer)(GtkWindow*, int) = nullptr;
  void (*set_anchor)(GtkWindow*, int, gboolean) = nullptr;
  void (*set_margin)(GtkWindow*, int, int) = nullptr;
  void (*set_exclusive_zone)(GtkWindow*, int) = nullptr;
  void (*set_keyboard_mode)(GtkWindow*, int) = nullptr;
};

static const LayerShellApi& layer_shell_api() {
  static const LayerShellApi api = [] {
    void* module = dlopen("libgtk-layer-shell.so.0", RTLD_NOW | RTLD_LOCAL);
    if (module == nullptr) return LayerShellApi{};
    LayerShellApi loaded;
    loaded.is_supported = reinterpret_cast<decltype(loaded.is_supported)>(dlsym(module, "gtk_layer_is_supported"));
    loaded.init_for_window = reinterpret_cast<decltype(loaded.init_for_window)>(dlsym(module, "gtk_layer_init_for_window"));
    loaded.set_namespace = reinterpret_cast<decltype(loaded.set_namespace)>(dlsym(module, "gtk_layer_set_namespace"));
    loaded.set_layer = reinterpret_cast<decltype(loaded.set_layer)>(dlsym(module, "gtk_layer_set_layer"));
    loaded.set_anchor = reinterpret_cast<decltype(loaded.set_anchor)>(dlsym(module, "gtk_layer_set_anchor"));
    loaded.set_margin = reinterpret_cast<decltype(loaded.set_margin)>(dlsym(module, "gtk_layer_set_margin"));
    loaded.set_exclusive_zone = reinterpret_cast<decltype(loaded.set_exclusive_zone)>(dlsym(module, "gtk_layer_set_exclusive_zone"));
    loaded.set_keyboard_mode = reinterpret_cast<decltype(loaded.set_keyboard_mode)>(dlsym(module, "gtk_layer_set_keyboard_mode"));
    if (loaded.is_supported != nullptr && loaded.init_for_window != nullptr &&
        loaded.set_namespace != nullptr && loaded.set_layer != nullptr &&
        loaded.set_anchor != nullptr && loaded.set_margin != nullptr &&
        loaded.set_exclusive_zone != nullptr && loaded.set_keyboard_mode != nullptr) {
      return loaded;
    }
    dlclose(module);
    return LayerShellApi{};
  }();
  return api;
}

static gboolean tray_available(DesktopIntegration* self) {
  if (self->indicator) return self->indicator_connected;
  return self->tray != nullptr && gtk_status_icon_is_embedded(GTK_STATUS_ICON(self->tray));
}

static void tray_changed(GObject*, GParamSpec*, gpointer data) {
  auto* self = static_cast<DesktopIntegration*>(data);
  const gboolean available = tray_available(self);
  if (!available) {
    self->close_to_tray = FALSE;
    if (!gtk_widget_get_visible(GTK_WIDGET(self->main_window))) gtk_window_present(self->main_window);
  }
  g_autoptr(FlValue) arguments = fl_value_new_map();
  fl_value_set_string_take(arguments, "available", fl_value_new_bool(available));
  fl_method_channel_invoke_method(self->channel, "trayChanged", arguments, nullptr, nullptr, nullptr);
}

static void indicator_connection(GObject*, gboolean connected, gpointer data) {
  auto* self = static_cast<DesktopIntegration*>(data);
  self->indicator_connected = connected;
  tray_changed(nullptr, nullptr, self);
}

static void tray_show(GtkWidget*, gpointer data) {
  gtk_window_present(static_cast<DesktopIntegration*>(data)->main_window);
}

static void tray_toggle(GtkWidget*, gpointer data) { action(static_cast<DesktopIntegration*>(data), "toggle"); }
static void tray_previous(GtkWidget*, gpointer data) { action(static_cast<DesktopIntegration*>(data), "previous"); }
static void tray_next(GtkWidget*, gpointer data) { action(static_cast<DesktopIntegration*>(data), "next"); }
static void tray_lyrics(GtkWidget*, gpointer data) { action(static_cast<DesktopIntegration*>(data), "toggleLyrics"); }
static void tray_volume(GtkMenuItem* item, gpointer data) {
  auto* self = static_cast<DesktopIntegration*>(data);
  const int percent = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(item), "neko-volume"));
  action(self, "volume", fl_value_new_float(CLAMP(percent, 0, 100) / 100.0));
}
static void tray_quit(GtkWidget*, gpointer data) {
  auto* self = static_cast<DesktopIntegration*>(data);
  self->quitting = TRUE;
  gtk_window_close(self->main_window);
}

static void tray_popup(GtkStatusIcon* icon, guint button, guint time, gpointer data) {
  auto* self = static_cast<DesktopIntegration*>(data);
  gtk_menu_popup(GTK_MENU(self->tray_menu), nullptr, nullptr, gtk_status_icon_position_menu, icon, button, time);
}

static gboolean main_delete(GtkWidget* window, GdkEvent*, gpointer data) {
  auto* self = static_cast<DesktopIntegration*>(data);
  if (!self->quitting && self->close_to_tray && tray_available(self)) {
    gtk_widget_hide(window);
    return TRUE;
  }
  return FALSE;
}

static void read_tray_labels(DesktopIntegration* self, FlValue* values) {
  if (values == nullptr || fl_value_get_type(values) != FL_VALUE_TYPE_MAP) return;
  auto* labels = fl_value_lookup_string(values, "labels");
  if (labels == nullptr || fl_value_get_type(labels) != FL_VALUE_TYPE_MAP) return;
  auto read = [&](const char* key, std::string& target) {
    auto* value = fl_value_lookup_string(labels, key);
    if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_STRING) {
      const char* text = fl_value_get_string(value);
      if (text != nullptr && *text != '\0') target = text;
    }
  };
  read("tooltip", self->tray_tooltip_text);
  read("show", self->tray_show_text);
  read("toggle", self->tray_toggle_text);
  read("previous", self->tray_previous_text);
  read("next", self->tray_next_text);
  read("lyrics", self->tray_lyrics_text);
  read("volume", self->tray_volume_text);
  read("quit", self->tray_quit_text);
  read("lyricsTitle", self->lyrics_window_title);
}

static void read_tray_items(DesktopIntegration* self, FlValue* values) {
  if (values == nullptr || fl_value_get_type(values) != FL_VALUE_TYPE_MAP) return;
  auto* items = fl_value_lookup_string(values, "items");
  if (items == nullptr || fl_value_get_type(items) != FL_VALUE_TYPE_MAP) return;
  auto read = [&](const char* key, gboolean& target) {
    auto* value = fl_value_lookup_string(items, key);
    if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_BOOL) {
      target = fl_value_get_bool(value);
    }
  };
  read("show", self->tray_show_enabled);
  read("playback", self->tray_playback_enabled);
  read("volume", self->tray_volume_enabled);
  read("lyrics", self->tray_lyrics_enabled);
}

static void update_tray_menu(DesktopIntegration* self) {
  if (self->tray == nullptr) return;
  if (self->tray_menu != nullptr) {
    gtk_widget_destroy(self->tray_menu);
    g_clear_object(&self->tray_menu);
  }
  GtkWidget* menu = gtk_menu_new();
  g_object_ref_sink(menu);
  self->tray_menu = menu;
  auto add_item = [self, menu](const char* label, GCallback callback) {
    GtkWidget* item = gtk_menu_item_new_with_label(label);
    g_signal_connect(item, "activate", callback, self);
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
    return item;
  };
  if (self->tray_show_enabled) add_item(self->tray_show_text.c_str(), G_CALLBACK(tray_show));
  if (self->tray_playback_enabled) {
    add_item(self->tray_toggle_text.c_str(), G_CALLBACK(tray_toggle));
    add_item(self->tray_previous_text.c_str(), G_CALLBACK(tray_previous));
    add_item(self->tray_next_text.c_str(), G_CALLBACK(tray_next));
  }
  if (self->tray_lyrics_enabled) add_item(self->tray_lyrics_text.c_str(), G_CALLBACK(tray_lyrics));
  if (self->tray_volume_enabled) {
    GtkWidget* volume = gtk_menu_item_new_with_label(self->tray_volume_text.c_str());
    GtkWidget* submenu = gtk_menu_new();
    for (const int percent : {0, 25, 50, 75, 100}) {
      char label[8];
      g_snprintf(label, sizeof(label), "%d%%", percent);
      GtkWidget* item = gtk_menu_item_new_with_label(label);
      g_object_set_data(G_OBJECT(item), "neko-volume", GINT_TO_POINTER(percent));
      g_signal_connect(item, "activate", G_CALLBACK(tray_volume), self);
      gtk_menu_shell_append(GTK_MENU_SHELL(submenu), item);
    }
    gtk_menu_item_set_submenu(GTK_MENU_ITEM(volume), submenu);
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), volume);
  }
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());
  add_item(self->tray_quit_text.c_str(), G_CALLBACK(tray_quit));
  gtk_widget_show_all(menu);
  if (self->indicator) indicator_api().menu(self->tray, GTK_MENU(menu));
}

static void apply_tray_labels(DesktopIntegration* self) {
  if (self->tray != nullptr && !self->indicator) {
    gtk_status_icon_set_tooltip_text(GTK_STATUS_ICON(self->tray), self->tray_tooltip_text.c_str());
  }
  update_tray_menu(self);
  if (self->lyrics_window != nullptr) gtk_window_set_title(GTK_WINDOW(self->lyrics_window), self->lyrics_window_title.c_str());
}

static std::string bundled_icon_path() {
  g_autofree gchar* executable = g_file_read_link("/proc/self/exe", nullptr);
  if (executable == nullptr) return {};
  g_autofree gchar* directory = g_path_get_dirname(executable);
  g_autofree gchar* icon = g_build_filename(directory, "data", "nekoplayer.png", nullptr);
  return g_file_test(icon, G_FILE_TEST_IS_REGULAR) ? std::string(icon) : std::string();
}

static void start_tray(DesktopIntegration* self) {
  if (self->tray != nullptr) return;
  self->quitting = FALSE;
  const auto& api = indicator_api();
  if (api.create != nullptr) {
    // Do not gate this on the StatusNotifier watcher being visible right now:
    // its properties are loaded asynchronously, and the indicator's
    // connection-changed signal reports availability once the host arrives.
    self->tray = api.create("nekoplayer", "nekoplayer", 0);
    self->indicator = self->tray != nullptr;
  }
  if (self->indicator) {
    // An absolute path makes libayatana load the bundled PNG itself, which
    // works without installing an icon theme entry. The name fallback uses
    // the icon installed by the DEB/RPM/PKGBUILD packages.
    const std::string icon = bundled_icon_path();
    if (api.icon_full != nullptr && !icon.empty()) {
      api.icon_full(self->tray, icon.c_str(), "NekoPlayer");
    } else if (api.icon != nullptr) {
      api.icon(self->tray, "nekoplayer");
    }
  } else {
    // GtkStatusIcon is XEmbed-only. On Wayland KDE has no XEmbed tray, so a
    // GtkStatusIcon would never be embedded and must not be created.
    if (!self->x11) return;
    const std::string icon = bundled_icon_path();
    self->tray = icon.empty()
        ? G_OBJECT(gtk_status_icon_new_from_icon_name("nekoplayer"))
        : G_OBJECT(gtk_status_icon_new_from_file(icon.c_str()));
    gtk_status_icon_set_title(GTK_STATUS_ICON(self->tray), "NekoPlayer");
    gtk_status_icon_set_tooltip_text(GTK_STATUS_ICON(self->tray), self->tray_tooltip_text.c_str());
  }
  update_tray_menu(self);
  if (self->indicator) {
    g_signal_connect(self->tray, "connection-changed", G_CALLBACK(indicator_connection), self);
    api.status(self->tray, 1);
    g_object_get(self->tray, "connected", &self->indicator_connected, nullptr);
  } else {
    g_signal_connect(self->tray, "activate", G_CALLBACK(tray_show), self);
    g_signal_connect(self->tray, "popup-menu", G_CALLBACK(tray_popup), self);
    g_signal_connect(self->tray, "notify::embedded", G_CALLBACK(tray_changed), self);
    gtk_status_icon_set_visible(GTK_STATUS_ICON(self->tray), TRUE);
  }
  self->close_handler = g_signal_connect(self->main_window, "delete-event", G_CALLBACK(main_delete), self);
}

static void stop_tray(DesktopIntegration* self) {
  self->close_to_tray = FALSE;
  if (self->close_handler != 0 && g_signal_handler_is_connected(self->main_window, self->close_handler)) g_signal_handler_disconnect(self->main_window, self->close_handler);
  self->close_handler = 0;
  if (self->tray != nullptr) g_signal_handlers_disconnect_by_data(self->tray, self);
  if (self->indicator && self->tray != nullptr) indicator_api().status(self->tray, 0);
  g_clear_object(&self->tray);
  self->indicator = self->indicator_connected = FALSE;
  if (self->tray_menu != nullptr) {
    gtk_widget_destroy(self->tray_menu);
    g_clear_object(&self->tray_menu);
  }
}
#pragma GCC diagnostic pop

static GVariant* metadata(DesktopIntegration* self) {
  GVariantBuilder builder;
  g_variant_builder_init(&builder, G_VARIANT_TYPE("a{sv}"));
  g_variant_builder_add(&builder, "{sv}", "mpris:trackid", g_variant_new_object_path(self->track_id.c_str()));
  g_variant_builder_add(&builder, "{sv}", "mpris:length", g_variant_new_int64(self->duration));
  g_variant_builder_add(&builder, "{sv}", "xesam:title", g_variant_new_string(self->title.c_str()));
  const char* artists[] = {self->artist.c_str(), nullptr};
  g_variant_builder_add(&builder, "{sv}", "xesam:artist", g_variant_new_strv(artists, 1));
  g_variant_builder_add(&builder, "{sv}", "xesam:album", g_variant_new_string(self->album.c_str()));
  return g_variant_builder_end(&builder);
}

static GVariant* get_property(GDBusConnection*, const gchar*, const gchar*, const gchar* interface_name,
                              const gchar* property, GError**, gpointer data) {
  auto* self = static_cast<DesktopIntegration*>(data);
  const std::string name(property);
  if (g_str_equal(interface_name, "org.mpris.MediaPlayer2")) {
    if (name == "CanQuit" || name == "HasTrackList") return g_variant_new_boolean(FALSE);
    if (name == "CanRaise") return g_variant_new_boolean(TRUE);
    if (name == "Identity") return g_variant_new_string("NekoPlayer");
    if (name == "DesktopEntry") return g_variant_new_string("top.nekoh2o.nekoplayer_desktop");
    return g_variant_new_strv(nullptr, 0);
  }
  if (name == "Metadata") return metadata(self);
  if (name == "PlaybackStatus") return g_variant_new_string(self->playing ? "Playing" : self->has_track ? "Paused" : "Stopped");
  if (name == "LoopStatus") return g_variant_new_string(self->loop.c_str());
  if (name == "Position") return g_variant_new_int64(self->position);
  if (name == "Volume") return g_variant_new_double(self->volume);
  if (name == "Rate") return g_variant_new_double(self->rate);
  if (name == "MinimumRate") return g_variant_new_double(.5);
  if (name == "MaximumRate") return g_variant_new_double(2);
  if (name == "Shuffle") return g_variant_new_boolean(self->shuffle);
  if (name == "CanControl" || name == "CanPlay") return g_variant_new_boolean(TRUE);
  if (name == "CanSeek") return g_variant_new_boolean(self->has_track && self->duration > 0);
  return g_variant_new_boolean(self->has_track);
}

static gboolean set_property(GDBusConnection*, const gchar*, const gchar*, const gchar*,
                              const gchar* property, GVariant* value, GError** error, gpointer data) {
  auto* self = static_cast<DesktopIntegration*>(data);
  const std::string name(property);
  if (name == "Volume" || name == "Rate") {
    const double number = g_variant_get_double(value);
    if (!std::isfinite(number) || number < 0 || (name == "Rate" && (number < .5 || number > 2))) {
      g_set_error_literal(error, G_DBUS_ERROR, G_DBUS_ERROR_INVALID_ARGS, "Value outside supported range");
      return FALSE;
    }
    action(self, name == "Volume" ? "volume" : "rate", fl_value_new_float(number));
  } else if (name == "LoopStatus") {
    const std::string mode(g_variant_get_string(value, nullptr));
    if (mode != "None" && mode != "Track" && mode != "Playlist") {
      g_set_error_literal(error, G_DBUS_ERROR, G_DBUS_ERROR_INVALID_ARGS, "Unknown loop mode");
      return FALSE;
    }
    action(self, "loop", fl_value_new_string(mode.c_str()));
  } else if (name == "Shuffle") {
    action(self, "shuffle", fl_value_new_bool(g_variant_get_boolean(value)));
  } else {
    g_set_error_literal(error, G_DBUS_ERROR, G_DBUS_ERROR_PROPERTY_READ_ONLY, "Read-only property");
    return FALSE;
  }
  return TRUE;
}

static void method_call(GDBusConnection*, const gchar*, const gchar*, const gchar*, const gchar* method,
                         GVariant* parameters, GDBusMethodInvocation* invocation, gpointer data) {
  auto* self = static_cast<DesktopIntegration*>(data);
  const std::string name(method);
  if (name == "Raise") gtk_window_present(self->main_window);
  else if (name == "Seek") {
    gint64 offset;
    g_variant_get(parameters, "(x)", &offset);
    action(self, "seekRelative", fl_value_new_int(offset));
  } else if (name == "SetPosition") {
    const gchar* track;
    gint64 position;
    g_variant_get(parameters, "(&ox)", &track, &position);
    if (self->track_id == track && position >= 0 && position <= self->duration) action(self, "seek", fl_value_new_int(position));
  } else {
    const char* command = name == "Next" ? "next" : name == "Previous" ? "previous" : name == "Pause" ? "pause" : name == "PlayPause" ? "toggle" : name == "Stop" ? "stop" : name == "Play" ? "play" : nullptr;
    if (command == nullptr) {
      g_dbus_method_invocation_return_error(invocation, G_DBUS_ERROR, G_DBUS_ERROR_UNKNOWN_METHOD, "Unsupported method");
      return;
    }
    action(self, command);
  }
  g_dbus_method_invocation_return_value(invocation, nullptr);
}

static const GDBusInterfaceVTable vtable = {method_call, get_property, set_property, {nullptr}};

static void stop_media(DesktopIntegration* self) {
  if (self->owner != 0) g_bus_unown_name(self->owner);
  self->owner = 0;
  if (self->bus != nullptr) {
    if (self->root_registration != 0) g_dbus_connection_unregister_object(self->bus, self->root_registration);
    if (self->player_registration != 0) g_dbus_connection_unregister_object(self->bus, self->player_registration);
  }
  self->root_registration = self->player_registration = 0;
  g_clear_pointer(&self->node, g_dbus_node_info_unref);
  g_clear_object(&self->bus);
}

static void notify_lyrics_position(DesktopIntegration* self) {
  if (self->channel == nullptr || !self->has_lyrics_position) return;
  g_autoptr(FlValue) arguments = fl_value_new_map();
  fl_value_set_string_take(arguments, "x", fl_value_new_float(self->lyrics_x));
  fl_value_set_string_take(arguments, "y", fl_value_new_float(self->lyrics_y));
  fl_method_channel_invoke_method(self->channel, "overlayPosition", arguments, nullptr, nullptr, nullptr);
}

static void apply_lyrics_position(DesktopIntegration* self) {
  if (self->lyrics_window == nullptr || !self->has_lyrics_position) return;
  const int x = static_cast<int>(std::lround(std::max(0.0, self->lyrics_x)));
  const int y = static_cast<int>(std::lround(std::max(0.0, self->lyrics_y)));
  if (self->layer_shell) {
    const auto& api = layer_shell_api();
    api.set_anchor(GTK_WINDOW(self->lyrics_window), 0, TRUE);  // LEFT
    api.set_anchor(GTK_WINDOW(self->lyrics_window), 2, TRUE);  // TOP
    api.set_margin(GTK_WINDOW(self->lyrics_window), 0, x);  // LEFT
    api.set_margin(GTK_WINDOW(self->lyrics_window), 2, y);  // TOP
  } else if (self->positioning) {
    gtk_window_move(GTK_WINDOW(self->lyrics_window), x, y);
  }
}

static gboolean lyrics_configure(GtkWidget* widget, GdkEventConfigure*, gpointer data) {
  auto* self = static_cast<DesktopIntegration*>(data);
  if (self->layer_shell || self->dragging_lyrics) return FALSE;
  gint x = 0;
  gint y = 0;
  gtk_window_get_position(GTK_WINDOW(widget), &x, &y);
  if (!self->has_lyrics_position ||
      std::abs(x - self->lyrics_x) > 1 || std::abs(y - self->lyrics_y) > 1) {
    self->has_lyrics_position = TRUE;
    self->lyrics_x = x;
    self->lyrics_y = y;
    notify_lyrics_position(self);
  }
  return FALSE;
}

static gboolean lyrics_delete(GtkWidget* widget, GdkEvent*, gpointer data) {
  auto* self = static_cast<DesktopIntegration*>(data);
  gtk_widget_hide(widget);
  self->lyrics_visible = FALSE;
  self->canvas.Clear();
  fl_method_channel_invoke_method(self->channel, "overlayClosed", nullptr, nullptr, nullptr, nullptr);
  return TRUE;
}

static gboolean lyrics_press(GtkWidget* widget, GdkEventButton* event, gpointer data) {
  auto* self = static_cast<DesktopIntegration*>(data);
  if (event->button == 1 && event->type != GDK_3BUTTON_PRESS) {
    const int factor = gtk_widget_get_scale_factor(widget);
    const int button = self->canvas.ButtonAt(static_cast<int>(event->x * factor), static_cast<int>(event->y * factor));
    if (button >= 0) {
      // GTK 在双击消息之前还会再发一次单击，这里只认单击，连点两下就是两次
      static const char* const names[] = {"previous", "toggle", "next"};
      if (event->type == GDK_BUTTON_PRESS && button < 3) action(self, names[button]);
    } else if (event->type == GDK_2BUTTON_PRESS) {
      action(self, "toggle");
    } else if (self->layer_shell && self->positioning) {
      // Layer-shell surfaces are positioned by margins, so GTK's native move
      // drag cannot be used under Wayland.
      self->dragging_lyrics = TRUE;
      self->drag_origin_x = self->lyrics_x;
      self->drag_origin_y = self->lyrics_y;
      self->drag_press_x = event->x_root;
      self->drag_press_y = event->y_root;
    } else if (self->positioning) {
      gtk_window_begin_move_drag(GTK_WINDOW(widget), event->button, event->x_root, event->y_root, event->time);
    }
  }
  return TRUE;
}

static gboolean lyrics_motion(GtkWidget*, GdkEventMotion* event, gpointer data) {
  auto* self = static_cast<DesktopIntegration*>(data);
  if (!self->dragging_lyrics) return FALSE;
  self->lyrics_x = std::max(0.0, self->drag_origin_x + event->x_root - self->drag_press_x);
  self->lyrics_y = std::max(0.0, self->drag_origin_y + event->y_root - self->drag_press_y);
  self->has_lyrics_position = TRUE;
  apply_lyrics_position(self);
  return TRUE;
}

static gboolean lyrics_release(GtkWidget*, GdkEventButton* event, gpointer data) {
  auto* self = static_cast<DesktopIntegration*>(data);
  if (event->button == 1 && self->dragging_lyrics) {
    self->dragging_lyrics = FALSE;
    notify_lyrics_position(self);
    return TRUE;
  }
  return FALSE;
}

// 位图放大多少倍：界面缩放乘上字体缩放（只调了字体 DPI 的桌面也要跟着变大）。
static double text_scale(GtkWidget* widget) {
  const double resolution = gdk_screen_get_resolution(gtk_widget_get_screen(widget));
  return resolution > 0 ? CLAMP(resolution / 96, 1, 4) : 1;
}

static GdkMonitor* lyrics_monitor(DesktopIntegration* self) {
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(self->main_window));
  for (GtkWidget* widget : {self->lyrics_window, GTK_WIDGET(self->main_window)}) {
    GdkWindow* window = widget == nullptr ? nullptr : gtk_widget_get_window(widget);
    GdkMonitor* monitor = window == nullptr ? nullptr : gdk_display_get_monitor_at_window(display, window);
    if (monitor != nullptr) return monitor;
  }
  GdkMonitor* primary = gdk_display_get_primary_monitor(display);
  return primary != nullptr ? primary : gdk_display_get_monitor(display, 0);
}

// Dart 按这里的倍数画图；width 是屏幕有多少像素宽。
static FlValue* lyrics_metrics(DesktopIntegration* self) {
  GtkWidget* widget = self->lyrics_window != nullptr ? self->lyrics_window : GTK_WIDGET(self->main_window);
  int factor = gtk_widget_get_scale_factor(widget);
  GdkRectangle area{0, 0, 1920, 1080};
  GdkMonitor* monitor = lyrics_monitor(self);
  if (monitor != nullptr) {
    gdk_monitor_get_geometry(monitor, &area);
    if (self->lyrics_window == nullptr) factor = gdk_monitor_get_scale_factor(monitor);
  }
  FlValue* metrics = fl_value_new_map();
  fl_value_set_string_take(metrics, "scale", fl_value_new_float(std::max(1, factor) * text_scale(widget)));
  fl_value_set_string_take(metrics, "width", fl_value_new_float(static_cast<double>(area.width) * std::max(1, factor)));
  return metrics;
}

static void lyrics_rescaled(GObject*, GParamSpec*, gpointer data) {
  auto* self = static_cast<DesktopIntegration*>(data);
  g_autoptr(FlValue) metrics = lyrics_metrics(self);
  fl_method_channel_invoke_method(self->channel, "overlayScale", metrics, nullptr, nullptr, nullptr);
}

static gboolean lyrics_draw(GtkWidget* widget, cairo_t* cr, gpointer data) {
  auto* self = static_cast<DesktopIntegration*>(data);
  cairo_set_operator(cr, CAIRO_OPERATOR_SOURCE);
  cairo_set_source_rgba(cr, 0, 0, 0, 0);
  cairo_paint(cr);
  if (self->canvas.empty()) return TRUE;
  self->composed.resize(static_cast<size_t>(self->canvas.width) * static_cast<size_t>(self->canvas.height));
  self->canvas.Compose(self->composed.data());
  cairo_surface_t* surface = cairo_image_surface_create_for_data(
      reinterpret_cast<unsigned char*>(self->composed.data()), CAIRO_FORMAT_ARGB32,
      self->canvas.width, self->canvas.height, self->canvas.width * 4);
  const double factor = gtk_widget_get_scale_factor(widget);
  cairo_surface_set_device_scale(surface, factor, factor);
  cairo_set_operator(cr, CAIRO_OPERATOR_OVER);
  cairo_set_source_surface(cr, surface, 0, 0);
  cairo_paint_with_alpha(cr, self->lyrics_opacity);
  // 画布还攥着这块内存的话，要先放开再还回去
  cairo_set_source_rgba(cr, 0, 0, 0, 0);
  cairo_surface_destroy(surface);
  return TRUE;
}

static void apply_lyrics_lock(DesktopIntegration* self) {
  if (self->lyrics_window == nullptr || !gtk_widget_get_realized(self->lyrics_window)) return;
  cairo_region_t* region = self->lyrics_locked ? cairo_region_create() : nullptr;
  gdk_window_input_shape_combine_region(gtk_widget_get_window(self->lyrics_window), region, 0, 0);
  if (region != nullptr) cairo_region_destroy(region);
}

// 窗口跟着图的大小走，左右以中间为准。
static void resize_lyrics(DesktopIntegration* self) {
  const int factor = std::max(1, gtk_widget_get_scale_factor(self->lyrics_window));
  const int width = std::max(1, (self->canvas.width + factor - 1) / factor);
  const int height = std::max(1, (self->canvas.height + factor - 1) / factor);
  int old_width = 0;
  int old_height = 0;
  gtk_widget_get_size_request(self->lyrics_window, &old_width, &old_height);
  if (old_width == width && old_height == height) return;
  gtk_widget_set_size_request(self->lyrics_window, width, height);
  gtk_window_resize(GTK_WINDOW(self->lyrics_window), width, height);
  if (old_width > 0 && old_width != width && self->has_lyrics_position && self->positioning && !self->dragging_lyrics) {
    self->lyrics_x = std::max(0.0, self->lyrics_x + (old_width - width) / 2.0);
    apply_lyrics_position(self);
    if (self->layer_shell) notify_lyrics_position(self);
  }
}

// 回到一开始的位置：屏幕上方中间。
static void reset_lyrics(DesktopIntegration* self) {
  self->has_lyrics_position = FALSE;
  self->dragging_lyrics = FALSE;
  if (self->lyrics_window == nullptr) return;
  auto* window = GTK_WINDOW(self->lyrics_window);
  if (self->layer_shell) {
    const auto& api = layer_shell_api();
    api.set_anchor(window, 0, FALSE);  // LEFT
    api.set_margin(window, 0, 0);
    api.set_anchor(window, 2, TRUE);   // TOP
    api.set_margin(window, 2, 100);
  } else if (self->positioning) {
    GdkMonitor* monitor = lyrics_monitor(self);
    if (monitor == nullptr) return;
    GdkRectangle area;
    gdk_monitor_get_workarea(monitor, &area);
    int width = 0;
    int height = 0;
    gtk_window_get_size(window, &width, &height);
    gtk_window_move(window, area.x + (area.width - width) / 2, area.y + std::min(100, std::max(0, area.height - height)));
  }
}

static void create_lyrics(DesktopIntegration* self) {
  self->lyrics_window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  auto* window = GTK_WINDOW(self->lyrics_window);
  gtk_window_set_title(window, self->lyrics_window_title.c_str());
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_keep_above(window, TRUE);
  gtk_window_set_skip_taskbar_hint(window, TRUE);
  gtk_window_set_accept_focus(window, FALSE);
  gtk_window_set_position(window, GTK_WIN_POS_CENTER);
  gtk_widget_set_app_paintable(self->lyrics_window, TRUE);
  GdkVisual* visual = gdk_screen_get_rgba_visual(gtk_widget_get_screen(self->lyrics_window));
  if (visual != nullptr) gtk_widget_set_visual(self->lyrics_window, visual);
  if (self->layer_shell) {
    const auto& api = layer_shell_api();
    if (!api.init_for_window(window)) {
      self->layer_shell = FALSE;
      self->positioning = FALSE;
    } else {
      api.set_namespace(window, "nekoplayer-lyrics");
      api.set_layer(window, 3);          // OVERLAY
      api.set_exclusive_zone(window, -1);
      api.set_keyboard_mode(window, 0);  // NONE
      // 没有保存位置时只锚定顶部，由合成器水平居中；
      // apply_lyrics_position() 在拿到位置后改为左上锚定。
      api.set_anchor(window, 2, TRUE);   // TOP
      api.set_margin(window, 2, 100);    // TOP margin for the default spot
    }
  }
  gtk_widget_add_events(self->lyrics_window,
      GDK_BUTTON_PRESS_MASK | GDK_BUTTON_MOTION_MASK | GDK_BUTTON_RELEASE_MASK);
  g_signal_connect(self->lyrics_window, "button-press-event", G_CALLBACK(lyrics_press), self);
  g_signal_connect(self->lyrics_window, "motion-notify-event", G_CALLBACK(lyrics_motion), self);
  g_signal_connect(self->lyrics_window, "button-release-event", G_CALLBACK(lyrics_release), self);
  g_signal_connect(self->lyrics_window, "configure-event", G_CALLBACK(lyrics_configure), self);
  g_signal_connect(self->lyrics_window, "delete-event", G_CALLBACK(lyrics_delete), self);
  g_signal_connect(self->lyrics_window, "draw", G_CALLBACK(lyrics_draw), self);
  g_signal_connect(self->lyrics_window, "notify::scale-factor", G_CALLBACK(lyrics_rescaled), self);
  // 先定好大小再放到位置上，不然窗口管理器会按空窗口居中
  resize_lyrics(self);
  apply_lyrics_position(self);
}

static FlValue* lookup(FlValue* values, const char* key) {
  return values != nullptr && fl_value_get_type(values) == FL_VALUE_TYPE_MAP ? fl_value_lookup_string(values, key) : nullptr;
}

static std::string text(FlValue* values, const char* key) {
  auto* value = lookup(values, key);
  return value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_STRING ? fl_value_get_string(value) : "";
}

static double number(FlValue* values, const char* key) {
  auto* value = lookup(values, key);
  if (value == nullptr) return 0;
  if (fl_value_get_type(value) == FL_VALUE_TYPE_INT) return fl_value_get_int(value);
  return fl_value_get_type(value) == FL_VALUE_TYPE_FLOAT ? fl_value_get_float(value) : 0;
}

static gboolean boolean(FlValue* values, const char* key) {
  auto* value = lookup(values, key);
  return value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_BOOL && fl_value_get_bool(value);
}

static void update(DesktopIntegration* self, FlValue* values) {
  const auto previous_position = self->position;
  const auto previous_track = self->track_id;
  self->track_id = text(values, "trackId");
  if (!g_variant_is_object_path(self->track_id.c_str())) self->track_id = "/org/mpris/MediaPlayer2/TrackList/NoTrack";
  self->title = text(values, "title"); self->artist = text(values, "artist"); self->album = text(values, "album");
  self->playing = boolean(values, "playing"); self->has_track = boolean(values, "hasTrack");
  self->shuffle = boolean(values, "shuffle"); self->loop = text(values, "loop");
  self->position = number(values, "position"); self->duration = number(values, "duration");
  self->volume = number(values, "volume"); self->rate = number(values, "rate");
  auto* saved_x = fl_value_lookup_string(values, "lyricsX");
  auto* saved_y = fl_value_lookup_string(values, "lyricsY");
  if (saved_x != nullptr && saved_y != nullptr &&
      (fl_value_get_type(saved_x) == FL_VALUE_TYPE_FLOAT || fl_value_get_type(saved_x) == FL_VALUE_TYPE_INT) &&
      (fl_value_get_type(saved_y) == FL_VALUE_TYPE_FLOAT || fl_value_get_type(saved_y) == FL_VALUE_TYPE_INT)) {
    const double x = fl_value_get_type(saved_x) == FL_VALUE_TYPE_FLOAT ? fl_value_get_float(saved_x) : fl_value_get_int(saved_x);
    const double y = fl_value_get_type(saved_y) == FL_VALUE_TYPE_FLOAT ? fl_value_get_float(saved_y) : fl_value_get_int(saved_y);
    // 只在一开始用一次：之后窗口自己最清楚在哪，晚到的旧位置会把正在拖的窗口拉回去
    if (!self->has_lyrics_position && self->lyrics_window == nullptr) {
      self->has_lyrics_position = TRUE;
      self->lyrics_x = x;
      self->lyrics_y = y;
    }
  }
  if (self->bus != nullptr) {
    GVariantBuilder changed;
    GVariantBuilder invalidated;
    g_variant_builder_init(&changed, G_VARIANT_TYPE("a{sv}"));
    g_variant_builder_init(&invalidated, G_VARIANT_TYPE("as"));
    for (const auto* property : {"Metadata", "PlaybackStatus", "LoopStatus", "Shuffle", "Rate", "Volume", "CanSeek", "CanGoNext", "CanGoPrevious", "CanPause"}) {
      g_variant_builder_add(&changed, "{sv}", property, get_property(nullptr, nullptr, nullptr, "org.mpris.MediaPlayer2.Player", property, nullptr, self));
    }
    g_dbus_connection_emit_signal(self->bus, nullptr, "/org/mpris/MediaPlayer2", "org.freedesktop.DBus.Properties", "PropertiesChanged", g_variant_new("(sa{sv}as)", "org.mpris.MediaPlayer2.Player", &changed, &invalidated), nullptr);
    if (previous_track == self->track_id && std::abs(self->position - previous_position) > 1500000) {
      g_dbus_connection_emit_signal(self->bus, nullptr, "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player", "Seeked", g_variant_new("(x)", self->position), nullptr);
    }
  }
  self->lyrics_visible = boolean(values, "lyricsVisible");
  self->lyrics_locked = boolean(values, "lyricsLocked");
  const double opacity = CLAMP(number(values, "lyricsOpacity"), .25, 1);
  if (std::abs(opacity - self->lyrics_opacity) > .001) {
    self->lyrics_opacity = opacity;
    if (self->lyrics_window != nullptr) gtk_widget_queue_draw(self->lyrics_window);
  }
  if (!self->lyrics_visible) {
    if (self->lyrics_window != nullptr) gtk_widget_hide(self->lyrics_window);
    // 下次打开时别先闪一下旧的歌词
    self->canvas.Clear();
    return;
  }
  apply_lyrics_lock(self);
}

static const uint8_t* bytes(FlValue* values, const char* key, size_t* length) {
  auto* value = lookup(values, key);
  *length = 0;
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_UINT8_LIST) return nullptr;
  *length = fl_value_get_length(value);
  return fl_value_get_uint8_list(value);
}

// 整张歌词图。窗口在第一张图到了以后才建，不会先出现一块空的。
static void show_frame(DesktopIntegration* self, FlValue* values) {
  if (!self->lyrics_visible) return;
  size_t length = 0;
  const uint8_t* pixels = bytes(values, "pixels", &length);
  if (!self->canvas.SetFrame(static_cast<int>(number(values, "width")), static_cast<int>(number(values, "height")), pixels, length)) return;
  const uint8_t* sung = bytes(values, "sung", &length);
  if (sung != nullptr) {
    self->canvas.SetSung(static_cast<int>(number(values, "sungTop")), static_cast<int>(number(values, "sungHeight")), sung, length);
  }
  self->canvas.SetFill(static_cast<int>(number(values, "fill")));
  auto* buttons = lookup(values, "buttons");
  const bool listed = buttons != nullptr && fl_value_get_type(buttons) == FL_VALUE_TYPE_INT32_LIST;
  self->canvas.SetButtons(listed ? fl_value_get_int32_list(buttons) : nullptr, listed ? fl_value_get_length(buttons) : 0);
  if (self->lyrics_window == nullptr) create_lyrics(self);
  resize_lyrics(self);
  if (!gtk_widget_get_visible(self->lyrics_window)) {
    gtk_widget_show(self->lyrics_window);
    apply_lyrics_position(self);
  }
  apply_lyrics_lock(self);
  gtk_widget_queue_draw(self->lyrics_window);
}

static void bus_closed(GDBusConnection*, gboolean remote_peer_vanished, GError* error, gpointer) {
  g_warning("Session bus closed (remote vanished: %d): %s", remote_peer_vanished,
            error != nullptr ? error->message : "no error");
}

static void keep_alive_on_bus_close() {
  static gboolean done = FALSE;
  if (done) return;
  g_autoptr(GDBusConnection) bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
  if (bus == nullptr) return;
  done = TRUE;
  g_dbus_connection_set_exit_on_close(bus, FALSE);
  g_signal_connect(bus, "closed", G_CALLBACK(bus_closed), nullptr);
}

static void notification_open(GSimpleAction*, GVariant* parameter, gpointer data) {
  auto* self = static_cast<DesktopIntegration*>(data);
  if (self->main_window != nullptr) gtk_window_present(self->main_window);
  const gchar* uri = g_variant_get_string(parameter, nullptr);
  g_autoptr(FlValue) arguments = fl_value_new_map();
  fl_value_set_string_take(arguments, "uri", fl_value_new_string(uri));
  fl_method_channel_invoke_method(self->channel, "deepLink", arguments, nullptr, nullptr, nullptr);
}

static void show_notification(DesktopIntegration* self, FlValue* values) {
  if (values == nullptr || fl_value_get_type(values) != FL_VALUE_TYPE_MAP) return;
  GApplication* application = g_application_get_default();
  if (application == nullptr) return;
  if (!self->notification_action) {
    static const GActionEntry entries[] = {
        {"notify-open", notification_open, "s", nullptr, nullptr, {0, 0, 0}},
    };
    g_action_map_add_action_entries(G_ACTION_MAP(application), entries,
                                    G_N_ELEMENTS(entries), self);
    self->notification_action = TRUE;
  }
  const std::string title = text(values, "title");
  const std::string body = text(values, "body");
  const std::string uri = text(values, "uri");
  g_autoptr(GNotification) notification =
      g_notification_new(title.empty() ? "NekoPlayer" : title.c_str());
  if (!body.empty()) g_notification_set_body(notification, body.c_str());
  g_notification_set_priority(notification, G_NOTIFICATION_PRIORITY_NORMAL);
  if (!uri.empty()) {
    g_notification_set_default_action_and_target_value(
        notification, "app.notify-open", g_variant_new_string(uri.c_str()));
  }
  g_application_send_notification(application, "neko-social", notification);
}

static void channel_call(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  auto* self = static_cast<DesktopIntegration*>(data);
  const std::string method(fl_method_call_get_name(call));
  g_autoptr(FlValue) result = fl_value_new_map();
  if (method == "initialize") {
    // The session bus is a process-wide singleton: set this before the tray
    // proxy uses it so a bus disconnect cannot exit() the whole app.
    keep_alive_on_bus_close();
    start_tray(self);
    if (self->bus == nullptr) {
      self->bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
      if (self->bus != nullptr) {
        g_dbus_connection_set_exit_on_close(self->bus, FALSE);
        self->node = g_dbus_node_info_new_for_xml(introspection, nullptr);
        self->root_registration = g_dbus_connection_register_object(self->bus, "/org/mpris/MediaPlayer2", self->node->interfaces[0], &vtable, self, nullptr, nullptr);
        self->player_registration = g_dbus_connection_register_object(self->bus, "/org/mpris/MediaPlayer2", self->node->interfaces[1], &vtable, self, nullptr, nullptr);
        const std::string name = "org.mpris.MediaPlayer2.NekoPlayer.instance" + std::to_string(getpid());
        self->owner = g_bus_own_name_on_connection(self->bus, name.c_str(), G_BUS_NAME_OWNER_FLAGS_NONE, nullptr, nullptr, nullptr, nullptr);
      }
    }
    fl_value_set_string_take(result, "media", fl_value_new_bool(self->player_registration != 0 && self->root_registration != 0));
    fl_value_set_string_take(result, "lyrics", fl_value_new_bool(TRUE));
    fl_value_set_string_take(result, "positioning", fl_value_new_bool(self->positioning));
    fl_value_set_string_take(result, "tray", fl_value_new_bool(tray_available(self)));
  } else if (method == "configureTray") {
    read_tray_labels(self, fl_method_call_get_args(call));
    read_tray_items(self, fl_method_call_get_args(call));
    apply_tray_labels(self);
    self->close_to_tray = boolean(fl_method_call_get_args(call), "closeToTray") && tray_available(self);
    g_autoptr(FlValue) enabled = fl_value_new_bool(self->close_to_tray);
    fl_method_call_respond_success(call, enabled, nullptr);
    return;
  } else if (method == "deviceInfo") {
    // GPU enumeration is Windows-specific; the Dart fallback treats unknown
    // adapters conservatively.
    fl_value_set_string_take(result, "gpu", fl_value_new_string(""));
    fl_value_set_string_take(result, "dedicatedVideoMemoryMb", fl_value_new_int(0));
  } else if (method == "setFullscreen") {
    FlValue* args = fl_method_call_get_args(call);
    const bool enable = args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_BOOL && fl_value_get_bool(args);
    if (enable) gtk_window_fullscreen(self->main_window);
    else gtk_window_unfullscreen(self->main_window);
  } else if (method == "overlayMetrics") {
    g_autoptr(FlValue) metrics = lyrics_metrics(self);
    fl_method_call_respond_success(call, metrics, nullptr);
    return;
  } else if (method == "overlayFrame") {
    show_frame(self, fl_method_call_get_args(call));
    g_autoptr(FlValue) metrics = lyrics_metrics(self);
    fl_method_call_respond_success(call, metrics, nullptr);
    return;
  } else if (method == "overlayPatch") {
    FlValue* args = fl_method_call_get_args(call);
    size_t length = 0;
    const uint8_t* pixels = bytes(args, "pixels", &length);
    if (self->canvas.Patch(static_cast<int>(number(args, "top")), static_cast<int>(number(args, "height")), pixels, length) &&
        self->lyrics_window != nullptr) {
      gtk_widget_queue_draw(self->lyrics_window);
    }
  } else if (method == "overlayFill") {
    self->canvas.SetFill(static_cast<int>(number(fl_method_call_get_args(call), "fill")));
    if (self->lyrics_window != nullptr) gtk_widget_queue_draw(self->lyrics_window);
  } else if (method == "overlayReset") {
    reset_lyrics(self);
  } else if (method == "show") gtk_window_present(self->main_window);
  else if (method == "state") update(self, fl_method_call_get_args(call));
  else if (method == "notify") show_notification(self, fl_method_call_get_args(call));
  else if (method == "dispose") {
    stop_tray(self);
    stop_media(self);
    if (self->lyrics_window != nullptr) gtk_widget_hide(self->lyrics_window);
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  fl_method_call_respond_success(call, result, nullptr);
}

DesktopIntegration* desktop_integration_new(FlView* view, GtkWindow* window) {
  auto* self = new DesktopIntegration();
  self->main_window = GTK_WINDOW(g_object_ref(window));
  const char* display_type = G_OBJECT_TYPE_NAME(gtk_widget_get_display(GTK_WIDGET(window)));
  const gboolean x11 = g_strcmp0(display_type, "GdkX11Display") == 0;
  self->x11 = x11;
  const auto& layer = layer_shell_api();
  self->layer_shell = !x11 && layer.is_supported != nullptr && layer.is_supported();
  self->positioning = x11 || self->layer_shell;
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel = fl_method_channel_new(fl_engine_get_binary_messenger(fl_view_get_engine(view)), "top.nekoh2o/desktop", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, channel_call, self, nullptr);
  return self;
}

void desktop_integration_free(DesktopIntegration* self) {
  if (self == nullptr) return;
  stop_tray(self);
  stop_media(self);
  if (self->lyrics_window != nullptr) gtk_widget_destroy(self->lyrics_window);
  fl_method_channel_set_method_call_handler(self->channel, nullptr, nullptr, nullptr);
  g_clear_object(&self->channel);
  g_clear_object(&self->main_window);
  delete self;
}
