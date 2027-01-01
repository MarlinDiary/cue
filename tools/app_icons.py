#!/usr/bin/env python3
"""Draws Cue's app icons: an opening quotation mark whose two marks lie over each other as glass, in twenty colourings.

    python3 tools/app_icons.py                      all of them into the app, with the pictures its picker shows
    python3 tools/app_icons.py Quote.icon [Navy]    one, somewhere else, to look at

Each is an Icon Composer document, so the system draws the glass and the dark, clear and tinted looks itself.

The mark is drawn here and not taken from a font. It began as a real quotation mark, the Heavy-Face
Quotation Marks No. 2 that the Inland Type Foundry of St. Louis sold in 1907, its closing mark turned
round, and was then made shorter and fuller, so that the pair is a little wider than it is tall. A round
ball, a back in one sweep, an arm that swells from a blunt round end, and between the first arm and the
second back a slit that stays open even at 40 pixels.
The first mark is solid. The second lies on it as frosted glass, so three things can be told apart: the
first, the first seen through the glass, and the glass alone. No shadow is written, so Icon Composer's
own applies. The light along the edges is drawn inside them: left to itself the system draws it round the
outside of every light mark, as a thin dark line. And the glass bends what lies behind it a little at its
edge, which gives it thickness (user, 2027-01-01: "这个边框的…弧弧边儿是可以改的").
Twelve have a white first mark and glass with a breath of the ground's colour, on a muted ground
(GROUNDS). Eight are coloured otherwise (PAIRS; user, 2026-12-30: "现在都是弄的同一种色系的变变颜色，有没有
其他的这种搭配方式啊"): one colour and its paler glass on white, and a white mark under deep glass on a
pale ground.

Lengths are in ball radii, the ball's centre is 0,0 and y points down. Angles are in degrees,
0 to the right. "Bend" is the change of direction along a line: the ball's own is 1.
"""

import json
import math
import os
import shutil
import subprocess
import sys

import numpy as np

SIZE = 1024             # the icon's canvas
HEIGHT = 624            # of a mark
STEP = SIZE * 16 / 60   # from one mark to the other: whole pixels at 60, 120 and 180

SHAPE = dict(
    tip=(.48, -2.57),   # where the back ends
    heading=-10.9,      # the direction it has there
    start=-78.0,        # where the back leaves the ball
    end_bend=.45,       # its bend at the end
    cut=.48,            # thickness of the arm at its end …
    slant=-13.6,        # … measured square to it
    end=.18,            # how early the round end begins
    taper=6.1,          # how much the inner edge opens against the back
    inner=.68,          # bend of the inner edge at the end …
    hollow=2.91,        # … and at its tightest, in the hollow
    hold=.39,           # length of the tightest part
    swing=.50,          # length over which the hollow turns into the ball
)

WHITE = [(1., 0), (.97, .004)]        # the first mark: lightness and strength of colour, top and foot
GLASS = [(.93, .032), (.935, .050)]   # the second, on Sage; both marks take the ground's hue
SINGLE = 1., .86                      # their lightness where the system paints everything in one colour
CLEAR, FROST = .57, .12               # how much shows through the second mark, and how softly
BEND = dict(strength=.4, depth=.08)   # of what lies behind its edge; from a depth of .3 on it tears into blots

GROUNDS = {                          # top and foot in Display P3, light look and dark
    'Sage':     (((0.49412, 0.58039, 0.51373), (0.2, 0.25882, 0.22745)),
                 ((0.22353, 0.26275, 0.23137), (0.10196, 0.12941, 0.11373))),
    'Ink':      (((0.30196, 0.32157, 0.4), (0.0902, 0.10196, 0.12941)),
                 ((0.13725, 0.1451, 0.18039), (0.04706, 0.05098, 0.06275))),
    'Mist':     (((0.43137, 0.50196, 0.63922), (0.16471, 0.21176, 0.32157)),
                 ((0.19216, 0.22745, 0.28627), (0.08235, 0.10588, 0.16078))),
    'Indigo':   (((0.39216, 0.40784, 0.56863), (0.13725, 0.1451, 0.24706)),
                 ((0.17647, 0.18431, 0.2549), (0.07059, 0.07059, 0.12549))),
    'Heather':  (((0.49804, 0.46275, 0.59216), (0.21176, 0.18824, 0.28627)),
                 ((0.22353, 0.20784, 0.26667), (0.10588, 0.09412, 0.14118))),
    'Rose':     (((0.61961, 0.49804, 0.53333), (0.27059, 0.2, 0.22745)),
                 ((0.27843, 0.22353, 0.23922), (0.13333, 0.10196, 0.11373))),
    'Clay':     (((0.58431, 0.51765, 0.47059), (0.24314, 0.20784, 0.18431)),
                 ((0.26275, 0.23137, 0.21176), (0.12157, 0.10196, 0.09412))),
    'Olive':    (((0.52549, 0.52157, 0.39608), (0.21569, 0.21569, 0.16471)),
                 ((0.23529, 0.23529, 0.17647), (0.1098, 0.1098, 0.08235))),
    'Teal':     (((0.38431, 0.5451, 0.55294), (0.13725, 0.23922, 0.24706)),
                 ((0.17255, 0.24706, 0.24706), (0.07059, 0.11765, 0.12549))),
    'Navy':     (((0.26667, 0.32941, 0.4902), (0.07843, 0.10588, 0.19608)),
                 ((0.12157, 0.14902, 0.21961), (0.03922, 0.0549, 0.09804))),
    'Graphite': (((0.36471, 0.36471, 0.38824), (0.10588, 0.10588, 0.12157)),
                 ((0.16471, 0.16471, 0.17647), (0.0549, 0.0549, 0.06275))),
    'Moss':     (((0.33333, 0.43922, 0.37255), (0.1098, 0.16863, 0.14118)),
                 ((0.14902, 0.19608, 0.16863), (0.0549, 0.08627, 0.07059))),
}

MILK = (1., 0, 90), (.955, .004, 260)
NIGHT = (.27, .008, 270), (.17, .008, 270)

# Both marks must weigh the same at the foot, or the paler one looks the smaller and seems to end higher, though they are
# one outline (user, 2026-12-30: "这两个引号的大小是一样的吗？我咋感觉一个大一个小呢？").
PAIRS = {                            # top and foot in OKLCH: lightness, strength, hue
    'Coral':     dict(ground=MILK, dark=NIGHT, clear=.34,
                      first=((.68, .19, 30), (.62, .21, 27)), second=((.82, .10, 36), (.70, .155, 31)),
                      second_dark=((.87, .08, 40), (.80, .12, 34))),
    'Fern':      dict(ground=MILK, dark=NIGHT, clear=.34,
                      first=((.60, .13, 155), (.48, .12, 158)), second=((.80, .10, 152), (.66, .13, 154)),
                      first_dark=((.68, .14, 155), (.57, .13, 158)), second_dark=((.88, .08, 150), (.80, .11, 152))),
    'Plum':      dict(ground=MILK, dark=NIGHT, clear=.34,
                      first=((.48, .16, 325), (.38, .15, 325)), second=((.74, .115, 325), (.60, .15, 325)),
                      first_dark=((.60, .18, 325), (.50, .18, 325)), second_dark=((.83, .09, 325), (.76, .13, 325))),
    'Newsprint': dict(ground=MILK, dark=NIGHT, clear=.34,
                      first=((.30, .006, 270), (.18, .006, 270)), second=((.72, .004, 270), (.56, .006, 270)),
                      first_dark=((1., 0, 0), (.94, .004, 270)), second_dark=((.74, .004, 270), (.66, .006, 270))),
    'Honey':     dict(ground=((.89, .125, 91), (.825, .145, 80)), dark=((.33, .05, 80), (.21, .04, 75)),
                      clear=.50, clear_dark=.32,
                      first=((1., .012, 95), (.985, .03, 92)), second=((.50, .115, 60), (.33, .085, 52)),
                      second_dark=((.92, .12, 90), (.90, .15, 84))),
    'Petal':     dict(ground=((.895, .06, 10), (.83, .093, 8)), dark=((.31, .06, 8), (.20, .05, 8)),
                      clear=.54, clear_dark=.32,
                      first=((1., 0, 0), (.985, .008, 10)), second=((.50, .18, 14), (.31, .14, 14)),
                      second_dark=((.90, .07, 8), (.89, .09, 8))),
    'Lavender':  dict(ground=((.875, .058, 298), (.80, .095, 295)), dark=((.30, .06, 295), (.19, .05, 293)),
                      clear=.54, clear_dark=.32,
                      first=((1., 0, 0), (.985, .008, 298)), second=((.48, .18, 289), (.28, .16, 286)),
                      second_dark=((.88, .07, 298), (.87, .10, 296))),
    'Mint':      dict(ground=((.915, .068, 165), (.845, .093, 168)), dark=((.31, .045, 170), (.20, .035, 170)),
                      clear=.54, clear_dark=.32,
                      first=((1., 0, 0), (.985, .008, 165)), second=((.50, .09, 170), (.31, .07, 172)),
                      second_dark=((.92, .07, 165), (.91, .09, 167))),
}
CRISP = .05                          # how softly the first mark shows through these: its round end is seen whole


# Lines, described by how their bend changes

NODES, WEIGHTS = np.polynomial.legendre.leggauss(8)
NODES, WEIGHTS = (NODES + 1) / 2, WEIGHTS / 2


def follow(bends, lengths, point, heading, per=1):
    """The points and headings along a line whose bend runs evenly from each value to the next."""
    a, b = bends[:-1], bends[1:]
    turned = heading + np.concatenate([[0], np.cumsum((a + b) / 2 * lengths)])
    part = np.arange(1, per + 1) / per
    v = part[:, None] * NODES[None]
    t = turned[:-1, None, None] + lengths[:, None, None] * (
        a[:, None, None] * v + (b - a)[:, None, None] * v * v / 2)
    dx = (np.cos(t) * WEIGHTS).sum(2) * part * lengths[:, None]
    dy = (np.sin(t) * WEIGHTS).sum(2) * part * lengths[:, None]
    starts = np.vstack([[0, 0], np.cumsum(np.stack([dx[:, -1], dy[:, -1]], 1), 0)])
    points = starts[:-1, None] + np.stack([dx, dy], 2) + np.array(point, float)
    headings = turned[:-1, None] + lengths[:, None] * (a[:, None] * part + (b - a)[:, None] * part * part / 2)
    return np.vstack([point, points.reshape(-1, 2)]), np.concatenate([[turned[0]], headings.ravel()])


def calmest(p0, h0, p1, h1, bend0, bend1, n):
    """The line between two points, with given headings and bends at both, whose bend changes least."""
    p0, p1 = np.array(p0, float), np.array(p1, float)
    chord = np.hypot(*(p1 - p0))
    x = np.concatenate([np.full(n + 1, (h1 - h0) / chord), [math.log(chord * 1.1)]])

    def misses(x):
        points, headings = follow(x[:-1], np.full(n, math.exp(x[-1]) / n), p0, h0)
        return np.array([*(points[-1] - p1), headings[-1] - h1, x[n] - bend1, x[0] - bend0])

    def changes(x):
        return np.diff(x[:-1]) * math.sqrt(n) * math.exp(x[-1])

    def slopes(f, x):
        at = f(x)
        return np.stack([(f(x + e) - at) / 1e-6 for e in np.eye(len(x)) * 1e-6], 1), at

    damping = 1e-2
    for _ in range(60):
        J, r = slopes(changes, x)
        K, c = slopes(misses, x)
        system = np.block([[J.T @ J + damping * np.eye(n + 2), K.T], [K, -1e-12 * np.eye(len(c))]])
        step = np.linalg.solve(system, np.concatenate([-J.T @ r, -c]))[:n + 2]

        def merit(z):
            return .5 * (changes(z) ** 2).sum() + 500 * np.abs(misses(z)).sum()

        now, t = merit(x), min(1, .4 / max(abs(step[-1]), 1e-9))
        while t > 1e-3 and merit(x + t * step) > now:
            t *= .5
        x = x + t * step
        damping = max(damping * .3, 1e-9) if t > .4 else min(damping * 3, 10)
        if np.abs(t * step).max() < 1e-8:
            break
    assert np.abs(misses(x)).max() < 1e-6, 'the line does not reach its end'
    return x[:-1], np.full(n, math.exp(x[-1]) / n)


def solve(f, z, reach):
    """Newton's method in small steps."""
    z = np.array(z, float)
    r = f(z)
    for _ in range(80):
        J = np.stack([(f(z + e) - r) / 1e-5 for e in np.eye(len(z)) * 1e-5], 1)
        step = np.linalg.lstsq(J, -r, rcond=None)[0]
        step = step * min(1, 1 / max(np.max(np.abs(step) / reach), 1e-9))
        t = 1.
        while t > .01:
            there = f(z + t * step)
            if np.isfinite(there).all() and np.linalg.norm(there) < np.linalg.norm(r):
                break
            t *= .5
        z = z + t * step
        r = f(z)
        if np.abs(r).max() < 1e-10:
            break
    assert np.abs(r).max() < 1e-6, 'the inner edge does not reach the ball'
    return z


# The mark

def inner_edge(point, heading, s):
    """From the cut down into the hollow, the bend only growing, and over into the ball."""
    n, k, m = 150, 24, 50
    v = np.linspace(0, 1, m + 1)[1:]
    swing = -s['hollow'] + (1 + s['hollow']) * v * v * (3 - 2 * v)

    def line(z):
        length, how, _ = z
        growing = s['inner'] + (s['hollow'] - s['inner']) * np.linspace(0, 1, n + 1) ** math.exp(how)
        bends = np.r_[-growing, np.full(k, -s['hollow']), swing]
        lengths = np.r_[np.full(n, length / n), np.full(k, s['hold'] / k), np.full(m, s['swing'] / m)]
        return bends, lengths

    def misses(z):
        points, headings = follow(*line(z), point, heading)
        on = math.radians(z[2])
        return np.array([*(points[-1] - [math.cos(on), -math.sin(on)]), headings[-1] - (math.pi / 2 - on)])

    z = solve(misses, (2.6, 1.6, 118.), np.array([.5, .3, 12.]))
    return (*line(z), z[2])


def shortened(line, start=0., end=0.):
    """A line without its first and last bit, and its ends as point and heading."""
    along = np.r_[0, np.cumsum(np.hypot(*np.diff(line, axis=0).T))]

    def at(s):
        return np.array([np.interp(s, along, line[:, i]) for i in (0, 1)])

    def end_of(s, side):
        a, b = (at(s), at(s + 1e-3)) if side > 0 else (at(s - 1e-3), at(s))
        return at(s), math.atan2(*(b - a)[::-1])

    kept = line[(along > start) & (along < along[-1] - end)]
    return kept, end_of(start, 1), end_of(along[-1] - end, -1)


def joined(a, b, bend_a, bend_b):
    """One curve from a to b, each a point and a heading."""
    (p, h), (q, g) = a, b
    while g < h:
        g += 2 * math.pi
    while g - h > 2 * math.pi:
        g -= 2 * math.pi
    bends, lengths = calmest(p, h, q, g, bend_a, bend_b, 40)
    return follow(bends, lengths, p, h, 8)[0]


def outline(s=SHAPE, count=2200):
    """The closed outline of one mark, its points at even distances."""
    start, heading = math.radians(s['start']), math.radians(s['heading'])
    leaving = math.atan2(math.cos(start), math.sin(start))
    while leaving > heading:
        leaving -= 2 * math.pi
    ball = (math.cos(start), -math.sin(start))
    bends, lengths = calmest(ball, leaving, s['tip'], heading, 1., s['end_bend'], 90)
    back = follow(bends, lengths, ball, leaving, 10)[0]

    down, home = math.radians(90 + s['slant']), heading + math.pi - math.radians(s['taper'])
    foot = np.array(s['tip'], float) + s['cut'] * np.array([math.cos(down), math.sin(down)])
    inner_bends, inner_lengths, landing = inner_edge(foot, home, s)
    inner = follow(inner_bends, inner_lengths, foot, home, 10)[0]

    back, _, back_end = shortened(back, end=s['end'])
    inner, inner_start, _ = shortened(inner, start=s['end'])
    end = joined(back_end, inner_start, float(bends[-1]), float(inner_bends[0]))
    around = np.radians(np.linspace(landing, s['start'], 1600))
    ball = np.stack([np.cos(around), -np.sin(around)], 1)

    line = np.vstack([inner, ball, back, end])
    closed = np.vstack([line, line[:1]])
    steps = np.hypot(*np.diff(closed, axis=0).T)
    closed = closed[np.r_[True, steps > 1e-9]]
    along = np.r_[0, np.cumsum(np.hypot(*np.diff(closed, axis=0).T))]
    even = np.linspace(0, along[-1], count, endpoint=False)
    return np.stack([np.interp(even, along, closed[:, i]) for i in (0, 1)], 1)


def balance(line):
    """The centre of an outline's area."""
    x, y = line.T
    x1, y1 = np.roll(x, -1), np.roll(y, -1)
    c = x * y1 - x1 * y
    return np.array([((x + x1) * c).sum(), ((y + y1) * c).sum()]) / (3 * c.sum())


def placed(line):
    """Both marks on the canvas, moved a little towards where the eye sees their middle."""
    ball = HEIGHT / np.ptp(line[:, 1])
    middle = (line.max(0) + line.min(0)) / 2
    lean = np.round(-.3 * (balance(line) - middle) * ball)
    one = (line - middle) * ball + SIZE / 2 + lean
    return one - [STEP / 2, 0], one + [STEP / 2, 0]


# The document

def path(line, piece=8):
    """An outline as short curves that share their headings."""
    closed = np.vstack([line, line[:1]])
    along = np.r_[0, np.cumsum(np.hypot(*np.diff(closed, axis=0).T))]
    total = along[-1]
    n = int(total / piece)

    def at(s):
        return np.stack([np.interp(s % total, along, closed[:, i]) for i in (0, 1)], 1)

    s = np.linspace(0, total, n, endpoint=False)
    p, d, h = at(s), (at(s + .6) - at(s - .6)) / 1.2, total / n
    out = ['M%.3f %.3f' % tuple(p[0])]
    for i in range(n):
        j = (i + 1) % n
        out.append('C%.3f %.3f %.3f %.3f %.3f %.3f' % (*(p[i] + d[i] * h / 3), *(p[j] - d[j] * h / 3), *p[j]))
    return ' '.join(out) + ' Z'


def p3(lightness, chroma, hue):
    """An OKLCH colour as Icon Composer writes Display P3."""
    a, b = chroma * math.cos(math.radians(hue)), chroma * math.sin(math.radians(hue))
    lms = np.array([lightness + .3963377774 * a + .2158037573 * b,
                    lightness - .1055613458 * a - .0638541728 * b,
                    lightness - .0894841775 * a - 1.2914855480 * b]) ** 3
    srgb = np.array([[4.0767416621, -3.3077115913, .2309699292],
                     [-1.2684380046, 2.6097574011, -.3413193965],
                     [-.0041960863, -.7034186147, 1.7076147010]]) @ lms
    wide = np.array([[.8224621, .1775380, 0], [.0331941, .9668058, 0], [.0170827, .0723974, .9105199]]) @ srgb
    v = np.where(wide <= .0031308, wide * 12.92, 1.055 * np.maximum(wide, 0) ** (1 / 2.4) - .055)
    return 'display-p3:' + ','.join('%.5f' % x for x in (*np.clip(v, 0, 1), 1))


def tone(colour):
    """The hue of a Display P3 colour in OKLCH, and how strong it is."""
    c = np.array(colour, float)
    c = np.where(c <= .04045, c / 12.92, ((c + .055) / 1.055) ** 2.4)
    c = np.array([[1.2249402, -.2249404, 0], [-.0420569, 1.0420571, 0], [-.0196376, -.0786361, 1.0982735]]) @ c
    lms = np.cbrt(np.array([[.4122214708, .5363325363, .0514459929], [.2119034982, .6806995451, .1073969566],
                            [.0883024619, .2817188376, .6299787005]]) @ c)
    a, b = np.array([[1.9779984951, -2.4285922050, .4505937099], [.0259040371, .7827717662, -.8086757660]]) @ lms
    return math.degrees(math.atan2(b, a)) % 360, math.hypot(a, b)


def gradient(top, foot):
    return {'linear-gradient': [top, foot], 'orientation': {'start': {'x': .5, 'y': 0}, 'stop': {'x': .5, 'y': 1}}}


def colours(name):
    """What each part of an icon is painted with, in the light look and, where it is another, the dark one."""
    if name in PAIRS:
        pair = PAIRS[name]

        def painted(part):
            return part and gradient(*[p3(*c) for c in part])

        return dict({part: (painted(pair[part]), painted(pair.get(part + '_dark'))) for part in ('first', 'second')},
                    ground=(painted(pair['ground']), painted(pair['dark'])),
                    clear=(pair['clear'], pair.get('clear_dark')), frost=CRISP)
    light, dark = GROUNDS[name]
    hue, strength = tone(light[0])
    tint = min(1.15, strength / tone(GROUNDS['Sage'][0][0])[1])  # grey glass on a grey ground, never loud

    def filled(ground):
        return gradient(*['display-p3:%.5f,%.5f,%.5f,1.00000' % c for c in ground])

    def breath(mark):
        return gradient(*[p3(l, c * tint, hue) for l, c in mark]), None

    return dict(ground=(filled(light), filled(dark)), first=breath(WHITE), second=breath(GLASS), clear=(CLEAR, None),
                frost=FROST)


def write(folder, line, name='Sage'):
    shutil.rmtree(folder, ignore_errors=True)
    os.makedirs(folder + '/Assets')
    paint = colours(name)

    def looks(light, dark):
        return [{'value': light}] + ([{'appearance': 'dark', 'value': dark}] if dark else [])

    def glass(clear):
        return {'enabled': clear > 0, 'value': clear}

    def group(name, outline, fills, single, clear, clear_dark=None, **frost):
        with open(folder + '/Assets/%s.svg' % name, 'w') as f:
            f.write('<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">'
                    '<path d="%s" fill="#000"/></svg>\n' % path(outline))
        fills = looks(*fills) + [{'appearance': 'tinted', 'value': {'solid': p3(single, 0, 0)}}]
        through = ({'translucency-specializations': looks(glass(clear), glass(clear_dark))} if clear_dark
                   else {'translucency': glass(clear)})
        return {'name': name, 'layers': [{'image-name': name + '.svg', 'name': name, 'fill-specializations': fills}],
                'specular': 'inside', **through, **frost}

    first, second = placed(line)
    document = {'color-space-for-untagged-svg-colors': 'display-p3',
                'features': ['refractivity'],
                'fill-specializations': looks(*paint['ground']),
                'groups': [group('Second', second, paint['second'], SINGLE[1], *paint['clear'],
                                 **{'blur-material': paint['frost'], 'refractivity': {'enabled': True, **BEND}}),
                           group('First', first, paint['first'], SINGLE[0], 0)],
                'supported-platforms': {'squares': 'shared'}}
    with open(folder + '/icon.json', 'w') as f:
        json.dump(document, f, indent=2)


# The app

APP = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'Cue')
ICTOOL = '/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool'


def picture(icon, file, look):
    """What the system draws of an icon, at the picker's 72 points."""
    subprocess.run([ICTOOL, icon, '--export-image', '--output-file', file, '--platform', 'iOS', '--rendition', look,
                    '--width', '72', '--height', '72', '--scale', '3'], check=True, stdout=subprocess.DEVNULL)


def write_all(line):
    """Every icon the app offers. Sage is the app's own, the others are the alternates of `AppIconChoice`."""
    for name in [*GROUNDS, *PAIRS]:
        icon = APP + ('/AppIcon.icon' if name == 'Sage' else '/AppIcons/AppIcon-%s.icon' % name)
        write(icon, line, name)
        for look, file in (('Default', 'light.png'), ('Dark', 'dark.png')):
            picture(icon, APP + '/Assets.xcassets/AppIconPreview-%s.imageset/%s' % (name, file), look)


if __name__ == '__main__':
    np.seterr(all='ignore')
    if len(sys.argv) > 1:
        write(sys.argv[1], outline(), *sys.argv[2:3])
    else:
        write_all(outline())
