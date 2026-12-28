#!/usr/bin/env python3
"""Draws Ask AI's star as two symbols of our own, in line (`ask`) and solid (`ask.fill`), for the asset catalog.

The tabs are in line at rest and solid while showing (user, 2026-12-25, of five ways to tell them apart: "我其实喜欢第五种
方案…那个 AI 的话，它还是实心的"), and the system's own `sparkle` comes solid only. So the star is drawn here a second time,
after it: as wide as the system's at every weight, its waist a little fuller for the hollow to be more than a slit, and
its line as heavy as that of the stack and the grid beside it.

Written as Apple's variable template (v3.0) with three masters at the small scale, from which the system makes every
weight and size. Run from the project's folder; needs numpy:

    python3 tools/ask_symbol.py
"""
import json
import os
import sys

import numpy as np

# The capitals' height in the template at 100 pt, and where each master stands in it, by the middle of the symbol.
CAP = 70.459
PLACES = {'Ultralight': 539.9, 'Regular': 1450.4, 'Black': 2912.1}
SIDE = 7.9

# Half the star's width, how far its waist reaches (a share of that), the taper of its arms in degrees, and the radius
# of its tips, the line's weight and the radius of the hollow's points: measured off the system's at each weight.
MASTERS = {
    'Ultralight': (37.25, .48, 9, 2.2, 2.2, .6),
    'Regular': (37.25, .48, 9, 3.1, 7.0, 1.3),
    'Black': (42.7, .48, 9, 5.4, 14.1, 1.7),
}


def bezier(p, t):
    t = t[:, None]
    a, b, c, d = map(np.asarray, p)
    return (1 - t)**3 * a + 3 * (1 - t)**2 * t * b + 3 * (1 - t) * t * t * c + t**3 * d


def slope(p, t):
    t = t[:, None]
    a, b, c, d = map(np.asarray, p)
    return 3 * (1 - t)**2 * (b - a) + 6 * (1 - t) * t * (c - b) + 3 * t * t * (d - c)


def edge(half, waist, taper, tip):
    """One side of the star, from the end of the upper tip to the end of the right one: a single cubic."""
    a = np.radians(taper)
    start = np.array([tip * np.cos(a), half - tip + tip * np.sin(a)])
    middle = waist * half / 2**.5
    handle = (start.sum() - (8 * middle - start.sum()) / 3) / (np.cos(a) - np.sin(a))
    control = start + handle * np.array([np.sin(a), -np.cos(a)])
    return start, control, control[::-1], start[::-1]


def arc(centre, radius, start, end):
    """A part of a circle as a cubic, its angles from the upright, clockwise."""
    k = 4 / 3 * np.tan((end - start) / 4) * radius
    point = lambda a: centre + radius * np.array([np.sin(a), np.cos(a)])
    along = lambda a: np.array([np.cos(a), -np.sin(a)])
    return [point(start), point(start) + k * along(start), point(end) - k * along(end), point(end)]


def mirrored(cubic):
    return [p[::-1] for p in cubic[::-1]]


def outline(half, waist, taper, tip, *_):
    """A quarter of the star's outside: half the upper tip, the side, half the right tip."""
    side = [np.asarray(p) for p in edge(half, waist, taper, tip)]
    top = arc(np.array([0, half - tip]), tip, 0, np.pi / 2 - np.radians(taper))
    return [top, side, mirrored(top)]


def hollow(half, waist, taper, tip, line, point):
    """A quarter of its hollow: the same side moved in by the line's weight, with round points where two sides meet."""
    p = edge(half, waist, taper, tip)
    start = np.asarray(p[0])
    ahead = np.array([np.sin(np.radians(taper)), -np.cos(np.radians(taper))])
    # The side run on past the tip in a straight line, so that what is moved in reaches the axis.
    run = np.array([start - ahead * k for k in np.linspace(half * 3, 0, 6000)[:-1]])
    t = np.linspace(0, .5, 8000)
    side = np.r_[run, bezier(p, t)]
    d = np.r_[np.tile(ahead, (len(run), 1)), slope(p, t)]
    d /= np.hypot(*d.T)[:, None]
    normal = np.c_[d[:, 1], -d[:, 0]]
    normal *= np.sign((normal * -side).sum(1))[:, None]
    moved = side + normal * line
    moved = moved[np.argmax(moved[:, 0] >= 0):]
    low, high = 0, moved[0, 1]
    for _ in range(80):
        centre = (low + high) / 2
        if np.hypot(moved[:, 0], moved[:, 1] - centre).min() >= point:
            low = centre
        else:
            high = centre
    touch = np.argmin(np.hypot(moved[:, 0], moved[:, 1] - low))
    a = np.arctan2(moved[touch][0], moved[touch][1] - low)
    top = arc(np.array([0, low]), point, 0, a)
    start = top[-1]
    # From there to the diagonal one cubic, its two handles tried until it lies on the moved side.
    end = np.array([moved[-1].mean()] * 2)
    leaving, arriving = np.array([np.cos(a), -np.sin(a)]), np.array([1, -1]) / 2**.5
    rest, length, steps = moved[touch:], np.hypot(*(end - start)), np.linspace(0, 1, 120)
    best = None
    for first in np.linspace(.05, 1.1, 43) * length:
        for second in np.linspace(.05, 1.1, 43) * length:
            curve = bezier([start, start + first * leaving, end - second * arriving, end], steps)
            off = max(np.hypot(rest[:, 0] - x, rest[:, 1] - y).min() for x, y in curve[4:-4:8])
            if best is None or off < best[0]:
                best = off, first, second
    _, first, second = best
    cubic = [start, start + first * leaving, end - second * arriving, end]
    return [top, cubic, mirrored(cubic), mirrored(top)]


def whole(quarter, backwards=False):
    """All four quarters, one after another; the hollow backwards, for it to be cut out."""
    cubics = []
    for _ in range(4):
        cubics += quarter
        quarter = [[np.array([p[1], -p[0]]) for p in cubic] for cubic in quarter]
    return [cubic[::-1] for cubic in cubics[::-1]] if backwards else cubics


def path(cubics, middle):
    """As SVG, whose y runs down, centred on the middle of the capitals."""
    at = lambda p: '%.4f %.4f' % (p[0] + middle, -p[1] - CAP / 2)
    return 'M' + at(cubics[0][0]) + ''.join('C%s %s %s' % tuple(map(at, c[1:])) for c in cubics) + 'Z'


def template(solid):
    guides, symbols = [], []
    for weight, shape in MASTERS.items():
        middle = shape[0] + SIDE
        left = PLACES[weight] - middle
        drawn = path(whole(outline(*shape)), middle)
        if not solid:
            drawn += path(whole(hollow(*shape), backwards=True), middle)
        for name, x in (('left', left), ('right', left + 2 * middle)):
            guides.append(f'<line id="{name}-margin-{weight}-S" style="fill:none;stroke:#00AEEF;stroke-width:0.5;'
                          f'opacity:1.0;" x1="{x:.3f}" x2="{x:.3f}" y1="600.785" y2="720.121"/>')
        symbols.append(f'<g id="{weight}-S" transform="matrix(1 0 0 1 {left:.3f} 696)"><path d="{drawn}"/></g>')
    lines = ''.join(
        f'<line id="{name}-{scale}" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" x1="263" x2="3036" '
        f'y1="{y}" y2="{y}"/>'
        for scale, base in (('S', 696), ('M', 1126), ('L', 1556))
        for name, y in (('Baseline', base), ('Capline', round(base - CAP, 3))))
    text = 'style="stroke:none;fill:black;font-family:sans-serif;font-size:13;text-anchor:end;"'
    return '\n'.join([
        '<?xml version="1.0" encoding="UTF-8"?>',
        '<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd">',
        '<svg version="1.1" xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
        'width="3300" height="2200">',
        '<g id="Notes">',
        '<rect height="2200" id="artboard" style="fill:white;opacity:1" width="3300" x="0" y="0"/>',
        f'<text id="template-version" {text} transform="matrix(1 0 0 1 3036 1933)">Template v.3.0</text>',
        f'<text id="descriptive-name" {text} transform="matrix(1 0 0 1 3036 1951)">Ask AI, after the system\'s '
        'sparkle</text>',
        '</g>', '<g id="Guides">', lines, *guides, '</g>', '<g id="Symbols">', *symbols[::-1], '</g>', '</svg>', ''])


def write(catalog):
    for name, solid in (('ask', False), ('ask.fill', True)):
        folder = os.path.join(catalog, name + '.symbolset')
        os.makedirs(folder, exist_ok=True)
        with open(os.path.join(folder, name + '.svg'), 'w') as file:
            file.write(template(solid))
        with open(os.path.join(folder, 'Contents.json'), 'w') as file:
            json.dump({'info': {'author': 'xcode', 'version': 1},
                       'symbols': [{'filename': name + '.svg', 'idiom': 'universal'}]}, file, indent=2)


if __name__ == '__main__':
    write(sys.argv[1] if len(sys.argv) > 1 else 'Cue/Assets.xcassets')
