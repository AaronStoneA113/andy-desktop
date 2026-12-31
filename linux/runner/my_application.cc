#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  gint saved_w;
  gint saved_h;
  gint saved_x;
  gint saved_y;
  gboolean was_maximized;
  guint anim_timer_id;
  gint64 anim_start_us;
  gint anim_duration_ms;
  gint anim_from_x;
  gint anim_from_y;
  gint anim_from_w;
  gint anim_from_h;
  gint anim_to_x;
  gint anim_to_y;
  gint anim_to_w;
  gint anim_to_h;
  gboolean anim_maximize_end;
};

static void stop_window_anim(MyApplication* self) {
  if (self->anim_timer_id != 0) {
    g_source_remove(self->anim_timer_id);
    self->anim_timer_id = 0;
  }
}

static gboolean window_anim_tick_cb(gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (self->window == nullptr || !GTK_IS_WIDGET(self->window)) {
    self->anim_timer_id = 0;
    return G_SOURCE_REMOVE;
  }
  gint64 elapsed_ms = (g_get_monotonic_time() - self->anim_start_us) / 1000;
  double p = self->anim_duration_ms > 0
      ? (double)elapsed_ms / (double)self->anim_duration_ms
      : 1.0;
  if (p >= 1.0) p = 1.0;
  double inv = 1.0 - p;
  double t = 1.0 - (inv * inv * inv);

  gint x = (gint)(self->anim_from_x + (self->anim_to_x - self->anim_from_x) * t + 0.5);
  gint y = (gint)(self->anim_from_y + (self->anim_to_y - self->anim_from_y) * t + 0.5);
  gint w = (gint)(self->anim_from_w + (self->anim_to_w - self->anim_from_w) * t + 0.5);
  gint h = (gint)(self->anim_from_h + (self->anim_to_h - self->anim_from_h) * t + 0.5);

  gtk_window_move(self->window, x, y);
  gtk_window_resize(self->window, w, h);

  if (p >= 1.0) {
    self->anim_timer_id = 0;
    if (self->anim_maximize_end) {
      gtk_window_maximize(self->window);
    }
    return G_SOURCE_REMOVE;
  }
  return G_SOURCE_CONTINUE;
}

static void animate_window_geometry(MyApplication* self,
                                    gint to_x, gint to_y,
                                    gint to_w, gint to_h,
                                    gint duration_ms,
                                    gboolean maximize_end) {
  stop_window_anim(self);
  gtk_window_get_position(self->window, &self->anim_from_x, &self->anim_from_y);
  gtk_window_get_size(self->window, &self->anim_from_w, &self->anim_from_h);
  self->anim_to_x = to_x;
  self->anim_to_y = to_y;
  self->anim_to_w = to_w;
  self->anim_to_h = to_h;
  self->anim_duration_ms = duration_ms;
  self->anim_maximize_end = maximize_end;
  self->anim_start_us = g_get_monotonic_time();
  self->anim_timer_id = g_timeout_add(16, window_anim_tick_cb, self);
}

static void window_method_call_cb(FlMethodChannel* channel,
                                  FlMethodCall* method_call,
                                  gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  GtkWindow* window = self->window;
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (window == nullptr) {
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "startDrag") == 0) {
    GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
    GdkSeat* seat = gdk_display_get_default_seat(display);
    GdkDevice* pointer = seat != nullptr ? gdk_seat_get_pointer(seat) : nullptr;
    gint rx = 0;
    gint ry = 0;
    if (pointer != nullptr) {
      gdk_device_get_position(pointer, nullptr, &rx, &ry);
    }
    gtk_window_begin_move_drag(window, 1, rx, ry, GDK_CURRENT_TIME);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "minimize") == 0) {
    gtk_window_iconify(window);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "toggleMaximize") == 0) {
    if (gtk_window_is_maximized(window)) {
      gtk_window_unmaximize(window);
    } else {
      gtk_window_maximize(window);
    }
    gboolean now_max = gtk_window_is_maximized(window);
    g_autoptr(FlValue) result = fl_value_new_bool(now_max);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "isMaximized") == 0) {
    g_autoptr(FlValue) result =
        fl_value_new_bool(gtk_window_is_maximized(window));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "close") == 0) {
    gtk_window_close(window);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "setMiniOverlay") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    gboolean enabled = (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_BOOL)
        ? fl_value_get_bool(args)
        : FALSE;
    if (enabled) {
      self->was_maximized = gtk_window_is_maximized(window);
      gtk_window_get_size(window, &self->saved_w, &self->saved_h);
      gtk_window_get_position(window, &self->saved_x, &self->saved_y);
      if (self->was_maximized) {
        gtk_window_unmaximize(window);
      }
      gtk_window_set_keep_above(window, TRUE);
      gtk_widget_set_opacity(GTK_WIDGET(window), 0.88);
      animate_window_geometry(self, self->saved_x, self->saved_y, 480, 260, 180, FALSE);
    } else {
      gtk_window_set_keep_above(window, FALSE);
      gtk_widget_set_opacity(GTK_WIDGET(window), 1.0);
      gint w = self->saved_w > 500 ? self->saved_w : 1100;
      gint h = self->saved_h > 300 ? self->saved_h : 760;
      animate_window_geometry(self, self->saved_x, self->saved_y, w, h, 180, self->was_maximized);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "setOverlayOpacity") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    double op = (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_FLOAT)
        ? fl_value_get_float(args)
        : 0.88;
    if (op < 0.35) op = 0.35;
    if (op > 1.0) op = 1.0;
    gtk_widget_set_opacity(GTK_WIDGET(window), op);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  fl_method_call_respond(method_call, response, nullptr);
}

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->window = window;

  gtk_window_set_title(window, "Andy");
  gtk_window_set_decorated(window, FALSE);

  gtk_window_set_default_size(window, 1100, 760);
  gtk_window_set_icon_name(window, "andy");
  g_autofree gchar* exe_path = g_file_read_link("/proc/self/exe", nullptr);
  if (exe_path != nullptr) {
    g_autofree gchar* exe_dir = g_path_get_dirname(exe_path);
    g_autofree gchar* icon_path = g_build_filename(
        exe_dir, "data", "flutter_assets", "assets", "icon", "andy_icon.png",
        nullptr);
    if (g_file_test(icon_path, G_FILE_TEST_EXISTS)) {
      gtk_window_set_icon_from_file(window, icon_path, nullptr);
    }
  }

  g_autoptr(FlDartProject) project = fl_dart_project_new();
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

  FlEngine* engine = fl_view_get_engine(view);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) window_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(engine), "com.andy.desktop/window",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      window_channel, window_method_call_cb, self, nullptr);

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
  g_spawn_command_line_sync("sudo -k", nullptr, nullptr, nullptr, nullptr);

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  stop_window_anim(self);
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
