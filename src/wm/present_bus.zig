//! The method PresentAppId of kwm on the session bus: a program asks kwm to
//! show and focus the window with an app ID. present.zig has the logic.
//!
//!     busctl --user call io.github.menduz.kwm /io/github/menduz/kwm \
//!         io.github.menduz.kwm.Windows PresentAppId s foot
//!
//! The reply is true when kwm has a window with this app ID. kwm then
//! applies the request in the next manage sequence: the output of the window
//! shows a tag of the window, and the window gets the focus. Of the windows
//! with this app ID, the window that had the focus last.
//!
//! InhibitStart(id, window) and InhibitEnd(id) give kwm the locks of the
//! Inhibit portal (FEATURES.md AC6): the backend of the portal (kwm-portal,
//! the inhibit bridge of the sandboxes) calls them with the handle of the
//! request and its parent window ("wayland:" and an exported handle). A
//! window with a lock is busy and shows the spinner. Refer to activity.zig.
//!
//! kwm uses the connection of the tray: tray.zig calls `attach` after it
//! connects and `detach` before it disconnects. Thus the method is there
//! only with the tray.

const std = @import("std");
const mem = std.mem;
const log = std.log.scoped(.present_bus);

const sd = @import("sd_bus.zig");
const present = @import("lib").present;
const Context = @import("context.zig");
const activity_wm = @import("activity.zig");

const ctx = Context.get();

const bus_name = "io.github.menduz.kwm";
const object_path = "/io/github/menduz/kwm";
const interface = "io.github.menduz.kwm.Windows";

var object_slot: ?*sd.Slot = null;
var name_slot: ?*sd.Slot = null;


pub fn attach(bus: *sd.Bus) void {
    _ = sd.check(sd.sd_bus_add_object(bus, &object_slot, object_path, on_call, null), "sd_bus_add_object") catch return;
    // Without NAME_QUEUE: a second kwm, for example in a nested river,
    // does not get the name when the first kwm stops.
    _ = sd.check(
        sd.sd_bus_request_name_async(bus, &name_slot, bus_name, 0, on_request_name, null),
        "request " ++ bus_name,
    ) catch return;
}


pub fn detach() void {
    object_slot = sd.sd_bus_slot_unref(object_slot);
    name_slot = sd.sd_bus_slot_unref(name_slot);
}


fn on_request_name(m: *sd.Message, _: ?*anyopaque, _: *sd.Error) callconv(.c) c_int {
    if (sd.sd_bus_message_get_error(m)) |err| {
        log.warn("request {s} failed: {s}", .{ bus_name, err.message orelse err.name orelse "unknown error" });
    }
    return 0;
}


fn on_call(m: *sd.Message, _: ?*anyopaque, _: *sd.Error) callconv(.c) c_int {
    return call(m) catch |err| {
        log.warn("call {?s} failed: {}", .{ sd.sd_bus_message_get_member(m), err });
        return -1;
    };
}


fn call(m: *sd.Message) !c_int {
    if (sd.sd_bus_message_is_method_call(m, interface, "PresentAppId") > 0) {
        var s: ?[*:0]const u8 = null;
        _ = try sd.check(sd.sd_bus_message_read_basic(m, 's', @ptrCast(&s)), "read");
        const app_id = mem.span(s orelse return error.InvalidArgs);

        const found = ctx.window_with_app_id(app_id) != null;
        if (found) {
            present.request.set(app_id) catch {
                _ = try sd.check(sd.sd_bus_reply_method_errorf(
                    m, "org.freedesktop.DBus.Error.InvalidArgs", "The app ID is too long",
                ), "reply");
                return 1;
            };
            ctx.manage_dirty(@src());
        }
        log.debug("present {s}: {}", .{ app_id, found });
        _ = try sd.check(sd.sd_bus_reply_method_return(m, "b", @as(c_int, @intFromBool(found))), "reply");
        return 1;
    }
    if (sd.sd_bus_message_is_method_call(m, interface, "InhibitStart") > 0) {
        var id: ?[*:0]const u8 = null;
        var window: ?[*:0]const u8 = null;
        _ = try sd.check(sd.sd_bus_message_read(m, "ss", &id, &window), "read");
        const sender = sd.sd_bus_message_get_sender(m) orelse return error.InvalidArgs;
        activity_wm.inhibit_start(mem.span(id orelse return error.InvalidArgs), mem.span(sender), mem.span(window orelse return error.InvalidArgs));
        _ = try sd.check(sd.sd_bus_reply_method_return(m, ""), "reply");
        return 1;
    }
    if (sd.sd_bus_message_is_method_call(m, interface, "InhibitEnd") > 0) {
        var id: ?[*:0]const u8 = null;
        _ = try sd.check(sd.sd_bus_message_read_basic(m, 's', @ptrCast(&id)), "read");
        const sender = sd.sd_bus_message_get_sender(m) orelse return error.InvalidArgs;
        activity_wm.inhibit_end(mem.span(id orelse return error.InvalidArgs), mem.span(sender));
        _ = try sd.check(sd.sd_bus_reply_method_return(m, ""), "reply");
        return 1;
    }
    if (sd.sd_bus_message_is_method_call(m, "org.freedesktop.DBus.Introspectable", "Introspect") > 0) {
        _ = try sd.check(sd.sd_bus_reply_method_return(m, "s", introspection.ptr), "reply");
        return 1;
    }
    return 0;
}


const introspection =
    \\<!DOCTYPE node PUBLIC "-//freedesktop//DTD D-BUS Object Introspection 1.0//EN"
    \\ "http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd">
    \\<node>
    \\ <interface name="io.github.menduz.kwm.Windows">
    \\  <method name="PresentAppId"><arg name="app_id" type="s" direction="in"/><arg name="found" type="b" direction="out"/></method>
    \\  <method name="InhibitStart"><arg name="id" type="s" direction="in"/><arg name="window" type="s" direction="in"/></method>
    \\  <method name="InhibitEnd"><arg name="id" type="s" direction="in"/></method>
    \\ </interface>
    \\ <interface name="org.freedesktop.DBus.Introspectable">
    \\  <method name="Introspect"><arg type="s" direction="out"/></method>
    \\ </interface>
    \\</node>
    \\
;
