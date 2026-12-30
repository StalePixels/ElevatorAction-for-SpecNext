#!/usr/bin/env python3
"""Original card picture: a lit lift sign. Writes card.png next to this file."""
import os
from PIL import Image, ImageDraw, ImageFilter, ImageChops
W, H = 258, 108
L = (0, 36, 72, 109, 145, 182, 218, 255)
def c(s): return tuple(L[int(d)] for d in s)
WALL, FLOOR = c('112'), c('002')
BAYER = ((0, 8, 2, 10), (12, 4, 14, 6), (3, 11, 1, 9), (15, 7, 13, 5))
def on(x, y, v): return v * 16 > BAYER[y & 3][x & 3] + .5
im = Image.new('RGB', (W, H), WALL)
d = ImageDraw.Draw(im)
P = im.load()
d.rectangle((0, 82, W, H), fill=FLOOR)
# Light box outer edge
X0, Y0, X1, Y1 = 19, 9, 238, 76

# Glow on the wall, dithered in bands
for y in range(82):
    for x in range(W):
        dx, dy = max(X0 - x, 0, x - X1), max(Y0 - y, 0, y - Y1)
        r = (dx * dx + dy * dy) ** .5
        if 0 < r < 11:
            v = (1 - r / 11) * 1.8
            ramp = [WALL, c('123'), c('134')]
            i = int(v); P[x, y] = ramp[min(2, i + on(x, y, v - i))]
# Reflected light, then the box's shadow, on the floor
for y in range(82, 95):
    for x in range(W):
        e = ((x - 128.5) / 122) ** 2 + ((y - 85) / 10) ** 2
        if e < 1 and on(x, y, (1 - e) * .8): P[x, y] = c('013')
        e = ((x - 128.5) / 104) ** 2 + ((y - 87) / 4.5) ** 2
        if e < 1 and on(x, y, (1 - e) * .85): P[x, y] = c('000')

# Hanging rods
for x in (52, 203):
    d.rectangle((x, 0, x + 3, 9), fill=c('223')); d.line((x + 1, 0, x + 1, 9), fill=c('556'))
    d.rectangle((x - 4, 6, x + 7, 9), fill=c('334')); d.line((x - 4, 6, x + 7, 6), fill=c('667'))
# Case
d.rectangle((X0, Y0, X1, Y1), fill=c('001'))
d.rectangle((X0 + 1, Y0 + 1, X1 - 1, Y1 - 1), fill=c('223'))
d.line((X0 + 1, Y0 + 1, X1 - 1, Y0 + 1), fill=c('667'))
d.line((X0 + 1, Y0 + 2, X0 + 1, Y1 - 2), fill=c('445'))
d.line((X0 + 2, Y1 - 1, X1 - 1, Y1 - 1), fill=c('112'))
for x in (X0 + 3, X1 - 3):
    for y in (Y0 + 3, Y1 - 3): P[x, y] = c('667')
AX0, AY0, AX1, AY1 = 24, 14, 233, 71
d.rectangle((AX0 - 1, AY0 - 1, AX1 + 1, AY1 + 1), fill=c('001'))

# Lit panel: tube light brightest across the middle
teal = [c('023'), c('034'), c('045'), c('056')]
for y in range(AY0, AY1 + 1):
    for x in range(AX0, AX1 + 1):
        v = 3 * (1 - (abs(y - 42) / 34) ** 1.6) * (1 - .55 * (abs(x - 150) / 128) ** 2.5)
        v = max(0, min(2.99, v)); i = int(v)
        P[x, y] = teal[i + on(x, y, v - i)]

# Lift: frame, lit car, two half-open doors
d.rectangle((26, 16, 73, 71), fill=c('001'))
d.rectangle((27, 17, 72, 71), fill=c('524'))
d.line((27, 17, 72, 17), fill=c('746')); d.line((27, 17, 27, 71), fill=c('746'))
d.line((72, 18, 72, 71), fill=c('312'))
d.rectangle((30, 25, 69, 71), fill=c('001'))
for i in range(5):                                  # floor lamps
    x = 35 + i * 7
    lit = i == 3
    d.rectangle((x - 1, 19, x + 2, 23), fill=c('763') if lit else c('201'))
    d.rectangle((x, 20, x + 1, 22), fill=c('777') if lit else c('412'))
for y in range(26, 72):
    for x in range(36, 64):
        v = max(0, 1.9 - ((x - 50) / 15) ** 2 - (y - 26) / 60)
        i = min(1, int(v)); P[x, y] = [c('764'), c('775'), c('777')][i + on(x, y, v - i)]
d.line((36, 60, 63, 60), fill=c('642')); d.line((36, 61, 63, 61), fill=c('431'))
def door(a, b, edge):
    d.rectangle((a, 26, b, 71), fill=c('445'))
    for x in range(a, b + 1):
        for y in range(26, 72):
            if on(x, y, (y - 26) / 60): P[x, y] = c('334')
    d.line((a, 26, a, 71), fill=c('667')); d.line((b, 26, b, 71), fill=c('223'))
    d.line((edge, 26, edge, 71), fill=c('001'))
door(31, 34, 35); door(65, 68, 64)

# Agent: fair swept hair, sunglasses, near-black suit, violet tie, steel case
O = c('001')
def poly(pts, f, o=O): d.polygon(pts, fill=f, outline=o)
S, SL, SM = c('112'), c('335'), c('223')
SK, SD, SH = c('753'), c('642'), c('531')
poly([(45, 46), (54, 46), (61, 49), (62, 53), (62, 71), (37, 71), (37, 53), (38, 49)], S)
d.line((38, 52, 38, 70), fill=SL); d.line((39, 50, 44, 48), fill=SL)
d.line((42, 56, 42, 71), fill=O); d.line((57, 56, 57, 71), fill=O)      # sleeves
d.line((60, 52, 60, 58), fill=SM)
d.rectangle((46, 43, 53, 47), fill=SH)                                  # neck
d.polygon([(45, 46), (54, 46), (50, 59), (49, 59)], fill=c('777'))      # shirt
d.line((53, 48, 51, 55), fill=c('556'))
d.rectangle((48, 47, 51, 48), fill=c('514'))                            # tie
d.rectangle((49, 49, 50, 57), fill=c('514')); d.line((49, 49, 49, 55), fill=c('736'))
for a, b, m in ((45, 49, -1), (54, 50, 1)):                             # lapels
    d.line((a, 46, b, 60), fill=O)
    d.line((a + m, 47, b + m, 59), fill=SL if m < 0 else SM)
    P[a + 2 * m, 52] = SL if m < 0 else SM
d.line((49, 60, 49, 71), fill=O)
d.rectangle((43, 29, 56, 40), fill=O); d.rectangle((44, 40, 55, 43), fill=O)
d.rectangle((46, 44, 53, 44), fill=O)
d.rectangle((44, 31, 55, 40), fill=SK); d.rectangle((45, 41, 54, 42), fill=SK)
d.rectangle((46, 43, 53, 43), fill=SD)
d.line((55, 33, 55, 40), fill=SD); d.line((54, 39, 54, 42), fill=SD)
d.rectangle((42, 36, 42, 38), fill=O); P[43, 36] = SK; P[43, 37] = SD    # ears
d.rectangle((57, 36, 57, 38), fill=O); P[56, 36] = SD; P[56, 37] = SH
poly([(43, 33), (43, 30), (46, 28), (54, 28), (57, 30), (56, 34), (54, 32), (47, 32), (45, 33)], c('631'))
d.line((46, 30, 53, 29), fill=c('763')); d.line((47, 31, 51, 30), fill=c('752'))
d.rectangle((44, 35, 48, 37), fill=O); d.rectangle((51, 35, 55, 37), fill=O)
d.line((43, 35, 56, 35), fill=O)
P[45, 36] = c('467'); P[52, 36] = c('467')
d.line((45, 38, 47, 38), fill=O); d.line((52, 38, 54, 38), fill=O)
P[50, 38] = SD; P[50, 39] = SH
d.line((48, 41, 52, 41), fill=c('421'))
# hands and case, held in front
d.rectangle((40, 61, 60, 71), fill=O); d.rectangle((41, 62, 59, 70), fill=c('445'))
d.line((41, 62, 59, 62), fill=c('777')); d.line((41, 62, 41, 70), fill=c('667'))
d.line((41, 66, 59, 66), fill=c('223')); d.line((41, 70, 59, 70), fill=c('223'))
for x in (44, 55): d.rectangle((x, 65, x + 1, 67), fill=c('763'))
d.rectangle((45, 57, 54, 61), fill=O); d.rectangle((46, 58, 53, 60), fill=SK)
d.line((46, 60, 53, 60), fill=SD); d.line((49, 58, 49, 60), fill=SH)
d.rectangle((44, 58, 45, 60), fill=c('777')); d.rectangle((54, 58, 55, 60), fill=c('777'))

# Lettering: chamfered block capitals, t = upright stroke, b = level stroke
def glyph(ch, w, h, t, b):
    m = Image.new('1', (w, h)); g = ImageDraw.Draw(m)
    k = 3; R, B = w - 1, h - 1; mid = h // 2
    def rect(*a, f=1): g.rectangle(a, fill=f)
    def box(): g.polygon([(k, 0), (R-k, 0), (R, k), (R, B-k), (R-k, B), (k, B), (0, B-k), (0, k)], fill=1)
    def hole(x0, y0, x1, y1):
        rect(x0, y0, x1, y1, f=0)
        for p in ((x0, y0), (x1, y0), (x0, y1), (x1, y1)): m.putpixel(p, 1)
    if ch in 'EL':
        rect(0, 0, t-1, B); rect(0, h-b, R, B)
        if ch == 'E': rect(0, 0, R, b-1); rect(0, mid-b//2, R-2, mid-b//2+b-1)
    if ch == 'V':
        g.polygon([(0, 0), (t, 0), (w//2, B-t), (R-t, 0), (R, 0), (R, 2), (w//2+t//2, B), (R-w//2-t//2, B), (0, 2)], fill=1)
    if ch == 'A':
        g.polygon([(k+1, 0), (R-k-1, 0), (R, k+1), (R, B), (0, B), (0, k+1)], fill=1)
        hole(t, b, R-t, mid-1); rect(t, mid+b-1, R-t, B, f=0)
    if ch == 'T': rect(0, 0, R, b-1); rect((w-t)//2, 0, (w-t)//2+t-1, B)
    if ch in 'OC': box(); hole(t, b, R-t, B-b)
    if ch == 'C': rect(w-t, b+2, R, B-b-2, f=0)
    if ch == 'I': rect(0, 0, R, B)
    if ch == 'N':
        g.polygon([(0, 0), (t, 0), (R, B), (R-t, B)], fill=1)
        rect(0, 0, t-1, B); rect(w-t, 0, R, B)
    if ch == 'R':
        q = mid + 2
        g.polygon([(0, 0), (R-k, 0), (R, k), (R, q-k), (R-k, q), (0, q)], fill=1)
        hole(t, b, R-t, q-b); rect(0, 0, t-1, B)
        g.polygon([(R-t-3, q), (R-3, q-1), (R, B), (R-t, B)], fill=1)
    if ch == '^':
        g.polygon([(w//2, 0), (R, w//2), (0, w//2)], fill=1)
        rect(w//2-2, w//2, w//2+2, B)
    return m
mask = Image.new('1', (W, H))
def line(text, x, y, h, t, b, gap):
    for ch, w in text:
        mask.paste(1, (x, y), glyph(ch, w, h, t, b)); x += w + gap
line(zip('ELEVATOR', (15, 14, 15, 20, 18, 17, 18, 18)), 80, 17, 23, 5, 5, 2)
line(zip('ACTION^', (21, 21, 19, 6, 21, 21, 19)), 80, 46, 23, 6, 5, 3)
grey = mask.convert('L')
fat = grey.filter(ImageFilter.MaxFilter(3))
sh = Image.new('L', (W, H))
for i in range(4): sh = ImageChops.lighter(sh, ImageChops.offset(fat, -i, i))
ImageDraw.Draw(sh).rectangle((0, AY1 + 1, W, H), fill=0)
im.paste(c('012'), (0, 0), sh)
im.paste(c('001'), (0, 0), fat)
M = grey.load()
for y in range(H):
    for x in range(W):
        if not M[x, y]: continue
        t = (y - 17) / 22 if y < 43 else (y - 46) / 22
        ramp = [c('777'), c('776'), c('774'), c('763'), c('752'), c('742')]
        v = max(0, min(4.99, t * 5)); i = int(v)
        q = ramp[i + on(x, y, v - i)]
        if not M[x, y - 1] or not M[x - 1, y]: q = c('777')
        elif not M[x, y + 1] or not M[x + 1, y]: q = c('631')
        P[x, y] = q
im.save(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'card.png'))
