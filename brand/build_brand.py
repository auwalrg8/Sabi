"""Build the Sabi K2 logo kit: geometry from Oxanium 800 + custom block/spark, exported as SVG and PNG."""
import os, sys, json
from fontTools.ttLib import TTFont
from fontTools.pens.basePen import BasePen
from shapely.geometry import Polygon, box, MultiPolygon
from shapely.ops import unary_union
from shapely import affinity
from PIL import Image, ImageDraw

FONT, OUT = sys.argv[1], sys.argv[2]
ORANGE, NIGHT, WHITE, BLACK = '#F7931A', '#0B0B16', '#FFFFFF', '#000000'
TICKS = sys.argv[3] if len(sys.argv) > 3 else 'full'


class FlatPen(BasePen):
    def __init__(self, gs):
        super().__init__(gs); self.contours = []; self.cur = []
    def _moveTo(self, p): self.cur = [p]
    def _lineTo(self, p): self.cur.append(p)
    def _curveToOne(self, p1, p2, p3):
        p0 = self.cur[-1]
        for i in range(1, 13):
            t = i / 12; u = 1 - t
            self.cur.append((u**3*p0[0] + 3*u*u*t*p1[0] + 3*u*t*t*p2[0] + t**3*p3[0],
                             u**3*p0[1] + 3*u*u*t*p1[1] + 3*u*t*t*p2[1] + t**3*p3[1]))
    def _qCurveToOne(self, p1, p2):
        p0 = self.cur[-1]
        for i in range(1, 9):
            t = i / 8; u = 1 - t
            self.cur.append((u*u*p0[0] + 2*u*t*p1[0] + t*t*p2[0], u*u*p0[1] + 2*u*t*p1[1] + t*t*p2[1]))
    def _closePath(self):
        if len(self.cur) > 2: self.contours.append(self.cur)
        self.cur = []
    _endPath = _closePath


font = TTFont(FONT); gs = font.getGlyphSet(); cmap = font.getBestCmap()


def glyph(ch, x=0.0, y=0.0, s=1.0):
    pen = FlatPen(gs); gs[cmap[ord(ch)]].draw(pen)
    g = None
    for c in pen.contours:
        p = Polygon(c).buffer(0)
        g = p if g is None else g.symmetric_difference(p)
    return affinity.translate(affinity.scale(g, s, s, origin=(0, 0)), x, y)


def lsb(ch):
    return gs[cmap[ord(ch)]].width, Polygon  # unused helper


TRACK = -30
# --- letters
S = glyph('S', -48)                                   # S ink starts at x=0
a_x = 592 - 48 + TRACK
A = glyph('a', a_x)
a_right = a_x + 490
# --- block with ₿ knocked out
GAP = 70
BW, BH, CUT = 800, 940, 150
bx0 = a_right + GAP; by0 = 345 - BH / 2
block = Polygon([(bx0 + CUT, by0 + BH), (bx0 + BW, by0 + BH), (bx0 + BW, by0 + CUT),
                 (bx0 + BW - CUT, by0), (bx0, by0), (bx0, by0 + BH - CUT)])
SB = 0.8
b_ink_w = (604 - 78) * SB; b_h = 690 * SB
b_x = bx0 + (BW - b_ink_w) / 2 - 78 * SB
b_y = by0 + (BH - b_h) / 2
Bg = glyph('B', b_x, b_y, SB)
stem_l = b_x + 78 * SB
TW, TOUT = 64, 118
ticks = []
if TICKS == 'full':
    for tx in (stem_l + 50, stem_l + 196):
        ticks.append(box(tx, b_y + b_h - 40, tx + TW, b_y + b_h + TOUT))   # top
        ticks.append(box(tx, b_y - TOUT, tx + TW, b_y + 40))               # bottom
elif TICKS == 'small':   # one heavy tick pair for <=32 px
    tx = stem_l + 110; tw = 110
    ticks.append(box(tx, b_y + b_h - 40, tx + tw, b_y + b_h + TOUT))
    ticks.append(box(tx, b_y - TOUT, tx + tw, b_y + 40))
coin = unary_union([Bg] + ticks)
symbol = block.difference(coin)
# --- dotless i + spark
i_x = bx0 + BW + GAP - 68
I = glyph('ı', i_x)
stem_c = i_x + (68 + 235) / 2
BOLT = [(14, 1), (4, 14), (11, 14), (9.5, 23), (20, 9), (13, 9)]   # 24-unit box, y down
bh = 280; k = bh / 22
bolt_pts = [(stem_c + (x - 12) * k, 532 + 64 + (23 - y) * k) for x, y in BOLT]
spark = Polygon(bolt_pts)
letters = unary_union([S, A, I])

minx, miny, maxx, maxy = unary_union([letters, symbol, spark]).bounds


def d_of(geom, ox, oy, sc, H):
    parts = []
    geoms = geom.geoms if isinstance(geom, MultiPolygon) else [geom]
    for g in geoms:
        for ring in [g.exterior] + list(g.interiors):
            pts = [((x - ox) * sc, H - (y - oy) * sc) for x, y in ring.coords[:-1]]
            parts.append('M' + ' L'.join(f'{x:.2f} {y:.2f}' for x, y in pts) + ' Z')
    return ' '.join(parts)


def svg(layers, bounds, pad=0, size=None, bg=None, label='Sabi'):
    x0, y0, x1, y1 = bounds
    w, h = x1 - x0 + 2 * pad, y1 - y0 + 2 * pad
    sc = 1.0
    W, H = w, h
    body = ''
    if bg:
        body += f'<rect width="{W:.0f}" height="{H:.0f}" fill="{bg}"/>'
    for geom, col in layers:
        body += f'<path fill="{col}" fill-rule="evenodd" d="{d_of(geom, x0 - pad, y0 - pad, sc, H)}"/>'
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W:.0f} {H:.0f}" role="img" aria-label="{label}">'
            f'<title>{label}</title>{body}</svg>\n')


def png(layers, bounds, out_w, out_h, pad=0, bg=None, path=None, ss=4, bg_shape=None):
    x0, y0, x1, y1 = bounds
    w, h = x1 - x0 + 2 * pad, y1 - y0 + 2 * pad
    sc = min(out_w * ss / w, out_h * ss / h)
    ox = (out_w * ss - w * sc) / 2; oy = (out_h * ss - h * sc) / 2
    img = Image.new('RGBA', (out_w * ss, out_h * ss), (0, 0, 0, 0))
    if bg:
        m = Image.new('L', img.size, 0); dr = ImageDraw.Draw(m)
        if bg_shape == 'circle': dr.ellipse([0, 0, img.size[0] - 1, img.size[1] - 1], fill=255)
        else: dr.rectangle([0, 0, img.size[0], img.size[1]], fill=255)
        img.paste(Image.new('RGBA', img.size, bg), (0, 0), m)
    def tp(x, y): return (ox + (x - x0 + pad) * sc, out_h * ss - (oy + (y - y0 + pad) * sc))
    for geom, col in layers:
        m = Image.new('L', img.size, 0); dr = ImageDraw.Draw(m)
        for g in (geom.geoms if isinstance(geom, MultiPolygon) else [geom]):
            dr.polygon([tp(*p) for p in g.exterior.coords], fill=255)
            for r in g.interiors: dr.polygon([tp(*p) for p in r.coords], fill=0)
        img.paste(Image.new('RGBA', img.size, col), (0, 0), m)
    img = img.resize((out_w, out_h), Image.LANCZOS)
    if path:
        os.makedirs(os.path.dirname(path), exist_ok=True); img.save(path, optimize=True)
    return img


def w(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, 'w', encoding='utf-8', newline='\n').write(text)


WB = (minx, miny, maxx, maxy)
sb = symbol.bounds
SBND = (sb[0], sb[1], sb[2], sb[3])
suffix = '' if TICKS == 'full' else '-small'

if TICKS == 'full':
    WORD = {
        'dark': [(letters, WHITE), (symbol, ORANGE), (spark, ORANGE)],
        'light': [(letters, NIGHT), (symbol, ORANGE), (spark, ORANGE)],
        'mono-white': [(unary_union([letters, symbol, spark]), WHITE)],
        'mono-black': [(unary_union([letters, symbol, spark]), BLACK)],
        'mono-orange': [(unary_union([letters, symbol, spark]), ORANGE)],
    }
    for name, layers in WORD.items():
        w(f'{OUT}/logo/svg/sabi-wordmark-{name}.svg', svg(layers, WB))
        ratio = (maxx - minx) / (maxy - miny)
        for mul in (1, 2, 3):
            hh = 48 * mul
            png(layers, WB, round(hh * ratio), hh, path=f'{OUT}/logo/png/sabi-wordmark-{name}@{mul}x.png')
    SYM = {'orange': ORANGE, 'white': WHITE, 'black': BLACK}
    for name, col in SYM.items():
        w(f'{OUT}/logo/svg/sabi-symbol-{name}.svg', svg([(symbol, col)], SBND))
        for mul in (1, 2, 3):
            png([(symbol, col)], SBND, round(48 * mul * BW / BH), 48 * mul, path=f'{OUT}/logo/png/sabi-symbol-{name}@{mul}x.png')
    # app icon master: night square, block 62% tall
    side = BH / 0.62; cx = (sb[0] + sb[2]) / 2; cy = (sb[1] + sb[3]) / 2
    ICB = (cx - side / 2, cy - side / 2, cx + side / 2, cy + side / 2)
    w(f'{OUT}/logo/svg/sabi-app-icon.svg', svg([(symbol, ORANGE)], ICB, bg=NIGHT))
    for n in (20, 29, 40, 58, 60, 76, 80, 87, 120, 152, 167, 180, 1024):
        png([(symbol, ORANGE)], ICB, n, n, bg=NIGHT, path=f'{OUT}/app-icon/ios/Icon-{n}.png')
    for dens, n in (('mdpi', 48), ('hdpi', 72), ('xhdpi', 96), ('xxhdpi', 144), ('xxxhdpi', 192)):
        png([(symbol, ORANGE)], ICB, n, n, bg=NIGHT, path=f'{OUT}/app-icon/android/mipmap-{dens}/ic_launcher.png')
        sideR = BH / 0.52
        RB = (cx - sideR / 2, cy - sideR / 2, cx + sideR / 2, cy + sideR / 2)
        png([(symbol, ORANGE)], RB, n, n, bg=NIGHT, bg_shape='circle', path=f'{OUT}/app-icon/android/mipmap-{dens}/ic_launcher_round.png')
        # adaptive foreground: 108dp canvas, block 46% tall (inside the 66dp safe zone)
        fn = round(n * 108 / 48); sideF = BH / 0.46
        FB = (cx - sideF / 2, cy - sideF / 2, cx + sideF / 2, cy + sideF / 2)
        png([(symbol, ORANGE)], FB, fn, fn, path=f'{OUT}/app-icon/android/mipmap-{dens}/ic_launcher_foreground.png')
    png([(symbol, ORANGE)], ICB, 512, 512, bg=NIGHT, path=f'{OUT}/app-icon/android/play-store-512.png')
    # favicons 48+ use the full symbol on transparent; 180/512 on night square
    padF = 40
    for n in (48,):
        png([(symbol, ORANGE)], SBND, n, n, pad=padF, path=f'{OUT}/favicon/favicon-{n}.png')
    png([(symbol, ORANGE)], ICB, 180, 180, bg=NIGHT, path=f'{OUT}/favicon/apple-touch-icon-180.png')
    png([(symbol, ORANGE)], ICB, 512, 512, bg=NIGHT, path=f'{OUT}/favicon/favicon-512.png')
    w(f'{OUT}/favicon/favicon.svg', svg([(symbol, ORANGE)], SBND, pad=padF))
    # sources for flutter_launcher_icons / flutter_native_splash
    png([(symbol, ORANGE)], ICB, 1024, 1024, bg=NIGHT, path=f'{OUT}/source/launcher-icon.png')
    sideA = BH / 0.65   # adaptive foreground; the generator adds a 16% inset
    AB = (cx - sideA / 2, cy - sideA / 2, cx + sideA / 2, cy + sideA / 2)
    png([(symbol, ORANGE)], AB, 1024, 1024, path=f'{OUT}/source/launcher-foreground.png')
    ratio = (maxx - minx) / (maxy - miny)
    png(WORD['mono-white'], WB, 768, round(768 / ratio), path=f'{OUT}/source/splash-wordmark.png')
    side12 = BH / 0.42  # Android 12 splash: 1152 canvas, icon inside the 768 circle
    S12 = (cx - side12 / 2, cy - side12 / 2, cx + side12 / 2, cy + side12 / 2)
    png([(symbol, ORANGE)], S12, 1152, 1152, path=f'{OUT}/source/splash-android12.png')
    # in-app wordmark, resolution-aware (1x = 80 px tall)
    for mul, folder in ((1, ''), (2, '2.0x/'), (3, '3.0x/'), (4, '4.0x/')):
        hh = 80 * mul
        png(WORD['mono-white'], WB, round(hh * ratio), hh, path=f'{OUT}/app/{folder}sabi_wordmark.png')
else:
    padF = 40
    for n in (16, 32):
        png([(symbol, ORANGE)], SBND, n, n, pad=padF, path=f'{OUT}/favicon/favicon-{n}.png')
    # Android status-bar icon: white on transparent, 24 dp with 2 dp padding
    for dens, n in (('mdpi', 24), ('hdpi', 36), ('xhdpi', 48), ('xxhdpi', 72), ('xxxhdpi', 96)):
        pad = (BH / 20) * 2
        png([(symbol, WHITE)], SBND, n, n, pad=pad, path=f'{OUT}/app-icon/android/drawable-{dens}/ic_notification.png')
    w(f'{OUT}/logo/svg/sabi-symbol-small-orange.svg', svg([(symbol, ORANGE)], SBND))
    w(f'{OUT}/favicon/favicon-small.svg', svg([(symbol, ORANGE)], SBND, pad=padF))
print('built', TICKS, WB)
