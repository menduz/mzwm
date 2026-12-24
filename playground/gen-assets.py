#!/usr/bin/env python3
"""Write assets.js for the playground: the glyphs of the Terminus PCF fonts
and the text of the xfwm4/themerc files of the GTK themes.

The browser cannot show a bitmap font. kwm shows Terminus with fcft, without
antialiasing, thus the playground draws each glyph pixel by pixel, from the
bitmaps that this script writes.

Usage: gen-assets.py --fonts DIR [--themes DIR ...] [--out FILE]

DIR of --fonts has the files ter-x<size><n|b>.pcf.gz of terminus_font
(share/fonts/terminus). Each DIR of --themes has GTK themes: kwm reads
<DIR>/<theme>/xfwm4/themerc. Only the standard library: run it with
python3 -I.
"""

import argparse
import base64
import gzip
import json
import os
import struct
import sys

PCF_PROPERTIES = 1 << 0
PCF_ACCELERATORS = 1 << 1
PCF_METRICS = 1 << 2
PCF_BITMAPS = 1 << 3
PCF_BDF_ENCODINGS = 1 << 5
PCF_BDF_ACCELERATORS = 1 << 8

PCF_BYTE_MASK = 1 << 2
PCF_BIT_MASK = 1 << 3
PCF_COMPRESSED_METRICS = 0x100

SIZES = [12, 14, 16, 18, 20, 22, 24, 28, 32]


class Reader:
    def __init__(self, data, offset):
        self.data = data
        self.pos = offset
        # The format is always little endian.
        self.fmt = self.u32le()
        self.big = bool(self.fmt & PCF_BYTE_MASK)

    def u32le(self):
        v = struct.unpack_from("<I", self.data, self.pos)[0]
        self.pos += 4
        return v

    def i32(self):
        v = struct.unpack_from(">i" if self.big else "<i", self.data, self.pos)[0]
        self.pos += 4
        return v

    def i16(self):
        v = struct.unpack_from(">h" if self.big else "<h", self.data, self.pos)[0]
        self.pos += 2
        return v

    def u16(self):
        v = struct.unpack_from(">H" if self.big else "<H", self.data, self.pos)[0]
        self.pos += 2
        return v

    def u8(self):
        v = self.data[self.pos]
        self.pos += 1
        return v


def read_pcf(path):
    data = gzip.open(path).read() if path.endswith(".gz") else open(path, "rb").read()
    if data[:4] != b"\x01fcp":
        raise ValueError(f"{path}: not a PCF file")
    count = struct.unpack_from("<I", data, 4)[0]
    tables = {}
    for i in range(count):
        kind, _fmt, _size, offset = struct.unpack_from("<4I", data, 8 + 16 * i)
        tables[kind] = offset

    # The ascent and the descent of the font.
    r = Reader(data, tables.get(PCF_BDF_ACCELERATORS, tables[PCF_ACCELERATORS]))
    r.pos += 8
    ascent = r.i32()
    descent = r.i32()

    # The metrics of each glyph.
    r = Reader(data, tables[PCF_METRICS])
    metrics = []
    if r.fmt & PCF_COMPRESSED_METRICS:
        n = r.i16()
        for _ in range(n):
            lb, rb, adv, asc, desc = (r.u8() - 0x80 for _ in range(5))
            metrics.append((lb, rb, adv, asc, desc))
    else:
        n = r.i32()
        for _ in range(n):
            lb, rb, adv, asc, desc = (r.i16() for _ in range(5))
            r.u16()
            metrics.append((lb, rb, adv, asc, desc))

    # The bitmaps.
    r = Reader(data, tables[PCF_BITMAPS])
    n = r.i32()
    offsets = [r.i32() for _ in range(n)]
    sizes = [r.i32() for _ in range(4)]
    pad_index = r.fmt & 3
    unit_index = (r.fmt >> 4) & 3
    msb_bit = bool(r.fmt & PCF_BIT_MASK)
    big = r.big
    bitmap_data = data[r.pos : r.pos + sizes[pad_index]]
    pad = 1 << pad_index
    unit = 1 << unit_index

    # The encodings: code point to glyph index.
    r = Reader(data, tables[PCF_BDF_ENCODINGS])
    min2, max2, min1, max1, _default = (r.i16() for _ in range(5))
    encoding = {}
    for b1 in range(min1, max1 + 1):
        for b2 in range(min2, max2 + 1):
            index = r.u16()
            if index != 0xFFFF:
                encoding[(b1 << 8) | b2] = index

    glyphs = {}
    for cp, index in encoding.items():
        lb, rb, adv, asc, desc = metrics[index]
        w = rb - lb
        h = asc + desc
        stride = ((w + 7) // 8 + pad - 1) // pad * pad
        raw = bytearray(bitmap_data[offsets[index] : offsets[index] + stride * h])
        # Bytes in the order of the bits.
        if unit > 1 and big != msb_bit:
            for i in range(0, len(raw), unit):
                raw[i : i + unit] = raw[i : i + unit][::-1]
        bits = []
        for row in range(h):
            for col in range(w):
                byte = raw[row * stride + col // 8]
                bit = (byte >> (7 - col % 8)) & 1 if msb_bit else (byte >> (col % 8)) & 1
                bits.append(bit)
        packed = bytearray((len(bits) + 7) // 8)
        for i, bit in enumerate(bits):
            if bit:
                packed[i // 8] |= 0x80 >> (i % 8)
        glyphs[cp] = [adv, lb, asc, w, h, base64.b64encode(bytes(packed)).decode()]
    return {"ascent": ascent, "descent": descent, "glyphs": glyphs}


def read_themerc(path):
    """The text of a themerc: themerc.zig reads it in the wasm, as theme.zig
    reads it in kwm."""
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--fonts", required=True)
    parser.add_argument("--themes", action="append", default=[])
    parser.add_argument("--out", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "assets.js"))
    args = parser.parse_args()

    fonts = {}
    for size in SIZES:
        for weight in "nb":
            path = os.path.join(args.fonts, f"ter-x{size}{weight}.pcf.gz")
            if not os.path.isfile(path):
                print(f"skip {path}: no such file", file=sys.stderr)
                continue
            fonts[f"{size}{weight}"] = read_pcf(path)
            print(f"font {size}{weight}: {len(fonts[f'{size}{weight}']['glyphs'])} glyphs", file=sys.stderr)
    if not fonts:
        sys.exit(f"no Terminus PCF files in {args.fonts}")

    # The first directory with a theme wins, as in theme.zig.
    themes = {}
    for directory in args.themes:
        if not os.path.isdir(directory):
            continue
        for name in sorted(os.listdir(directory)):
            path = os.path.join(directory, name, "xfwm4", "themerc")
            if name not in themes and os.path.isfile(path):
                themes[name] = read_themerc(path)
    print(f"themes: {', '.join(themes) or 'none'}", file=sys.stderr)

    with open(args.out, "w") as out:
        out.write("// Made by gen-assets.py. Do not edit.\n")
        out.write("window.KWM_ASSETS = ")
        json.dump({"fonts": fonts, "themes": themes}, out, separators=(",", ":"))
        out.write(";\n")
    print(f"wrote {args.out}", file=sys.stderr)


if __name__ == "__main__":
    main()
