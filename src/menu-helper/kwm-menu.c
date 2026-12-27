/*
 * kwm-menu: the menus of kwm (FEATURES.md TR8), GTK 3 menus as waybar and
 * the panel of Xfce show them. kwm itself has no toolkit: it starts this
 * program for each menu, and the menu is a GtkMenu of the GTK theme that kwm
 * follows, with its icons, its cascading submenus and its keyboard.
 *
 * - The menu of a tray item: libdbusmenu-gtk3 builds the GtkMenu from the
 *   dbusmenu of the item (dbusmenu_gtkmenu_new), and sends the events of
 *   the menu to the item ("opened", "clicked", "closed").
 * - The rows that kwm gives, for example the actions of a notification:
 *   the exit status tells the chosen row.
 *
 * The menu is a popup of a window of one pixel on the overlay layer
 * (gtk-layer-shell) at the place of the menu; the window takes the
 * keyboard. The program stops when the menu closes; kwm stops it (SIGTERM)
 * at a click on a window or on the bar, or when the item goes.
 *
 * Usage: kwm-menu X Y RIGHT BOTTOM THEME ICON_THEME DARK dbusmenu BUS_NAME MENU_PATH
 *        kwm-menu X Y RIGHT BOTTOM THEME ICON_THEME DARK rows TITLE ROW...
 *
 *   X, Y    the left edge of the icon and the top of the menu, from the left
 *           and the top of the output (logical pixels);
 *   RIGHT   the margin from the right edge of the output to the right edge
 *           of the icon, or -1: the menu starts at X; else it ends there;
 *   BOTTOM  the margin from the bottom edge of the output for a bar at the
 *           bottom (the menu goes up), or -1;
 *   THEME, ICON_THEME  the GTK theme and the icon theme that kwm follows
 *           (FEATURES.md TH1, TH3), or "" for the defaults of GTK: kwm runs
 *           without the GSettings of the session, and so does this program;
 *   DARK    1 when the desktop prefers a dark color scheme (TH4), else 0.
 *
 * Exit status of "rows": 0 without a choice, 1 + the index of the chosen
 * row (at most max_rows rows), or one of the errors below.
 */

#include <stdlib.h>
#include <string.h>

#include <gtk/gtk.h>
#include <gtk-layer-shell.h>
#include <libdbusmenu-gtk/menu.h>

enum {
    max_rows = 200,
    exit_usage = 250,
    exit_no_layer_shell = 251,
    exit_not_shown = 252,
    /* The time after the menu of a tray item closed for the events of
     * libdbusmenu. */
    linger_ms = 250,
};

static GtkWidget *anchor;
static GtkWidget *menu;
static gboolean shown;
static int right = -1;
static int bottom = -1;
static int chosen = -1;
static int status = 0;

static void quit(gpointer data) {
    (void)data;
    gtk_main_quit();
}

static void on_menu_hide(GtkWidget *widget, gpointer data) {
    (void)widget;
    (void)data;
    /* The item of a choice gets "activate" after the menu hides: quit after
     * it. */
    g_idle_add_once(quit, NULL);
}

static void on_row_activate(GtkMenuItem *item, gpointer data) {
    (void)item;
    chosen = GPOINTER_TO_INT(data);
}

/* The menu shows when it has its items (libdbusmenu reads the layout of the
 * item first), and the window is mapped: a popup needs a mapped parent. */
static gboolean try_popup(gpointer data) {
    (void)data;
    if (!gtk_widget_get_mapped(anchor)) return G_SOURCE_CONTINUE;
    GList *children = gtk_container_get_children(GTK_CONTAINER(menu));
    gboolean empty = children == NULL;
    g_list_free(children);
    if (empty) return G_SOURCE_CONTINUE;
    shown = TRUE;
    gboolean up = bottom >= 0;
    gboolean end = right >= 0;
    gtk_menu_popup_at_widget(
        GTK_MENU(menu), anchor,
        up ? (end ? GDK_GRAVITY_NORTH_EAST : GDK_GRAVITY_NORTH_WEST)
           : (end ? GDK_GRAVITY_SOUTH_EAST : GDK_GRAVITY_SOUTH_WEST),
        up ? (end ? GDK_GRAVITY_SOUTH_EAST : GDK_GRAVITY_SOUTH_WEST)
           : (end ? GDK_GRAVITY_NORTH_EAST : GDK_GRAVITY_NORTH_WEST),
        NULL);
    return G_SOURCE_REMOVE;
}

static gboolean give_up(gpointer data) {
    (void)data;
    if (!shown) {
        g_printerr("kwm-menu: the menu did not show\n");
        status = exit_not_shown;
        gtk_main_quit();
    }
    return G_SOURCE_REMOVE;
}

/* kwm got the click that opens the menu, not this program: the warning of
 * GTK about the missing event of the click is expected. */
static void log_handler(const gchar *domain, GLogLevelFlags level, const gchar *message, gpointer data) {
    if (strstr(message, "no trigger event for menu popup") != NULL) return;
    g_log_default_handler(domain, level, message, data);
}

/* The window of one pixel shows nothing. */
static gboolean draw_nothing(GtkWidget *widget, cairo_t *cr, gpointer data) {
    (void)widget;
    (void)data;
    cairo_set_operator(cr, CAIRO_OPERATOR_CLEAR);
    cairo_paint(cr);
    return TRUE;
}

static GtkWidget *rows_menu(const char *title, int count, char **rows) {
    GtkWidget *m = gtk_menu_new();
    gtk_menu_set_title(GTK_MENU(m), title);
    for (int i = 0; i < count && i < max_rows; i++) {
        GtkWidget *item = gtk_menu_item_new_with_label(rows[i]);
        g_signal_connect(item, "activate", G_CALLBACK(on_row_activate), GINT_TO_POINTER(i));
        gtk_menu_shell_append(GTK_MENU_SHELL(m), item);
        gtk_widget_show(item);
    }
    return m;
}

int main(int argc, char **argv) {
    gboolean dbusmenu = argc == 11 && strcmp(argv[8], "dbusmenu") == 0;
    gboolean rows = argc >= 11 && strcmp(argv[8], "rows") == 0;
    if (!dbusmenu && !rows) {
        g_printerr("usage: kwm-menu X Y RIGHT BOTTOM THEME ICON_THEME DARK dbusmenu BUS_NAME MENU_PATH\n"
                   "       kwm-menu X Y RIGHT BOTTOM THEME ICON_THEME DARK rows TITLE ROW...\n");
        return exit_usage;
    }
    int x = atoi(argv[1]);
    int y = atoi(argv[2]);
    right = atoi(argv[3]);
    bottom = atoi(argv[4]);
    const char *theme = argv[5];
    const char *icon_theme = argv[6];
    gboolean dark = strcmp(argv[7], "1") == 0;

    g_log_set_handler("Gtk", G_LOG_LEVEL_WARNING, log_handler, NULL);
    gtk_init(NULL, NULL);
    GtkSettings *settings = gtk_settings_get_default();
    if (settings != NULL) {
        if (theme[0] != '\0') g_object_set(settings, "gtk-theme-name", theme, NULL);
        if (icon_theme[0] != '\0') g_object_set(settings, "gtk-icon-theme-name", icon_theme, NULL);
        /* The menus show the icons of the entries, as in waybar and in the
         * panel of Xfce. */
        g_object_set(settings, "gtk-application-prefer-dark-theme", dark, "gtk-menu-images", TRUE, NULL);
    }
    if (!gtk_layer_is_supported()) {
        g_printerr("kwm-menu: the compositor has no layer shell\n");
        return exit_no_layer_shell;
    }

    GtkWidget *window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
    GtkWindow *w = GTK_WINDOW(window);
    gtk_layer_init_for_window(w);
    gtk_layer_set_namespace(w, "kwm-menu");
    gtk_layer_set_layer(w, GTK_LAYER_SHELL_LAYER_OVERLAY);
    gtk_layer_set_keyboard_mode(w, GTK_LAYER_SHELL_KEYBOARD_MODE_EXCLUSIVE);
    gtk_layer_set_exclusive_zone(w, -1);
    gboolean end = right >= 0;
    gtk_layer_set_anchor(w, end ? GTK_LAYER_SHELL_EDGE_RIGHT : GTK_LAYER_SHELL_EDGE_LEFT, TRUE);
    gtk_layer_set_margin(w, end ? GTK_LAYER_SHELL_EDGE_RIGHT : GTK_LAYER_SHELL_EDGE_LEFT, end ? right : x);
    gboolean up = bottom >= 0;
    gtk_layer_set_anchor(w, up ? GTK_LAYER_SHELL_EDGE_BOTTOM : GTK_LAYER_SHELL_EDGE_TOP, TRUE);
    gtk_layer_set_margin(w, up ? GTK_LAYER_SHELL_EDGE_BOTTOM : GTK_LAYER_SHELL_EDGE_TOP, up ? bottom : y);
    gtk_window_set_decorated(w, FALSE);
    gtk_window_set_resizable(w, FALSE);
    gtk_window_set_default_size(w, 1, 1);
    gtk_window_set_title(w, "kwm-menu");
    GdkVisual *visual = gdk_screen_get_rgba_visual(gtk_widget_get_screen(window));
    if (visual != NULL) gtk_widget_set_visual(window, visual);
    gtk_widget_set_app_paintable(window, TRUE);
    g_signal_connect(window, "draw", G_CALLBACK(draw_nothing), NULL);
    anchor = gtk_event_box_new();
    gtk_widget_set_size_request(anchor, 1, 1);
    gtk_container_add(GTK_CONTAINER(window), anchor);

    if (dbusmenu)
        menu = GTK_WIDGET(dbusmenu_gtkmenu_new(argv[9], argv[10]));
    else
        menu = rows_menu(argv[9], argc - 10, argv + 10);
    gtk_menu_attach_to_widget(GTK_MENU(menu), anchor, NULL);
    g_signal_connect(menu, "hide", G_CALLBACK(on_menu_hide), NULL);

    gtk_widget_show_all(window);
    g_timeout_add(20, try_popup, NULL);
    g_timeout_add(5000, give_up, NULL);
    gtk_main();

    if (dbusmenu && status == 0) {
        /* libdbusmenu sends the events of the menu ("clicked", "closed")
         * from the main loop, and sends them again one by one when the item
         * has no EventGroup: run the loop a short time after the menu
         * closed, then wait until the bus has the calls. */
        g_timeout_add_once(linger_ms, quit, NULL);
        gtk_main();
        GDBusConnection *bus = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, NULL);
        if (bus != NULL) g_dbus_connection_flush_sync(bus, NULL, NULL);
    }

    if (status != 0) return status;
    return rows && chosen >= 0 ? 1 + chosen : 0;
}
