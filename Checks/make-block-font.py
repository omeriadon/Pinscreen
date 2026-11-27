#!/usr/bin/env python3
"""Builds Pinscreen's block font: Stipple's 5x7 pixel digits, extended to the rest of ASCII.

Every glyph is a grid of rounded square blocks (gap 0.3 of a cell, corners 0.14 of a cell), exactly
like Stipple's pixel clock face. Plain TrueType, written with the standard library only.

    python3 Checks/make-block-font.py   ->  Pinscreen/App/PinscreenBlocks.ttf
"""
import os
import struct
import time

CELL = 100                     # one block's pitch, in font units
INSET = round(CELL * 0.3 / 2)  # Stipple's 0.3 gap, split between both sides
RADIUS = round(CELL * 0.14)    # Stipple's corner rounding
EM = 1000
FAMILY = "Pinscreen Blocks"
POSTSCRIPT = "PinscreenBlocks-Regular"

# Rows top to bottom. Rows 0-6 sit on the baseline (7 rows = cap height); rows 7-8 are descenders.
# Width comes from the strings; every glyph is followed by one empty column.
G = {}

def g(chars, *rows):
    for c in chars:
        G[c] = list(rows)

# Digits: copied from Stipple (DrawnDigits.bitmaps5x7). All five wide, so numbers don't jiggle.
g("0", "01110", "10001", "10011", "10101", "11001", "10001", "01110")
g("1", "00100", "01100", "00100", "00100", "00100", "00100", "01110")
g("2", "01110", "10001", "00001", "00010", "00100", "01000", "11111")
g("3", "11110", "00001", "00001", "01110", "00001", "00001", "11110")
g("4", "00010", "00110", "01010", "10010", "11111", "00010", "00010")
g("5", "11111", "10000", "11110", "00001", "00001", "10001", "01110")
g("6", "00110", "01000", "10000", "11110", "10001", "10001", "01110")
g("7", "11111", "00001", "00010", "00100", "01000", "01000", "01000")
g("8", "01110", "10001", "10001", "01110", "10001", "10001", "01110")
g("9", "01110", "10001", "10001", "01111", "00001", "00010", "01100")

g("A", "01110", "10001", "10001", "11111", "10001", "10001", "10001")
g("B", "11110", "10001", "10001", "11110", "10001", "10001", "11110")
g("C", "01110", "10001", "10000", "10000", "10000", "10001", "01110")
g("D", "11110", "10001", "10001", "10001", "10001", "10001", "11110")
g("E", "11111", "10000", "10000", "11110", "10000", "10000", "11111")
g("F", "11111", "10000", "10000", "11110", "10000", "10000", "10000")
g("G", "01110", "10001", "10000", "10111", "10001", "10001", "01111")
g("H", "10001", "10001", "10001", "11111", "10001", "10001", "10001")
g("I", "111", "010", "010", "010", "010", "010", "111")
g("J", "00111", "00010", "00010", "00010", "00010", "10010", "01100")
g("K", "10001", "10010", "10100", "11000", "10100", "10010", "10001")
g("L", "10000", "10000", "10000", "10000", "10000", "10000", "11111")
g("M", "10001", "11011", "10101", "10101", "10001", "10001", "10001")
g("N", "10001", "10001", "11001", "10101", "10011", "10001", "10001")
g("O", "01110", "10001", "10001", "10001", "10001", "10001", "01110")
g("P", "11110", "10001", "10001", "11110", "10000", "10000", "10000")
g("Q", "01110", "10001", "10001", "10001", "10101", "10010", "01101")
g("R", "11110", "10001", "10001", "11110", "10100", "10010", "10001")
g("S", "01111", "10000", "10000", "01110", "00001", "00001", "11110")
g("T", "11111", "00100", "00100", "00100", "00100", "00100", "00100")
g("U", "10001", "10001", "10001", "10001", "10001", "10001", "01110")
g("V", "10001", "10001", "10001", "10001", "10001", "01010", "00100")
g("W", "10001", "10001", "10001", "10101", "10101", "10101", "01010")
g("X", "10001", "10001", "01010", "00100", "01010", "10001", "10001")
g("Y", "10001", "10001", "01010", "00100", "00100", "00100", "00100")
g("Z", "11111", "00001", "00010", "00100", "01000", "10000", "11111")

g("a", "00000", "00000", "01110", "00001", "01111", "10001", "01111")
g("b", "10000", "10000", "10110", "11001", "10001", "10001", "11110")
g("c", "00000", "00000", "01110", "10000", "10000", "10001", "01110")
g("d", "00001", "00001", "01101", "10011", "10001", "10001", "01111")
g("e", "00000", "00000", "01110", "10001", "11111", "10000", "01110")
g("f", "0011", "0100", "1110", "0100", "0100", "0100", "0100")
g("g", "00000", "00000", "01111", "10001", "10001", "10001", "01111", "00001", "01110")
g("h", "10000", "10000", "10110", "11001", "10001", "10001", "10001")
g("i", "1", "0", "1", "1", "1", "1", "1")
g("j", "001", "000", "001", "001", "001", "001", "001", "101", "010")
g("k", "1000", "1000", "1001", "1010", "1100", "1010", "1001")
g("l", "10", "10", "10", "10", "10", "10", "01")
g("m", "00000", "00000", "11010", "10101", "10101", "10101", "10101")
g("n", "00000", "00000", "10110", "11001", "10001", "10001", "10001")
g("o", "00000", "00000", "01110", "10001", "10001", "10001", "01110")
g("p", "00000", "00000", "11110", "10001", "10001", "10001", "11110", "10000", "10000")
g("q", "00000", "00000", "01111", "10001", "10001", "10001", "01111", "00001", "00001")
g("r", "00000", "00000", "10110", "11001", "10000", "10000", "10000")
g("s", "00000", "00000", "01111", "10000", "01110", "00001", "11110")
g("t", "0100", "0100", "1110", "0100", "0100", "0100", "0011")
g("u", "00000", "00000", "10001", "10001", "10001", "10011", "01101")
g("v", "00000", "00000", "10001", "10001", "10001", "01010", "00100")
g("w", "00000", "00000", "10001", "10001", "10101", "10101", "01010")
g("x", "00000", "00000", "10001", "01010", "00100", "01010", "10001")
g("y", "00000", "00000", "10001", "10001", "10001", "10001", "01111", "00001", "01110")
g("z", "00000", "00000", "11111", "00010", "00100", "01000", "11111")

g("!", "1", "1", "1", "1", "1", "0", "1")
g('"', "101", "101", "000", "000", "000", "000", "000")
g("#", "01010", "01010", "11111", "01010", "11111", "01010", "01010")
g("$", "00100", "01111", "10100", "01110", "00101", "11110", "00100")
g("%", "11001", "11010", "00010", "00100", "01000", "01011", "10011")
g("&", "01100", "10010", "10100", "01000", "10101", "10010", "01101")
g("'’", "1", "1", "0", "0", "0", "0", "0")
g("‘", "1", "1", "0", "0", "0", "0", "0")
g("(", "01", "10", "10", "10", "10", "10", "01")
g(")", "10", "01", "01", "01", "01", "01", "10")
g("*", "00000", "00100", "10101", "01110", "10101", "00100", "00000")
g("+", "00000", "00100", "00100", "11111", "00100", "00100", "00000")
g(",", "00", "00", "00", "00", "00", "01", "01", "10")
g("-", "0000", "0000", "0000", "1111", "0000", "0000", "0000")
g("–", "00000", "00000", "00000", "11111", "00000", "00000", "00000")
g("—", "0000000", "0000000", "0000000", "1111111", "0000000", "0000000", "0000000")
g("−", "00000", "00000", "00000", "11111", "00000", "00000", "00000")
g(".", "0", "0", "0", "0", "0", "0", "1")
g("…", "00000", "00000", "00000", "00000", "00000", "00000", "10101")
g("·", "0", "0", "0", "1", "0", "0", "0")
g("×", "00000", "00000", "10001", "01010", "00100", "01010", "10001")
g("°", "010", "101", "010", "000", "000", "000", "000")
g("/", "00001", "00010", "00010", "00100", "01000", "01000", "10000")
g(":", "0", "0", "1", "0", "0", "1", "0")  # Stipple's colon
g(";", "00", "00", "01", "00", "00", "01", "01", "10")
g("<", "0001", "0010", "0100", "1000", "0100", "0010", "0001")
g("=", "00000", "00000", "11111", "00000", "11111", "00000", "00000")
g(">", "1000", "0100", "0010", "0001", "0010", "0100", "1000")
g("?", "01110", "10001", "00001", "00010", "00100", "00000", "00100")
g("@", "01110", "10001", "10111", "10101", "10110", "10000", "01111")
g("[", "11", "10", "10", "10", "10", "10", "11")
g("\\", "10000", "01000", "01000", "00100", "00010", "00010", "00001")
g("]", "11", "01", "01", "01", "01", "01", "11")
g("^", "00100", "01010", "10001", "00000", "00000", "00000", "00000")
g("_", "00000", "00000", "00000", "00000", "00000", "00000", "00000", "11111")
g("`", "10", "01", "00", "00", "00", "00", "00")
g("{", "001", "010", "010", "100", "010", "010", "001")
g("|", "1", "1", "1", "1", "1", "1", "1", "1")
g("}", "100", "010", "010", "001", "010", "010", "100")
g("~", "00000", "00000", "01000", "10101", "00010", "00000", "00000")
g("“", "101", "101", "000", "000", "000", "000", "000")
g("”", "101", "101", "000", "000", "000", "000", "000")

SPACE_COLUMNS = 3


def block(col, row):
    """One rounded block, clockwise (TrueType outer contours), as (x, y, on-curve) points."""
    x0, x1 = col * CELL + INSET, (col + 1) * CELL - INSET
    y1 = (7 - row) * CELL - INSET
    y0 = (6 - row) * CELL + INSET
    r = RADIUS
    return [
        (x0, y0 + r, 1), (x0, y1 - r, 1), (x0, y1, 0),
        (x0 + r, y1, 1), (x1 - r, y1, 1), (x1, y1, 0),
        (x1, y1 - r, 1), (x1, y0 + r, 1), (x1, y0, 0),
        (x1 - r, y0, 1), (x0 + r, y0, 1), (x0, y0, 0),
    ]


def glyph_data(contours):
    """A simple glyph: flags and coordinates stored long-hand (int16 deltas), no hinting."""
    if not contours:
        return b"", (0, 0, 0, 0), 0
    pts = [p for c in contours for p in c]
    xs, ys = [p[0] for p in pts], [p[1] for p in pts]
    bbox = (min(xs), min(ys), max(xs), max(ys))
    out = struct.pack(">hhhhh", len(contours), *bbox)
    end = -1
    for c in contours:
        end += len(c)
        out += struct.pack(">H", end)
    out += struct.pack(">H", 0)
    out += bytes(p[2] for p in pts)
    px = py = 0
    for x, _, _ in pts:
        out += struct.pack(">h", x - px)
        px = x
    for _, y, _ in pts:
        out += struct.pack(">h", y - py)
        py = y
    return out, bbox, len(pts)


def checksum(data):
    data += b"\0" * (-len(data) % 4)
    return sum(struct.unpack(f">{len(data) // 4}I", data)) & 0xFFFFFFFF


def build():
    chars = sorted(G, key=ord)
    # Glyph 0 is .notdef (a hollow box made of blocks), glyph 1 is space, then the rest by code point.
    notdef = ["111", "101", "101", "101", "101", "101", "111"]
    glyphs = [(".notdef", notdef), ("space", None)] + [(c, G[c]) for c in chars]
    codes = {32: 1}
    for i, c in enumerate(chars):
        codes[ord(c)] = i + 2

    glyf = b""
    loca = []
    metrics = []
    max_points = max_contours = 0
    gx0 = gy0 = 10**6
    gx1 = gy1 = -10**6
    min_rsb = 10**6
    max_extent = 0
    for name, rows in glyphs:
        if rows is None:
            loca.append(len(glyf))
            metrics.append((SPACE_COLUMNS * CELL, 0))
            continue
        width = len(rows[0])
        assert all(len(r) == width for r in rows), name
        contours = [block(x, y) for y, row in enumerate(rows) for x, bit in enumerate(row) if bit == "1"]
        data, bbox, npts = glyph_data(contours)
        loca.append(len(glyf))
        glyf += data + b"\0" * (-len(data) % 4)
        advance = (width + 1) * CELL
        metrics.append((advance, bbox[0]))
        max_points = max(max_points, npts)
        max_contours = max(max_contours, len(contours))
        gx0, gy0 = min(gx0, bbox[0]), min(gy0, bbox[1])
        gx1, gy1 = max(gx1, bbox[2]), max(gy1, bbox[3])
        min_rsb = min(min_rsb, advance - bbox[2])
        max_extent = max(max_extent, bbox[2])
    loca.append(len(glyf))
    n = len(glyphs)

    ascender, descender, line_gap = 7 * CELL + 250, -2 * CELL - 50, 0
    cap, xheight = 7 * CELL - INSET, 5 * CELL - INSET

    now = int(time.time()) + 2082844800  # seconds since 1904
    head = struct.pack(">IIIIHHqqhhhhHHhhh", 0x00010000, 0x00010000, 0, 0x5F0F3CF5, 0x0009, EM,
                       now, now, gx0, gy0, gx1, gy1, 0, 8, 2, 1, 0)
    hhea = struct.pack(">IhhhHhhhhhhhhhhhH", 0x00010000, ascender, descender, line_gap,
                       max(a for a, _ in metrics), 0, min_rsb, max_extent, 1, 0, 0, 0, 0, 0, 0, 0, n)
    maxp = struct.pack(">IHHHHHHHHHHHHHH", 0x00010000, n, max_points, max_contours, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0)
    hmtx = b"".join(struct.pack(">Hh", a, l) for a, l in metrics)
    loca_t = b"".join(struct.pack(">I", o) for o in loca)
    avg = sum(a for a, _ in metrics) // n
    os2 = struct.pack(">HhHHHhhhhhhhhhhh10sIIII4sHHHhhhHHIIhhHHH",
                      4, avg, 400, 5, 0,
                      650, 600, 0, 75, 650, 600, 0, 350, 50, 3 * CELL, 0,
                      bytes([2, 0, 5, 9, 0, 0, 0, 0, 0, 0]),
                      1, 0, 0, 0, b"PNSC", 0x0040, min(codes), min(max(codes), 0xFFFF),
                      ascender, descender, line_gap, ascender, -descender, 1, 0,
                      xheight, cap, 0, 32, 1)
    post = struct.pack(">IIhhIIIII", 0x00030000, 0, -CELL, 50, 0, 0, 0, 0, 0)

    # cmap: format 4, one segment per run of consecutive code points (their glyph ids are consecutive too).
    segs = []
    for code in sorted(codes):
        if segs and code == segs[-1][1] + 1 and codes[code] == codes[segs[-1][1]] + 1:
            segs[-1][1] = code
        else:
            segs.append([code, code])
    segs.append([0xFFFF, 0xFFFF])
    sc = len(segs)
    sr = 2 * (1 << (sc.bit_length() - 1))
    es = sr.bit_length() - 2
    ends = b"".join(struct.pack(">H", e) for _, e in segs)
    starts = b"".join(struct.pack(">H", s) for s, _ in segs)
    deltas = b"".join(struct.pack(">H", ((codes[s] - s) if s != 0xFFFF else 1) & 0xFFFF) for s, _ in segs)
    offsets = b"\0\0" * sc
    body = struct.pack(">HHHH", sc * 2, sr, es, sc * 2 - sr) + ends + b"\0\0" + starts + deltas + offsets
    sub = struct.pack(">HHH", 4, 6 + len(body), 0) + body
    cmap = struct.pack(">HHHHIHHI", 0, 2, 0, 3, 20, 3, 1, 20) + sub

    names = {1: FAMILY, 2: "Regular", 3: f"{POSTSCRIPT};1.0", 4: FAMILY, 5: "Version 1.0", 6: POSTSCRIPT}
    records, strings = b"", b""
    for nid, text in names.items():
        enc = text.encode("utf-16-be")
        records += struct.pack(">HHHHHH", 3, 1, 0x409, nid, len(enc), len(strings))
        strings += enc
    name = struct.pack(">HHH", 0, len(names), 6 + 12 * len(names)) + records + strings

    tables = {b"OS/2": os2, b"cmap": cmap, b"glyf": glyf, b"head": head, b"hhea": hhea,
              b"hmtx": hmtx, b"loca": loca_t, b"maxp": maxp, b"name": name, b"post": post}
    tags = sorted(tables)
    nt = len(tags)
    sr = 16 * (1 << (nt.bit_length() - 1))
    font = struct.pack(">IHHHH", 0x00010000, nt, sr, (sr // 16).bit_length() - 1, nt * 16 - sr)
    offset = 12 + 16 * nt
    directory, blob = b"", b""
    for t in tags:
        d = tables[t]
        directory += struct.pack(">4sIII", t, checksum(d), offset + len(blob), len(d))
        blob += d + b"\0" * (-len(d) % 4)
    font += directory + blob
    # head.checkSumAdjustment, so the whole file sums to the magic number.
    head_at = offset + sum(len(tables[t]) + (-len(tables[t]) % 4) for t in tags[:tags.index(b"head")])
    adjust = (0xB1B0AFBA - checksum(font)) & 0xFFFFFFFF
    font = font[:head_at + 8] + struct.pack(">I", adjust) + font[head_at + 12:]
    return font, len(chars) + 1


if __name__ == "__main__":
    here = os.path.dirname(os.path.abspath(__file__))
    out = os.path.join(here, "..", "Pinscreen", "App", "PinscreenBlocks.ttf")
    data, count = build()
    with open(out, "wb") as f:
        f.write(data)
    print(f"wrote {os.path.normpath(out)}: {count} characters, {len(data)} bytes")
