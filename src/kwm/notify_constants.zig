//! The constants of the notifications. kwm has no settings for the
//! notifications: to change a value, change it here. Each value is the value
//! that nix-config gave dunst before kwm showed the notifications, or the
//! default of dunst 1.13.2 where nix-config gave none. Refer to
//! doc/dunst.md, section 1.

// The queues and the time. Times are in milliseconds.

/// The notifications on the screen at once (dunst notification_limit).
pub const limit = 20;
/// With more notifications than `limit`, the last row is "(N more)", so
/// `limit` - 1 notifications show (dunst indicate_hidden).
pub const indicate_hidden = true;
/// The closed notifications that kwm keeps (dunst history_length).
pub const history_length = 20;
/// The time on the screen for each urgency; 0: until the user closes it
/// (nix-config urgency_low, urgency_normal, urgency_critical).
pub const timeout_low = 30_000;
pub const timeout_normal = 30_000;
pub const timeout_critical = 0;
/// A notification with the age of this or more shows its age (dunst
/// show_age_threshold).
pub const show_age_after = 60_000;
/// The longest text, in bytes (dunst DUNST_NOTIF_MAX_CHARS).
pub const max_text = 50_000;

// The look, in logical pixels.

/// The width of each notification (nix-config width).
pub const width = 420;
/// The largest height of a notification (dunst height = (0, 300)).
pub const max_height = 300;
/// The space between the right edge of the output and a notification
/// (nix-config offset, colors.view-padding).
pub const margin_right = 4;
/// The space between the bar and the first notification, and between two
/// notifications (nix-config offset and gap_size, colors.view-padding).
pub const gap = 4;
// The frame of each notification is the frame of a palette window: 3
// lines (notify_frame.zig).

/// The space between the frame and the content, on each side (nix-config
/// padding and horizontal_padding, colors.spacing), and between the icon and
/// the text (dunst text_icon_padding = 0: the horizontal padding).
pub const padding = 12;
/// The size of the icon (nix-config max_icon_size, dunst min_icon_size).
pub const icon_size = 32;
/// The height of the progress bar with its edge. The progress bar of
/// win-classic-theme (gtk-progressbar.css) is 22 pixels high; 18 pixels keep
/// the notification small. The progress bar is as wide as the notification
/// less the frame and the padding.
pub const progress_height = 18;
/// The title row, as the title bar of a palette window without its
/// background: as high as a line of the bar font and this space above and
/// below it. The name of the
/// program starts `caption_title_x` from the frame.
pub const caption_padding = 1;
pub const caption_title_x = 4;
/// The timeout bar: the last lines of the notification inside the frame,
/// this many lines high.
pub const countdown_height = 3;
/// The timeout bar changes at most once in this time (ms): a short timeout
/// does not draw the notification at each pixel.
pub const countdown_min_step = 50;

// The colors, 0xRRGGBBAA. A notification has the colors of the GTK theme
// of its sandbox, or of the host (xfwm4/themerc). The body of a low or
// normal notification is a vertical gradient in the colors of the title bar
// of the theme; the frame, the buttons and the progress bar have the window
// color of the theme (active_color_2, bgcolor of win-classic-theme) and its
// 3D edges (notify_colors.zig). A critical notification flashes with the
// color `critical` of the flashing widgets of the bar, and the progress has
// the color `accent` (`bar.widget_colors` of the configuration).

/// The window color without the colors of the theme (colors.desktop.bar).
pub const fallback_bg = 0x0e1419ff;

/// The icons that no icon theme has: the name that the client gives, and the
/// name that kwm looks up in its place (nix-config, the rule yubikey-touch).
pub const icon_aliases = [_][2][]const u8{
    .{ "yubikey-touch-detector", "dialog-password" },
};

/// The buttons of the actions, as the push buttons of a dialog of
/// win-classic-theme (notify_buttons.zig): the smallest width and the
/// height, the space between two buttons, and the space between the label and
/// the sides of the button.
pub const button_min_width = 75;
pub const button_height = 23;
pub const button_gap = 6;
pub const button_label_padding = 8;
