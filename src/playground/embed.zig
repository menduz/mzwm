//! Write playground/kwm-wasm.js: the WebAssembly of the playground as
//! base64 in a script. A page from file:// cannot fetch a file next to it
//! (each file is its own origin), but it can load a script, as it loads
//! assets.js. `zig build playground` runs it:
//!
//!     embed-wasm <kwm-playground.wasm> <kwm-wasm.js>

const std = @import("std");
const Io = std.Io;


pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    var args = init.minimal.args.iterate();
    _ = args.next();
    const input = args.next() orelse return error.MissingInput;
    const output = args.next() orelse return error.MissingOutput;

    const wasm = try Io.Dir.cwd().readFileAlloc(io, input, gpa, .unlimited);
    defer gpa.free(wasm);

    const encoder = std.base64.standard.Encoder;
    const prefix = "// Made by zig build playground (src/playground/embed.zig). Do not edit.\nwindow.KWM_WASM = \"";
    const suffix = "\";\n";
    const encoded_len = encoder.calcSize(wasm.len);
    const js = try gpa.alloc(u8, prefix.len + encoded_len + suffix.len);
    defer gpa.free(js);
    @memcpy(js[0..prefix.len], prefix);
    _ = encoder.encode(js[prefix.len .. prefix.len + encoded_len], wasm);
    @memcpy(js[prefix.len + encoded_len ..], suffix);

    try Io.Dir.cwd().writeFile(io, .{ .sub_path = output, .data = js });
}
