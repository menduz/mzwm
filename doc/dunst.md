# Notifications in kwm: the behavior of dunst, with our values

kwm will show the notifications itself, in the place of dunst. This document
gives the behavior that kwm takes over from dunst 1.13.2, at the values that
our desktop uses now.

**kwm has no settings for the notifications.** Each value is a constant in
the code (section 1). It is the value that nix-config gives dunst now
(`modules/notifications.nix`, `modules/ssh.nix`, the `dunst-theme` service),
or the default of dunst where nix-config gives none. To change a value,
change the code. Section 13 lists the dunst features that exist only to
configure dunst, and that kwm does not take.

The source is the tag `v1.13.2` of github.com/dunst-project/dunst (the
version of our nixpkgs). A reference such as `queues.c:queues_update` is a
file of `src/` and a function in it. Where the manual of dunst and its code
do not agree, this document follows the code. The proof in
`proofs/dunst-queue/` checks section 4 and the defects of section 16 against
this source.

Each item has an ID (`F-…`).

## Contents

1. The constants
2. The process
3. The notification server (D-Bus)
4. The queues: waiting, displayed, history
5. The sound
6. The text
7. The look
8. Icons
9. The output
10. The pointer
11. Actions
12. The control methods
13. What kwm does not take from dunst
14. What nix-config removes
15. The plan
16. Defects of dunst 1.13.2 that kwm must not copy

---

## 1. The constants

In one Zig file without Wayland objects (`notify/constants.zig`). "nix-config"
is the value of `modules/notifications.nix`; "dunst" is the default of dunst,
because nix-config gives none.

### 1.1 Queues and time

| Constant | Value | Source |
|---|---|---|
| `limit` | 20 notifications shown at once | dunst `notification_limit` |
| `indicate_hidden` | true: with more than 20, the last row is `(N more)`, so 19 show | dunst |
| `history_length` | 20, the oldest goes first | dunst |
| `sticky_history` | true: a notification shown again from the history does not expire | dunst |
| `timeout_low` | 30 s | nix-config `urgency_low.timeout` |
| `timeout_normal` | 30 s | nix-config `urgency_normal.timeout` |
| `timeout_critical` | never | nix-config `urgency_critical.timeout = 0` |
| `pause_on_hover` | true: a notification does not expire while the pointer is over it | nix-config `experimental.pause_on_mouse_over` |
| `idle_threshold` | none: the notifications expire also while the user is idle | dunst (0) |
| `fullscreen` | show: a fullscreen window does not hold the notifications | dunst |
| `stack_duplicates` | true | dunst |
| `show_duplicate_count` | true | dunst (`hide_duplicate_count = false`) |
| `show_age_after` | 60 s | dunst `show_age_threshold` |
| `order` | critical, normal, low; then the older ID first | nix-config `sort = yes` |
| `sound` | `paplay` of `share/sounds/freedesktop/stereo/message.oga` of `sound-theme-freedesktop`, once per notification that arrives; the build options `notify-sound-player` and `notify-sound-file` of the package (`nix/default.nix`) give the two paths | nix-config rule `notification_sound` |

### 1.2 Look

| Constant | Value | Source |
|---|---|---|
| `width` | 420 px, the same for all | nix-config `width = 420` |
| `max_height` | 300 px for one notification | dunst `height = (0, 300)` |
| `margin_right` | 4 px from the right edge of the output | nix-config `offset`, `colors.view-padding` |
| `margin_top` | the bar height + 4 px (now 16 + 4 + 4 = 24) | nix-config `offset`: `mzde.colors.iconSize + 4 + view-padding` |
| `gap` | 4 px between two notifications; each one has its own frame | nix-config `gap_size`, `colors.view-padding` |
| `border` | 2 px: the frame of a palette window (section 7) | the window border of Windows; nix-config `frame_width` was 1 px |
| `padding` | 12 px on each side | nix-config `padding`, `horizontal_padding`, `colors.spacing` |
| `icon_text_padding` | 12 px (the padding) | dunst `text_icon_padding = 0` |
| `font` | the bar font (now Terminus 9) | nix-config `font` = `mzde.bar.font` |
| `icon_size` | 32 px: smaller icons scale up, larger ones down | nix-config `max_icon_size`, dunst `min_icon_size` |
| `icon_side` | left, vertically centered with the text | dunst |
| `text_align` | left; long lines wrap at words, then characters; a text higher than the notification is cut in the middle with `…` | dunst `alignment`, `word_wrap`, `ellipsize` |
| `progress_bar` | 18 px high, as wide as the notification less the frame and the padding, below the text | the progress bar of win-classic-theme (22 px high there) |
| `caption` | a title row as the title bar of a window of the theme, with the app_name and a close button of 12 × 10 px: a line of the bar font + 2 × 1 px high (at least 12 px), the name 4 px from the frame | the title bar of a palette window of Windows |
| `countdown_height` | 3 px: the timeout bar, the last rows inside the frame | none: dunst has no timeout bar |
| `corner_radius` | 0 | dunst |
| `show_indicators` | true: `(A)` with actions and no buttons (only the action `default`), `(U)` with URLs | dunst |
| `button_min_width`, `button_height` | 75 × 23 px: a button of an action is as wide as its label + 2 × 8 px, at least 75 px | the push button of a dialog of win-classic-theme |
| `button_gap` | 6 px between two buttons | win-classic-theme |

### 1.3 Colors

The default colors. A notification has the colors of a GTK theme, from
`xfwm4/themerc` (`themerc.zig`), as the title bars of kwm: the theme of its
sandbox (1.3.1), dark when the host prefers dark and the sandbox has a dark
theme, as the windows of the sandbox (`sandbox.gtk_theme_of`); else the
theme of the host. kwm follows a change of the theme and of the color scheme
without a reload. `dunst-theme` gave dunst the title color of the host.

A notification has the colors of a window of the theme, as a dialog. The
body (inside the frame, below the title row) has the window color of the
theme, `active_color_2` of `xfwm4/themerc` (`bgcolor` of win-classic-theme;
`#0e1419`, `colors.desktop.bar`, for a theme without it), or the alert
color:

| Urgency | Body |
|---|---|
| low, normal | `active_color_2` |
| critical, phase on | `bar.widget_colors.critical` (now `#ff3333`) |
| critical, phase off | the body of low and normal |
| critical, after the pointer was on it | the body of low and normal |

The text and the timeout bar have one color: black or white, the one with
the larger contrast ratio (WCAG 2) on the body (`notify_colors.contrast`).

The title row is the title bar of the focused window of the theme
(`theme.title_colors_of`; without them, the colors of Windows Standard): a
gradient from `active_color_1` at the left to `active_gradient_color` at the
right (`notify_colors.title_at`), the name of the program in
`active_text_color`, and the glyph of the close button in `buttons_color`.
It does not change in the alert phase or with a `bgcolor` of the client.

The frame, the close button, the buttons of the actions and the progress
bar have the window color and the 3D edges of the raised border of a
window of the theme (`theme.bevel_of`, `border.raised.gtk_colors` of the
configuration; also in the alert phase and with a `bgcolor` of the
client):

| Color | Value |
|---|---|
| face | `active_color_2` |
| highlight | `active_hilight_2` |
| shadow | `active_shadow_2` |
| frame (the dark edge) | `active_border_color` |
| the labels of the buttons | black or white, the one with the larger contrast ratio on the face |

The progress has the accent color of the bar, `bar.widget_colors.accent`
(the media and the sleep widgets, now `#f29718`), for all urgencies.

A critical notification flashes as a widget of the bar with the classes
`blink` and `badge`: with the same colors (`bar.widget_colors` of the
configuration of kwm) and at the same time (the timer of `widgets.zig`,
150 ms for each phase); in the phase off it has the colors of a low or a
normal notification (`notify/colors.zig`). The first time the pointer is on
it, it stops to flash for ever: the colors of a low or a normal
notification. A replace is a new notification
and flashes again, as its sound plays again. dunst does not flash.

A client can give its own colors with the hints `fgcolor`, `bgcolor` and
`hlcolor` of dunst (`#rgb`, `#rgba`, `#rrggbb` or `#rrggbbaa`): a hint wins
over the default color, as in dunst. `bgcolor` gives the body its color,
and the text color comes from it; `fgcolor` changes the text and the
timeout bar; `hlcolor` the progress. The title row, the frame, the close
button and the buttons of the actions keep the colors of the theme. kwm does not take `frcolor`
(section 13). The specification of the notifications has no color hints:
these are hints of dunst. This is the same for a
notification of the host and of a sandbox.

### 1.3.1 The sandbox tag

A notification of a sandbox has a tag in its title bar, before the close
button:
the name of the sandbox on the color of the sandbox, in the bar font, as
the label of a window without server side decorations
(`sandbox_label.zig`). kwm takes the sandbox from the cgroup of the process
that sent the notification (`sandbox.zig`, `sandbox-<name>.slice`), never
from the text or the hints, so a sandbox cannot show a notification of the
host or of another sandbox. A notification of the host has no tag.

### 1.4 Pointer

| Button | Action | Source |
|---|---|---|
| left (and a touch) | on a button, its action; else the action of the notification (section 11); then close it | nix-config `mouse_left_click = "do_action, close_current"` |
| middle | close all shown notifications | nix-config `mouse_middle_click = "close_all"` |
| right | close it | nix-config `mouse_right_click = "close_current"` |

### 1.5 Icons

| Constant | Value | Source |
|---|---|---|
| `icon_alias` | `yubikey-touch-detector` → `dialog-password` | nix-config rule `yubikey-touch` (`modules/ssh.nix`): the detector asks for an icon that no theme has |

## 2. The process

| ID | Behavior of dunst | kwm |
|---|---|---|
| F-2.1 | dunst owns `org.freedesktop.Notifications` on the session bus, without replacement; when it does not get the name, it prints the owner and stops (`dbus.c:dbus_init`, `dbus_cb_name_lost`). | kwm requests the name on the bus connection of the tray (`tray.zig`), in the queue of the name (`NAME_QUEUE`): kwm gets the name when dunst stops. |
| F-2.2 | dunst starts by D-Bus activation or as `dunst.service`. | The notifications are there while `kwm.service` runs. |
| F-2.3 | The pause level at start is 0. | Not paused at start. |

## 3. The notification server (D-Bus)

Object `/org/freedesktop/Notifications`, interface
`org.freedesktop.Notifications`, spec version 1.2.

### 3.1 Methods

| ID | Method | Behavior |
|---|---|---|
| F-3.1 | `GetServerInformation() → (ssss)` | `("kwm", "menduz", VERSION, "1.2")` (dunst: `("dunst", "knopwob", VERSION, "1.2")`). |
| F-3.2 | `GetCapabilities() → as` | `actions`, `body`, `body-hyperlinks`, `body-markup`, `icon-static`, `persistence` (kwm keeps a history), `synchronous`, `private-synchronous`, `x-canonical-private-synchronous`, `x-dunst-stack-tag`. |
| F-3.3 | `Notify(susssasa{sv}i) → u` | The steps of 3.2. A message of another type: the error `org.freedesktop.Notifications.Error`. |
| F-3.4 | `CloseNotification(u)` | Closes the notification with that ID in the displayed or the waiting queue, reason 3, and moves it to the history (`queues.c:queues_notification_close_id`). An unknown ID: nothing, no error. |

### 3.2 The steps of `Notify`

From `dbus.c:dbus_message_to_notification` and
`queues.c:queues_notification_insert`.

1. **Actions** (F-3.5): `[key, label, …]` becomes a list key → label, in the
   order of the client (dunst loses the order: a hash table). With an odd
   length, the last element is ignored.
2. **Hints** (F-3.6):

   | Hint | Type | Effect |
   |---|---|---|
   | `urgency` | byte | 0 low, 1 normal, 2 critical; a value outside is clamped; default normal |
   | `category`, `desktop-entry` | s | kept, shown in the history |
   | `value` | i or u | progress; negative: no progress bar; above 100: a full bar |
   | `synchronous`, `private-synchronous`, `x-canonical-private-synchronous`, `x-dunst-stack-tag` | s | the stack tag (the first of the four that is present) |
   | `transient` | b, u or i | kept (it matters only with an idle time, which kwm does not use) |
   | `image-path`, `image_path` | s | replaces `app_icon` |
   | `image-data`, `image_data`, `icon_data` | `(iiibiiay)` | a raw image; kwm checks width × height × channels ≤ the length and a maximum size |
   | `fgcolor`, `bgcolor`, `hlcolor` | s | the text, background and progress colors; they win over section 1.3 (an invalid color is ignored; dunst also takes a gradient in `hlcolor`, kwm takes one color; kwm ignores `frcolor`) |

   All other hints are ignored.
3. **Timeout** (F-3.7): `expire_timeout` in ms. Negative: the timeout of the
   urgency (section 1.1). `0`: never. Positive: that time, also for a
   critical notification (as in dunst).
4. **Defaults** (F-3.8): no app name → `"unknown"`; no summary or body → `""`.
5. **Insert** (F-3.9): the queues of section 4 take it, and the reply is its
   ID. dunst skips a notification whose formatted text is empty, but with
   its default format `<b>%s</b>\n%b` the text is never empty (`<b></b>`
   without a summary and a body): kwm never skips one.

### 3.3 IDs (F-3.10)

- A new notification gets the next ID of a counter; the first ID is 1 (dunst
  starts at 2).
- `replaces_id ≠ 0`: when a notification with that ID is displayed or
  waiting, the new one takes its place, gets its duplicate count, restarts
  its timeout if it was displayed, and the old one gets no
  `NotificationClosed`. kwm then sorts again (dunst keeps the position, also
  when the urgency changes).
- When no notification with that ID is displayed or waiting: kwm inserts the
  new one with that ID, moves the counter past it, and removes a history
  entry with that ID (D-1: dunst does not).

### 3.4 Signals

| ID | Signal | Behavior |
|---|---|---|
| F-3.11 | `NotificationClosed(u id, u reason)` | Only to the client that sent the notification (its unique name), once; after it the actions of the notification are gone. Reasons: 1 expired (also when a stack tag or a duplicate replaces it), 2 dismissed by the user (a click, close, close-all), 3 `CloseNotification`. A notification shown again from the history sends nothing when it closes again. |
| F-3.12 | `ActionInvoked(u id, s key)` | Only to the client, only while the notification is valid. Before it, kwm sends `ActivationToken(u id, s token)` with a token of xdg-activation that it asked river for (FEATURES.md AC2); the client activates its window with it, and kwm presents that window, its tags and its tab (AC3; the river fork gives the request with `river_window_activity_v1`). A client that activates no window in 1 s gets the focus as before the tokens: the window with the app ID of the `desktop-entry` hint, else the newest window of the process of the sender (the present request of `present.zig`). |

## 4. The queues: waiting, displayed, history

`queues.c`. Each notification is in exactly one of three lists:

- **waiting**: received, not shown (the limit, the pause);
- **displayed**: shown, top to bottom;
- **history**: closed, oldest first.

### 4.1 Order (F-4.1)

Critical, normal, low; then the older ID first (`notification.c:notification_cmp`,
`sort = yes`). The waiting and the displayed lists are sorted.

### 4.2 Stack tags (F-4.2)

When the notification has a stack tag and no `replaces_id`, kwm searches the
displayed list, then the waiting list, for a notification with the same stack
tag, **the same app name** (`queues_stack_by_tag`) and the same sandbox (kwm:
a sandbox does not replace a notification of the host). The new one takes its
place with its duplicate count; the old one gets `NotificationClosed(id, 1)`;
if it was displayed, the new one restarts the timeout. The old image goes to
the new one when the new one has no icon, or the same icon name (for a file:
only when the file did not change since). The new notification keeps its new
ID.

Used by `toggle-theme` (`x-dunst-stack-tag:toggle-theme`), and by volume and
brightness OSDs. A sandbox cannot use it: its bridge removes the hint.

### 4.3 Duplicates (F-4.3)

When no ID and no stack tag matched (`queues_stack_duplicate`): two
notifications are duplicates when the app name, summary, body, urgency,
icon and sandbox (kwm) are equal (the icon by the hash of the image, else by its name; one
without an icon matches any). If the progress is equal, the count goes up by
one; else only the progress changes. The new one takes the place of the old
one; the old one gets `NotificationClosed(id, 1)`; if displayed, the timeout
restarts. The count shows as `(N)` before the text.

### 4.4 Into the display (F-4.4)

At each event and each timer, `queues_update`:

1. For each displayed notification, top to bottom: closed by a click: to the
   history; expired (4.5): to the history, reason 1; paused (4.6): back to
   the waiting list.
2. The limit: 20; when displayed + waiting is more than 20, it is 19 and the
   last row is `(N more)`.
3. From the head of the waiting list, while the displayed list is below the
   limit: a notification that is not ready stays; a ready one gets its start
   time and goes to the displayed list.
4. While the displayed list is above the limit, its last notification goes
   back to the waiting list.
5. When the displayed list is full: while the most important **ready**
   waiting notification is more important than the last displayed one, swap
   the two (D-2: dunst looks only at the head of the waiting list).
6. The bar gets the new counts (section 12).

Then kwm removes the surfaces when nothing is displayed, else draws them, and
sets a timer for the next change (4.8).

### 4.5 Timeouts (F-4.5)

- Timeout 0: never.
- The pointer is over a notification: the timeouts of all displayed
  notifications halt, as in dunst (the pointer over its one window). When
  the pointer leaves, each one continues with the time that stayed (dunst
  starts the full timeout again; `Queue.halt`); a notification that showed
  during the halt starts when the pointer leaves. The queue keeps the ID
  below the pointer: a replace (the same ID, for example a new progress)
  stays below the pointer.
- The speed of the place (not in dunst): the timeout goes slower lower on
  the screen. The first notification of the column goes at full speed, and
  the speed falls in proportion to the y of the top of the notification, to
  0 at the bottom of the output (above a bar at the bottom) and below it
  (`Speed.at_place`). A notification below the screen does not expire
  before the user sees it; when the notifications above it close, it moves
  up and goes faster. The view gives each notification the speed of its
  place at each draw (`Queue.set_speed`); the time that went at the old
  speed stays (`spent`, from `mark` at the new speed).
- Else expired when the time that went (`Queue.elapsed`) > timeout
  (strict).

### 4.6 Pause (F-4.6)

Paused or not (dunst has levels 0–100 and a level per notification set by
rules; without rules all notifications have level 0, so any level above 0
holds all of them).

- While paused, no notification shows: the displayed ones go back to the
  waiting list, the new ones wait. Their timeouts start again when they show.
- kwm pauses while the screen is locked (waylock), so no notification text is
  on the lock screen, and the user sees all of them after the unlock.
- The pause stays until the user changes it (D-3: a reload of dunst clears
  it).

### 4.7 History (F-4.7)

- A closed notification goes to the tail of the history; with 20 in it, the
  oldest goes first.
- "Show the last one again": the newest goes back to the waiting list, and
  does not expire. "Show ID again": that one.
- Its actions are gone.
- Remove one, remove all.
- The history is in memory; a restart of kwm loses it.
- Each entry of `History()` has the keys `id` (u), `appname`, `summary`,
  `body`, `message` (the summary and the body without markup), `category`,
  `icon`, `urgency` (`LOW`, `NORMAL`, `CRITICAL`), `stack_tag`, `urls` (one
  per line), `sandbox` (the name, or "" on the host) (s), `progress` (i, −1
  without), and `timestamp` (x, the arrival on the wall clock in seconds;
  dunst gives a monotonic time).

### 4.8 The timer (F-4.8)

`queues_get_next_datachange`: the next wake-up is the earliest expiry of a
displayed notification with a timeout and a speed above 0 (4.5,
`Queue.time_of`); a change of speed sets the timer again. A notification
older than 60 s wakes kwm at each full second (all ages change together, 6.1);
a younger one when it reaches 60 s. In `poll_timeout.zig`.

### 4.9 Close (F-4.9)

| Action | Effect |
|---|---|
| a click (right, or left after the action) | that notification, reason 2 |
| close the top one (binding) | the first displayed notification, reason 2 |
| `CloseNotification` | reason 3 |
| middle click, close all (binding) | all **displayed** notifications, reason 2 (dunst also closes the waiting ones, which the user did not see) |

## 5. The sound (F-5)

kwm plays `message.oga` (section 1.1) once for each notification that
arrives: new, a replace, a stack tag or a duplicate that replaces another.
Never when a notification shows again: after a pause, from the history, a
swap of step 5 (D-4: dunst plays it again each time). Not while paused: the
sound of a notification that arrives during the pause plays when it shows.

dunst runs this as the script of a rule, with the details of the
notification in variables `DUNST_*`; kwm runs `paplay` with no details.

## 6. The text

### 6.1 The format (F-6.1)

`<b>SUMMARY</b>`, a new line, `BODY` (the dunst default format
`<b>%s</b>\n%b`). The summary is plain text; the body has markup (6.2). The
end is trimmed; at most 50000 bytes. Without a summary, the body starts on
the first line (dunst shows an empty first line). Before it, when present:

- `(A)` with actions and no buttons (section 11), `(U)` with URLs, `(AU)`;
  with a duplicate count `(3AU)`;
- after it, when older than 60 s: ` (1h 2m 3s old)`, ` (2m 3s old)` or
  ` (45s old)` (`notification_update_text_to_render`).

With `limit = 20` the `(N more)` row is a row of its own (section 7).

### 6.2 Markup (F-6.2)

dunst creates each notification with the markup mode `full` (its manual says
`no`), so it advertises `body-markup`. In the body:

- `<b>`, `<i>`, `<u>`, `<s>`: bold, italic, underline, strike;
- `<br>`, `<br/>`, `<br />`: a new line;
- `<a href="URL">text</a>`: `text`, and the URL goes to the URL list;
- `<img src="…" alt="…"/>`: the alt text, and the src goes to the URL list;
- `&amp;`, `&lt;`, `&gt;`, `&quot;`, `&apos;` and numeric entities; another
  `&` is a plain `&`;
- other tags: removed (dunst gives them to Pango; kwm draws with fcft and
  uses only these).

### 6.3 URLs (F-6.3)

From summary and body: the `href` of `<a>`, the `src` of `<img>`, then the
plain URLs that start with `http://`, `https://`, `ftp://`, `ftps://`,
`news://`, `mailto:`, `file://` or `www.` (`menu.c:extract_urls`).

### 6.4 Wrapping (F-6.4)

The text wraps at words, then at characters, to the width of the text
(420 − 2 × 12 − 32 − 12 = 352 px with an icon). When it is higher than the
notification can be (300 − 2 × 12, less the progress bar), the middle of the
text becomes `…`.

## 7. The look (F-7)

From `draw.c` of dunst, with the constants of section 1.2.

- One layer surface for each notification, on the overlay layer, as the
  tooltips of kwm (`tooltip.zig`): a gap between two notifications does not
  catch the pointer, and each one has its own pointer focus (4.5).
- At the top right of the output: 4 px from the right edge, the first one
  24 px from the top (below the bar), each next one 4 px below the one before.
- 420 px wide; as high as the title bar + the content + 2 × 12 px (+ the
  buttons and 12 px), at most 300 px.
- The frame of a palette window of Windows, 2 px (`notify/frame.zig`): the
  window border of Windows in the window colors of section 1.3, without an
  outline: a raised outer edge (face at the top and the left, frame at the
  bottom and the right) and a raised inner edge (highlight at the top and
  the left, shadow at the bottom and the right). The bottom and right lines
  take the corners. The body inside: the color of section 1.3. dunst draws
  a flat border.
- The title row, as the title bar of a window of the theme (1.3): inside
  the frame at the top, as high as a line of the bar font + 2 × 1 px (at
  least 12 px). The app_name of the client in bold, 4 px from the frame, in
  the title text color; no text when the client
  gives no app_name (dunst shows "unknown"). At the right end, 2 px from
  the frame, the small close button: 12 × 10 px, the close button of
  win-classic-theme in the window colors, with a smaller glyph in the
  button text color, sunken while the left button holds it. The tag
  of a sandbox 2 px before the close button (1.3.1), or no tag when it does
  not fit after the start of the name; a long name stops before the tag and
  the button. dunst has no title bar.
- The timeout bar: the 3 last rows inside the frame, as wide as the inside
  of the frame. The part of the timeout that stays is in the text color from
  the left; the part that went shows the body
  (`notify_frame.countdown_width`). It is full for a notification without a
  timeout. While the pointer is on a notification, the bars of all
  notifications halt (4.5); a bar lower on the screen goes slower (4.5). kwm draws the notification again when the bar
  changes by a pixel, at most once in 50 ms (`countdown_min_step`). dunst
  has no timeout bar.
- The icon at the left, 32 × 32; the text at its right; the icon and the
  text are centered in the height between the title row and the progress
  bar and the buttons.
- The progress bar: the progress bar of win-classic-theme, as a text box
  (`notify/progress.zig`). 392 px wide (the width less 2 × (2 + 12)), 18 px
  high, 12 px above the timeout bar (or above the buttons). A sunken edge of
  2 px in the 3D edges of the theme: the shadow at the top and the
  left, the highlight at the bottom and the right; inside it, the frame at
  the top and the left, the face at the bottom and the right. Inside the
  edge, the window color, and from the left the part of the progress in the
  progress color. dunst draws a flat bar of 10 px with a border of 1 px, at
  most 300 px wide and centered.
- The buttons of the actions (section 11): in the bottom right corner, 12
  px from the frame and above the timeout bar, as the buttons of a dialog
  of win-classic-theme, in the window color of section 1.3.
- The `(N more)` row: a notification of its own with the colors of the first
  waiting notification, no title row, no icon, no progress bar and no
  timeout bar.
- A notification of a sandbox: the tag of section 1.3.1.

## 8. Icons (F-8)

1. The icon of a notification, in this order: the raw image (`image-data`),
   `image-path`, `app_icon`; then the alias of section 1.5.
2. A name: `file://URI` → the path; a string with `/` → the path (not for a
   sandbox: its bridge sends only names); else the icon theme of the desktop
   with its `Inherits` (`icons.zig`, as for the tray), at 32 px.
3. Scale to 32 px on the larger side (a smaller icon scales up), aspect kept,
   times the scale of the output.
4. The hash of the image is its identity for duplicates (4.3).

## 9. The output (F-9)

The current output of kwm, the output of the focus (nix-config
`follow = mouse`; on Wayland dunst lets the compositor choose). A
notification gets its output when it shows first, and stays there; each
output has its own column. A fullscreen
window does not hold them: they show above it (the overlay layer).

## 10. The pointer (F-10)

- A button acts when it goes **up**, as in dunst (`input.c:input_handle_click`).
  A button of an action shows sunken while the left button holds it, and
  acts only when the left button goes up on it.
- The close button of the title bar: as a button of an action, but it
  closes the notification (dismissed, reason 2) and invokes no action, also
  not `default`.
- The buttons of section 1.4. A touch is a left click.
- The `(N more)` row: no action.
- While the pointer is over a notification, it does not expire (4.5).
- The keyboard: kwm bindings (kwm has the keyboard; on Wayland dunst has no
  shortcuts): close the top one, close all, show the last one again, the
  action of the top one.

## 11. Actions (F-11)

- The buttons: a notification has a button for each action but `default`
  (the notification specification makes `default` the action of a click on
  the notification), as a dialog: in the bottom right corner, in the order
  of the actions, a row from the right; buttons that do not fit in one row
  go to more rows, the last row at the bottom. A button has the label of the
  action (its key when the label is empty), and the raised bevel of a push
  button of win-classic-theme in the 3D edges of the background of the
  notification, the label in the text color (section 1.3). A
  notification with only the action `default`, or with more than 16
  actions, has no buttons; after `NotificationClosed` the buttons go
  (`notify/buttons.zig`, `notify/queue.zig:button_count`). dunst has no
  buttons: it shows `(A)` and the menu.
- A left click on a button invokes its action, then closes the
  notification.
- A left click on the body of a notification with buttons
  (`notify/queue.zig:click_choice`): the action `default`; else one URL
  opens with `xdg-open`, more than one: the menu; else only close.
- The action of a notification without buttons, and the control method
  `Action` (`notification.c:notification_do_action`): the action with the
  key `default`; else, with exactly one action, that one; else, with more
  than one action, the menu of the actions; without actions but with URLs:
  one URL opens with `xdg-open`, more than one: the menu of the URLs.
- dunst opens the menu with `/usr/bin/dmenu -p dunst` (the default; nix-config
  gives none), which NixOS does not have: today the menu does not open, and a
  left click on a notification with more than one action only closes it.
  kwm shows the menu as the menu of a tray item (`tray/menu.zig`, the GTK 3
  menu of kwm-menu at the notification), one row per action label, then the
  URLs.
- The menu holds no lock on the notifications (D-6): when the user selects a
  line, kwm checks that the notification is still there.
- A URL of a notification of a sandbox opens in that sandbox, not on the
  host.

## 12. The control methods (F-12)

On the bus name of kwm, `io.github.menduz.kwm`, object
`/io/github/menduz/kwm/Notifications`, for the bindings, the bar and scripts:

| Method / property | Effect | dunstctl now |
|---|---|---|
| `CloseTop() → b` | close the first displayed notification | `close` |
| `CloseAll()` | close all displayed notifications | `close-all` |
| `Action(u position) → b` | the action of the displayed notification at that position, 0 at the top; the error `InvalidArgs` when there is none (D-7) | `action N` |
| `ShowLast() → b`, `Show(u id) → b` | from the history, back on the screen | `history-pop [ID]` |
| `History() → aa{sv}` | the history, newest first (4.7) | `history` |
| `Remove(u id) → b`, `ClearHistory() → u` | | `history-rm`, `history-clear` |
| property `Paused` (b, read and write) | 4.6 | `set-paused`, `is-paused` |
| properties `Displayed`, `Waiting`, `History` (u), with `PropertiesChanged` | the counts | `count` |

`History()` only for a caller that is not in a sandbox (the cgroup of the
caller; else `AccessDenied`): the history has the text of the notifications
of all sandboxes. dunst checks no caller. For example:

    busctl --user call io.github.menduz.kwm /io/github/menduz/kwm/Notifications \
        io.github.menduz.kwm.Notifications CloseTop

The clock widget of mzde (`clock-status` in `nix/widgets.nix`, now
`dunstctl history` every 5 s) reads the properties and `History()`.

## 13. What kwm does not take from dunst

These features of dunst exist to configure it. kwm has the values of
section 1 in its code instead.

- The configuration files, drop-ins, `-conf`, `dunstctl reload` and the
  signal `ConfigReloaded` (and with them D-3).
- Rules: filters (`appname`, `summary`, `body`, `icon`, `category`,
  `desktop_entry`, `stack_tag`, `msg_urgency`, `match_transient`,
  `match_dbus_timeout`), fnmatch, POSIX and PCRE patterns, all modifiers,
  `RuleEnable`, `RuleList`, `dunstctl rule(s)`.
- The urgency sections as rules: the colors and timeouts are constants.
- The hint `frcolor` (the frame color). It is a hint of dunst, not of the
  specification, and the frame of a notification is the frame of a
  palette window in the colors of its theme (section 7).
- Scripts and their variables `DUNST_*` (the sound is in the code, section 5).
- `format`, `markup` per notification, `ignore_newline`, `hide_text`,
  `alignment`, `ellipsize`, `word_wrap`, `line_height`.
- `origin`, `offset`, `width`, `height`, `notification_limit`,
  `indicate_hidden`, `separator_height`, `separator_color`, `gap_size`,
  `frame_width`, `frame_color`, `corner_radius`, `corners`, the progress bar
  settings, `icon_position`, `min_icon_size`, `max_icon_size`,
  `icon_corner_radius`, `icon_corners`, `vertical_alignment`,
  `text_icon_padding`, `padding`, `horizontal_padding`, `font`.
- `sort` modes other than ours (and with `sort = update`, D-5).
- `icon_path`, `icon_theme`, `enable_recursive_icon_lookup`, `default_icon`,
  `new_icon`, the icons of the urgency sections.
- Pause levels, `override_pause_level`, `default_pause_level`, `SIGUSR1`,
  `SIGUSR2`.
- `idle_threshold`, `transient` as a setting, `fullscreen` modes,
  `skip_display`, `history_ignore`, `sticky_history`, `history_length`,
  `stack_duplicates`, `hide_duplicate_count`, `show_indicators`,
  `show_age_threshold`, `always_run_script`, `ignore_dbusclose`.
- `mouse_*_click` lists, `dmenu`, `browser`, `layer`, `monitor`, `follow`.
- X11: `force_xwayland`, `force_xinerama`, `title`, `class`, `scale`,
  `per_monitor_dpi`, `transparency`, the keyboard shortcuts.
- `-print`, `-startup_notification`, `dunstctl debug`, `Ping`, the interface
  `org.dunstproject.cmd0`, and dunstify (notify-send does the same).

## 14. What nix-config removes

When kwm shows the notifications (step 5 of section 15):

| Now | After |
|---|---|
| `hm.services.dunst` and its settings (`modules/notifications.nix`) | removed |
| the `dunst-theme` service (colors of `themerc` into a drop-in, then a reload at each theme change) | removed: kwm reads `themerc` (1.3) |
| the `dunst-resume` service (a restart of dunst after each resume, which loses the history) | removed |
| the rule `notification_sound` | the sound of section 5 |
| the rule `yubikey-touch` (`modules/ssh.nix`) | the icon alias of section 1.5 |
| `dunstctl history` in `clock-status` (mzde) | the methods of section 12 |
| `x-dunst-stack-tag` in `toggle-theme` (mzde) | stays: kwm reads the same hint |
| the sandbox bridge (`notify_host.rs`) | stays as the gate (rate limit, no paths, no actions). It forwards the color hints of the client (checked) in place of the colors of the sandbox, and no longer puts the name of the sandbox before the summary: the tag of kwm shows it. The app name keeps `NAME: app` |

## 15. The plan

What kwm does better than dunst because it is the window manager:

1. It knows the output under the pointer and the lock screen without a
   protocol.
2. **The sender**: kwm asks the bus for the PID of the sender
   (the sd-bus credentials) and reads its cgroup (`sandbox.zig`). A
   notification of a sandbox gets its tag from that, not from the text or
   the hints that the sandbox sends.
3. **Focus**: after an action, the window of the client gets the focus
   (F-3.12).
4. The menu of the actions works (section 11), without a lock (D-6).
5. The history in the bar, with the wall clock time (4.7, 12).

The order of the work:

1. `notify/constants.zig` (section 1) and the queues as a Zig file without
   Wayland objects (`notify/queue.zig`), with zig tests for section 4 and the
   repairs of D-1, D-2, D-4, D-6, D-7. Bind `proofs/dunst-queue/` to it, so
   the claims check kwm too.
2. The server on the bus of the tray (`notify/bus.zig`): section 3 and the
   name in the queue (F-2.1).
3. The surfaces (section 7) with the sandbox tag (1.3.1), the icons (8) and
   the pointer (10).
4. The sound (5), the actions and the menu (11), the control methods (12).
5. The clock widget changes to the methods of section 12; nix-config removes
   what section 14 lists.

## 16. Defects of dunst 1.13.2 that kwm must not copy

Each defect has a counterexample in `proofs/dunst-queue/` (the Rocq model of
the queues, bound to the source of dunst 1.13.2), and a claim that holds
after the repair. The evidence is in `proofs/dunst-queue/PLAN.md`.

What the model proves, for each sequence of events (Notify, CloseNotification,
an update, a pause level, history-pop, a context menu, a reload), with the
order of section 4.1, without fullscreen, stack tags and duplicates:

- with the repair of D-1, the IDs stay unique;
- with the repairs of D-3 and D-4, the scripts of each notification run once;
- with the repair of D-6, only the notification of the running menu is locked;
- the history never holds more than its length;
- an update never shows more than the limit, and shows only notifications
  that are locked or not paused (as dunst does);
- with the repair of D-2, the swap step finds a ready notification when one
  waits; with the repair of D-7, the action position matches the displayed
  list; with the repair of D-5, the order is newest first.

The traces of the defects break these properties with the policy that
`bind.py` reads from the source of dunst.

| ID | Defect | Trigger | Consequence | In kwm |
|---|---|---|---|---|
| D-1 | IDs are not unique | `Notify` with a `replaces_id` that no queue has (closed, or never given). dunst inserts the notification with that ID and does not move its counter. | Two notifications with one ID: a later new notification gets the same ID, or a history entry and a shown one share it. `CloseNotification(ID)` then closes only the first of two shown ones; with one shown and one waiting, it takes both out of the queues and puts one in the history: the other is lost without `NotificationClosed`. | The counter goes past an unknown ID; a history entry with that ID is removed (3.3). |
| D-2 | A ready notification does not replace a less important one | The displayed list is full; the head of the waiting list is not ready; a ready one behind it is more important than the last displayed one. `queues_update` step 5 walks `->prev` from the head, so it stops at once. | The more important notification waits until a displayed one closes. | Walk forward to the first ready notification (4.4). With one pause for all (4.6), all waiting ones are ready or none is, so this matters only if kwm gets levels again. |
| D-3 | A reload changes the state | `dunstctl reload` (our `dunst-theme` at each theme change). `reload` sets the pause level to 100, then to 0. `queues_reapply_all_rules` applies the `original` rule, which adds the first script again, then the rules add it again. | The pause of the user is lost. Each displayed notification goes to waiting and back: its timeout starts again and its scripts run again. Each reload adds two copies of the script: after one reload the sound plays three times. | No reload (section 13); the theme changes without one. |
| D-4 | Scripts run again on each display | `always_run_script = true` (the default) and a notification goes into the display again: after a pause, a reload, a swap of step 5. | The sound plays again for an old notification. | The sound plays once per arrival (section 5). |
| D-5 | The `update` order is wrong for old notifications | `sort = update` and two timestamps more than 2^31 µs (35 min 47 s) apart. `notification_cmp` returns the 64-bit difference as a 32-bit `int`. | The sign flips: the older notification goes above. The wrapped difference is also not transitive, which `g_queue_insert_sorted` assumes (from the source; the model shows only the sign). | kwm has only the order of 4.1. A time comparison in kwm compares, never subtracts into a smaller type. |
| D-6 | A notification stays locked for ever | A menu runs; then a second menu request for another notification. `notification_open_context_menu` locks the notification, then `context_menu_for` refuses the second menu and nobody unlocks it. | The notification never expires, a click to close it does nothing, the pause does not move it. Only `close ID`, `close-all` or a restart remove it. (Today the menu does not open at all, section 11, so this does not happen on our desktop.) | No lock (section 11). |
| D-7 | `dunstctl action N` is refused | `NotificationAction(N)` compares N with the length of the **waiting** list, not the displayed list. | With nothing waiting, `action 1` returns "Couldn't activate action … 0 notifications currently open" while there are two shown; with 5 waiting and 0 shown, `action 3` returns success and does nothing. | `Action(u)` checks the displayed list (section 12). |

Smaller ones (from the source, not in the model):

- `menu.c:context_menu_result_dispatch` sets the list to `NULL` before it
  frees it: a small leak at each menu.
- `skip_display` closes with reason 2 ("dismissed by the user").
- An empty text with a `replaces_id` sends `NotificationClosed(replaces_id,
  2)` while the old notification stays on the screen.
- The manual and the code disagree on the defaults of `markup` (`no` / `full`)
  and `max_icon_size` (128 / 32), and the manual misses `remove_current`.
- `settings.c:check_and_correct_settings` checks `offset.y == INT_MAX` where
  it means `INT_MIN`.
