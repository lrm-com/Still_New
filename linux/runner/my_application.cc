#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"
// 桌面歌词使用 desktop_multi_window 的独立窗口：
// Linux 上子窗口引擎不会自动注册插件，必须在这里挂回调，
// 否则子窗口收不到 mixin.one/flutter_multi_window_channel 的调用（黑屏 + MissingPluginException）。
#include <desktop_multi_window/desktop_multi_window_plugin.h>
#include <screen_retriever/screen_retriever_plugin.h>
#include <window_manager/window_manager_plugin.h>

#include <cstdlib>
#include <cstring>

// ---------------------------------------------------------------------------
// 桌面歌词窗口（`still --desktop-lyrics`，环境变量 STILL_DESKTOP_LYRICS=1）
//
// 两件 Flutter / window_manager 在 Linux 上做不到的事在这里补齐：
//  1. 真透明：必须给 GtkWindow 选 RGBA visual，否则窗口没有 alpha 通道，
//     Dart 侧写 Colors.transparent 也只会被合成成黑块。
//  2. 鼠标穿透：window_manager 走 GdkWindow 级 input shape，GTK 会在
//     realize / 尺寸·状态变化时用 gtk_widget_update_input_shape 覆盖掉，
//     必须改用 widget 级 gtk_widget_input_shape_combine_region。
// ---------------------------------------------------------------------------
static gboolean is_lyrics_process(char** args) {
  const gchar* flag = g_getenv("STILL_DESKTOP_LYRICS");
  if (flag != nullptr && g_strcmp0(flag, "1") == 0) {
    return TRUE;
  }
  if (args != nullptr) {
    for (int i = 0; args[i] != nullptr; ++i) {
      if (g_strcmp0(args[i], "--desktop-lyrics") == 0) {
        return TRUE;
      }
    }
  }
  return FALSE;
}

static void parse_lyrics_size(char** args, int* out_w, int* out_h) {
  if (args == nullptr) return;
  const char* prefix = "--frame=";
  const size_t prefix_len = std::strlen(prefix);
  for (int idx = 0; args[idx] != nullptr; ++idx) {
    if (std::strncmp(args[idx], prefix, prefix_len) != 0) continue;
    const char* cur = args[idx] + prefix_len;
    double vals[4] = {0.0, 0.0, 0.0, 0.0};
    bool ok = true;
    for (int i = 0; i < 4; ++i) {
      char* end = nullptr;
      vals[i] = std::strtod(cur, &end);
      if (end == cur) {
        ok = false;
        break;
      }
      if (i < 3) {
        if (*end != ',') {
          ok = false;
          break;
        }
        cur = end + 1;
      }
    }
    if (ok && vals[2] >= 240.0 && vals[3] >= 80.0) {
      *out_w = static_cast<int>(vals[2]);
      *out_h = static_cast<int>(vals[3]);
    }
    return;
  }
}

static void register_lyrics_plugins(FlPluginRegistry* registry) {
  g_autoptr(FlPluginRegistrar) screen_retriever_registrar =
      fl_plugin_registry_get_registrar_for_plugin(registry,
                                                  "ScreenRetrieverPlugin");
  screen_retriever_plugin_register_with_registrar(screen_retriever_registrar);
  g_autoptr(FlPluginRegistrar) window_manager_registrar =
      fl_plugin_registry_get_registrar_for_plugin(registry,
                                                  "WindowManagerPlugin");
  window_manager_plugin_register_with_registrar(window_manager_registrar);
}

// ---------------------------------------------------------------------------
// 歌词窗口的鼠标穿透（input shape）
//
// 两个坑（第九轮踩过）：
//  1. 只给顶层 GtkWindow 设 input shape 不够 —— Flutter 的 FlView 自带 GdkWindow，
//     事件打在子窗口上照样被吃掉，必须递归设到每个有自己 GdkWindow 的 widget。
//  2. GTK 会在 realize / size-allocate / 状态变化之后重算 input shape 把我们的
//     覆盖掉，所以要把当前 region 记下来并在这些信号里重新应用。
// ---------------------------------------------------------------------------

// 当前期望的 input region：nullptr = 正常（整窗可交互）
static cairo_region_t* g_lyrics_region = nullptr;
static gboolean g_lyrics_passthrough = FALSE;

static void lyrics_apply_region_to_widget(GtkWidget* widget, gpointer) {
  // 只有「自带 GdkWindow」的 widget 才能设 input shape；
  // 对无窗口 widget 调用会触发 Gtk-CRITICAL 断言（事件本来就落到父窗口上，
  // 由顶层的 shape 统一决定，跳过即可）。
  if (gtk_widget_get_has_window(widget)) {
    gtk_widget_input_shape_combine_region(
        widget, g_lyrics_passthrough ? g_lyrics_region : nullptr);
  }
  if (GTK_IS_CONTAINER(widget)) {
    gtk_container_forall(GTK_CONTAINER(widget), lyrics_apply_region_to_widget,
                         nullptr);
  }
}

static void lyrics_apply_region(GtkWindow* window) {
  GtkWidget* widget = GTK_WIDGET(window);
  lyrics_apply_region_to_widget(widget, nullptr);

  // 顶层 GdkWindow 也直接设一次（widget 级在某些 GTK 版本上不覆盖 toplevel）
  GdkWindow* gdk_window = gtk_widget_get_window(widget);
  if (gdk_window != nullptr) {
    if (!g_lyrics_passthrough) {
      gdk_window_input_shape_combine_region(gdk_window, nullptr, 0, 0);
    } else {
      cairo_region_t* region =
          g_lyrics_region != nullptr ? g_lyrics_region : cairo_region_create();
      gdk_window_input_shape_combine_region(gdk_window, region, 0, 0);
      if (region != g_lyrics_region) cairo_region_destroy(region);
    }
  }

  GdkDisplay* display = gtk_widget_get_display(widget);
  if (display != nullptr) gdk_display_flush(display);
}

// GTK 重算过 shape 之后再贴一次（两种信号签名各一个回调）
static void lyrics_size_allocate_cb(GtkWidget* widget, GdkRectangle*, gpointer) {
  if (!g_lyrics_passthrough) return;
  GtkWidget* top = gtk_widget_get_toplevel(widget);
  if (GTK_IS_WINDOW(top)) lyrics_apply_region(GTK_WINDOW(top));
}

static gboolean lyrics_event_reapply_cb(GtkWidget* widget, GdkEvent*, gpointer) {
  if (g_lyrics_passthrough) {
    GtkWidget* top = gtk_widget_get_toplevel(widget);
    if (GTK_IS_WINDOW(top)) lyrics_apply_region(GTK_WINDOW(top));
  }
  return FALSE;
}

static void lyrics_set_region(GtkWindow* window, gboolean passthrough,
                              FlValue* rects) {
  if (g_lyrics_region != nullptr) {
    cairo_region_destroy(g_lyrics_region);
    g_lyrics_region = nullptr;
  }
  g_lyrics_passthrough = passthrough;

  if (passthrough) {
    g_lyrics_region = cairo_region_create();  // 空 = 全穿透
    if (rects != nullptr && fl_value_get_type(rects) == FL_VALUE_TYPE_LIST) {
      for (size_t i = 0; i < fl_value_get_length(rects); i++) {
        FlValue* item = fl_value_get_list_value(rects, i);
        if (fl_value_get_type(item) != FL_VALUE_TYPE_LIST ||
            fl_value_get_length(item) < 4) {
          continue;
        }
        cairo_rectangle_int_t r;
        r.x = static_cast<int>(
            fl_value_get_float(fl_value_get_list_value(item, 0)));
        r.y = static_cast<int>(
            fl_value_get_float(fl_value_get_list_value(item, 1)));
        r.width = static_cast<int>(
            fl_value_get_float(fl_value_get_list_value(item, 2)));
        r.height = static_cast<int>(
            fl_value_get_float(fl_value_get_list_value(item, 3)));
        if (r.width > 0 && r.height > 0) {
          cairo_region_union_rectangle(g_lyrics_region, &r);
        }
      }
    }
  }
  lyrics_apply_region(window);
}

static void lyrics_set_click_through(GtkWindow* window, gboolean on) {
  lyrics_set_region(window, on, nullptr);
}

static void lyrics_method_call_cb(FlMethodChannel* channel,
                                  FlMethodCall* method_call,
                                  gpointer user_data) {
  GtkWindow* window = GTK_WINDOW(user_data);
  const gchar* name = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (g_strcmp0(name, "setClickThrough") == 0) {
    gboolean on = args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_BOOL
                      ? fl_value_get_bool(args)
                      : FALSE;
    lyrics_set_click_through(window, on);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(name, "setInputRegion") == 0) {
    gboolean passthrough = FALSE;
    FlValue* rects = nullptr;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* p = fl_value_lookup_string(args, "passthrough");
      if (p != nullptr && fl_value_get_type(p) == FL_VALUE_TYPE_BOOL) {
        passthrough = fl_value_get_bool(p);
      }
      rects = fl_value_lookup_string(args, "rects");
    }
    // Dart 侧：passthrough=false 表示恢复正常；true 且 rects 为空表示全穿透
    lyrics_set_region(window, passthrough, rects);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(name, "setKeepAbove") == 0) {
    gboolean on = args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_BOOL
                      ? fl_value_get_bool(args)
                      : FALSE;
    gtk_window_set_keep_above(window, on);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(name, "isComposited") == 0) {
    GdkScreen* screen = gtk_widget_get_screen(GTK_WIDGET(window));
    gboolean composited =
        screen != nullptr && gdk_screen_is_composited(screen);
    g_autoptr(FlValue) value = fl_value_new_bool(composited);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(value));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Failed to respond to %s: %s", name, error->message);
  }
}

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}


// 任务栏 / 窗口管理器里的应用图标。
// Flutter 的 Linux runner 默认不设图标，于是 GNOME/openbox 里显示的是一个灰方块。
// 图标就打包在 bundle 里（assets/logo/app_icon.png），按可执行文件位置找过去。
static void still_set_window_icon(GtkWindow* window) {
  g_autofree gchar* exe = g_file_read_link("/proc/self/exe", nullptr);
  if (exe == nullptr) return;
  g_autofree gchar* dir = g_path_get_dirname(exe);
  g_autofree gchar* icon_path = g_build_filename(
      dir, "data", "flutter_assets", "assets", "logo", "app_icon.png", nullptr);
  if (!g_file_test(icon_path, G_FILE_TEST_EXISTS)) {
    g_warning("[Still] 图标不存在: %s", icon_path);
    return;
  }
  g_autoptr(GError) error = nullptr;
  g_autoptr(GdkPixbuf) icon =
      gdk_pixbuf_new_from_file_at_size(icon_path, 256, 256, &error);
  if (icon == nullptr) {
    g_warning("[Still] 图标加载失败: %s", error != nullptr ? error->message : "?");
    return;
  }
  gtk_window_set_icon(window, icon);
  gtk_window_set_default_icon(icon);
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  const gboolean lyrics_window = is_lyrics_process(self->dart_entrypoint_arguments);

  if (!lyrics_window) {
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
      gtk_header_bar_set_title(header_bar, "Still");
      gtk_header_bar_set_show_close_button(header_bar, TRUE);
      gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
    } else {
      gtk_window_set_title(window, "Still");
    }

    gtk_window_set_default_size(window, 1280, 820);
    still_set_window_icon(window);
  } else {
    int lw = 960;
    int lh = 180;
    parse_lyrics_size(self->dart_entrypoint_arguments, &lw, &lh);
    gtk_window_set_title(window, "Still 桌面歌词");
    gtk_window_set_default_size(window, lw, lh);

    GdkScreen* screen = gtk_widget_get_screen(GTK_WIDGET(window));
    GdkVisual* rgba =
        screen != nullptr ? gdk_screen_get_rgba_visual(screen) : nullptr;
    if (rgba != nullptr) gtk_widget_set_visual(GTK_WIDGET(window), rgba);
    gtk_widget_set_app_paintable(GTK_WIDGET(window), TRUE);
    gtk_window_set_decorated(window, FALSE);
    gtk_window_set_keep_above(window, TRUE);
    gtk_window_set_skip_taskbar_hint(window, TRUE);
    gtk_window_set_skip_pager_hint(window, TRUE);
  }

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // 歌词窗口要真透明（配合上面的 RGBA visual）；主窗口保持不透明黑。
  gdk_rgba_parse(&background_color, lyrics_window ? "#00000000" : "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  if (!lyrics_window) {
    // 主窗口在首帧就绪后直接展示；桌面歌词窗口由 Dart 侧完成越界校验后主动 show
    g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                             self);
  }
  gtk_widget_realize(GTK_WIDGET(view));

  if (lyrics_window) {
    register_lyrics_plugins(FL_PLUGIN_REGISTRY(view));
  } else {
    fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  }

  if (lyrics_window) {
    // GTK 会在这些时机重算 input shape，必须重新贴一次我们的 region
    g_signal_connect_after(view, "size-allocate",
                           G_CALLBACK(lyrics_size_allocate_cb), nullptr);
    g_signal_connect_after(window, "size-allocate",
                           G_CALLBACK(lyrics_size_allocate_cb), nullptr);
    g_signal_connect_after(window, "map-event",
                           G_CALLBACK(lyrics_event_reapply_cb), nullptr);
    g_signal_connect_after(window, "window-state-event",
                           G_CALLBACK(lyrics_event_reapply_cb), nullptr);

    g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
    FlMethodChannel* lyrics_channel = fl_method_channel_new(
        fl_engine_get_binary_messenger(fl_view_get_engine(view)),
        "still/lyrics_window", FL_METHOD_CODEC(codec));
    fl_method_channel_set_method_call_handler(
        lyrics_channel, lyrics_method_call_cb, g_object_ref(window),
        g_object_unref);
  } else {
    desktop_multi_window_plugin_set_window_created_callback(
        [](FlPluginRegistry* registry) { fl_register_plugins(registry); });
    gtk_widget_grab_focus(GTK_WIDGET(view));
  }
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
