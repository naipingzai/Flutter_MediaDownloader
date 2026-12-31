#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <gio/gio.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include <limits.h>
#include <unistd.h>

#include <string>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  FlMethodChannel* foreground_channel;
  GtkWindow* window;
  GDBusConnection* dbus;
  gchar* inhibit_iface;
  gchar* inhibit_path;
  guint32 inhibit_cookie;
  gboolean inhibiting;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// 窗口图标：bundle data 目录下的 app_icon.png（相对可执行文件定位）
static void set_window_icon() {
  char exe[PATH_MAX];
  ssize_t len = readlink("/proc/self/exe", exe, sizeof(exe) - 1);
  if (len <= 0) {
    return;
  }
  exe[len] = '\0';
  std::string path(exe);
  const size_t slash = path.find_last_of('/');
  if (slash == std::string::npos) {
    return;
  }
  path = path.substr(0, slash) + "/data/app_icon.png";
  gtk_window_set_default_icon_from_file(path.c_str(), nullptr);
}


// ── 前台保活：通过 freedesktop ScreenSaver / GNOME SessionManager D-Bus Inhibit 阻止自动息屏 ──

static GDBusConnection* get_session_bus(MyApplication* self) {
  if (self->dbus != nullptr) return self->dbus;
  GError* error = nullptr;
  self->dbus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &error);
  if (error != nullptr) {
    g_error_free(error);
    self->dbus = nullptr;
  }
  return self->dbus;
}

static gboolean try_inhibit(MyApplication* self,
                            const gchar* name,
                            const gchar* path,
                            const gchar* iface,
                            GVariant* args) {
  GError* error = nullptr;
  GVariant* reply = g_dbus_connection_call_sync(
      self->dbus, name, path, iface, "Inhibit", args, G_VARIANT_TYPE("(u)"),
      G_DBUS_CALL_FLAGS_NONE, 2000, nullptr, &error);
  if (reply == nullptr) {
    if (error != nullptr) g_error_free(error);
    return FALSE;
  }
  guint32 cookie = 0;
  g_variant_get(reply, "(u)", &cookie);
  g_variant_unref(reply);
  self->inhibit_cookie = cookie;
  g_clear_pointer(&self->inhibit_iface, g_free);
  g_clear_pointer(&self->inhibit_path, g_free);
  self->inhibit_iface = g_strdup(iface);
  self->inhibit_path = g_strdup(path);
  self->inhibiting = TRUE;
  return TRUE;
}

static void clear_inhibit(MyApplication* self) {
  if (!self->inhibiting || self->dbus == nullptr) {
    self->inhibiting = FALSE;
    return;
  }
  g_dbus_connection_call_sync(
      self->dbus, self->inhibit_iface, self->inhibit_path, self->inhibit_iface,
      "UnInhibit", g_variant_new("(u)", self->inhibit_cookie), nullptr,
      G_DBUS_CALL_FLAGS_NONE, 1000, nullptr, nullptr);
  self->inhibiting = FALSE;
}

static gboolean set_keep_screen_on(MyApplication* self, gboolean enabled) {
  if (!enabled) {
    clear_inhibit(self);
    return TRUE;
  }
  if (self->inhibiting) return TRUE;
  if (get_session_bus(self) == nullptr) return FALSE;
  if (try_inhibit(self, "org.freedesktop.ScreenSaver",
                  "/org/freedesktop/ScreenSaver", "org.freedesktop.ScreenSaver",
                  g_variant_new("(ss)", "MediaDownloader", "前台保活"))) {
    return TRUE;
  }
  if (try_inhibit(self, "org.freedesktop.ScreenSaver", "/ScreenSaver",
                  "org.freedesktop.ScreenSaver",
                  g_variant_new("(ss)", "MediaDownloader", "前台保活"))) {
    return TRUE;
  }
  if (try_inhibit(self, "org.gnome.SessionManager",
                  "/org/gnome/SessionManager", "org.gnome.SessionManager",
                  g_variant_new("(susu)", "MediaDownloader", (guint32)0,
                                "前台保活", (guint32)8))) {
    return TRUE;
  }
  return FALSE;
}

static gboolean args_bool(FlValue* args) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return FALSE;
  }
  FlValue* value = fl_value_lookup_string(args, "enabled");
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_BOOL) {
    return FALSE;
  }
  return fl_value_get_bool(value);
}

static void foreground_method_call_cb(FlMethodChannel* channel,
                                      FlMethodCall* method_call,
                                      gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* name = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  if (g_strcmp0(name, "setKeepScreenOn") == 0) {
    const gboolean ok = set_keep_screen_on(self, args_bool(args));
    fl_method_call_respond_success(method_call, fl_value_new_bool(ok), nullptr);
  } else if (g_strcmp0(name, "setBlackout") == 0) {
    const gboolean enabled = args_bool(args);
    if (self->window != nullptr) {
      if (enabled) {
        gtk_window_fullscreen(self->window);
      } else {
        gtk_window_unfullscreen(self->window);
      }
    }
    fl_method_call_respond_success(method_call, fl_value_new_bool(TRUE),
                                   nullptr);
  } else if (g_strcmp0(name, "query") == 0) {
    FlValue* result = fl_value_new_map();
    fl_value_set_string_take(result, "supported", fl_value_new_bool(TRUE));
    fl_value_set_string_take(result, "enabled",
                             fl_value_new_bool(self->inhibiting));
    fl_method_call_respond_success(method_call, result, nullptr);
  } else {
    fl_method_call_respond_not_implemented(method_call, nullptr);
  }
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  set_window_icon();
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Use a header bar when running in GNOME as this is the common style used
  // by applications and is the setup most users will be using (e.g. Ubuntu
  // desktop).
  // If running on X and not using GNOME then just use a traditional title bar
  // in case the window manager does more exotic layout, e.g. tiling.
  // If running on Wayland assume the header bar will work (may need changing
  // if future cases occur).
  gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      use_header_bar = FALSE;
    }
  }
#endif
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "媒体下载器");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "媒体下载器");
  }

  gtk_window_set_default_size(window, 1280, 720);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  // Linux 桌面使用 Skia 渲染，规避 Impeller 在部分 GL 驱动下的字形图集校验报错
  fl_dart_project_set_enable_impeller(project, FALSE);
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  self->window = window;
  FlMethodCodec* codec = FL_METHOD_CODEC(fl_standard_method_codec_new());
  self->foreground_channel = FL_METHOD_CHANNEL(g_object_ref_sink(
      fl_method_channel_new(fl_engine_get_binary_messenger(fl_view_get_engine(view)),
                            "media_downloader/foreground_keep_alive", codec)));
  fl_method_channel_set_method_call_handler(
      self->foreground_channel, foreground_method_call_cb, self, nullptr);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  clear_inhibit(self);
  g_clear_object(&self->foreground_channel);
  g_clear_object(&self->dbus);
  g_clear_pointer(&self->inhibit_iface, g_free);
  g_clear_pointer(&self->inhibit_path, g_free);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
