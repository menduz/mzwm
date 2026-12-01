//! Present a window at the request of an other program, without Wayland
//! objects. present_bus.zig gets the request on the session bus
//! (PresentAppId), and context.zig applies it in the next manage sequence:
//! the output of the window shows a tag of the window, and the window gets
//! the focus. `zig build test` runs the tests below.
//!
//! river 0.5 ignores xdg-activation, thus a program cannot ask for the focus
//! of its window through Wayland.

const std = @import("std");
const mem = std.mem;
const testing = std.testing;


/// The longest app ID of a request.
pub const max_app_id = 255;


/// The app ID of the request for the next manage sequence. A new request
/// replaces the last one.
pub const Request = struct {
    buffer: [max_app_id]u8 = undefined,
    len: ?usize = null,

    pub fn set(self: *Request, app_id: []const u8) error{TooLong}!void {
        if (app_id.len > max_app_id) return error.TooLong;
        @memcpy(self.buffer[0..app_id.len], app_id);
        self.len = app_id.len;
    }

    /// The app ID of the request, and no request after it. The slice is
    /// valid until the next `set`.
    pub fn take(self: *Request) ?[]const u8 {
        const len = self.len orelse return null;
        self.len = null;
        return self.buffer[0..len];
    }
};

pub var request: Request = .{};


pub const Window = struct {
    app_id: ?[]const u8,
    /// The window is on an output.
    has_output: bool,
    /// An other window swallowed the window: it does not show.
    swallowed: bool,
};


/// True when a request for `app_id` presents `window`.
pub fn matches(window: Window, app_id: []const u8) bool {
    if (!window.has_output or window.swallowed) return false;
    const id = window.app_id orelse return false;
    return mem.eql(u8, id, app_id);
}


/// The tags of the output after it presents a window with the tags
/// `window_tag`. When the output shows the window, its tags stay. Else the
/// output shows the first tag of the window.
pub fn output_tag(current: u32, window_tag: u32, sticky: bool) u32 {
    if (sticky or current & window_tag != 0) return current;
    return window_tag & (~window_tag +% 1);
}


test "Request: take gives the last app ID one time" {
    var r: Request = .{};
    try testing.expectEqual(null, r.take());
    try r.set("com.mitchellh.ghostty.a");
    try r.set("com.mitchellh.ghostty.b");
    try testing.expectEqualStrings("com.mitchellh.ghostty.b", r.take().?);
    try testing.expectEqual(null, r.take());
}

test "Request: an app ID that is too long is an error, and the last request stays" {
    var r: Request = .{};
    try r.set("a");
    const long: [max_app_id + 1]u8 = @splat('x');
    try testing.expectError(error.TooLong, r.set(&long));
    try testing.expectEqualStrings("a", r.take().?);
    try r.set(long[0..max_app_id]);
    try testing.expectEqual(max_app_id, r.take().?.len);
}

test "matches: the same app ID, on an output, not swallowed" {
    const w: Window = .{ .app_id = "foot", .has_output = true, .swallowed = false };
    try testing.expect(matches(w, "foot"));
    try testing.expect(!matches(w, "foo"));
    try testing.expect(!matches(w, "footclient"));
    try testing.expect(!matches(.{ .app_id = "foot", .has_output = false, .swallowed = false }, "foot"));
    try testing.expect(!matches(.{ .app_id = "foot", .has_output = true, .swallowed = true }, "foot"));
    try testing.expect(!matches(.{ .app_id = null, .has_output = true, .swallowed = false }, "foot"));
}

test "output_tag: the tags stay when the output shows the window" {
    try testing.expectEqual(@as(u32, 0b0110), output_tag(0b0110, 0b0100, false));
    try testing.expectEqual(@as(u32, 0b0001), output_tag(0b0001, 0b1000, true));
}

test "output_tag: else the first tag of the window" {
    try testing.expectEqual(@as(u32, 0b1000), output_tag(0b0001, 0b1000, false));
    try testing.expectEqual(@as(u32, 0b0010), output_tag(0b0001, 0b1010, false));
    try testing.expectEqual(@as(u32, 1 << 31), output_tag(0b0001, 1 << 31, false));
}
