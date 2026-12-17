#pragma once

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Opens bilibili's own login page in a separate window and hands the login
// cookies back once the user has signed in. Nothing is kept on disk.
struct WebLogin;

WebLogin* web_login_new(FlView* view, GtkWindow* parent);
void web_login_free(WebLogin* self);
