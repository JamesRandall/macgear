#!/usr/bin/env python3
"""Draws the included programs' pictures, as source for them to include.

    Tools/programs/art.py [PREVIEWS]

It writes resources/programs/lib/{minnow,sleeper,clay}.inc; and with a
folder to put them in, a PNG of each picture to look at.
"""
import math, os, random, struct, sys, zlib

HERE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../resources/programs/lib")
CLEAR = 0


class Picture:
    def __init__(self, w, h, fill=CLEAR):
        self.w, self.h, self.p = w, h, [[fill] * w for _ in range(h)]

    def dot(self, x, y, c):
        if 0 <= x < self.w and 0 <= y < self.h:
            self.p[int(y)][int(x)] = c

    def get(self, x, y):
        return self.p[y][x] if 0 <= x < self.w and 0 <= y < self.h else CLEAR

    def shape(self, inside, colour):
        for y in range(self.h):
            for x in range(self.w):
                if inside(x + 0.5, y + 0.5):
                    self.p[y][x] = colour(x + 0.5, y + 0.5) if callable(colour) else colour

    def outline(self, c):
        """Whatever's clear next to something that isn't."""
        was = [r[:] for r in self.p]
        at = lambda x, y: was[y][x] if 0 <= x < self.w and 0 <= y < self.h else CLEAR
        for y in range(self.h):
            for x in range(self.w):
                if not at(x, y) and any(at(x + a, y + b) for a, b in ((1, 0), (-1, 0), (0, 1), (0, -1))):
                    self.p[y][x] = c

    def rows(self, x, y):
        return ["".join("." if not (c := self.get(x + i, y + j)) else f"{c:X}" for i in range(8)) for j in range(8)]

    def png(self, path, palette, scale=6):
        raw = b""
        for r in self.p:
            line = b"".join(bytes(palette[c]) * scale for c in r)
            raw += (b"\0" + line) * scale
        chunk = lambda n, d: struct.pack(">I", len(d)) + n + d + struct.pack(">I", zlib.crc32(n + d))
        open(path, "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", self.w * scale, self.h * scale, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


def tile(rows):
    return "".join(f'        .tile "{r}"\n' for r in rows)


def sprites(name, pictures):
    """8 x 16 sprites, a column at a time from the left."""
    out = f"{name}:\n"
    for p in pictures:
        for x in range(0, p.w, 8):
            for y in range(0, p.h, 8):
                out += tile(p.rows(x, y)) + "\n"
    return out


def scenery(name, p, first, tall=False):
    """A picture as the different tiles it needs, and which goes where: tiles are the same if they are when turned over, too."""
    tiles, plan = [], []
    for y in range(0, p.h, 8):
        for x in range(0, p.w, 8):
            r = p.rows(x, y)
            for turned, flags in ((r, 0), ([l[::-1] for l in r], 2), (r[::-1], 4), ([l[::-1] for l in r[::-1]], 6)):
                if turned in tiles:
                    plan.append((tiles.index(turned) + first) | flags << 8)
                    break
            else:
                tiles.append(r)
                plan.append(len(tiles) - 1 + first)
    out = f".define {name}Count {len(tiles)}\n{name}Tiles:\n" + "\n".join(map(tile, tiles))
    out += f"{name}Plan:                    ; {p.w // 8} across, {p.h // 8} down\n"
    for y in range(0, len(plan), p.w // 8):
        out += "        .dw " + ", ".join(f"${t:03X}" for t in plan[y:y + p.w // 8]) + "\n"
    return out


def gg(c):
    r, g, b = c
    return f"${r | g << 4 | b << 8:03X}"


def sms(c):
    r, g, b = c
    return f"${r | g << 2 | b << 4:02X}"


def palette(name, colours, how):
    d = ".dw" if how is gg else ".db"
    return f"{name}:\n" + "".join(f"        {d} " + ", ".join(how(c) for c in colours[i:i + 8]) + "\n" for i in range(0, len(colours), 8))


def seen(colours, most):
    return [tuple(v * 255 // most for v in c) for c in colours]


def ellipse(cx, cy, rx, ry):
    return lambda x, y: ((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2 <= 1


def letters(text, colours=(1, 2), size=2):
    """The programs' own letters, larger."""
    rows = [l.split('"')[1] for l in open(os.path.join(HERE, "font.inc")) if '.tile "' in l]
    p = Picture(len(text) * 8 * size, 8 * size)
    for i, c in enumerate(text):
        for y in range(8 * size):
            for x in range(8 * size):
                d = rows[(ord(c) - 32) * 8 + y // size][x // size]
                if d != ".":
                    p.dot(i * 8 * size + x, y, colours[int(d) - 1])
    return p


# MARK: Minnow

# Outline, white, then three colours each: from the back to the belly.
FISH = [(0, 0, 0), (0, 0, 3), (15, 15, 15), (12, 4, 0), (15, 8, 0), (15, 13, 4), (0, 6, 7), (2, 11, 10), (10, 15, 13), (6, 0, 8), (11, 3, 11), (15, 11, 15), (3, 4, 6), (6, 8, 10), (11, 13, 14), (15, 2, 3)]


def fish(w, h, room, back, middle, belly, wag, stripes=0, mouth=0.0, fin=1.0):
    p = Picture(w, room)
    cy, rx = h / 2, w * 0.36
    cx = w - rx - 1.2
    ry = h / 2 - 1.2
    tail = cx - rx * 0.75
    # The tail, and its two positions.
    p.shape(lambda x, y: 1 <= x <= tail and abs(y - cy - (wag * (tail - x) / tail * h * 0.10)) <= 0.8 + (tail - x) * (h * 0.40 / tail) and not (x < tail * 0.45 and abs(y - cy - wag) < (tail * 0.45 - x) * 0.7), lambda x, y: back if x < tail * 0.5 else middle)
    # The fin on its back.
    p.shape(lambda x, y: cx - rx * 0.5 <= x <= cx + rx * 0.25 and cy - ry - (x - cx + rx * 0.5) * 0.35 * fin <= y <= cy, back)
    body = ellipse(cx, cy, rx, ry)
    p.shape(body, lambda x, y: back if y < cy - ry * 0.30 else belly if y > cy + ry * 0.42 else middle)
    for i in range(stripes):
        sx = cx - rx * 0.55 + i * rx * 0.42
        p.shape(lambda x, y: body(x, y) and abs(x - sx - (y - cy) ** 2 * 0.05) < max(0.6, w / 40), back)
    if mouth:
        p.shape(lambda x, y: body(x, y) and x > cx + rx * 0.35 and abs(y - cy - ry * 0.30) < (x - cx - rx * 0.35) * mouth, 15)
    if h >= 8:
        p.shape(ellipse(cx - rx * 0.05, cy + ry * 0.25, rx * 0.20, ry * 0.18), back)
    p.outline(1)
    ex, ey = cx + rx * 0.55, cy - ry * 0.25
    if h > 9:
        r = max(1.3, h * 0.10)
        p.shape(ellipse(ex, ey, r, r), 2)
        p.dot(ex + 0.3, ey, 1)
    else:
        p.dot(ex, ey, 2)
        p.dot(ex + 1, ey, 1)
    return p


def minnow(previews):
    random.seed(7)
    kinds = {}
    for f, wag in enumerate((1, -1)):
        shrimp = Picture(8, 16)
        for x, y, c in [(1, 2, 15), (2, 1, 15), (3, 1, 11), (4, 2, 11), (5, 3, 15), (5, 4, 11), (4, 5, 15), (3, 5, 11), (6, 2, 2), (2, 3 + f, 15), (4, 3 + f, 15), (3, 6 - f, 15)]:
            shrimp.dot(x, y, c)
        kinds.setdefault("Shrimp", []).append(shrimp)
        kinds.setdefault("Fry", []).append(fish(16, 8, 16, 6, 7, 8, wag))
        kinds.setdefault("Perch", []).append(fish(16, 13, 16, 9, 10, 11, wag, 2))
        kinds.setdefault("Bream", []).append(fish(24, 16, 16, 6, 7, 8, wag, 3))
        kinds.setdefault("Pike", []).append(fish(32, 16, 16, 12, 13, 14, wag, 0, 0.35, 1.6))
        kinds.setdefault("Me", []).append(fish(16, 9, 16, 3, 4, 5, wag))
        kinds.setdefault("MeBigger", []).append(fish(16, 14, 16, 3, 4, 5, wag, 1))
        kinds.setdefault("MeBiggest", []).append(fish(24, 16, 16, 3, 4, 5, wag, 2))
    bubble = Picture(8, 16)
    bubble.shape(lambda x, y: 1.6 <= math.hypot(x - 3, y - 3) <= 2.6, 8)
    bubble.dot(2, 2, 2)
    crumb = Picture(8, 16)
    for x, y in ((1, 1), (4, 0), (6, 3), (2, 5), (5, 6)):
        crumb.dot(x, y, 5)
        crumb.dot(x + 1, y, 2)
    out = "; Minnow's pictures. They're drawn by Tools/programs/art.py.\n\n"
    out += sprites("FishTiles", [p for k in ("Shrimp", "Fry", "Perch", "Bream", "Pike", "Me", "MeBigger", "MeBiggest") for p in kinds[k]]) + "FishEnd:\n"
    out += sprites("BubbleTiles", [bubble, crumb])
    # The sea: 32 tiles across and 24 down, of which 20 by 18 can be seen. The colours go down from the surface.
    sea = Picture(256, 192, 1)
    light = 36
    for y in range(192):
        d = max(0, y - light)
        for x in range(256):
            deep = min(d / 26, 4.99)
            band = int(deep)
            near = deep - band
            # The edges between are mixed, dot by dot.
            c = 4 + band + (near > 0.62 and (x + y) % 2 == 0 and band < 4) + (near > 0.85 and band < 4 and (x + y) % 2 == 1 and x % 4 != 0)
            sea.p[y][x] = c
    for x0 in (72, 120, 192):
        # Sunlight, slanting down.
        for y in range(light, 118):
            for x in range(int(x0 - y * 0.35), int(x0 - y * 0.35 + 9 + y * 0.05)):
                if (x + y * 3) % 4 < 2 and 0 <= x < 256 and sea.p[y][x] > 4:
                    sea.p[y][x] -= 1
    for x in range(256):
        # The surface,
        for y in range(light, light + 3):
            if y - light < 1.5 + math.sin(x * math.pi / 16) * 1.2:
                sea.p[y][x] = 3
        # and the bed: sand with stones in it.
        top = int(157 + 3 * math.sin(x * math.pi / 64) + 2 * math.sin(x * math.pi / 32 + 1))
        for y in range(top, 192):
            sea.p[y][x] = 10 if y < top + 2 else 11 if (x * 7 + y * 13) % 11 else 10
    for i in range(14):
        x, y, r = random.randrange(256), random.randrange(160, 170), random.choice((3, 4, 6))
        sea.shape(lambda a, b: ((a - x) / r) ** 2 + ((b - y) / (r * 0.7)) ** 2 <= 1, lambda a, b: 13 if b < y - 1 else 12)
    for i in range(12):
        # Weed.
        x, tall, c = 30 + i * 17 % 200, random.randrange(12, 44), random.choice((14, 15))
        for k in range(tall):
            a = x + math.sin(k * 0.28 + i) * 2.4
            for t in range(3 if k < tall * 0.6 else 2):
                sea.dot((a + t) % 256, 160 - k, c)
            if k % 6 == 3:
                for t in range(4):
                    sea.dot((a + 2 + t) % 256, 159 - k - t, c)
                    sea.dot((a - t) % 256, 162 - k - t, c)
    water = [(0, 1, 4), (15, 15, 15), (0, 2, 5), (13, 15, 15), (5, 12, 14), (3, 10, 13), (2, 8, 12), (1, 6, 10), (0, 4, 8), (0, 3, 6), (15, 13, 8), (12, 10, 5), (5, 5, 6), (8, 8, 9), (1, 7, 3), (3, 10, 4)]
    out += scenery("Sea", sea, 64)
    out += scenery("Logo", letters("MINNOW"), 64 + int(out.split("SeaCount ")[1].split()[0]))
    # The deeper it gets, the darker.
    def deeper(k):
        return [c if i in (0, 1, 2) else tuple(max(0, int(v * m)) for v, m in zip(c, (1 - 0.28 * k, 1 - 0.2 * k, 1 - 0.1 * k))) for i, c in enumerate(water)]
    for k in range(4):
        out += palette(f"Water{k}", deeper(k), gg)
    out += palette("FishColours", FISH, gg)
    if previews:
        sea.png(os.path.join(previews, "sea.png"), seen(water, 15), 3)
        all_ = Picture(8 * 24, 34, 0)
        x = 0
        for k, (a, b) in kinds.items():
            for q, r in ((a, 0), (b, 17)):
                for j in range(16):
                    for i in range(q.w):
                        all_.dot(x + i, r + j, q.p[j][i])
            x += a.w + 2
        all_.png(os.path.join(previews, "fish.png"), seen([(2, 7, 11)] + FISH[1:], 15))
    return out


# MARK: Sleeper

def sleeper(previews):
    random.seed(4)
    p = Picture(256, 192, 3)
    # The sky, by eights: with stars in it, and a moon.
    for y in range(64):
        for x in range(256):
            near = (y % 16) / 16
            bands = (3, 4, 5, 7, 7)
            p.p[y][x] = bands[y // 16 + (near > 0.7 and (x + y) % 2 == 0)]
    for i in range(46):
        p.dot(random.randrange(256), random.randrange(52), random.choice((1, 1, 8)))
    p.shape(ellipse(200, 24, 11, 11), 8)
    p.shape(ellipse(200, 24, 10, 10), 1)
    for x, y, r in ((196, 20, 2.4), (204, 27, 3), (198, 29, 1.5), (205, 18, 1.6)):
        p.shape(ellipse(x, y, r, r), 8)
    # Mountains, which have to come round to meet themselves, as everything does from here down.
    def land(top, height, waves):
        return lambda x: top + height * sum(a * math.sin(2 * math.pi * f * x / 256 + q) for f, a, q in waves)
    far = land(76, 12, ((2, 0.5, 0), (5, 0.35, 1), (11, 0.14, 2)))
    near = land(95, 6, ((3, 0.5, 2), (7, 0.4, 0.5), (13, 0.12, 0)))
    for x in range(256):
        for y in range(64, 104):
            p.p[y][x] = 6 if y >= near(x) else 5 if y >= far(x) else 7
            if y >= far(x) and y < far(x) + 3 + (x * 5 % 7) % 3 and far(x) < 74 and y < near(x):
                p.p[y][x] = 8
    # Fields, with trees along them, and here and there a light.
    hill = land(112, 4, ((1, 0.6, 1), (4, 0.4, 0)))
    for x in range(256):
        for y in range(104, 128):
            p.p[y][x] = 9 if y >= hill(x) else 6
    for i in range(16):
        x = i * 16 + random.randrange(10)
        y = hill(x % 256) + 1
        r = random.choice((2, 3, 3))
        for a in range(-r, r + 1):
            for b in range(-r * 2, 2):
                if (a / r) ** 2 + ((b + r) / (r + 1)) ** 2 <= 1:
                    p.dot((x + a) % 256, max(104, y + b), 10)
    for x, y in ((37, 121), (44, 121), (150, 119), (153, 122), (221, 122)):
        p.dot(x, y, 2)
        p.dot(x + 1, y, 2)
    # The train: an engine, a tender and four coaches, and dark ground behind.
    for y in range(128, 152):
        for x in range(256):
            p.p[y][x] = 10 if y > 130 or (x * 7) % 5 < y - 128 else 9
    def box(x0, y0, x1, y1, c):
        for y in range(y0, y1):
            for x in range(x0, x1):
                p.dot(x, y, c)
    def wheel(cx, r):
        p.shape(ellipse(cx, 152 - r, r, r), 11)
        for y in range(152 - 2 * r, 152):
            for x in range(cx - r, cx + r):
                dx, dy = x + 0.5 - cx, y + 0.5 - (152 - r)
                if dx * dx + dy * dy < (r - 1) ** 2:
                    # Spokes in two colours, which change places to turn it.
                    p.dot(x, y, 14 if math.floor((math.atan2(dy, dx) + math.pi) / (math.pi / 4)) % 2 else 15)
    for k in range(4):
        x = 12 + k * 40
        box(x, 131, x + 38, 133, 11)
        box(x, 133, x + 38, 147, 12)
        box(x, 141, x + 38, 142, 13)
        box(x + 2, 147, x + 36, 149, 11)
        for w in range(5):
            box(x + 3 + w * 7, 135, x + 8 + w * 7, 140, 2 if (k * 5 + w) % 7 != 3 else 11)
        for w in (7, 31):
            wheel(x + w, 3)
    box(172, 136, 188, 147, 12)          # the tender
    box(172, 133, 187, 136, 11)
    box(172, 147, 189, 149, 11)
    wheel(177, 3); wheel(184, 3)
    box(190, 131, 206, 133, 11)          # the cab
    box(192, 133, 205, 146, 12)
    box(194, 135, 199, 140, 2)
    box(204, 137, 234, 146, 12)          # and the boiler
    box(204, 137, 234, 138, 13)
    for x in (212, 220, 228):
        box(x, 137, x + 1, 146, 11)
    box(234, 138, 238, 145, 11)
    box(226, 131, 231, 137, 11)
    box(225, 130, 232, 132, 11)
    box(214, 134, 219, 137, 13)
    box(190, 146, 240, 148, 11)
    box(238, 146, 244, 151, 13)
    for cx in (200, 211, 222):
        wheel(cx, 5)
    wheel(234, 3)
    # The track, and what's nearer than that.
    for y in range(152, 160):
        for x in range(256):
            p.p[y][x] = 13 if y == 152 else 11 if y == 153 else 10 if x % 16 < 7 and y < 157 else 9 if (x * 3 + y * 5) % 7 == 0 else 11
    edge = land(166, 4, ((2, 0.4, 0), (8, 0.5, 1), (16, 0.3, 0)))
    for x in range(256):
        for y in range(160, 192):
            e = edge(x)
            p.p[y][x] = 11 if y < e else 9 if y < e + 2 else 10
    for i in range(30):
        x, y = random.randrange(256), random.randrange(172, 190)
        for a in range(5):
            p.dot((x + a // 2) % 256, y - a, 9)
            p.dot((x - a // 2) % 256, y - a, 9)
    puffs = []
    for r in (2, 3, 3.9):
        q = Picture(8, 16)
        q.shape(ellipse(4, 4, r, r), 2)
        q.shape(ellipse(3.4, 3.2, r * 0.7, r * 0.6), 1)
        puffs.append(q)
    #        ink      lights     the sky, downwards                              snow       fields                 the train                          wheels
    night = [(0, 0, 0), (3, 3, 3), (3, 3, 1), (0, 0, 1), (0, 0, 2), (0, 1, 2), (0, 0, 1), (1, 1, 3), (2, 2, 3), (0, 1, 1), (0, 1, 0), (0, 0, 0), (1, 0, 0), (2, 2, 1), (1, 1, 1), (0, 0, 0)]
    dawn = [(0, 0, 0), (3, 3, 3), (3, 3, 1), (1, 0, 2), (2, 1, 2), (3, 1, 2), (1, 0, 1), (3, 2, 1), (3, 2, 2), (1, 1, 0), (0, 1, 0), (0, 0, 0), (2, 0, 0), (3, 2, 1), (1, 1, 1), (0, 0, 0)]
    day = [(0, 0, 0), (3, 3, 3), (1, 2, 3), (0, 1, 3), (0, 2, 3), (1, 2, 3), (1, 1, 2), (2, 3, 3), (3, 3, 3), (1, 3, 0), (0, 2, 0), (0, 0, 1), (3, 0, 0), (3, 3, 2), (2, 2, 2), (0, 0, 0)]
    dusk = [(0, 0, 0), (3, 3, 2), (3, 3, 1), (0, 0, 2), (1, 0, 2), (2, 0, 2), (0, 0, 1), (3, 1, 0), (3, 2, 1), (1, 1, 0), (0, 1, 0), (0, 0, 0), (2, 0, 0), (3, 2, 1), (1, 1, 1), (0, 0, 0)]
    out = "; Sleeper's pictures. They're drawn by Tools/programs/art.py.\n\n"
    out += scenery("View", p, 0) + sprites("Puffs", puffs)
    out += "Hours:\n"
    for n, c in (("Night", night), ("Dawn", dawn), ("Day", day), ("Dusk", dusk)):
        out += palette(n, c, sms)
        if previews:
            p.png(os.path.join(previews, n.lower() + ".png"), seen(c, 3), 3)
    return out


# MARK: Clay

def clay(previews):
    random.seed(12)
    p = Picture(256, 192, 4)
    for y in range(192):
        for x in range(256):
            near = (y % 28) / 28
            p.p[y][x] = min(3 + y // 28, 6) + (near > 0.75 and (x + y) % 2 == 0 and y < 84)
    for cx, cy, w in ((50, 40, 20), (120, 26, 14), (196, 52, 24)):
        for dx, dy, r in ((-0.6, 0.2, 0.4), (0, 0, 0.55), (0.55, 0.15, 0.45), (0.2, 0.3, 0.6)):
            p.shape(lambda x, y: ((x - cx - dx * w) / (r * w)) ** 2 + ((y - cy - dy * w * 0.4) / (r * w * 0.45)) ** 2 <= 1 and y < cy + 6, lambda x, y: 1 if y < cy + 3 else 7)
    for x in range(256):
        far = 116 + 7 * math.sin(x * math.pi / 64) + 3 * math.sin(x * math.pi / 21)
        near = 138 + 5 * math.sin(x * math.pi / 80 + 2)
        for y in range(100, 192):
            if y >= near:
                p.p[y][x] = 10 if (x * 5 + y * 3) % 17 else 9
            elif y >= far:
                p.p[y][x] = 8 if y > far + 2 else 9
    for i in range(24):
        x, y = random.randrange(256), 134 + random.randrange(8)
        r = random.choice((4, 5, 7))
        p.shape(lambda a, b: ((a - x) / r) ** 2 + ((b - y + r) / (r * 1.2)) ** 2 <= 1, lambda a, b: 11 if (a + b * 2) % 5 > 1 or b > y - r else 8)
        for k in range(3):
            p.dot(x, y + k, 12)
    for x0 in (8, 232):
        # Where they're thrown from.
        for y in range(152, 168):
            for x in range(x0, x0 + 16):
                p.p[y][x] = 13 if y > 154 else 12
        for y in range(158, 163):
            for x in range(x0 + 4, x0 + 12):
                p.p[y][x] = 2
    discs = []
    for r in (6.5, 5, 3.6, 2.4):
        q = Picture(16, 16)
        q.shape(ellipse(8, 5, r, max(1.4, r * 0.42)), lambda x, y: 3 if y < 5 else 4)
        q.shape(ellipse(8, 4.6, r * 0.55, max(0.7, r * 0.2)), 5)
        q.outline(1)
        discs.append(q)
    for k in range(3):
        q = Picture(16, 16)
        for i in range(9):
            a, d = i * 0.7 + k, 2 + k * 2 + (i % 3) * 0.8
            x, y = 8 + math.cos(a) * d, 6 + math.sin(a) * d * 0.8 + k
            q.dot(x, y, 3 if i % 2 else 4)
            q.dot(x + 1, y, 4)
        discs.append(q)
    aim = Picture(16, 16)
    for i in range(16):
        if not 5 <= i <= 10:
            aim.dot(i, 8, 2); aim.dot(8, i, 2); aim.dot(i, 7, 1); aim.dot(7, i, 1)
    aim.dot(8, 8, 6)
    shell = Picture(8, 16)
    for y in range(2, 14):
        for x in range(2, 6):
            shell.dot(x, y, 6 if y < 10 else 5)
    colours = [(1, 2, 3), (3, 3, 3), (0, 0, 1), (0, 1, 3), (0, 2, 3), (1, 2, 3), (2, 3, 3), (2, 2, 3), (1, 2, 1), (2, 3, 1), (1, 2, 0), (0, 1, 0), (1, 1, 0), (2, 1, 0), (0, 0, 0), (3, 0, 0)]
    things = [(0, 0, 0), (0, 0, 0), (3, 3, 3), (3, 2, 0), (3, 1, 0), (3, 3, 1), (3, 0, 0)] + [(0, 0, 0)] * 9
    if previews:
        p.png(os.path.join(previews, "field.png"), seen(colours, 3), 3)
    out = "; Clay's pictures. They're drawn by Tools/programs/art.py.\n\n"
    out += scenery("Field", p, 64) + scenery("Logo", letters("CLAY"), 64 + int(scenery("Field", p, 64).split("FieldCount ")[1].split()[0]))
    out += sprites("Things", discs + [aim, shell]) + "ThingsEnd:\n"
    return out + palette("FieldColours", colours + things, sms)


if __name__ == "__main__":
    previews = sys.argv[1] if len(sys.argv) > 1 else None
    for name, make in [(n, globals()[n]) for n in ("minnow", "sleeper", "clay") if n in globals()]:
        with open(os.path.join(HERE, name + ".inc"), "w") as f:
            f.write(make(previews))
