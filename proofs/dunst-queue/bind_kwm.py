#!/usr/bin/env python3
"""Read the decisions of the notifications of kwm (src/lib/notify/queue.zig, src/wm/notify/) that
Model.v names, and write Kwm.v: the policy of kwm. Each decision must have
the shape below; any other shape stops the gate, so a change of kwm is
reviewed against Model.v. Findings.v shows that this policy is the repaired
policy, thus the claims of Claims.v hold for kwm."""
import os
import re
import sys
from pathlib import Path

root = Path(os.environ['PROOF_ROOT_KWM'])


def read(path):
    return (root / path).read_text()


def stop(message):
    sys.exit(f'bind_kwm.py: {message}: review Model.v against kwm, then update bind_kwm.py')


def body(source, signature):
    """The statement lines of the Zig function that starts with `signature`."""
    start = source.find(signature)
    if start < 0 or source.find(signature, start + 1) >= 0:
        stop(f'{signature!r} is not one declaration')
    indent = source.rfind('\n', 0, start) + 1
    prefix = source[indent:start]
    end = source.find('\n' + prefix + '}\n', start)
    rows = [r.strip() for r in source[start:end].splitlines()[1:]]
    return [r for r in rows if r and not r.startswith('//')]


queue = read('src/lib/notify/queue.zig')
bus = read('src/wm/notify/bus.zig')
view = read('src/wm/notify/view.zig')

# D-1: an unknown replaces_id moves the counter and removes the history entry.
notify = body(queue, 'pub fn notify(self: *Queue, req: Request, now: i64, wall: i64) !u32 {')
unknown = ['const n = try Notification.create(self.gpa, req, id, now, wall);',
           'errdefer n.destroy(self.gpa);',
           'self.remove_history(id);',
           'self.next_id = @max(self.next_id, id);',
           'try self.insert_sorted(&self.waiting, n);',
           'return id;']
starts = [i for i in range(len(notify)) if notify[i:i + len(unknown)] == unknown]
if len(starts) != 1:
    stop('notify: the path of an unknown replaces_id changed')

# D-4: the sound plays once per notification.
play = body(queue, 'fn play(self: *Queue, n: *Notification) void {')
if play[:2] != ['if (n.sounded) return;', 'n.sounded = true;']:
    stop('play: the sound is not once per notification')

# D-2: with one pause for all, the waiting notifications are all ready when
# step 5 runs, so its head is the first ready one (the walk forward).
update = body(queue, 'pub fn update(self: *Queue, now: i64) void {')
if 'if (self.paused) return;' not in update or 'if (!before(self.waiting.items[0], last)) break;' not in update \
        or update.index('if (self.paused) return;') > update.index('if (!before(self.waiting.items[0], last)) break;'):
    stop('update: step 5 does not take the first ready notification')

# D-7: Action checks the position against the displayed list.
at = body(queue, 'pub fn displayed_at(self: *const Queue, position: usize) ?*Notification {')
if at != ['return if (position < self.displayed.items.len) self.displayed.items[position] else null;'] \
        or bus.count('const n = q.displayed_at(position) orelse {') != 1:
    stop('Action: the position check changed')

# D-6: no lock: the menu finds the notification by its ID when it ends.
done = body(view, 'fn menu_done(id: u32, row: ?usize) void {')
if 'notify.menu_chosen(id, r);' not in done or re.search(r'^\s*locked\s*:', queue + view, re.M):
    stop('the menu of the actions locks a notification')

# D-3: no reload of the notifications.
if re.search(r'^\s*(pub )?fn reload', queue + bus, re.M):
    stop('the notifications have a reload')

Path(os.environ['PROOF_BUILD'], 'Kwm.v').write_text('''From DunstQueue Require Import Model.
Definition kwm : policy := {|
  action_len := Displayed;
  action_le := true;
  seep_dir := Next;
  rerun := false;
  reload_pause := false;
  reapply_adds := false;
  bump_unknown := true;
  lock_first := false |}.
''')
