//! The WebAssembly of the playground (src/playground/, with src/lib/): the
//! functions that the page (playground/playground.js) calls, and the
//! functions of the page that the Zig calls: the glyphs of the fonts, and
//! the log. `zig build playground` compiles it and writes
//! playground/kwm-wasm.js; embed.zig makes that file from the wasm.
//!
//! The page passes a text as a pointer and a length in the memory of the
//! module (`alloc`, `free`); the module gives a text back in its result
//! buffer (`result_ptr` and the length that the function returns).

const std = @import("std");
const Allocator = std.mem.Allocator;

const playground_mod = @import("playground");
const Playground = playground_mod.Playground;
const font_zig = playground_mod.font;


// The functions of the page.

extern "env" fn js_log(ptr: [*]const u8, len: usize) void;
/// A font of `px` pixels: the id of the font, or -1.
extern "env" fn js_font_open(px: i32, bold: u32, family_ptr: [*]const u8, family_len: usize) i32;
/// The ascent in the high 16 bits, the descent in the low 16 bits.
extern "env" fn js_font_metrics(id: u32) u32;
/// The glyph `cp` of the font `id` into `out`: five i32 (the advance, the
/// left bearing, the ascent, the width, the height) and the alpha of each
/// pixel. Returns the bytes written; 0: no glyph.
extern "env" fn js_glyph(id: u32, cp: u32, out: [*]u8, cap: usize) usize;


pub const std_options: std.Options = .{
    .logFn = log_fn,
    .log_level = .info,
};

fn log_fn(comptime level: std.log.Level, comptime scope: @EnumLiteral(), comptime format: []const u8, args: anytype) void {
    var buf: [1024]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, "[{s}] ({s}) " ++ format, .{ @tagName(level), @tagName(scope) } ++ args) catch return;
    js_log(s.ptr, s.len);
}

pub const panic = std.debug.FullPanic(panic_fn);

fn panic_fn(msg: []const u8, _: ?usize) noreturn {
    js_log(msg.ptr, msg.len);
    @trap();
}


const gpa = std.heap.wasm_allocator;

var playground: Playground = undefined;
/// The last text that a function gave the page.
var result: []u8 = &.{};
/// A glyph from the page: the header of five i32 and up to 256 x 256
/// pixels.
var glyph_buffer: [20 + 256 * 256]u8 = undefined;
var source_context: u8 = 0;


/// The glyphs come from the page.
const PageSource = struct {
    fn source() font_zig.Source {
        return .{ .context = @ptrCast(&source_context), .open = open, .glyph = glyph };
    }

    fn open(_: *anyopaque, px: i32, bold: bool, family: []const u8) ?font_zig.Metrics {
        const id = js_font_open(px, @intFromBool(bold), family.ptr, family.len);
        if (id < 0) return null;
        const m = js_font_metrics(@intCast(id));
        return .{ .id = @intCast(id), .ascent = @intCast(m >> 16), .descent = @intCast(m & 0xffff) };
    }

    fn glyph(_: *anyopaque, id: u32, cp: u21, a: Allocator) ?font_zig.Glyph {
        const n = js_glyph(id, cp, &glyph_buffer, glyph_buffer.len);
        if (n < 20) return null;
        const header = std.mem.bytesAsSlice(i32, glyph_buffer[0..20]);
        const w = header[3];
        const h = header[4];
        if (w < 0 or h < 0) return null;
        const size: usize = @intCast(w * h);
        if (20 + size > n) return null;
        const alpha = a.dupe(u8, glyph_buffer[20 .. 20 + size]) catch return null;
        return .{ .adv = header[0], .lb = header[1], .asc = header[2], .w = w, .h = h, .alpha = alpha };
    }
};


fn set_result(r: anyerror![]u8) usize {
    gpa.free(result);
    result = r catch {
        result = &.{};
        return 0;
    };
    return result.len;
}

fn set_result_text(text: []const u8) usize {
    return set_result(gpa.dupe(u8, text));
}


// The memory.

export fn alloc(len: usize) ?[*]u8 {
    const s = gpa.alloc(u8, len) catch return null;
    return s.ptr;
}

export fn free(ptr: [*]u8, len: usize) void {
    gpa.free(ptr[0..len]);
}

export fn result_ptr() [*]const u8 {
    return result.ptr;
}

export fn result_len() usize {
    return result.len;
}


// The start.

export fn init() void {
    playground = Playground.init(gpa, PageSource.source());
}

/// A theme of the page: the text of its xfwm4/themerc. 0: good.
export fn theme_set(name_ptr: [*]const u8, name_len: usize, text_ptr: [*]const u8, text_len: usize) i32 {
    playground.set_theme(name_ptr[0..name_len], text_ptr[0..text_len]) catch return -1;
    return 0;
}

export fn start() i32 {
    playground.start() catch return -1;
    return 0;
}

/// The description of the controls, as JSON.
export fn controls_json() usize {
    return set_result(playground.controls_json(gpa));
}

/// The colors of a theme, as JSON, for the theme editor.
export fn theme_entries(name_ptr: [*]const u8, name_len: usize) usize {
    return set_result(playground.themes.entries_json(gpa, name_ptr[0..name_len]));
}


// The state and the scene.

/// The values of the controls, as JSON. 0: good.
export fn state_set(ptr: [*]const u8, len: usize) i32 {
    playground.set_state(ptr[0..len]) catch return -1;
    return 0;
}

/// The scene, as JSON. 0: good; 1: a bad scene (the text of the error is
/// the result); -1: out of memory.
export fn scene_set(ptr: [*]const u8, len: usize) i32 {
    playground.set_scene(ptr[0..len]) catch return -1;
    if (playground.scene_error) |e| {
        _ = set_result_text(e);
        return 1;
    }
    return 0;
}

export fn scene_json() usize {
    return set_result(playground.scene_json(gpa));
}

/// The scene of a preset. 0: no such preset.
export fn preset(ptr: [*]const u8, len: usize) usize {
    return set_result_text(Playground.preset(ptr[0..len]) orelse return 0);
}


// The screen.

/// Draw the screen at the time `clock` (milliseconds): the pixels (R G B A)
/// of `screen_width` x `screen_height`, or null.
export fn render(clock: f64) ?[*]const u32 {
    const c = playground.render(@intFromFloat(clock)) catch |err| {
        std.log.err("render failed: {s}", .{@errorName(err)});
        return null;
    };
    return c.pixels.ptr;
}

export fn screen_width() i32 {
    const ctx = playground.last orelse return 0;
    return ctx.c.width;
}

export fn screen_height() i32 {
    const ctx = playground.last orelse return 0;
    return ctx.c.height;
}


// The pointer (physical pixels of the screen). The flags: 1 draw again, 2
// the scene changed.

export fn pointer_down(x: i32, y: i32, button: u32) u32 {
    return playground.pointer_down(x, y, button);
}

export fn pointer_move(x: i32, y: i32) u32 {
    return playground.pointer_move(x, y);
}

export fn pointer_up() u32 {
    return playground.pointer_up();
}

export fn pointer_leave() u32 {
    return playground.pointer_leave();
}

export fn pointer_dblclick(x: i32, y: i32) u32 {
    return playground.pointer_dblclick(x, y);
}

/// The pointer of the page: 0 default, 1 col-resize, 2 row-resize.
export fn cursor() u32 {
    return @intFromEnum(playground.cursor());
}

// The keyboard hints (KH). The flags of the pointer.

/// The tap of Ctrl and Super: the hints show, or go.
export fn hints_toggle() u32 {
    return playground.hints_toggle();
}

/// A key while the hints show: a character, 8 (BackSpace) or 27 (Escape).
export fn hints_key(key: u32) u32 {
    return playground.hints_key(key);
}

/// 1: the hints show.
export fn hints_shown() u32 {
    return @intFromBool(playground.hints != null);
}

/// A state of the pointer from the URL: `demo("hover", "tag:0")`. 1: the
/// part exists.
export fn demo(key_ptr: [*]const u8, key_len: usize, spec_ptr: [*]const u8, spec_len: usize) u32 {
    return @intFromBool(playground.demo(key_ptr[0..key_len], spec_ptr[0..spec_len]));
}

/// The inspector: the pixel at (`x`, `y`), as JSON.
export fn inspect(x: i32, y: i32) usize {
    return set_result(playground.inspect(gpa, x, y));
}
