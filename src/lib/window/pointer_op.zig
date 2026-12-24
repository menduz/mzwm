//! The interactive pointer operation of a seat, without Wayland objects:
//! the window that owns it, and its end. seat.zig gives the events of river
//! to this state; proofs/pointer-op/ is a model of it. `zig build test`
//! runs the tests below.
//!
//! River runs an operation from op_start_pointer until op_end in a manage
//! sequence: it sends op_delta for each motion of the pointer and
//! op_release when the buttons go up, and it does not end the operation
//! when a window closes. Thus the seat keeps the window of the operation
//! here, and the events of the operation go to that window, never to the
//! focused window: the focus can change during the operation (sloppy
//! focus, a key binding, the close of the window). The seat operation of
//! sway, the grabbed view of labwc and the cursor mode of river hold their
//! target the same way, and the end of the target cancels the grab. Refer
//! to FEATURES.md DR7.
const std = @import("std");
const testing = std.testing;

pub fn State(comptime T: type) type {
    return struct {
        const Self = @This();

        /// The window of the operation. null: no operation.
        window: ?T = null,
        /// The window closed: op_end goes to river in the next manage
        /// sequence (`take_ending`). Until then river runs the operation
        /// and ignores a new one.
        ending: bool = false,

        /// The operation starts on `window`. false: an operation runs, or
        /// ends in the next manage sequence; river ignores a second
        /// op_start_pointer, and the seat does the same.
        pub fn start(self: *Self, window: T) bool {
            if (self.window != null or self.ending) return false;
            self.window = window;
            return true;
        }

        /// The operation ends: op_end in a manage sequence.
        pub fn end(self: *Self) void {
            self.window = null;
            self.ending = false;
        }

        /// `window` closes. true: it owned the operation, which ends in the
        /// next manage sequence.
        pub fn cancel(self: *Self, window: T) bool {
            const owner = self.window orelse return false;
            if (owner != window) return false;
            self.window = null;
            self.ending = true;
            return true;
        }

        /// true one time after a cancel: the manage sequence sends op_end.
        pub fn take_ending(self: *Self) bool {
            defer self.ending = false;
            return self.ending;
        }
    };
}

test "one operation at a time, on its window" {
    var op: State(u32) = .{};
    try testing.expect(op.window == null);
    try testing.expect(op.start(1));
    try testing.expectEqual(@as(?u32, 1), op.window);
    // river ignores a second op_start_pointer: the seat refuses it, and the
    // first window keeps the operation.
    try testing.expect(!op.start(2));
    try testing.expectEqual(@as(?u32, 1), op.window);
    op.end();
    try testing.expect(op.window == null);
    try testing.expect(op.start(2));
    try testing.expectEqual(@as(?u32, 2), op.window);
}

test "the close of the window cancels the operation until the manage sequence" {
    var op: State(u32) = .{};
    try testing.expect(op.start(1));
    try testing.expect(op.cancel(1));
    // No window has the operation: op_delta changes nothing. River runs the
    // operation until the manage sequence: no new one starts.
    try testing.expect(op.window == null);
    try testing.expect(!op.start(2));
    // The manage sequence sends op_end one time.
    try testing.expect(op.take_ending());
    try testing.expect(!op.take_ending());
    try testing.expect(op.start(2));
}

test "the close of another window changes nothing" {
    var op: State(u32) = .{};
    try testing.expect(!op.cancel(1));
    try testing.expect(!op.take_ending());
    try testing.expect(op.start(1));
    try testing.expect(!op.cancel(2));
    try testing.expectEqual(@as(?u32, 1), op.window);
    try testing.expect(!op.take_ending());
}
