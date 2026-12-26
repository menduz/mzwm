//! The notification server of kwm on the session bus, on the connection of
//! the tray (tray.zig calls `attach` and `detach`). Refer to doc/dunst.md,
//! sections 2, 3 and 12.
//!
//! - org.freedesktop.Notifications at /org/freedesktop/Notifications:
//!   Notify, CloseNotification, GetCapabilities, GetServerInformation, and
//!   the signals NotificationClosed and ActionInvoked, sent only to the
//!   client of the notification.
//! - io.github.menduz.kwm.Notifications at /io/github/menduz/kwm/Notifications:
//!   the control methods for the bindings and the bar, the property Paused
//!   (read and write) and the counts Displayed, Waiting and History.
//!
//! kwm requests the name org.freedesktop.Notifications in the queue of the
//! name: while another notification server runs, kwm waits, and gets the
//! name when that server stops.
//!
//! The sandbox of a notification comes from the cgroup of the process that
//! sent it (sandbox.zig), never from its text or hints. History is only for
//! a caller on the host: the history has the text of the notifications of
//! all sandboxes.

const std = @import("std");
const mem = std.mem;
const log = std.log.scoped(.notify_bus);

const sd = @import("../sd_bus.zig");
const sandbox = @import("../sandbox.zig");
const text = @import("lib").notify.text;
const queue_zig = @import("lib").notify.queue;
const notify = @import("../notify.zig");

const fdn_name = "org.freedesktop.Notifications";
const fdn_path = "/org/freedesktop/Notifications";
const fdn_interface = "org.freedesktop.Notifications";
const control_path = "/io/github/menduz/kwm/Notifications";
const control_interface = "io.github.menduz.kwm.Notifications";
const properties_interface = "org.freedesktop.DBus.Properties";

var bus: ?*sd.Bus = null;
var fdn_slot: ?*sd.Slot = null;
var control_slot: ?*sd.Slot = null;
var name_slot: ?*sd.Slot = null;

/// The counts of the last PropertiesChanged.
var last_counts: [3]u32 = .{ 0, 0, 0 };
var last_paused = false;


pub fn attach(b: *sd.Bus) void {
    bus = b;
    _ = sd.check(sd.sd_bus_add_object(b, &fdn_slot, fdn_path, on_fdn_call, null), "sd_bus_add_object") catch return;
    _ = sd.check(sd.sd_bus_add_object(b, &control_slot, control_path, on_control_call, null), "sd_bus_add_object") catch return;
    _ = sd.check(
        sd.sd_bus_request_name_async(b, &name_slot, fdn_name, sd.NAME_QUEUE, on_request_name, null),
        "request " ++ fdn_name,
    ) catch return;
}


pub fn detach() void {
    fdn_slot = sd.sd_bus_slot_unref(fdn_slot);
    control_slot = sd.sd_bus_slot_unref(control_slot);
    name_slot = sd.sd_bus_slot_unref(name_slot);
    bus = null;
}


fn on_request_name(m: *sd.Message, _: ?*anyopaque, _: *sd.Error) callconv(.c) c_int {
    if (sd.sd_bus_message_get_error(m)) |err| {
        log.warn("request {s} failed: {s}", .{ fdn_name, err.message orelse err.name orelse "unknown error" });
    } else {
        var code: u32 = 0;
        _ = sd.sd_bus_message_read_basic(m, 'u', &code);
        // 1: the primary owner; 2: in the queue.
        log.info("request {s}: {s}", .{ fdn_name, if (code == 1) "owner" else "in the queue" });
    }
    return 0;
}


// org.freedesktop.Notifications

fn on_fdn_call(m: *sd.Message, _: ?*anyopaque, _: *sd.Error) callconv(.c) c_int {
    return fdn_call(m) catch |err| {
        log.warn("call {?s} failed: {}", .{ sd.sd_bus_message_get_member(m), err });
        _ = sd.sd_bus_reply_method_errorf(m, fdn_interface ++ ".Error", "%s", @errorName(err).ptr);
        return 1;
    };
}


fn is_call(m: *sd.Message, interface: [*:0]const u8, member: [*:0]const u8) bool {
    return sd.sd_bus_message_is_method_call(m, interface, member) > 0;
}


fn fdn_call(m: *sd.Message) !c_int {
    if (is_call(m, fdn_interface, "Notify")) {
        const id = try read_notify(m);
        _ = try sd.check(sd.sd_bus_reply_method_return(m, "u", id), "reply");
        notify.changed();
        return 1;
    }
    if (is_call(m, fdn_interface, "CloseNotification")) {
        var id: u32 = 0;
        _ = try sd.check(sd.sd_bus_message_read_basic(m, 'u', &id), "read");
        _ = notify.queue().close(id, .closed);
        _ = try sd.check(sd.sd_bus_reply_method_return(m, null), "reply");
        notify.changed();
        return 1;
    }
    if (is_call(m, fdn_interface, "GetCapabilities")) {
        _ = try sd.check(sd.sd_bus_reply_method_return(
            m, "as", @as(c_int, 10),
            "actions", "body", "body-hyperlinks", "body-markup", "icon-static", "persistence",
            "synchronous", "private-synchronous", "x-canonical-private-synchronous", "x-dunst-stack-tag",
        ), "reply");
        return 1;
    }
    if (is_call(m, fdn_interface, "GetServerInformation")) {
        const version: [:0]const u8 = @import("build_options").version ++ "";
        _ = try sd.check(sd.sd_bus_reply_method_return(m, "ssss", "kwm", "menduz", version.ptr, "1.2"), "reply");
        return 1;
    }
    if (is_call(m, "org.freedesktop.DBus.Introspectable", "Introspect")) {
        _ = try sd.check(sd.sd_bus_reply_method_return(m, "s", fdn_introspection.ptr), "reply");
        return 1;
    }
    return 0;
}


fn read_string(m: *sd.Message) ![]const u8 {
    var s: ?[*:0]const u8 = null;
    _ = try sd.check(sd.sd_bus_message_read_basic(m, 's', @ptrCast(&s)), "read s");
    return if (s) |p| mem.span(p) else "";
}


/// The stack tag hints in the order of dunst: the first that is present.
const stack_tag_hints = [_][]const u8{ "synchronous", "private-synchronous", "x-canonical-private-synchronous", "x-dunst-stack-tag" };
/// The image hints in their order of priority.
const image_hints = [_][]const u8{ "image-data", "image_data", "icon_data" };


fn read_notify(m: *sd.Message) !u32 {
    var arena: std.heap.ArenaAllocator = .init(notify.queue().gpa);
    defer arena.deinit();
    const a = arena.allocator();

    var req: queue_zig.Request = .{};
    req.app_name = try read_string(m);
    _ = try sd.check(sd.sd_bus_message_read_basic(m, 'u', &req.replaces_id), "read u");
    req.app_icon = try read_string(m);
    req.summary = try read_string(m);
    req.body = try read_string(m);

    // The actions: key, label, key, label. An odd last element is ignored.
    var actions: std.ArrayList(queue_zig.Action) = .empty;
    _ = try sd.check(sd.sd_bus_message_enter_container(m, 'a', "s"), "enter as");
    var pending_key: ?[]const u8 = null;
    while (true) {
        var s: ?[*:0]const u8 = null;
        const r = try sd.check(sd.sd_bus_message_read_basic(m, 's', @ptrCast(&s)), "read action");
        if (r == 0) break;
        const value = if (s) |p| mem.span(p) else "";
        if (pending_key) |key| {
            try actions.append(a, .{ .key = key, .label = value });
            pending_key = null;
        } else pending_key = value;
    }
    _ = try sd.check(sd.sd_bus_message_exit_container(m), "exit as");
    req.actions = actions.items;

    // The hints.
    var stack_tags: [stack_tag_hints.len]?[]const u8 = .{ null, null, null, null };
    var images: [image_hints.len]?queue_zig.Image = .{ null, null, null };
    var image_path: ?[]const u8 = null;
    var image_path_alias: ?[]const u8 = null;
    _ = try sd.check(sd.sd_bus_message_enter_container(m, 'a', "{sv}"), "enter a{sv}");
    while (try sd.check(sd.sd_bus_message_enter_container(m, 'e', "sv"), "enter {sv}") > 0) {
        const key = try read_string(m);
        var contents: ?[*:0]const u8 = null;
        _ = try sd.check(sd.sd_bus_message_peek_type(m, null, &contents), "peek");
        const signature = if (contents) |c| mem.span(c) else "";
        var used = false;
        if (mem.eql(u8, signature, "s")) {
            _ = try sd.check(sd.sd_bus_message_enter_container(m, 'v', "s"), "enter v");
            const value = try read_string(m);
            _ = try sd.check(sd.sd_bus_message_exit_container(m), "exit v");
            used = true;
            if (mem.eql(u8, key, "category")) req.category = value
            else if (mem.eql(u8, key, "desktop-entry")) req.desktop_entry = value
            else if (mem.eql(u8, key, "image-path")) image_path = value
            else if (mem.eql(u8, key, "image_path")) image_path_alias = value
            else if (mem.eql(u8, key, "fgcolor")) req.colors.fg = text.parse_color(value)
            else if (mem.eql(u8, key, "bgcolor")) req.colors.bg = text.parse_color(value)
            else if (mem.eql(u8, key, "hlcolor")) req.colors.highlight = text.parse_color(value)
            else for (stack_tag_hints, 0..) |name, i| {
                if (mem.eql(u8, key, name)) stack_tags[i] = value;
            }
        } else if (mem.eql(u8, signature, "y") and mem.eql(u8, key, "urgency")) {
            var value: u8 = 1;
            _ = try sd.check(sd.sd_bus_message_enter_container(m, 'v', "y"), "enter v");
            _ = try sd.check(sd.sd_bus_message_read_basic(m, 'y', &value), "read y");
            _ = try sd.check(sd.sd_bus_message_exit_container(m), "exit v");
            req.urgency = @enumFromInt(@min(value, 2));
            used = true;
        } else if ((mem.eql(u8, signature, "i") or mem.eql(u8, signature, "u")) and mem.eql(u8, key, "value")) {
            _ = try sd.check(sd.sd_bus_message_enter_container(m, 'v', contents.?), "enter v");
            if (signature[0] == 'i') {
                var value: i32 = 0;
                _ = try sd.check(sd.sd_bus_message_read_basic(m, 'i', &value), "read i");
                req.progress = value;
            } else {
                var value: u32 = 0;
                _ = try sd.check(sd.sd_bus_message_read_basic(m, 'u', &value), "read u");
                req.progress = @intCast(@min(value, std.math.maxInt(i32)));
            }
            _ = try sd.check(sd.sd_bus_message_exit_container(m), "exit v");
            used = true;
        } else if (mem.eql(u8, signature, "as") and mem.eql(u8, key, "hlcolor")) {
            // A gradient in dunst: kwm takes the first color.
            _ = try sd.check(sd.sd_bus_message_enter_container(m, 'v', "as"), "enter v");
            _ = try sd.check(sd.sd_bus_message_enter_container(m, 'a', "s"), "enter as");
            var first = true;
            while (true) {
                var s: ?[*:0]const u8 = null;
                if (try sd.check(sd.sd_bus_message_read_basic(m, 's', @ptrCast(&s)), "read s") == 0) break;
                if (first) req.colors.highlight = text.parse_color(if (s) |p| mem.span(p) else "");
                first = false;
            }
            _ = try sd.check(sd.sd_bus_message_exit_container(m), "exit as");
            _ = try sd.check(sd.sd_bus_message_exit_container(m), "exit v");
            used = true;
        } else if (mem.eql(u8, signature, "(iiibiiay)")) {
            for (image_hints, 0..) |name, i| {
                if (!mem.eql(u8, key, name)) continue;
                images[i] = try read_image(m, a);
                used = true;
            }
        }
        if (!used) _ = try sd.check(sd.sd_bus_message_skip(m, "v"), "skip v");
        _ = try sd.check(sd.sd_bus_message_exit_container(m), "exit {sv}");
    }
    _ = try sd.check(sd.sd_bus_message_exit_container(m), "exit a{sv}");
    _ = try sd.check(sd.sd_bus_message_read_basic(m, 'i', &req.expire_timeout), "read i");

    for (stack_tags) |tag| if (tag) |t| {
        req.stack_tag = t;
        break;
    };
    for (images) |image| if (image) |img| {
        req.image = img;
        break;
    };
    if (image_path orelse image_path_alias) |path| req.app_icon = path;

    // The sender and its sandbox.
    const sender = sd.sd_bus_message_get_sender(m);
    if (sender) |s| req.sender = mem.span(s);
    req.pid = sender_pid(m);
    var sandbox_buffer: [sandbox.buffer_size]u8 = undefined;
    if (sandbox.read(req.pid, &sandbox_buffer)) |info| {
        if (info.has_label()) req.sandbox = .{
            .name = info.name,
            .color = info.color,
            .gtk_theme = info.gtk_theme,
            .gtk_theme_dark = info.gtk_theme_dark,
        };
    }

    const id = try notify.queue().notify(req, notify.now(), notify.wall());
    log.debug("notify {} from {s} (pid {}, sandbox {s}): {s}", .{ id, req.sender, req.pid, if (req.sandbox) |s| s.name else "-", req.summary });
    notify.mark_windows(req.pid, if (req.sandbox) |s| s.name else null, req.desktop_entry, req.app_name);
    return id;
}


fn read_image(m: *sd.Message, a: mem.Allocator) !queue_zig.Image {
    _ = try sd.check(sd.sd_bus_message_enter_container(m, 'v', "(iiibiiay)"), "enter v");
    _ = try sd.check(sd.sd_bus_message_enter_container(m, 'r', "iiibiiay"), "enter r");
    var width: i32 = 0;
    var height: i32 = 0;
    var rowstride: i32 = 0;
    var has_alpha: c_int = 0;
    var bits: i32 = 0;
    var channels: i32 = 0;
    _ = try sd.check(sd.sd_bus_message_read(m, "iiibii", &width, &height, &rowstride, &has_alpha, &bits, &channels), "read image");
    var data: ?*const anyopaque = null;
    var size: usize = 0;
    _ = try sd.check(sd.sd_bus_message_read_array(m, 'y', &data, &size), "read ay");
    _ = try sd.check(sd.sd_bus_message_exit_container(m), "exit r");
    _ = try sd.check(sd.sd_bus_message_exit_container(m), "exit v");
    const bytes: []const u8 = if (data) |d| @as([*]const u8, @ptrCast(d))[0..size] else &.{};
    return .{
        .width = width,
        .height = height,
        .rowstride = rowstride,
        .has_alpha = has_alpha != 0 and bits == 8,
        .channels = if (bits == 8) channels else 0,
        .data = try a.dupe(u8, bytes),
    };
}


/// The pid of the sender of `m`, from the bus. 0: unknown.
fn sender_pid(m: *sd.Message) i32 {
    const b = bus orelse return 0;
    const sender = sd.sd_bus_message_get_sender(m) orelse return 0;
    var creds: ?*sd.Creds = null;
    if (sd.sd_bus_get_name_creds(b, sender, sd.CREDS_PID, &creds) < 0) return 0;
    defer _ = sd.sd_bus_creds_unref(creds);
    var pid: i32 = 0;
    if (sd.sd_bus_creds_get_pid(creds.?, &pid) < 0) return 0;
    return pid;
}


/// Send NotificationClosed to `destination`, the client of the notification.
pub fn notification_closed(id: u32, reason: u32, destination: []const u8) void {
    signal_to(destination, "NotificationClosed", "uu", .{ id, reason });
}


/// Send ActivationToken to `destination`, before ActionInvoked (AC2).
pub fn activation_token(id: u32, token: []const u8, destination: []const u8) void {
    var buffer: [256]u8 = undefined;
    const token_z = std.fmt.bufPrintSentinel(&buffer, "{s}", .{ token }, 0) catch return;
    signal_to(destination, "ActivationToken", "us", .{ id, token_z.ptr });
}


/// Send ActionInvoked to `destination`.
pub fn action_invoked(id: u32, key: []const u8, destination: []const u8) void {
    var buffer: [256]u8 = undefined;
    const key_z = std.fmt.bufPrintSentinel(&buffer, "{s}", .{ key }, 0) catch return;
    signal_to(destination, "ActionInvoked", "us", .{ id, key_z.ptr });
}


fn signal_to(destination: []const u8, comptime member: [:0]const u8, comptime types: [:0]const u8, args: anytype) void {
    const b = bus orelse return;
    if (destination.len == 0) return;
    var buffer: [256]u8 = undefined;
    const dest = std.fmt.bufPrintSentinel(&buffer, "{s}", .{ destination }, 0) catch return;
    var m: ?*sd.Message = null;
    if (sd.sd_bus_message_new_signal(b, &m, fdn_path, fdn_interface, member) < 0) return;
    defer _ = sd.sd_bus_message_unref(m);
    if (sd.sd_bus_message_set_destination(m.?, dest.ptr) < 0) return;
    if (@call(.auto, sd.sd_bus_message_append, .{ m.?, types.ptr } ++ args) < 0) return;
    _ = sd.sd_bus_send(b, m.?, null);
}


// io.github.menduz.kwm.Notifications

fn on_control_call(m: *sd.Message, _: ?*anyopaque, _: *sd.Error) callconv(.c) c_int {
    return control_call(m) catch |err| {
        log.warn("call {?s} failed: {}", .{ sd.sd_bus_message_get_member(m), err });
        _ = sd.sd_bus_reply_method_errorf(m, "org.freedesktop.DBus.Error.Failed", "%s", @errorName(err).ptr);
        return 1;
    };
}


fn control_call(m: *sd.Message) !c_int {
    const q = notify.queue();
    if (is_call(m, control_interface, "CloseTop")) {
        const done = q.close_top();
        notify.changed();
        _ = try sd.check(sd.sd_bus_reply_method_return(m, "b", @as(c_int, @intFromBool(done))), "reply");
        return 1;
    }
    if (is_call(m, control_interface, "CloseAll")) {
        q.close_all();
        notify.changed();
        _ = try sd.check(sd.sd_bus_reply_method_return(m, null), "reply");
        return 1;
    }
    if (is_call(m, control_interface, "Action")) {
        var position: u32 = 0;
        _ = try sd.check(sd.sd_bus_message_read_basic(m, 'u', &position), "read");
        // D-7: the position in the displayed list.
        const n = q.displayed_at(position) orelse {
            _ = try sd.check(sd.sd_bus_reply_method_errorf(
                m, "org.freedesktop.DBus.Error.InvalidArgs",
                "No notification at position %u: %u shown", position, @as(u32, @intCast(q.displayed.items.len)),
            ), "reply");
            return 1;
        };
        const done = notify.do_action(n.id);
        notify.changed();
        _ = try sd.check(sd.sd_bus_reply_method_return(m, "b", @as(c_int, @intFromBool(done))), "reply");
        return 1;
    }
    if (is_call(m, control_interface, "ShowLast")) {
        const done = q.show_last();
        notify.changed();
        _ = try sd.check(sd.sd_bus_reply_method_return(m, "b", @as(c_int, @intFromBool(done))), "reply");
        return 1;
    }
    if (is_call(m, control_interface, "Show") or is_call(m, control_interface, "Remove")) {
        var id: u32 = 0;
        _ = try sd.check(sd.sd_bus_message_read_basic(m, 'u', &id), "read");
        const done = if (is_call(m, control_interface, "Show")) q.show(id) else q.remove(id);
        notify.changed();
        _ = try sd.check(sd.sd_bus_reply_method_return(m, "b", @as(c_int, @intFromBool(done))), "reply");
        return 1;
    }
    if (is_call(m, control_interface, "ClearHistory")) {
        const count = q.clear_history();
        notify.changed();
        _ = try sd.check(sd.sd_bus_reply_method_return(m, "u", count), "reply");
        return 1;
    }
    if (is_call(m, control_interface, "History")) {
        if (!caller_on_host(m)) {
            _ = try sd.check(sd.sd_bus_reply_method_errorf(
                m, "org.freedesktop.DBus.Error.AccessDenied", "The history is only for the host",
            ), "reply");
            return 1;
        }
        try reply_history(m, q);
        return 1;
    }
    if (is_call(m, properties_interface, "Get")) {
        _ = try read_string(m);
        var buffer: [32]u8 = undefined;
        const name = try std.fmt.bufPrintSentinel(&buffer, "{s}", .{ try read_string(m) }, 0);
        var reply: ?*sd.Message = null;
        _ = try sd.check(sd.sd_bus_message_new_method_return(m, &reply), "new return");
        defer _ = sd.sd_bus_message_unref(reply);
        if (!try append_property(reply.?, name)) {
            _ = try sd.check(sd.sd_bus_reply_method_errorf(m, "org.freedesktop.DBus.Error.UnknownProperty", "Unknown property %s", name.ptr), "reply");
            return 1;
        }
        _ = try sd.check(sd.sd_bus_send(null, reply.?, null), "send");
        return 1;
    }
    if (is_call(m, properties_interface, "GetAll")) {
        var reply: ?*sd.Message = null;
        _ = try sd.check(sd.sd_bus_message_new_method_return(m, &reply), "new return");
        defer _ = sd.sd_bus_message_unref(reply);
        try append_all_properties(reply.?);
        _ = try sd.check(sd.sd_bus_send(null, reply.?, null), "send");
        return 1;
    }
    if (is_call(m, properties_interface, "Set")) {
        _ = try read_string(m);
        const name = try read_string(m);
        if (!mem.eql(u8, name, "Paused")) {
            _ = try sd.check(sd.sd_bus_reply_method_errorf(m, "org.freedesktop.DBus.Error.PropertyReadOnly", "Read-only property"), "reply");
            return 1;
        }
        var value: c_int = 0;
        _ = try sd.check(sd.sd_bus_message_enter_container(m, 'v', "b"), "enter v");
        _ = try sd.check(sd.sd_bus_message_read_basic(m, 'b', &value), "read b");
        _ = try sd.check(sd.sd_bus_message_exit_container(m), "exit v");
        notify.set_paused(value != 0);
        counts_changed();
        _ = try sd.check(sd.sd_bus_reply_method_return(m, null), "reply");
        return 1;
    }
    if (is_call(m, "org.freedesktop.DBus.Introspectable", "Introspect")) {
        _ = try sd.check(sd.sd_bus_reply_method_return(m, "s", control_introspection.ptr), "reply");
        return 1;
    }
    return 0;
}


/// The caller of `m` is not in a sandbox.
fn caller_on_host(m: *sd.Message) bool {
    const pid = sender_pid(m);
    if (pid <= 0) return false;
    var buffer: [sandbox.buffer_size]u8 = undefined;
    const info = sandbox.read(pid, &buffer) orelse return true;
    return info.host;
}


fn counts() [3]u32 {
    const q = notify.queue();
    return .{ @intCast(q.displayed.items.len), @intCast(q.waiting.items.len), @intCast(q.history.items.len) };
}


const property_names = [_][:0]const u8{ "Paused", "Displayed", "Waiting", "History" };


fn append_property(m: *sd.Message, name: []const u8) !bool {
    const c = counts();
    if (mem.eql(u8, name, "Paused")) {
        _ = try sd.check(sd.sd_bus_message_append(m, "v", "b", @as(c_int, @intFromBool(notify.paused()))), "append");
        return true;
    }
    for (property_names[1..], 0..) |p, i| if (mem.eql(u8, name, p)) {
        _ = try sd.check(sd.sd_bus_message_append(m, "v", "u", c[i]), "append");
        return true;
    };
    return false;
}


fn append_all_properties(m: *sd.Message) !void {
    _ = try sd.check(sd.sd_bus_message_open_container(m, 'a', "{sv}"), "open");
    for (property_names) |name| {
        _ = try sd.check(sd.sd_bus_message_open_container(m, 'e', "sv"), "open");
        _ = try sd.check(sd.sd_bus_message_append(m, "s", name.ptr), "append");
        _ = try append_property(m, name);
        _ = try sd.check(sd.sd_bus_message_close_container(m), "close");
    }
    _ = try sd.check(sd.sd_bus_message_close_container(m), "close");
}


/// Send PropertiesChanged when the counts or the pause changed.
pub fn counts_changed() void {
    const b = bus orelse return;
    const c = counts();
    const p = notify.paused();
    if (mem.eql(u32, &c, &last_counts) and p == last_paused) return;
    last_counts = c;
    last_paused = p;
    var m: ?*sd.Message = null;
    if (sd.sd_bus_message_new_signal(b, &m, control_path, properties_interface, "PropertiesChanged") < 0) return;
    defer _ = sd.sd_bus_message_unref(m);
    if (sd.sd_bus_message_append(m.?, "s", control_interface) < 0) return;
    append_all_properties(m.?) catch return;
    if (sd.sd_bus_message_append(m.?, "as", @as(c_int, 0)) < 0) return;
    _ = sd.sd_bus_send(b, m.?, null);
}


fn reply_history(m: *sd.Message, q: *const queue_zig.Queue) !void {
    var reply: ?*sd.Message = null;
    _ = try sd.check(sd.sd_bus_message_new_method_return(m, &reply), "new return");
    defer _ = sd.sd_bus_message_unref(reply);
    const r = reply.?;
    var arena: std.heap.ArenaAllocator = .init(q.gpa);
    defer arena.deinit();
    const a = arena.allocator();

    _ = try sd.check(sd.sd_bus_message_open_container(r, 'a', "a{sv}"), "open");
    // The newest first.
    var i = q.history.items.len;
    while (i > 0) {
        i -= 1;
        const n = q.history.items[i];
        var message: std.Io.Writer.Allocating = .init(a);
        try n.write_message(&message.writer);
        var urls: std.Io.Writer.Allocating = .init(a);
        for (n.urls, 0..) |u, k| try urls.writer.print("{s}{s}", .{ if (k > 0) "\n" else "", u.url });

        _ = try sd.check(sd.sd_bus_message_open_container(r, 'a', "{sv}"), "open");
        try entry_u(r, "id", n.id);
        try entry_s(a, r, "appname", n.app_name);
        try entry_s(a, r, "summary", n.summary);
        try entry_s(a, r, "body", n.body);
        try entry_s(a, r, "message", message.written());
        try entry_s(a, r, "category", n.category);
        try entry_s(a, r, "icon", n.icon);
        try entry_s(a, r, "urgency", switch (n.urgency) {
            .low => "LOW",
            .normal => "NORMAL",
            .critical => "CRITICAL",
        });
        try entry_s(a, r, "stack_tag", n.stack_tag);
        try entry_s(a, r, "urls", urls.written());
        try entry_s(a, r, "sandbox", n.sandbox_name());
        try entry_i(r, "progress", n.progress orelse -1);
        try entry_x(r, "timestamp", n.wall);
        _ = try sd.check(sd.sd_bus_message_close_container(r), "close");
    }
    _ = try sd.check(sd.sd_bus_message_close_container(r), "close");
    _ = try sd.check(sd.sd_bus_send(null, r, null), "send");
}


fn entry_s(a: mem.Allocator, m: *sd.Message, comptime key: [:0]const u8, value: []const u8) !void {
    const z = try a.dupeSentinel(u8, value, 0);
    _ = try sd.check(sd.sd_bus_message_append(m, "{sv}", key.ptr, "s", z.ptr), "append");
}

fn entry_u(m: *sd.Message, comptime key: [:0]const u8, value: u32) !void {
    _ = try sd.check(sd.sd_bus_message_append(m, "{sv}", key.ptr, "u", value), "append");
}

fn entry_i(m: *sd.Message, comptime key: [:0]const u8, value: i32) !void {
    _ = try sd.check(sd.sd_bus_message_append(m, "{sv}", key.ptr, "i", value), "append");
}

fn entry_x(m: *sd.Message, comptime key: [:0]const u8, value: i64) !void {
    _ = try sd.check(sd.sd_bus_message_append(m, "{sv}", key.ptr, "x", value), "append");
}


const fdn_introspection =
    \\<!DOCTYPE node PUBLIC "-//freedesktop//DTD D-BUS Object Introspection 1.0//EN"
    \\ "http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd">
    \\<node>
    \\ <interface name="org.freedesktop.Notifications">
    \\  <method name="GetCapabilities"><arg name="capabilities" type="as" direction="out"/></method>
    \\  <method name="Notify">
    \\   <arg name="app_name" type="s" direction="in"/>
    \\   <arg name="replaces_id" type="u" direction="in"/>
    \\   <arg name="app_icon" type="s" direction="in"/>
    \\   <arg name="summary" type="s" direction="in"/>
    \\   <arg name="body" type="s" direction="in"/>
    \\   <arg name="actions" type="as" direction="in"/>
    \\   <arg name="hints" type="a{sv}" direction="in"/>
    \\   <arg name="expire_timeout" type="i" direction="in"/>
    \\   <arg name="id" type="u" direction="out"/>
    \\  </method>
    \\  <method name="CloseNotification"><arg name="id" type="u" direction="in"/></method>
    \\  <method name="GetServerInformation">
    \\   <arg name="name" type="s" direction="out"/>
    \\   <arg name="vendor" type="s" direction="out"/>
    \\   <arg name="version" type="s" direction="out"/>
    \\   <arg name="spec_version" type="s" direction="out"/>
    \\  </method>
    \\  <signal name="NotificationClosed"><arg name="id" type="u"/><arg name="reason" type="u"/></signal>
    \\  <signal name="ActionInvoked"><arg name="id" type="u"/><arg name="action_key" type="s"/></signal>
    \\  <signal name="ActivationToken"><arg name="id" type="u"/><arg name="activation_token" type="s"/></signal>
    \\ </interface>
    \\ <interface name="org.freedesktop.DBus.Introspectable">
    \\  <method name="Introspect"><arg type="s" direction="out"/></method>
    \\ </interface>
    \\</node>
    \\
;

const control_introspection =
    \\<!DOCTYPE node PUBLIC "-//freedesktop//DTD D-BUS Object Introspection 1.0//EN"
    \\ "http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd">
    \\<node>
    \\ <interface name="io.github.menduz.kwm.Notifications">
    \\  <method name="CloseTop"><arg name="closed" type="b" direction="out"/></method>
    \\  <method name="CloseAll"/>
    \\  <method name="Action"><arg name="position" type="u" direction="in"/><arg name="done" type="b" direction="out"/></method>
    \\  <method name="ShowLast"><arg name="shown" type="b" direction="out"/></method>
    \\  <method name="Show"><arg name="id" type="u" direction="in"/><arg name="shown" type="b" direction="out"/></method>
    \\  <method name="Remove"><arg name="id" type="u" direction="in"/><arg name="removed" type="b" direction="out"/></method>
    \\  <method name="ClearHistory"><arg name="count" type="u" direction="out"/></method>
    \\  <method name="History"><arg name="notifications" type="aa{sv}" direction="out"/></method>
    \\  <property name="Paused" type="b" access="readwrite"/>
    \\  <property name="Displayed" type="u" access="read"/>
    \\  <property name="Waiting" type="u" access="read"/>
    \\  <property name="History" type="u" access="read"/>
    \\ </interface>
    \\ <interface name="org.freedesktop.DBus.Properties">
    \\  <method name="Get"><arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="v" direction="out"/></method>
    \\  <method name="GetAll"><arg type="s" direction="in"/><arg type="a{sv}" direction="out"/></method>
    \\  <method name="Set"><arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="v" direction="in"/></method>
    \\  <signal name="PropertiesChanged"><arg type="s"/><arg type="a{sv}"/><arg type="as"/></signal>
    \\ </interface>
    \\ <interface name="org.freedesktop.DBus.Introspectable">
    \\  <method name="Introspect"><arg type="s" direction="out"/></method>
    \\ </interface>
    \\</node>
    \\
;
