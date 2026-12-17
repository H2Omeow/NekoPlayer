#include "web_login.h"

#include <dlfcn.h>
#include <string>
#include <utility>

namespace {
constexpr char kLoginPage[] = "https://passport.bilibili.com/login";
constexpr char kCookiePage[] = "https://www.bilibili.com/";

GList* (*cookies_get_finish)(void*, GAsyncResult*, GError**) = nullptr;

// Resolved with dlopen like in lyrics_view.cc: the runner must start without WebKitGTK.
struct Api {
  bool loaded = false;
  GType (*view_get_type)() = nullptr;
  void (*view_load_uri)(void*, const char*) = nullptr;
  void* (*view_get_data_manager)(void*) = nullptr;
  void* (*manager_get_cookie_manager)(void*) = nullptr;
  void (*cookies_get)(void*, const char*, GCancellable*, GAsyncReadyCallback, gpointer) = nullptr;
  const char* (*cookie_name)(void*) = nullptr;
  const char* (*cookie_value)(void*) = nullptr;
  void (*cookie_free)(void*) = nullptr;
};

template <typename T>
bool resolve(void* handle, const char* name, T* target) {
  *target = reinterpret_cast<T>(dlsym(handle, name));
  return *target != nullptr;
}

bool load_api(Api* api) {
  if (api->loaded) return true;
  void* webkit = dlopen("libwebkit2gtk-4.1.so.0", RTLD_NOW | RTLD_LOCAL);
  void* soup = dlopen("libsoup-3.0.so.0", RTLD_NOW | RTLD_LOCAL);
  if (webkit == nullptr || soup == nullptr) return false;
  api->loaded = resolve(webkit, "webkit_web_view_get_type", &api->view_get_type) &&
                resolve(webkit, "webkit_web_view_load_uri", &api->view_load_uri) &&
                resolve(webkit, "webkit_web_view_get_website_data_manager", &api->view_get_data_manager) &&
                resolve(webkit, "webkit_website_data_manager_get_cookie_manager", &api->manager_get_cookie_manager) &&
                resolve(webkit, "webkit_cookie_manager_get_cookies", &api->cookies_get) &&
                resolve(webkit, "webkit_cookie_manager_get_cookies_finish", &cookies_get_finish) &&
                resolve(soup, "soup_cookie_get_name", &api->cookie_name) &&
                resolve(soup, "soup_cookie_get_value", &api->cookie_value) &&
                resolve(soup, "soup_cookie_free", &api->cookie_free);
  return api->loaded;
}
}  // namespace

struct WebLogin {
  GtkWindow* parent = nullptr;
  FlMethodChannel* channel = nullptr;
  Api api;
  GtkWidget* window = nullptr;
  GtkWidget* view = nullptr;
  FlMethodCall* pending = nullptr;
  GCancellable* cancellable = nullptr;
  guint timer = 0;
  std::string cookie;
};

// Answers the waiting Dart call; an empty cookie means the user closed the window.
static void finish(WebLogin* self, const char* cookie) {
  if (self->timer != 0) g_source_remove(self->timer);
  self->timer = 0;
  self->cookie.clear();
  if (self->cancellable != nullptr) g_cancellable_cancel(self->cancellable);
  g_clear_object(&self->cancellable);
  if (self->pending != nullptr) {
    g_autoptr(FlValue) result = fl_value_new_string(cookie);
    fl_method_call_respond_success(self->pending, result, nullptr);
    g_clear_object(&self->pending);
  }
  if (self->window != nullptr) {
    GtkWidget* window = self->window;
    self->window = nullptr;
    self->view = nullptr;
    g_signal_handlers_disconnect_by_data(window, self);
    gtk_widget_destroy(window);
  }
}

static gboolean signed_in_idle(gpointer data) {
  auto* self = static_cast<WebLogin*>(data);
  self->timer = 0;
  const std::string cookie = std::move(self->cookie);
  self->cookie.clear();
  finish(self, cookie.c_str());
  return G_SOURCE_REMOVE;
}

static void cookies_ready(GObject* source, GAsyncResult* result, gpointer data) {
  // After a cancel |data| may already be gone, so look at the error first.
  g_autoptr(GError) error = nullptr;
  GList* cookies = cookies_get_finish(source, result, &error);
  if (error != nullptr) return;
  auto* self = static_cast<WebLogin*>(data);
  std::string text;
  bool signed_in = false;
  for (GList* item = cookies; item != nullptr; item = item->next) {
    const std::string name = self->api.cookie_name(item->data);
    const std::string value = self->api.cookie_value(item->data);
    if (name == "SESSDATA" && !value.empty()) signed_in = true;
    if (!text.empty()) text += "; ";
    text += name + "=" + value;
    self->api.cookie_free(item->data);
  }
  g_list_free(cookies);
  if (!signed_in || self->pending == nullptr || !self->cookie.empty()) return;
  // WebKit still uses the view's cookie manager after this callback returns,
  // so the window must not be destroyed from here.
  self->cookie = std::move(text);
  if (self->timer != 0) g_source_remove(self->timer);
  self->timer = g_idle_add(signed_in_idle, self);
}

static gboolean check_cookies(gpointer data) {
  auto* self = static_cast<WebLogin*>(data);
  void* manager = self->api.manager_get_cookie_manager(self->api.view_get_data_manager(self->view));
  self->api.cookies_get(manager, kCookiePage, self->cancellable, cookies_ready, self);
  return G_SOURCE_CONTINUE;
}

static void window_closed(GtkWidget*, gpointer data) {
  auto* self = static_cast<WebLogin*>(data);
  self->window = nullptr;
  self->view = nullptr;
  finish(self, "");
}

static void open_window(WebLogin* self, const char* title) {
  self->window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  gtk_window_set_title(GTK_WINDOW(self->window), title);
  gtk_window_set_default_size(GTK_WINDOW(self->window), 1120, 720);
  gtk_window_set_transient_for(GTK_WINDOW(self->window), self->parent);
  gtk_window_set_position(GTK_WINDOW(self->window), GTK_WIN_POS_CENTER_ON_PARENT);
  // Ephemeral: the page's cookies and storage disappear with the window.
  self->view = GTK_WIDGET(g_object_new(self->api.view_get_type(), "is-ephemeral", TRUE, nullptr));
  gtk_container_add(GTK_CONTAINER(self->window), self->view);
  g_signal_connect(self->window, "destroy", G_CALLBACK(window_closed), self);
  self->cancellable = g_cancellable_new();
  self->timer = g_timeout_add(1000, check_cookies, self);
  self->api.view_load_uri(self->view, kLoginPage);
  gtk_widget_show_all(self->window);
}

static void channel_call(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  auto* self = static_cast<WebLogin*>(data);
  const std::string method(fl_method_call_get_name(call));
  if (method == "isAvailable") {
    g_autoptr(FlValue) result = fl_value_new_bool(load_api(&self->api));
    fl_method_call_respond_success(call, result, nullptr);
  } else if (method == "open") {
    if (!load_api(&self->api)) {
      fl_method_call_respond_error(call, "unavailable", "WebKitGTK is missing", nullptr, nullptr);
      return;
    }
    finish(self, "");
    FlValue* title = fl_method_call_get_args(call);
    self->pending = FL_METHOD_CALL(g_object_ref(call));
    open_window(self, title != nullptr && fl_value_get_type(title) == FL_VALUE_TYPE_STRING ? fl_value_get_string(title) : "NekoPlayer");
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
  }
}

WebLogin* web_login_new(FlView* view, GtkWindow* parent) {
  auto* self = new WebLogin();
  self->parent = parent;
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel = fl_method_channel_new(fl_engine_get_binary_messenger(fl_view_get_engine(view)), "top.nekoh2o/web_login", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, channel_call, self, nullptr);
  return self;
}

void web_login_free(WebLogin* self) {
  if (self == nullptr) return;
  fl_method_channel_set_method_call_handler(self->channel, nullptr, nullptr, nullptr);
  finish(self, "");
  g_clear_object(&self->channel);
  delete self;
}
