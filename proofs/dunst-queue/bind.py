#!/usr/bin/env python3
"""Read the decisions of dunst that Model.v names from the anchored source and
write Shipped.v. Each decision must have one of the shapes below; any other
shape stops the gate, so a change of dunst is reviewed against Model.v."""
import os
import re
import sys
from pathlib import Path

root = Path(os.environ['PROOF_ROOT_DUNST'])


def read(path):
    return (root / path).read_text()


def stop(message):
    sys.exit(f'bind.py: {message}: review Model.v against the source, then update bind.py')


def body(source, signature):
    """The statement lines of the C function that starts with `signature`."""
    start = source.find(signature)
    if start < 0 or source.find(signature, start + 1) >= 0:
        stop(f'{signature!r} is not one declaration')
    end = source.find('\n}\n', start)
    rows = [r.strip() for r in source[start:end].splitlines()[2:]]
    return [r for r in rows if r and not r.startswith('//') and not r.startswith('LOG_')]


def one(pattern, text, what):
    found = re.findall(pattern, text, re.M)
    if len(found) != 1:
        stop(f'{what}: expected one match of {pattern!r}, found {len(found)}')
    return found[0]


queues = read('src/queues.c')
notification = read('src/notification.c')
dbus = read('src/dbus.c')
dunst = read('src/dunst.c')
rules = read('src/rules.c')
menu = read('src/menu.c')
settings = read('src/settings_data.h')

next_init = one(r'^int next_notification_id = (\d+);$', queues, 'the ID counter')

# Notify with a replaces_id that no queue has: inserted with that ID, the
# counter does not move, the history keeps its entry.
insert = body(queues, 'int queues_notification_insert(struct notification *n, struct dunst_status status)')
if 'bool inserted = false;' not in insert or insert[insert.index('bool inserted = false;'):][:8] != [
        'bool inserted = false;',
        'if (n->id != 0) {',
        'if (!queues_notification_replace_id(n)) {',
        'g_queue_insert_sorted(waiting, n, notification_cmp_data, NULL);',
        '}',
        'inserted = true;',
        '} else {',
        'n->id = ++next_notification_id;']:
    stop('queues_notification_insert: the replaces_id path changed')

update = body(queues, 'void queues_update(struct dunst_status status, gint64 time)')
walk = [r for r in update if r.startswith('i_waiting = i_waiting->')]
if walk not in (['i_waiting = i_waiting->prev;'], ['i_waiting = i_waiting->next;']):
    stop('queues_update: the walk of step 5 changed')
seep_dir = 'Prev' if walk[0].endswith('prev;') else 'Next'

gate = body(notification, 'void notification_run_script(struct notification *n)')
if gate[:2] != ['if (n->script_run && !settings.always_run_script)', 'return;']:
    stop('notification_run_script: the gate changed')
default = one(r'\.name = "always_run_script",\n(?:.*\n){0,3}?\s*\.default_value = "(true|false)",',
              settings, 'the default of always_run_script')
rerun = default

reload = body(dunst, 'void reload(char **const configs)')
if reload != [
        'guint length = g_strv_length(configs);',
        'pause_signal(NULL);',
        'setup_done = false;',
        'draw_deinit();',
        'g_slist_free_full(rules, (GDestroyNotify)rule_free);',
        'rules = NULL;',
        'settings_free(&settings);',
        'load_settings(length != 0 ? configs : config_paths);',
        'draw_setup();',
        'setup_done = true;',
        'queues_reapply_all_rules();',
        'unpause_signal(NULL);']:
    stop('reload: the sequence changed')

reapply = body(queues, 'void queues_reapply_all_rules(void)')
apply = body(rules, 'void rule_apply(struct rule *r, struct notification *n, bool save)')
script = apply[apply.index('if (r->script) {'):][:9] if 'if (r->script) {' in apply else []
if 'rule_apply(cur->original, cur, false);' not in reapply or 'rule_apply_all(cur);' not in reapply \
        or script != [
            'if (r->script) {',
            'if (save && n->original->script == NULL)',
            'n->original->script = n->script_count > 0',
            '? g_strdup(n->scripts[0])',
            ': g_strdup(r->script);',
            'n->scripts = g_renew(char *, n->scripts, n->script_count + 2);',
            'n->scripts[n->script_count] = g_strdup(r->script);',
            'n->scripts[n->script_count + 1] = NULL;',
            'n->script_count++;']:
    stop('the reapply of the scripts changed')

opening = body(notification, 'void notification_open_context_menu(struct notification *n)')
refusal = body(menu, 'void context_menu_for(GList *notifications)')
if opening != ['GList *notifications = NULL;',
               'notifications = g_list_append(notifications, n);',
               'notification_lock(n);',
               'context_menu_for(notifications);'] \
        or refusal[:3] != ['if (menu_ctx.locked_notifications) {', 'return;', '}']:
    stop('the lock of the context menu changed')

header = read('src/notification.h')
one(r'^\s*gint64 timestamp;', header, 'the type of the timestamp')
compare = body(notification, 'int notification_cmp(const struct notification *a, const struct notification *b)')
if 'return b_order->timestamp - a_order->timestamp;' in compare:
    subtracts = 'true'
elif 'return (b_order->timestamp > a_order->timestamp) - (b_order->timestamp < a_order->timestamp);' in compare:
    subtracts = 'false'
else:
    stop('notification_cmp: the order of sort = update changed')

action_queue, action_op = one(r'^\s*if \(queues_length_(waiting|displayed)\(\) (<|<=) notification_nr\) \{$',
                              dbus, 'the position check of NotificationAction')

Path(os.environ['PROOF_BUILD'], 'Shipped.v').write_text(f'''From DunstQueue Require Import Model Order.
Definition cmp_subtracts : bool := {subtracts}.
Definition shipped : policy := {{|
  action_len := {action_queue.capitalize()};
  action_le := {'true' if action_op == '<=' else 'false'};
  seep_dir := {seep_dir};
  rerun := {rerun};
  reload_pause := true;
  reapply_adds := true;
  bump_unknown := false;
  lock_first := true |}}.
Definition initial : state := State nil nil nil {next_init} 0 None.
''')
