//! The text of a notification, without Wayland objects: the markup of the
//! body, the URLs, the indicators, the age, the lines and the colors. Refer
//! to doc/dunst.md, section 6, and to notify_view.zig, which draws it.
//!
//! - The body has the markup of dunst (markup = full): <b>, <i>, <u>, <s>,
//!   <br>, <a href="URL">text</a> (the text stays, the URL goes to the
//!   list of URLs), <img src="URL" alt="text"/> (the alt text, or "[image]";
//!   the src goes to the list), the entities &amp; &lt; &gt; &quot; &apos;
//!   and &#N; &#xN;. kwm draws with fcft, not Pango: other tags go away,
//!   and a "&" that starts no entity stays.
//! - The summary is plain text, in bold.
//! - Before the text: "(A)" with actions, "(U)" with URLs, the count of
//!   duplicates; after it, the age (notification.c of dunst).
//! - `wrap` breaks the text into lines at words, then at characters, and
//!   puts "…" in the place of the middle lines when the text is too high.
//!
//! `zig build test` runs the tests below.

const std = @import("std");
const mem = std.mem;
const testing = std.testing;
const Allocator = mem.Allocator;

pub const Style = packed struct {
    bold: bool = false,
    italic: bool = false,
    underline: bool = false,
    strike: bool = false,
};

/// A part of the text with one style. The text can hold "\n".
pub const Span = struct {
    text: []const u8,
    style: Style = .{},
};

/// A URL of the text: `label` is the text of the link or the alt text of an
/// image, or "" for a URL in the text.
pub const Url = struct {
    label: []const u8,
    url: []const u8,
};


/// The spans of the body `markup`, in memory of `a`. The URLs of the links
/// and images go to `urls`.
pub fn parse_markup(a: Allocator, markup: []const u8, spans: *std.ArrayList(Span), urls: *std.ArrayList(Url)) !void {
    var bold: u32 = 0;
    var italic: u32 = 0;
    var underline: u32 = 0;
    var strike: u32 = 0;
    var text: std.ArrayList(u8) = .empty;
    // The text of the open <a>, and its URL.
    var link: ?struct { start: usize, url: ?[]const u8 } = null;

    const Flush = struct {
        fn run(alloc: Allocator, out: *std.ArrayList(Span), buffer: *std.ArrayList(u8), style: Style) !void {
            if (buffer.items.len == 0) return;
            try out.append(alloc, .{ .text = try buffer.toOwnedSlice(alloc), .style = style });
        }
    };

    var i: usize = 0;
    while (i < markup.len) {
        const style: Style = .{ .bold = bold > 0, .italic = italic > 0, .underline = underline > 0, .strike = strike > 0 };
        const c = markup[i];
        if (c == '&') {
            if (entity(markup[i..])) |e| {
                var buf: [4]u8 = undefined;
                const n = std.unicode.utf8Encode(e.codepoint, &buf) catch 0;
                try text.appendSlice(a, buf[0..n]);
                i += e.len;
            } else {
                try text.append(a, '&');
                i += 1;
            }
            continue;
        }
        if (c != '<') {
            try text.append(a, c);
            i += 1;
            continue;
        }
        const end = mem.indexOfScalarPos(u8, markup, i, '>') orelse {
            // A broken tag: the rest is text.
            try text.appendSlice(a, markup[i..]);
            break;
        };
        const tag = markup[i + 1 .. end];
        i = end + 1;
        const closing = tag.len > 0 and tag[0] == '/';
        const name_part = if (closing) tag[1..] else tag;
        const name_end = mem.indexOfAny(u8, name_part, " \t\r\n/") orelse name_part.len;
        const name = name_part[0..name_end];

        if (eql_lower(name, "br")) {
            try text.append(a, '\n');
            continue;
        }
        if (eql_lower(name, "img") and !closing) {
            const alt = attribute(tag, "alt");
            if (attribute(tag, "src")) |src| try urls.append(a, .{ .label = try a.dupe(u8, alt orelse "image"), .url = try a.dupe(u8, src) });
            try text.appendSlice(a, alt orelse "[image]");
            continue;
        }
        if (eql_lower(name, "a")) {
            if (!closing) {
                link = .{ .start = text.items.len, .url = attribute(tag, "href") };
            } else if (link) |l| {
                if (l.url) |url| {
                    const label = if (l.start <= text.items.len) text.items[l.start..] else "";
                    try urls.append(a, .{ .label = try a.dupe(u8, label), .url = try a.dupe(u8, url) });
                }
                link = null;
            }
            continue;
        }
        const counter: ?*u32 =
            if (eql_lower(name, "b")) &bold
            else if (eql_lower(name, "i")) &italic
            else if (eql_lower(name, "u")) &underline
            else if (eql_lower(name, "s")) &strike
            else null;
        if (counter) |count| {
            try Flush.run(a, spans, &text, style);
            if (closing) {
                if (count.* > 0) count.* -= 1;
            } else count.* += 1;
        }
        // Other tags go away.
    }
    const style: Style = .{ .bold = bold > 0, .italic = italic > 0, .underline = underline > 0, .strike = strike > 0 };
    try Flush.run(a, spans, &text, style);
}


fn eql_lower(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}


/// The value of `name="…"` in the tag `tag`, as the notification
/// specification gives it (double quotes).
fn attribute(tag: []const u8, comptime name: []const u8) ?[]const u8 {
    const key = name ++ "=\"";
    var from: usize = 0;
    while (mem.indexOfPos(u8, tag, from, key)) |at| {
        // The name starts after a space, so "data-src" is not "src".
        if (at > 0 and !std.ascii.isWhitespace(tag[at - 1])) {
            from = at + 1;
            continue;
        }
        const start = at + key.len;
        const stop = mem.indexOfScalarPos(u8, tag, start, '"') orelse return null;
        return tag[start..stop];
    }
    return null;
}


const Entity = struct { codepoint: u21, len: usize };

/// The entity at the start of `s` ("&amp;" …), or null.
fn entity(s: []const u8) ?Entity {
    const named = [_]struct { []const u8, u21 }{
        .{ "&amp;", '&' }, .{ "&lt;", '<' }, .{ "&gt;", '>' }, .{ "&quot;", '"' }, .{ "&apos;", '\'' },
    };
    for (named) |n| if (mem.startsWith(u8, s, n[0])) return .{ .codepoint = n[1], .len = n[0].len };
    if (!mem.startsWith(u8, s, "&#")) return null;
    const semi = mem.indexOfScalar(u8, s, ';') orelse return null;
    if (semi > 12) return null;
    const digits = s[2..semi];
    const value = if (digits.len > 1 and (digits[0] == 'x' or digits[0] == 'X'))
        std.fmt.parseInt(u21, digits[1..], 16) catch return null
    else
        std.fmt.parseInt(u21, digits, 10) catch return null;
    if (value == 0 or !std.unicode.utf8ValidCodepoint(value)) return null;
    return .{ .codepoint = value, .len = semi + 1 };
}


/// The plain URLs of `text` (menu.c of dunst): a word that starts with
/// "http://", "https://", "ftp://", "ftps://", "news://", "mailto:",
/// "file://" or "www.". A "." "," "!" "?" "'" ":" ")" at the end is not a
/// part of the URL, unless the URL has the "(" of that ")".
pub fn extract_urls(a: Allocator, text: []const u8, urls: *std.ArrayList(Url)) !void {
    const prefixes = [_][]const u8{ "http://", "https://", "ftp://", "ftps://", "news://", "mailto:", "file://", "www." };
    var i: usize = 0;
    while (i < text.len) {
        // A URL starts at the start of a word.
        if (i > 0 and is_url_char(text[i - 1])) {
            i += 1;
            continue;
        }
        var matched = false;
        for (prefixes) |prefix| {
            if (i + prefix.len <= text.len and std.ascii.eqlIgnoreCase(text[i .. i + prefix.len], prefix)) {
                matched = true;
                break;
            }
        }
        if (!matched) {
            i += 1;
            continue;
        }
        var end = i;
        var parens: i32 = 0;
        while (end < text.len and (is_url_char(text[end]) or text[end] == '(' or text[end] == ')')) : (end += 1) {
            if (text[end] == '(') parens += 1;
            if (text[end] == ')') {
                if (parens == 0) break;
                parens -= 1;
            }
        }
        while (end > i and mem.indexOfScalar(u8, ".,!?':", text[end - 1]) != null) end -= 1;
        if (end > i) try urls.append(a, .{ .label = "", .url = try a.dupe(u8, text[i..end]) });
        i = @max(end, i + 1);
    }
}


fn is_url_char(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or mem.indexOfScalar(u8, "-_@;/?:&=%$.+!*',~#", c) != null;
}


/// The indicators before the text (dunst notification_update_text_to_render):
/// "(A) " with actions, "(U) " with URLs, "(AU) ", and with duplicates
/// "(3AU) " or "(3) ". "" without them.
pub fn indicators(buffer: []u8, actions: bool, urls: bool, duplicates: u32) []const u8 {
    if (!actions and !urls and duplicates == 0) return "";
    var w: std.Io.Writer = .fixed(buffer);
    w.writeByte('(') catch return "";
    if (duplicates > 0) w.print("{}", .{ duplicates }) catch return "";
    if (actions) w.writeByte('A') catch return "";
    if (urls) w.writeByte('U') catch return "";
    w.writeAll(") ") catch return "";
    return w.buffered();
}


/// The age after the text, for a notification that arrived `age_ms`
/// milliseconds ago: " (1h 2m 3s old)", " (2m 3s old)", " (45s old)". ""
/// below `threshold_ms`.
pub fn age(buffer: []u8, age_ms: i64, threshold_ms: i64) []const u8 {
    if (age_ms < threshold_ms or age_ms < 0) return "";
    const seconds = @divFloor(age_ms, 1000);
    const h = @divFloor(seconds, 3600);
    const m = @mod(@divFloor(seconds, 60), 60);
    const s = @mod(seconds, 60);
    return if (h > 0)
        std.fmt.bufPrint(buffer, " ({}h {}m {}s old)", .{ h, m, s }) catch ""
    else if (m > 0)
        std.fmt.bufPrint(buffer, " ({}m {}s old)", .{ m, s }) catch ""
    else
        std.fmt.bufPrint(buffer, " ({}s old)", .{ s }) catch "";
}


/// A color of a hint: "#rgb", "#rgba", "#rrggbb" or "#rrggbbaa", as
/// 0xRRGGBBAA. null: not a color.
pub fn parse_color(value: []const u8) ?u32 {
    if (value.len == 0 or value[0] != '#') return null;
    const hex = value[1..];
    const digits = switch (hex.len) {
        3, 4, 6, 8 => hex,
        else => return null,
    };
    for (digits) |c| if (!std.ascii.isHex(c)) return null;
    if (digits.len == 6 or digits.len == 8) {
        const v = std.fmt.parseInt(u32, digits, 16) catch return null;
        return if (digits.len == 6) (v << 8) | 0xff else v;
    }
    var result: u32 = 0;
    for (0..4) |k| {
        const nibble: u32 = if (k < digits.len) std.fmt.charToDigit(digits[k], 16) catch return null else 0xf;
        result = (result << 8) | (nibble * 17);
    }
    return result;
}


/// `color` (0xRRGGBBAA) this percent nearer to white, as dunst-theme made the
/// border of a notification.
pub fn lighten(color: u32, percent: u32) u32 {
    var result: u32 = color & 0xff;
    var shift: u5 = 24;
    while (true) : (shift -= 8) {
        const c = (color >> shift) & 0xff;
        result |= (c + (255 - c) * percent / 100) << shift;
        if (shift == 8) break;
    }
    return result;
}


// The lines.

/// A part of a line, with one style.
pub const Segment = struct {
    text: []const u8,
    style: Style,
};

pub const Line = struct {
    segments: []const Segment,
};

/// The width of `text` in the style `style`, in pixels.
pub const Measure = struct {
    context: *const anyopaque,
    width: *const fn (context: *const anyopaque, style: Style, text: []const u8) u32,

    fn of(self: Measure, style: Style, text: []const u8) u32 {
        return self.width(self.context, style, text);
    }
};

pub const ellipsis = "…";

/// Break the spans into lines of at most `max_width` pixels: at the spaces
/// between words, and a word longer than a line at its characters. "\n"
/// starts a line. With more than `max_lines` lines, the middle lines are one
/// line "…" (dunst: ellipsize = middle). The result is in memory of `a`.
pub fn wrap(a: Allocator, spans: []const Span, max_width: u32, max_lines: usize, measure: Measure) ![]Line {
    var lines: std.ArrayList(Line) = .empty;
    var current: std.ArrayList(Segment) = .empty;
    var used: u32 = 0;

    for (spans) |span| {
        var rest = span.text;
        while (rest.len > 0) {
            if (rest[0] == '\n') {
                try lines.append(a, .{ .segments = try current.toOwnedSlice(a) });
                used = 0;
                rest = rest[1..];
                continue;
            }
            // The next word, with the spaces after it.
            var end: usize = 0;
            while (end < rest.len and rest[end] != ' ' and rest[end] != '\n') end += 1;
            while (end < rest.len and rest[end] == ' ') end += 1;
            const word = rest[0..end];
            const trimmed = mem.trimEnd(u8, word, " ");
            const w = measure.of(span.style, word);
            const w_trimmed = measure.of(span.style, trimmed);

            if (used + w_trimmed <= max_width) {
                try current.append(a, .{ .text = word, .style = span.style });
                used += w;
                rest = rest[end..];
                continue;
            }
            if (used > 0) {
                // The word starts the next line.
                try lines.append(a, .{ .segments = try current.toOwnedSlice(a) });
                used = 0;
                if (w_trimmed <= max_width) continue;
            }
            // A word longer than a line: as many characters as fit, at least
            // one.
            var cut: usize = 0;
            var next: usize = 0;
            while (next < trimmed.len) {
                const len = std.unicode.utf8ByteSequenceLength(trimmed[next]) catch 1;
                const candidate = @min(trimmed.len, next + len);
                if (cut > 0 and measure.of(span.style, trimmed[0..candidate]) > max_width) break;
                cut = candidate;
                next = candidate;
            }
            try current.append(a, .{ .text = trimmed[0..cut], .style = span.style });
            try lines.append(a, .{ .segments = try current.toOwnedSlice(a) });
            used = 0;
            rest = rest[cut..];
            // The spaces after a cut word do not start the next line.
            if (cut == trimmed.len) rest = mem.trimStart(u8, rest, " ");
        }
    }
    if (current.items.len > 0 or lines.items.len == 0) {
        try lines.append(a, .{ .segments = try current.toOwnedSlice(a) });
    }

    if (max_lines == 0 or lines.items.len <= max_lines) return lines.toOwnedSlice(a);

    // The middle lines go: the first half, "…", the rest of the last lines.
    const keep = max_lines - 1;
    const head = (keep + 1) / 2;
    const tail = keep - head;
    var result: std.ArrayList(Line) = .empty;
    try result.appendSlice(a, lines.items[0..head]);
    const dots = try a.alloc(Segment, 1);
    dots[0] = .{ .text = ellipsis, .style = .{} };
    try result.append(a, .{ .segments = dots });
    try result.appendSlice(a, lines.items[lines.items.len - tail ..]);
    return result.toOwnedSlice(a);
}


// Tests.

fn test_spans(a: Allocator, markup: []const u8) !struct { spans: []Span, urls: []Url } {
    var spans: std.ArrayList(Span) = .empty;
    var urls: std.ArrayList(Url) = .empty;
    try parse_markup(a, markup, &spans, &urls);
    return .{ .spans = spans.items, .urls = urls.items };
}

test "markup: styles, line breaks and entities" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const r = try test_spans(arena.allocator(), "a <b>bold <i>both</i></b><br/>x &amp; &lt;y&gt; &#65;&#x42; & z<span foo='1'>s</span>");
    try testing.expectEqual(@as(usize, 4), r.spans.len);
    try testing.expectEqualStrings("a ", r.spans[0].text);
    try testing.expectEqualStrings("bold ", r.spans[1].text);
    try testing.expect(r.spans[1].style.bold and !r.spans[1].style.italic);
    try testing.expectEqualStrings("both", r.spans[2].text);
    try testing.expect(r.spans[2].style.bold and r.spans[2].style.italic);
    // An unknown tag goes away; "&" without an entity stays.
    try testing.expectEqualStrings("\nx & <y> AB & zs", r.spans[3].text);
    try testing.expect(!r.spans[3].style.bold);
}

test "markup: links and images give URLs" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const r = try test_spans(arena.allocator(), "see <a href=\"https://a.example/x\">the page</a> and <img src=\"file:///i.png\" alt=\"pic\"/> <img src=\"x\"/>");
    try testing.expectEqual(@as(usize, 1), r.spans.len);
    try testing.expectEqualStrings("see the page and pic [image]", r.spans[0].text);
    try testing.expectEqual(@as(usize, 3), r.urls.len);
    try testing.expectEqualStrings("the page", r.urls[0].label);
    try testing.expectEqualStrings("https://a.example/x", r.urls[0].url);
    try testing.expectEqualStrings("pic", r.urls[1].label);
    try testing.expectEqualStrings("file:///i.png", r.urls[1].url);
}

test "markup: a broken tag is text" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const r = try test_spans(arena.allocator(), "1 < 2 <b");
    try testing.expectEqualStrings("1 < 2 <b", r.spans[0].text);
}

test "plain URLs" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var urls: std.ArrayList(Url) = .empty;
    try extract_urls(arena.allocator(), "Go to https://x.example/a?b=1. Or www.y.org, (see http://z.example/w_(1)) xhttp://no", &urls);
    try testing.expectEqual(@as(usize, 3), urls.items.len);
    try testing.expectEqualStrings("https://x.example/a?b=1", urls.items[0].url);
    try testing.expectEqualStrings("www.y.org", urls.items[1].url);
    try testing.expectEqualStrings("http://z.example/w_(1)", urls.items[2].url);
}

test "indicators and age as in dunst" {
    var buffer: [32]u8 = undefined;
    try testing.expectEqualStrings("", indicators(&buffer, false, false, 0));
    try testing.expectEqualStrings("(A) ", indicators(&buffer, true, false, 0));
    try testing.expectEqualStrings("(AU) ", indicators(&buffer, true, true, 0));
    try testing.expectEqualStrings("(3U) ", indicators(&buffer, false, true, 3));
    try testing.expectEqualStrings("(2) ", indicators(&buffer, false, false, 2));
    try testing.expectEqualStrings("", age(&buffer, 59_999, 60_000));
    try testing.expectEqualStrings(" (1m 0s old)", age(&buffer, 60_000, 60_000));
    try testing.expectEqualStrings(" (45s old)", age(&buffer, 45_500, 0));
    try testing.expectEqualStrings(" (1h 2m 3s old)", age(&buffer, 3_723_000, 60_000));
}

test "colors of the hints" {
    try testing.expectEqual(@as(?u32, 0x123456ff), parse_color("#123456"));
    try testing.expectEqual(@as(?u32, 0x12345678), parse_color("#12345678"));
    try testing.expectEqual(@as(?u32, 0xff0000ff), parse_color("#f00"));
    try testing.expectEqual(@as(?u32, 0xff000088), parse_color("#f008"));
    try testing.expectEqual(@as(?u32, null), parse_color("123456"));
    try testing.expectEqual(@as(?u32, null), parse_color("#12345"));
    try testing.expectEqual(@as(?u32, null), parse_color("#12345g"));
    // dunst-theme: the alert #ff3333 30% nearer to white is #ff7070.
    try testing.expectEqual(@as(u32, 0xff7070ff), lighten(0xff3333ff, 30));
}

fn char_width(_: *const anyopaque, style: Style, text: []const u8) u32 {
    const n: u32 = @intCast(std.unicode.utf8CountCodepoints(text) catch text.len);
    return n * @as(u32, if (style.bold) 2 else 1);
}

const by_chars: Measure = .{ .context = &by_chars, .width = char_width };

fn line_text(a: Allocator, line: Line) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (line.segments) |s| try out.appendSlice(a, s.text);
    return out.items;
}

test "wrap at words, then at characters" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const spans = [_]Span{
        .{ .text = "Title", .style = .{ .bold = true } },
        .{ .text = "\nthe quick brown fox abcdefghijklmn end" },
    };
    const lines = try wrap(a, &spans, 10, 0, by_chars);
    const expected = [_][]const u8{ "Title", "the quick ", "brown fox ", "abcdefghij", "klmn end" };
    try testing.expectEqual(expected.len, lines.len);
    for (expected, lines) |e, l| try testing.expectEqualStrings(e, try line_text(a, l));
    // The bold title is twice as wide: it fills its line.
    try testing.expect(lines[0].segments[0].style.bold);
}

test "wrap: the middle lines become an ellipsis" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const spans = [_]Span{.{ .text = "1\n2\n3\n4\n5\n6" }};
    const lines = try wrap(a, &spans, 10, 4, by_chars);
    const expected = [_][]const u8{ "1", "2", ellipsis, "6" };
    try testing.expectEqual(expected.len, lines.len);
    for (expected, lines) |e, l| try testing.expectEqualStrings(e, try line_text(a, l));
}

test "wrap: an empty text is one empty line" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const lines = try wrap(arena.allocator(), &.{}, 10, 3, by_chars);
    try testing.expectEqual(@as(usize, 1), lines.len);
    try testing.expectEqual(@as(usize, 0), lines[0].segments.len);
}
