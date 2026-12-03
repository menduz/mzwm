# DunstQueue: what is proven and what to fix

The queues of dunst 1.13.2 (src/queues.c), the reference of doc/dunst.md section 4 (kwm keeps them with one pause for all and the constants of its section 1): what the waiting, displayed and history lists hold after Notify, CloseNotification, an update, a pause level, history-pop, a context menu and a reload, with sort = urgency_descending; and the position check of NotificationAction and the order of sort = update. The policy of kwm (src/kwm/notify_*.zig) is read from its source and must be the repaired policy. Fullscreen, stack tags, duplicates, the marks of a click, indicate_hidden and the drawing are left out.

17 claims proven, 7 findings open, 0 repaired, 0 accepted.

## To fix (7 open)

### F01 · P2 · Two notifications can have the same ID

- Trigger: Notify with a replaces_id that no queue has: a closed notification, or an ID that dunst did not give yet (here 3 before the IDs 2 and 3).
- Consequence: dunst inserts it with that ID and does not move its counter: a later notification gets the same ID. A CloseNotification of that ID then closes only the first of two displayed ones; or, with one displayed and one waiting, takes both out of the queues and puts only one in the history: the other is lost without NotificationClosed.
- Evidence: model (`Findings.unknown_id_collides`), code `src/queues.c:27`, `src/queues.c:161`, `src/queues.c:356`
- Repair: After an unknown replaces_id, set the counter to max(counter, replaces_id) and remove a history entry with that ID (kwm: notify_queue.zig).
- Test that must fail first: unknown replaces_id: the next new ID is above it, and close keeps one notification per ID (zig test of notify_queue.zig)
- Then holds: C01 `Claims.ids_unique`, When an unknown replaces_id moves the counter past it and removes its history entry, no two notifications in the three lists have the same ID, and no ID is above the counter, after any sequence of events.

### F03 · P2 · A reload clears the pause and multiplies the scripts

- Trigger: dunstctl reload (the dunst-theme service of nix-config reloads dunst at each theme change) while the pause level is 60.
- Consequence: The pause level becomes 0. Each displayed notification goes to waiting and back: its timeout starts again, and its scripts run again. Each reload adds the first script twice: after one reload a notification with one script has three, and the sound plays three times at once.
- Evidence: model (`Findings.reload_clears_pause`), code `src/queues.c:687`, `src/dunst.c:232`, `src/rules.c:38`, `src/dunst.c:237`
- Repair: kwm has no reload. If one comes: keep the pause level, and rebuild the derived values from the client values instead of adding to them.
- Test that must fail first: reload at pause 60: the level stays 60 and the script count stays 1
- Then holds: C02 `Claims.scripts_once`, When the scripts do not run again at a new display and a reload does not add scripts, each notification has the scripts of its rules and they ran at most once, after any sequence of events.

### F06 · P2 · A notification stays locked for ever

- Trigger: A context menu runs; then do_action on another notification with more than one action (or context_all).
- Consequence: notification_open_context_menu locks the notification before context_menu_for refuses the second menu; nothing unlocks it. It never expires, a click to close it does nothing, a pause does not move it.
- Evidence: model (`Findings.second_menu_locks`), code `src/notification.c:804`, `src/menu.c:326`, `src/menu.c:347`, `src/notification.c:808`
- Repair: Lock only after the menu starts; in kwm, no lock: check that the notification still exists when the user selects an action.
- Test that must fail first: a second menu request: the notification still expires
- Then holds: C03 `Claims.one_lock`, When a refused menu locks nothing, only the notification of the running menu is locked, after any sequence of events.

### F02 · P3 · A ready notification waits behind one that is not ready

- Trigger: notification_limit is reached; the waiting head is not ready (paused below its level); a ready notification behind it is more important than the last displayed one.
- Consequence: queues_update walks i_waiting->prev from the head, so it stops at once: the more important notification waits until a displayed one closes.
- Evidence: model (`Findings.ready_stays_behind`), code `src/queues.c:495`, `src/queues.c:610`
- Repair: Walk ->next to the first ready waiting notification.
- Test that must fail first: seep with an unready head: the ready normal notification replaces the low one
- Then holds: C07 `Claims.next_walk_finds`, The forward walk of the seep step finds no notification only when no waiting notification is ready.

### F04 · P3 · The scripts run again at each new display

- Trigger: always_run_script = true (the default), and a displayed notification goes back to waiting and is shown again: set-paused true then false.
- Consequence: The script of the notification (our notification sound) runs again for an old notification.
- Evidence: model (`Findings.pause_reruns`), code `src/notification.c:126`, `src/settings_data.h:1226`, `src/notification.c:128`
- Repair: The hook runs once per arrival (new, replace, stack, duplicate), never on a display again.
- Test that must fail first: pause and unpause: the sound hook ran once
- Then holds: C02 `Claims.scripts_once`, When the scripts do not run again at a new display and a reload does not add scripts, each notification has the scripts of its rules and they ran at most once, after any sequence of events.

### F05 · P3 · sort = update orders by a 32-bit difference

- Trigger: sort = update and two timestamps more than 2^31 microseconds (35 min 47 s) apart.
- Consequence: notification_cmp returns the gint64 difference as an int: the sign flips and the older notification goes above. The wrapped difference is then also not transitive, which g_queue_insert_sorted assumes (read in the source, not in the model).
- Evidence: model (`Findings.update_order_wraps`), code `src/notification.c:212`, `src/notification.h:89`, `src/notification.c:233`
- Repair: Compare the timestamps; do not subtract them.
- Test that must fail first: two notifications 36 minutes apart: the newer is first
- Then holds: C10 `Order.compare_newer_first`, Without the subtraction, the order of sort = update puts a first exactly when a is newer.

### F07 · P3 · dunstctl action N checks the wrong list

- Trigger: Two notifications shown, none waiting: dunstctl action 1.
- Consequence: NotificationAction compares N with the length of the waiting list: it refuses a shown notification, and accepts (then ignores) a position past the shown ones while notifications wait.
- Evidence: model (`Findings.action_refused_in_range`), code `src/dbus.c:277`, `src/dbus.c:287`
- Repair: Refuse when length(displayed) <= N.
- Test that must fail first: action 1 with two shown runs the action of the second
- Then holds: C09 `Claims.action_in_range`, With the check against the displayed list, NotificationAction refuses a position exactly when no displayed notification has it.

## Proven

| Claim | Says | Theorem | Code |
| --- | --- | --- | --- |
| C01 | When an unknown replaces_id moves the counter past it and removes its history entry, no two notifications in the three lists have the same ID, and no ID is above the counter, after any sequence of events. | `Claims.ids_unique` | `src/queues.c:27`, `src/queues.c:161`, `src/queues.c:331`, `src/queues.c:356`, `src/queues.c:495`, `src/queues.c:408`, `src/dunst.c:232` |
| C02 | When the scripts do not run again at a new display and a reload does not add scripts, each notification has the scripts of its rules and they ran at most once, after any sequence of events. | `Claims.scripts_once` | `src/queues.c:331`, `src/queues.c:495`, `src/queues.c:687`, `src/notification.c:126`, `src/rules.c:38` |
| C03 | When a refused menu locks nothing, only the notification of the running menu is locked, after any sequence of events. | `Claims.one_lock` | `src/notification.c:804`, `src/menu.c:326`, `src/menu.c:347`, `src/queues.c:495` |
| C04 | With a history_length above 0, the history never holds more notifications than history_length. | `Claims.history_bounded` | `src/queues.c:446`, `src/queues.c:356`, `src/queues.c:495`, `src/queues.c:408` |
| C05 | An update never shows more notifications than notification_limit. | `Claims.update_limit` | `src/queues.c:495` |
| C06 | After an update, a displayed notification that is not locked has an override_pause_level at least the pause level. | `Claims.update_pause` | `src/queues.c:495`, `src/queues.c:106` |
| C07 | The forward walk of the seep step finds no notification only when no waiting notification is ready. | `Claims.next_walk_finds` | `src/queues.c:495`, `src/queues.c:610` |
| C08 | A reload without the pause and unpause keeps the pause level. | `Claims.reload_keeps_pause` | `src/dunst.c:232`, `src/dunst.c:237` |
| C09 | With the check against the displayed list, NotificationAction refuses a position exactly when no displayed notification has it. | `Claims.action_in_range` | `src/dbus.c:277`, `src/dbus.c:287` |
| C10 | Without the subtraction, the order of sort = update puts a first exactly when a is newer. | `Order.compare_newer_first` | `src/notification.c:212`, `src/notification.h:89`, `src/notification.c:233` |
| C11 | The repaired policy meets the condition of each claim (C01-C03, C07-C09). | `Findings.repaired_meets` | - |
| C12 | The empty state meets the invariants of C01-C04. | `Findings.initial_meets` | `src/queues.c:27` |
| C13 | The repaired policy fixes the traces of F01-F04, F06 and F07: unique IDs, the ready notification shown, the pause and the script count kept, one run of the scripts, the notification expires, the action of a shown position. | `Findings.repaired_traces` | - |
| C14 | The edges of the shipped decisions: critical before normal before low, then the older ID, never a tie; a notification expires one unit after its timeout (also a timeout of 1), never with timeout 0; the pause level is at most 100; a reload adds no script to a notification without one; with nothing waiting, action 0 is accepted. | `Findings.edges` | `src/queues.c:129`, `src/notification.c:212`, `src/rules.c:38`, `src/dbus.c:287`, `src/dbus.c:1220`, `src/dunst.h:21` |
| C15 | A timestamp difference that fits in an int keeps its value, and the repaired comparison returns -1, 0 or 1. | `Order.compare_values` | `src/notification.c:233` |
| C16 | The shipped traces of F01, F03, F04 and F06 break the invariants of C01, C02 and C03, so the claims are about these defects. | `Findings.shipped_breaks_invariants` | `src/queues.c:161`, `src/notification.c:126`, `src/queues.c:687`, `src/notification.c:804` |
| C17 | The policy of the notifications of kwm, read from its source, is the repaired policy: the claims C01-C03 and C07-C09 hold for kwm. | `Findings.kwm_is_repaired` | `src/kwm/notify_queue.zig:368`, `src/kwm/notify_queue.zig:339`, `src/kwm/notify_queue.zig:587`, `src/kwm/notify_queue.zig:665`, `src/kwm/notify_bus.zig:371`, `src/kwm/notify_view.zig:648` |

## Not covered

- Fullscreen (show, delay, pushback, suppress): the model has no fullscreen window.
- Stack tags and duplicates (queues_stack_by_tag, queues_stack_duplicate): a Notify without replaces_id always gets a new entry.
- The marks of a click (marked_for_closure, marked_for_removal) and close-all.
- indicate_hidden and notification_limit = 0; step 4 of queues_update (the overhang) only matters when the limit changes.
- skip_display, history_ignore, transient, idle and the pointer over the window.
- Duplicate IDs inside the update: the model removes by position, dunst by pointer; they differ only after F01.
- Timing of the timer (queues_get_next_datachange) and the age text.
- The D-Bus signals: the model does not count NotificationClosed.
- The rules other than script, and the reapply of a reload other than the scripts.
