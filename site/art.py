"""Inline SVG artwork for the AFM Studio site: eight diagrams (each with a wide and a phone layout),
the social card, the ry-ops mark and the line icons.

Every diagram shows something the repository states or captured, with the same names and numbers:

- surfaces:  the four ways in (app, afm CLI, Claude over MCP, the local API) around one model (hero)
- handoff:   Claude hands a file to afm_summarize by path; a key file is refused
- prose:     an email becomes typed JSON, each field lit where it came from (scripts/make-visuals.py)
- long:      a message too long for the 4,096-token context is read in parts, with a progress card
- bench:     afm bench on an Apple M1, every bar at its real speed (scripts/make-visuals.py)
- terminal:  three real afm runs replayed (scripts/make-visuals.py)
- guards:    the API's four guards, each stopping the request it exists for
- switchboard: what leaves your Mac, one switch per README row (site.js makes it interactive)

Colours come from the page's CSS variables (style.css), so the art follows light and dark mode.
The default styles are each diagram's last frame: with reduced motion, the pause button or a still
render (the social card, the previews), every outcome is on screen. Animation only ever starts
from blank and ends on that frame. Keyframes are generated here (Timeline) and collected by css(),
which build.py adds to the page's stylesheet. AFM's own mark is the glow that circles the model
chip: the family palette, plus the four colours of the README's own animations.
"""

from __future__ import annotations

import importlib.util
import re
import textwrap
from html import escape
from pathlib import Path

HERE = Path(__file__).resolve().parent
MONO_ADV = 0.6  # JetBrains Mono advance width, in em


def _visuals():
    """scripts/make-visuals.py, which holds the numbers and output captured from real afm runs."""
    spec = importlib.util.spec_from_file_location("make_visuals", HERE.parent / "scripts" / "make-visuals.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


V = _visuals()

# --- animation ---------------------------------------------------------------------------------

_RULES: list[str] = []


class Timeline:
    """Keyframes for one looping diagram. Times are seconds into the loop.

    show() returns a class that keeps an element hidden until `on`, optionally sliding in from
    (dx, dy), visible until `off`, then fading before the loop restarts. Outside the animation
    (reduced motion, paused, still render) the element simply sits at its final place."""

    def __init__(self, prefix: str, loop: float):
        self.prefix, self.loop, self.n = prefix, loop, 0

    def _p(self, t: float) -> str:
        return f"{max(0.0, min(100.0, 100 * t / self.loop)):.2f}".rstrip("0").rstrip(".") + "%"

    def _add(self, frames: str, extra: str = "") -> str:
        self.n += 1
        name = f"{self.prefix}{self.n}"
        _RULES.append(
            f".art .{name}{{{extra}animation:{name} {self.loop:g}s linear infinite both}}"
            f"@keyframes {name}{{{frames}}}"
        )
        return name

    def show(self, on: float, off: float | None = None, dx: float = 0, dy: float = 0, fade: float = 0.3) -> str:
        off = self.loop - 0.6 if off is None else off
        start = f"translate({dx:g}px,{dy:g}px)" if dx or dy else "none"
        return self._add(
            f"0%,{self._p(on)}{{opacity:0;transform:{start}}}"
            f"{self._p(on + fade)},{self._p(off)}{{opacity:1;transform:none}}"
            f"{self._p(off + 0.4)},100%{{opacity:0;transform:none}}"
        )

    def sweep(self, stops: list[tuple[float, float, float]]) -> str:
        """Visible only while moving through (time, dx, dy) stops, then gone (a packet)."""
        t0, t1 = stops[0][0], stops[-1][0]
        frames = [f"0%,{self._p(t0 - 0.01)}{{opacity:0;transform:translate({stops[0][1]:g}px,{stops[0][2]:g}px)}}"]
        frames += [f"{self._p(t)}{{opacity:1;transform:translate({x:g}px,{y:g}px)}}" for t, x, y in stops]
        frames.append(f"{self._p(t1 + 0.2)},100%{{opacity:0;transform:translate({stops[-1][1]:g}px,{stops[-1][2]:g}px)}}")
        return self._add("".join(frames))

    def draw(self, on: float, dur: float, off: float | None = None) -> str:
        """Draw a path (pathLength=100) from its start, hold it, then fade before the loop restarts."""
        off = self.loop - 0.6 if off is None else off
        return self._add(
            f"0%,{self._p(on)}{{stroke-dashoffset:100;opacity:1}}"
            f"{self._p(on + dur)},{self._p(off)}{{stroke-dashoffset:0;opacity:1}}"
            f"{self._p(off + 0.4)},100%{{stroke-dashoffset:0;opacity:0}}"
        )

    def grow(self, on: float, dur: float, off: float | None = None) -> str:
        """Grow a bar from its left edge between on and on + dur, at a constant rate."""
        off = self.loop - 0.6 if off is None else off
        return self._add(
            f"0%,{self._p(on)}{{transform:scaleX(0);opacity:1}}"
            f"{self._p(on + dur)},{self._p(off)}{{transform:scaleX(1);opacity:1}}"
            f"{self._p(off + 0.4)},100%{{transform:scaleX(1);opacity:0}}",
            "transform-box:fill-box;transform-origin:0 50%;",
        )

    def flash(self, on: float, off: float, prop: str, color: str, rest: str) -> str:
        """Hold a property at `color` between on and off, `rest` otherwise (for highlights)."""
        return self._add(
            f"0%,{self._p(on - 0.05)},{self._p(off + 0.05)},100%{{{prop}:{rest}}}"
            f"{self._p(on)},{self._p(off)}{{{prop}:{color}}}"
        )


def css() -> str:
    """Every diagram's keyframes, for the page's stylesheet. Call after drawing the art."""
    body = "".join(dict.fromkeys(_RULES))
    return f"@media (prefers-reduced-motion:no-preference){{{body}}}"


def route(points: list[tuple[float, float]], t0: float, speed: float = 220) -> list[tuple[float, float, float]]:
    """(time, dx, dy) stops along a polyline at a constant speed, as offsets from its first point."""
    x0, y0 = points[0]
    stops, t = [(t0, 0.0, 0.0)], t0
    for (ax, ay), (bx, by) in zip(points, points[1:]):
        t += (abs(bx - ax) + abs(by - ay)) / speed
        stops.append((round(t, 3), bx - x0, by - y0))
    return stops


def packet(tl: Timeline, points: list[tuple[float, float]], t0: float, speed: float = 220, r_: float = 4.5, cls: str = "pkt") -> str:
    x, y = points[0]
    return f'<circle class="{cls} {tl.sweep(route(points, t0, speed))}" cx="{x:g}" cy="{y:g}" r="{r_:g}"/>'


def poly(points: list[tuple[float, float]]) -> str:
    return "M" + " L".join(f"{x:g} {y:g}" for x, y in points)


def arrival(points: list[tuple[float, float]], t0: float, speed: float = 220) -> float:
    return route(points, t0, speed)[-1][0]


# --- drawing helpers -----------------------------------------------------------------------------


def t(x: float, y: float, s: str, cls: str = "", size: float = 14, anchor: str = "", weight: int = 0, extra: str = "") -> str:
    a = f' text-anchor="{anchor}"' if anchor else ""
    w = f";font-weight:{weight}" if weight else ""
    c = f' class="{cls}"' if cls else ""
    return f'<text x="{x:g}" y="{y:g}"{c}{a}{extra} style="font-size:{size:g}px{w}">{escape(s)}</text>'


def r(x: float, y: float, w: float, h: float, cls: str, rx: float = 0, extra: str = "") -> str:
    rr = f' rx="{rx:g}"' if rx else ""
    return f'<rect class="{cls}" x="{x:g}" y="{y:g}" width="{w:g}" height="{h:g}"{rr}{extra}/>'


def g(cls: str, body: str) -> str:
    return f'<g class="{cls}">{body}</g>' if cls else body


def label(x: float, y: float, s: str, size: float = 11, anchor: str = "") -> str:
    return t(x, y, s.upper(), "mono dim", size, anchor, extra=' letter-spacing=".08em"')


def mono_w(s: str, size: float) -> float:
    return len(s) * size * MONO_ADV


def tag(x: float, y: float, s: str, cls: str, size: float = 10.5) -> str:
    """A small rounded tag; (x, y) is its left edge and vertical centre."""
    w, h = mono_w(s, size) + size * 1.2, size * 1.9
    return (
        f'<g class="tag {cls}"><rect x="{x:g}" y="{y - h / 2:g}" width="{w:g}" height="{h:g}" rx="{h / 2:g}"/>'
        f'<text x="{x + w / 2:g}" y="{y + size * 0.36:g}" text-anchor="middle" style="font-size:{size:g}px">{escape(s)}</text></g>'
    )


def dots(w: int, h: int, pid: str) -> str:
    return (
        f'<defs><pattern id="{pid}" width="16" height="16" patternUnits="userSpaceOnUse">'
        '<circle cx="1" cy="1" r="1" style="fill:var(--rule)"/></pattern></defs>'
        f'<rect width="{w}" height="{h}" fill="url(#{pid})"/>'
    )


def svg(w: int, h: int, cls: str, title: str, desc: str, ids: str, body: str) -> str:
    return (
        f'<svg class="art {cls}" viewBox="0 0 {w} {h}" role="img" aria-labelledby="{ids}-t {ids}-d" '
        f'xmlns="http://www.w3.org/2000/svg"><title id="{ids}-t">{escape(title)}</title>'
        f'<desc id="{ids}-d">{escape(desc)}</desc>{body}</svg>'
    )


def check(x: float, y: float, cls: str = "okline") -> str:
    return f'<path class="{cls}" d="M{x - 5:g} {y:g}l3.5 3.5 7-7.5"/>'


def cross(x: float, y: float) -> str:
    return f'<path class="noline" d="M{x - 4:g} {y - 4:g}l8 8M{x + 4:g} {y - 4:g}l-8 8"/>'


def lock(x: float, y: float) -> str:
    return (
        f'<g class="lockico" transform="translate({x:g} {y:g})">'
        '<rect x="-5" y="-1" width="10" height="8" rx="1.5"/><path d="M-3 -1v-3a3 3 0 0 1 6 0v3"/></g>'
    )


def glow(gid: str) -> str:
    """AFM's mark: the four colours of the README's animations, as one gradient."""
    stops = "".join(f'<stop offset="{o}" class="g{i}"/>' for i, o in enumerate(("0", ".35", ".7", "1"), 1))
    return f'<defs><linearGradient id="{gid}" x1="0" y1="0" x2="1" y2="1">{stops}</linearGradient></defs>'


def chip(x: float, y: float, w: float, h: float, gid: str, lines: list[tuple[str, str, float, int]], tl: Timeline | None = None, pulses: list[tuple[float, float]] = ()) -> str:
    """The on-device model: a card ringed by the glow, with a light that circles its edge."""
    o = [glow(gid), r(x, y, w, h, "chipbox", 16, f' style="stroke:url(#{gid})"')]
    if tl is not None:
        for on, off in pulses:
            o.append(r(x - 5, y - 5, w + 10, h + 10, "pulse " + tl.flash(on, off, "opacity", "1", "0"), 20, f' style="stroke:url(#{gid})"'))
    o.append(r(x, y, w, h, "orbit", 16, ' pathLength="100"'))
    lh = h / (len(lines) + 1)
    for i, (s, cls, size, weight) in enumerate(lines, 1):
        o.append(t(x + w / 2, y + i * lh + size * 0.34, s, cls, size, "middle", weight))
    return "".join(o)


# --- 1. four ways in, one model (hero) ---------------------------------------------------------------

SURF_TITLE = "Four ways in to the same on-device model, all on your Mac"
SURF_ALT = (
    "Inside a box that stands for your Mac sits Apple's on-device model: about 3 billion parameters and a 4,096-token "
    "context. Four things reach it in turn. The AFM Studio menu bar summarizes the clipboard into a short summary of at "
    "most 5 bullets or 3 sentences. The afm CLI asks what 17.5% of 2,340 is; the model calls the calculator tool "
    "(17.5 * 2340 / 100) and answers 409.5 in 2.10 seconds. Claude calls afm_summarize with the path ~/notes/meeting.txt "
    "and gets back only the summary, so the file never enters Claude's context. A program posts to /v1/chat/completions "
    "on 127.0.0.1:11535 with the model apple-foundation-model and gets a streamed reply. Nothing crosses the edge of the "
    "Mac: what you send the model stays there, and it works offline."
)


def _surface(key: str, x: float, y: float, w: float, tl: Timeline, at: float) -> str:
    """One way in, as a card. Its reply appears at `at`."""
    o = [r(x, y, w, 140, "card")]
    L = lambda s: label(x + 16, y + 24, s, 10.5)  # noqa: E731
    if key == "app":
        o.append(L("AFM Studio · menu bar"))
        o.append(t(x + 16, y + 54, "Summarize the clipboard", "serif", 16))
        bars = "".join(r(x + 16, y + 94 + i * 10, wd, 5, "line", 2.5) for i, wd in enumerate((w * 0.7, w * 0.58, w * 0.64)))
        o.append(g(tl.show(at, dx=-10), t(x + 16, y + 84, "› short summary", "mono acc", 11.5, weight=600) + bars
                   + t(x + 16, y + 130, "at most 5 bullets or 3 sentences", "mono dim", 10)))
    elif key == "cli":
        o.append(L("afm CLI · terminal"))
        o.append(t(x + 16, y + 50, "$ afm --tool calculator", "mono", 11.5, weight=600))
        o.append(t(x + 16, y + 67, '  "What is 17.5% of 2,340?"', "mono", 11.5))
        o.append(g(tl.show(at - 0.5, dx=-10), t(x + 16, y + 90, "⚙ calculator(17.5 * 2340 / 100)", "mono warnf", 10.5)))
        o.append(g(tl.show(at, dx=-10), t(x + 16, y + 115, "409.5", "mono", 19, weight=700)
                   + t(x + 16, y + 131, "2.10s · 17 in · 6 out", "mono dim", 10.5)))
    elif key == "mcp":
        o.append(L("Claude · MCP server"))
        o.append(t(x + 16, y + 50, "afm_summarize", "mono", 12.5, weight=700))
        o.append(t(x + 16, y + 68, '{ "path": "~/notes/meeting.txt" }', "mono dim", 11))
        o.append(g(tl.show(at, dx=-10), t(x + 16, y + 94, "› the summary goes back to Claude", "mono acc", 11, weight=600)
                   + t(x + 16, y + 114, "The file never enters Claude's context.", "dim", 11.5)
                   + t(x + 16, y + 131, "long inputs are chunked", "mono dim", 10)))
    else:
        o.append(L("OpenAI-compatible API"))
        o.append(t(x + 16, y + 50, "POST /v1/chat/completions", "mono", 12, weight=700))
        o.append(t(x + 16, y + 67, "127.0.0.1:11535", "mono dim", 11))
        o.append(g(tl.show(at, dx=-10), t(x + 16, y + 94, "› streamed reply", "mono acc", 11.5, weight=600)
                   + t(x + 16, y + 114, "model: apple-foundation-model", "mono dim", 10.5)
                   + t(x + 16, y + 131, "stream · json_schema", "mono dim", 10)))
    return "".join(o)


SURF_ORDER = ["app", "cli", "mcp", "api"]
SURF_T = {"app": 0.6, "cli": 4.2, "mcp": 7.8, "api": 11.4}
CHIP_LINES = [
    ("ON-DEVICE MODEL", "mono acc", 10.5, 600),
    ("Apple's foundation model", "", 16, 700),
    ("about 3B parameters", "mono dim", 11, 0),
    ("4,096-token context", "mono dim", 11, 0),
]


def surfaces_wide() -> str:
    W, H = 960, 590
    tl = Timeline("su", 18)
    o = [dots(W, H, "su-dots")]
    o.append(label(32, 40, "Your Mac · Apple silicon · macOS 27.1 or later"))
    o.append(r(16, 54, 928, 474, "mac", 24))
    cx, cy, cw, ch = 360, 236, 240, 124
    wires = {
        "app": [(330, 154), (346, 154), (346, 270), (cx, 270)],
        "cli": [(330, 430), (346, 430), (346, 326), (cx, 326)],
        "mcp": [(630, 154), (614, 154), (614, 270), (cx + cw, 270)],
        "api": [(630, 430), (614, 430), (614, 326), (cx + cw, 326)],
    }
    pos = {"app": (40, 84), "cli": (40, 360), "mcp": (630, 84), "api": (630, 360)}
    for k, pts in wires.items():
        o.append(f'<path class="wire" d="{poly(pts)}"/>')
    pulses = []
    for k in SURF_ORDER:
        x, y = pos[k]
        t0 = SURF_T[k]
        a = arrival(wires[k], t0)
        pulses.append((a, a + 0.6))
        o.append(r(x, y, 290, 140, "hilite " + tl.flash(t0 - 0.3, a + 1.6, "opacity", "1", "0"), 0))
        o.append(_surface(k, x, y, 290, tl, a + 1.3))
        o.append(packet(tl, wires[k], t0))
        o.append(packet(tl, wires[k][::-1], a + 0.7))
    o.append(chip(cx, cy, cw, ch, "su-glow", CHIP_LINES, tl, pulses))
    # The edge of the Mac: the model's line stops there.
    o.append('<path class="hair dash" d="M480 360V548"/>')
    o.append(cross(480, 528))
    o.append(tag(492, 470, "works offline", "rw"))
    o.append(t(480, 574, "What you send the model stays on your Mac.", "mono dim", 12, "middle"))
    return svg(W, H, "wide", SURF_TITLE, SURF_ALT, "su", "".join(o))


def surfaces_narrow() -> str:
    W, H = 340, 858
    tl = Timeline("sn", 18)
    o = [dots(W, H, "sn-dots")]
    o.append(label(10, 20, "Your Mac · Apple silicon", 10))
    o.append(r(2, 30, 336, 784, "mac", 18))
    cx, cy, cw, ch = 48, 46, 274, 104
    ys = {k: 172 + i * 154 for i, k in enumerate(SURF_ORDER)}
    pulses = []
    for i, k in enumerate(SURF_ORDER):
        rail = 14 + i * 0  # one rail on the left
        pts = [(cx, 98), (rail, 98), (rail, ys[k] + 70), (30, ys[k] + 70)]
        o.append(f'<path class="wire" d="{poly(pts)}"/>')
    for k in SURF_ORDER:
        pts = [(30, ys[k] + 70), (14, ys[k] + 70), (14, 98), (cx, 98)]
        t0 = SURF_T[k]
        a = arrival(pts, t0, 300)
        pulses.append((a, a + 0.6))
        o.append(r(30, ys[k], 300, 140, "hilite " + tl.flash(t0 - 0.3, a + 1.6, "opacity", "1", "0")))
        o.append(_surface(k, 30, ys[k], 300, tl, a + 1.3))
        o.append(packet(tl, pts, t0, 300))
        o.append(packet(tl, pts[::-1], a + 0.7, 300))
    o.append(chip(cx, cy, cw, ch, "sn-glow", CHIP_LINES, tl, pulses))
    o.append('<path class="hair dash" d="M170 790V832"/>')
    o.append(cross(170, 814))
    o.append(t(170, 850, "What you send the model stays on your Mac.", "mono dim", 10.5, "middle"))
    return svg(W, H, "narrow", SURF_TITLE, SURF_ALT, "sn", "".join(o))


# --- 2. Claude hands a file over by path -----------------------------------------------------------

HAND_TITLE = "Claude hands a file to the on-device model by path"
HAND_ALT = (
    "Claude calls afm_summarize with the path ~/notes/meeting.txt. The afm MCP server reads the file on the Mac, splits "
    "it into parts that fit the context, has the on-device model summarize each part and then the summaries, and "
    "returns one summary. Only that summary enters Claude's context. A second call asks for ~/.ssh/id_ed25519 and is "
    "refused, because key and credential files are always refused, wherever they are."
)
HAND_STEPS = [
    "reads the file on this Mac",
    "splits it into parts that fit",
    "summarizes each part",
    "then summarizes the summaries",
    "returns one summary",
]


def _pages(x: float, y: float) -> str:
    o = []
    for i in (2, 1, 0):
        o.append(r(x + i * 7, y + i * 7, 74, 92, "page", 4))
    for k in range(6):
        o.append(r(x + 10, y + 16 + k * 11, 54 - (k % 3) * 9, 4, "line", 2))
    return "".join(o)


def handoff_wide() -> str:
    W, H = 960, 430
    tl = Timeline("ho", 16)
    o = [dots(W, H, "ho-dots")]
    # Claude
    o.append(label(32, 40, "Claude"))
    o.append(r(32, 54, 260, 250, "card"))
    o.append(r(48, 70, 228, 70, "bubble", 14))
    o.append(t(64, 98, "Summarize my meeting notes,", "serif", 14.5))
    o.append(t(64, 120, "without reading them yourself.", "serif dim", 14))
    o.append(g(tl.show(0.6, dx=-8), t(48, 172, "› afm_summarize", "mono", 12.5, weight=700)
               + t(48, 190, '{ "path": "~/notes/meeting.txt" }', "mono dim", 10.5)))
    o.append(label(48, 236, "Claude's context", 10))
    o.append(r(48, 246, 228, 16, "track", 8))
    o.append(r(48, 246, 92, 16, "fill", 8))
    o.append(r(142, 246, 40, 16, "fill acc " + tl.grow(10.4, 0.5), 8))
    o.append(g(tl.show(10.8), t(48, 286, "+ the summary, nothing more", "mono acc", 11, weight=600)))
    # the MCP server
    call = [(292, 180), (360, 180)]
    back = [(360, 246), (292, 254)]
    o.append(f'<path class="wire" d="{poly(call)}"/><path class="wire" d="{poly(back)}"/>')
    o.append(packet(tl, call, 1.0, 140))
    o.append(packet(tl, back, 10.0, 140, cls="pkt ok"))
    o.append(label(360, 40, "afm mcp · on your Mac"))
    o.append(r(360, 54, 268, 250, "card srv"))
    o.append(t(380, 84, "afm_summarize", "mono", 13, weight=700))
    o.append(t(380, 102, "runs the summarize recipe", "mono dim", 10.5))
    for i, s in enumerate(HAND_STEPS):
        y = 140 + i * 30
        on = (1.6, 2.6, 4.2, 7.6, 9.6)[i]
        o.append(t(404, y, s, "", 13.5))
        o.append(g(tl.show(on), check(386, y - 5)))
    # the file and the model
    o.append(label(672, 40, "~/notes/meeting.txt"))
    o.append(_pages(672, 54))
    o.append(t(774, 80, "a long file", "", 14))
    o.append(t(774, 98, "read here, never sent", "mono dim", 10.5))
    o.append(t(774, 114, "to Claude", "mono dim", 10.5))
    parts = [(672 + i * 64, 174) for i in range(4)]
    for i, (x, y) in enumerate(parts):
        o.append(g(tl.show(2.6 + i * 0.15, dy=-14), r(x, y, 56, 20, "part", 5) + t(x + 28, y + 14, f"part {i + 1}" if i < 3 else "…", "mono", 10, "middle")))
        pts = [(x + 28, y + 22), (x + 28, 238)]
        o.append(packet(tl, pts, 4.2 + i * 0.75, 90, 3.5))
    o.append(chip(672, 240, 256, 64, "ho-glow", [("on-device model", "", 14, 700)], tl, [(4.4, 8.6)]))
    o.append(g(tl.show(7.6), t(800, 322, "notes on each part, then one summary", "mono dim", 10.5, "middle")))
    # the refused call
    o.append(f'<path class="hair" d="M32 350H928"/>')
    o.append(g(tl.show(12.0, dx=-10), t(32, 384, "› afm_summarize", "mono", 12.5, weight=700)
               + t(160, 384, '{ "path": "~/.ssh/id_ed25519" }', "mono dim", 11)))
    o.append(g(tl.show(12.8), cross(420, 380) + t(436, 384, "refused before anything is read", "mono acc", 12, weight=600)
               + t(436, 404, "Key and credential files are always refused, wherever they are.", "dim", 12.5)))
    return svg(W, H, "wide", HAND_TITLE, HAND_ALT, "ho", "".join(o))


def handoff_narrow() -> str:
    W, H = 340, 860
    tl = Timeline("hn", 16)
    o = [dots(W, H, "hn-dots")]
    o.append(label(6, 20, "Claude", 10))
    o.append(r(4, 30, 332, 200, "card"))
    o.append(t(20, 60, "Summarize my meeting notes,", "serif", 14))
    o.append(t(20, 80, "without reading them yourself.", "serif dim", 13.5))
    o.append(g(tl.show(0.6, dx=-8), t(20, 112, "› afm_summarize", "mono", 12, weight=700)
               + t(20, 130, '{ "path": "~/notes/meeting.txt" }', "mono dim", 10.5)))
    o.append(label(20, 164, "Claude's context", 9.5))
    o.append(r(20, 174, 300, 14, "track", 7))
    o.append(r(20, 174, 120, 14, "fill", 7))
    o.append(r(142, 174, 48, 14, "fill acc " + tl.grow(10.4, 0.5), 7))
    o.append(g(tl.show(10.8), t(20, 212, "+ the summary, nothing more", "mono acc", 10.5, weight=600)))
    call = [(110, 230), (110, 268)]
    back = [(230, 268), (230, 230)]
    o.append(f'<path class="wire" d="{poly(call)}"/><path class="wire" d="{poly(back)}"/>')
    o.append(packet(tl, call, 1.0, 60))
    o.append(packet(tl, back, 10.0, 60, cls="pkt ok"))
    o.append(r(4, 268, 332, 212, "card srv"))
    o.append(label(20, 290, "afm mcp · on your Mac", 9.5))
    o.append(t(20, 314, "afm_summarize", "mono", 12.5, weight=700))
    for i, s in enumerate(HAND_STEPS):
        y = 348 + i * 26
        on = (1.6, 2.6, 4.2, 7.6, 9.6)[i]
        o.append(t(42, y, s, "", 13))
        o.append(g(tl.show(on), check(26, y - 5)))
    o.append(label(6, 512, "~/notes/meeting.txt", 10))
    o.append(_pages(6, 524))
    o.append(t(108, 552, "a long file, read here", "", 13))
    o.append(t(108, 570, "and never sent to Claude", "mono dim", 10))
    for i in range(4):
        x = 6 + i * 84
        o.append(g(tl.show(2.6 + i * 0.15, dy=-12), r(x, 636, 76, 20, "part", 5) + t(x + 38, 650, f"part {i + 1}" if i < 3 else "…", "mono", 10, "middle")))
        o.append(packet(tl, [(x + 38, 658), (x + 38, 684)], 4.2 + i * 0.75, 40, 3.5))
    o.append(chip(4, 686, 332, 52, "hn-glow", [("on-device model", "", 13.5, 700)], tl, [(4.4, 8.6)]))
    o.append(f'<path class="hair" d="M4 762H336"/>')
    o.append(g(tl.show(12.0, dx=-10), t(6, 790, '› afm_summarize { "path": "~/.ssh/id_ed25519" }', "mono", 10.5, weight=600)))
    o.append(g(tl.show(12.8), cross(12, 815) + t(26, 819, "refused before anything is read", "mono acc", 11, weight=600)
               + t(6, 842, "Key and credential files are always refused.", "dim", 12)))
    return svg(W, H, "narrow", HAND_TITLE, HAND_ALT, "hn", "".join(o))


# --- 3. prose to JSON -------------------------------------------------------------------------------

PROSE_TITLE = "An email turned into typed JSON on the Mac"
PROSE_ALT = (
    'afm extract --fields "customer, city, request, deadline" reads a customer email. Each field lights up the words it '
    "came from and lands in a JSON object: customer Dana Whitfield, city Austin, request send a replacement for the "
    "cracked monitor stand, deadline Friday. The run took 1.25 seconds: 71 tokens in, 45 out, 36.0 tokens a second, "
    "on device."
)
PROSE_STATS = "1.25s · 71 in · 45 out · 36.0 tok/s · on device"
PROSE_CMD = 'afm extract --fields "customer, city, request, deadline"'


def _spans(lines: list[str], phrase: str) -> list[tuple[int, int, int]]:
    """Where a phrase sits in wrapped lines, as (line, first col, last col) runs."""
    flat, starts = "", []
    for ln in lines:
        starts.append(len(flat))
        flat += ln + " "
    at = flat.index(phrase)
    out = []
    for i, ln in enumerate(lines):
        a, b = max(at, starts[i]), min(at + len(phrase), starts[i] + len(ln))
        if a < b:
            out.append((i, a - starts[i], b - starts[i]))
    return out


def _email(x: float, y: float, cols: int, size: float, lh: float, tl: Timeline, times: list[float]) -> tuple[str, list[tuple[float, float]]]:
    lines = textwrap.wrap(V.EMAIL, cols)
    cw = size * MONO_ADV
    o, ends = [], []
    for k, (key, _v, phrases, _c) in enumerate(V.FIELDS):
        first = None
        for ph in phrases:
            runs = _spans(lines, ph)
            for i, a, b in runs:
                o.append(r(x + a * cw - 2, y + i * lh - size * 0.95, (b - a) * cw + 4, size * 1.35, f"hl h{k + 1} " + tl.show(times[k], fade=0.25), 3))
            first = first or runs[0]
        i, a, b = first
        ends.append((x + b * cw + 2, y + i * lh - size * 0.35))  # one end per field, on its first phrase's line
    for i, ln in enumerate(lines):
        o.append(t(x, y + i * lh, ln, "mono", size, extra=' xml:space="preserve"'))
    return "".join(o), ends


def _json_line(x: float, y: float, key: str, val: str, last: bool, size: float, cls: str) -> str:
    cw = size * MONO_ADV
    k = f'  "{key}": '
    return (
        t(x, y, k, f"mono {cls}", size, weight=600, extra=' xml:space="preserve"')
        + t(x + len(k) * cw, y, f'"{val}"' + ("" if last else ","), "mono", size)
    )


def prose_wide() -> str:
    W, H = 960, 380
    tl = Timeline("pj", 14)
    times = [1.4 + i * 1.5 for i in range(len(V.FIELDS))]
    o = [dots(W, H, "pj-dots")]
    o.append(label(32, 40, "email.txt"))
    o.append(r(20, 54, 340, 220, "card"))
    em, ends = _email(36, 86, 40, 12.5, 24, tl, times)
    o.append(em)
    o.append(label(408, 40, "on device"))
    o.append(t(408, 74, "$ " + PROSE_CMD, "mono", 11.5, weight=600))
    jx, jy, lh = 408, 112, 28
    o.append(t(jx, jy, "{", "mono", 13))
    for k, (key, val, _p, _c) in enumerate(V.FIELDS):
        y = jy + (k + 1) * lh
        o.append(g(tl.show(times[k] + 0.7, dx=-12), _json_line(jx, y, key, val, k == len(V.FIELDS) - 1, 13, f"k{k + 1}")))
        # The link leaves the card's edge level with its highlight, so it never crosses the text.
        _ex, ey = ends[k]
        ex = 360
        d = f"M{ex:g} {ey:g}C{ex + 26:g} {ey:g} {jx - 34:g} {y - 4:g} {jx - 8:g} {y - 4:g}"
        o.append(f'<path class="link h{k + 1} {tl.draw(times[k] + 0.2, 0.5)}" pathLength="100" d="{d}"/>')
    o.append(g(tl.show(times[-1] + 1.1), t(jx, jy + (len(V.FIELDS) + 1) * lh, "}", "mono", 13)))
    o.append(g(tl.show(times[-1] + 1.5), t(jx, jy + (len(V.FIELDS) + 2) * lh + 8, PROSE_STATS, "mono dim", 11.5)))
    o.append(t(32, 334, "Apple's constrained decoding guarantees the result matches the schema.", "mono dim", 11.5))
    return svg(W, H, "wide", PROSE_TITLE, PROSE_ALT, "pj", "".join(o))


def prose_narrow() -> str:
    W, H = 340, 600
    tl = Timeline("pn", 14)
    times = [1.4 + i * 1.5 for i in range(len(V.FIELDS))]
    o = [dots(W, H, "pn-dots")]
    o.append(label(6, 20, "email.txt", 10))
    o.append(r(2, 30, 336, 232, "card"))
    em, _ = _email(14, 58, 42, 11.4, 22, tl, times)
    o.append(em)
    o.append(t(6, 292, "$ afm extract --fields", "mono", 11, weight=600))
    o.append(t(6, 309, '  "customer, city, request, deadline"', "mono", 11))
    jx, jy, lh, size = 6, 344, 24, 11.4
    o.append(t(jx, jy, "{", "mono", size))
    y = jy
    for k, (key, val, _p, _c) in enumerate(V.FIELDS):
        y += lh
        last = k == len(V.FIELDS) - 1
        if mono_w(f'  "{key}": "{val}",', size) > 328:
            body = t(jx, y, f'  "{key}":', f"mono k{k + 1}", size, weight=600, extra=' xml:space="preserve"')
            wrapped = textwrap.wrap(f'"{val}"' + ("" if last else ","), int(320 / (size * MONO_ADV)) - 4)
            for ln in wrapped:
                y += lh - 6
                body += t(jx, y, "    " + ln, "mono", size, extra=' xml:space="preserve"')
        else:
            body = _json_line(jx, y, key, val, last, size, f"k{k + 1}")
        o.append(g(tl.show(times[k] + 0.7, dx=-10), body))
    o.append(g(tl.show(times[-1] + 1.1), t(jx, y + lh, "}", "mono", size)))
    o.append(g(tl.show(times[-1] + 1.5), t(jx, y + lh * 2 + 6, PROSE_STATS, "mono dim", 10.2)))
    o.append(t(6, H - 14, "The result always matches the schema.", "mono dim", 10.5))
    return svg(W, H, "narrow", PROSE_TITLE, PROSE_ALT, "pn", "".join(o))


# --- 4. a message longer than the context ----------------------------------------------------------

LONG_TITLE = "Reading a message too long for the 4,096-token context"
LONG_ALT = (
    "A pasted transcript of about 10,000 tokens is more than twice the model's whole 4,096-token context. AFM Studio "
    "first works out what you're asking, then reads the message in parts, takes notes on each part and answers from "
    "the notes. A card shows the message's size, how many parts, a progress bar, the time so far and the time left, "
    "with a Stop button. The README says to expect about a minute and a half for 10,000 tokens."
)


def _progress(x: float, y: float, w: float, tl: Timeline, t0: float, t1: float) -> str:
    o = [r(x, y, w, 196, "card")]
    o.append(t(x + 18, y + 30, "Reading a long message", "", 15, weight=650))
    rows = ["size", "parts", "time so far", "time left"]
    for i, s in enumerate(rows):
        yy = y + 60 + i * 24
        o.append(t(x + 18, yy, s, "mono dim", 11))
        o.append(r(x + 120, yy - 9, (58, 30, 44, 50)[i], 9, "line", 4.5))
    o.append(r(x + 18, y + 152, w - 120, 10, "track", 5))
    o.append(r(x + 18, y + 152, w - 120, 10, "fill acc " + tl.grow(t0, t1 - t0), 5))
    o.append(r(x + w - 86, y + 142, 68, 30, "btn", 15))
    o.append(t(x + w - 52, y + 162, "Stop", "", 12.5, "middle", 600))
    o.append(t(x + 18, y + 184, "Stop puts your message back in the box.", "mono dim", 10))
    return "".join(o)


def long_wide() -> str:
    W, H = 960, 420
    tl = Timeline("lm", 16)
    o = [dots(W, H, "lm-dots")]
    o.append(label(32, 40, "A pasted transcript · about 10,000 tokens"))
    bw = 896
    ctx = bw * 4096 / 10000
    o.append(f'<defs><pattern id="lm-tok" width="9" height="26" patternUnits="userSpaceOnUse"><rect x="1" y="7" width="6" height="12" rx="2" style="fill:var(--clay2)"/></pattern></defs>')
    o.append(r(32, 56, bw, 26, "msg", 6) + f'<rect x="32" y="56" width="{bw}" height="26" rx="6" fill="url(#lm-tok)"/>')
    o.append(f'<path class="brace" d="M32 96v8H{32 + ctx:g}v-8"/>')
    o.append(t(32, 124, "the model's whole context: 4,096 tokens for instructions, prompt and reply", "mono acc", 11.5))
    # step 1: the question
    o.append(label(32, 168, "1 · what are you asking?"))
    o.append(g(tl.show(0.8, dx=-10), r(32, 180, 220, 44, "bubble", 12) + t(48, 207, "works out the question", "", 13.5)))
    # step 2: parts and notes
    o.append(label(32, 260, "2 · read in parts, take notes"))
    labels = ["part 1", "part 2", "part 3", "…"]
    for i, s in enumerate(labels):
        x = 32 + i * 136
        on = 2.0 + i * 2.0
        o.append(g(tl.show(on, dy=-60), r(x, 272, 120, 24, "part", 6) + t(x + 60, 289, s, "mono", 11, "middle")))
        o.append(g(tl.show(on + 1.0, dy=-8), r(x, 306, 120, 46, "note", 8) + r(x + 12, 318, 80, 5, "line", 2.5)
                   + r(x + 12, 328, 92, 5, "line", 2.5) + r(x + 12, 338, 64, 5, "line", 2.5)))
    # step 3: answer from the notes
    o.append(label(32, 388, "3 · answer from the notes"))
    o.append(g(tl.show(10.6, dx=-10), t(286, 388, "› the answer, then a line: how many parts, how long", "mono acc", 11.5, weight=600)))
    o.append(_progress(592, 160, 336, tl, 1.6, 10.4))
    return svg(W, H, "wide", LONG_TITLE, LONG_ALT, "lm", "".join(o))


def long_narrow() -> str:
    W, H = 340, 690
    tl = Timeline("ln", 16)
    o = [dots(W, H, "ln-dots")]
    o.append(label(6, 20, "A pasted transcript · ~10,000 tokens", 10))
    bw = 332
    ctx = bw * 4096 / 10000
    o.append(f'<defs><pattern id="ln-tok" width="7" height="22" patternUnits="userSpaceOnUse"><rect x="1" y="6" width="4" height="10" rx="1.5" style="fill:var(--clay2)"/></pattern></defs>')
    o.append(r(4, 32, bw, 22, "msg", 5) + f'<rect x="4" y="32" width="{bw}" height="22" rx="5" fill="url(#ln-tok)"/>')
    o.append(f'<path class="brace" d="M4 64v7H{4 + ctx:g}v-7"/>')
    o.append(t(6, 90, "4,096 tokens: the model's whole context", "mono acc", 10.5))
    o.append(label(6, 126, "1 · what are you asking?", 10))
    o.append(g(tl.show(0.8, dx=-10), r(4, 136, 220, 40, "bubble", 12) + t(18, 161, "works out the question", "", 13)))
    o.append(label(6, 208, "2 · read in parts, take notes", 10))
    for i, s in enumerate(["part 1", "part 2", "part 3", "…"]):
        x = 4 + i * 84
        on = 2.0 + i * 2.0
        o.append(g(tl.show(on, dy=-50), r(x, 220, 76, 22, "part", 5) + t(x + 38, 235, s, "mono", 10, "middle")))
        o.append(g(tl.show(on + 1.0, dy=-8), r(x, 250, 76, 42, "note", 7) + r(x + 9, 261, 50, 4, "line", 2)
                   + r(x + 9, 270, 58, 4, "line", 2) + r(x + 9, 279, 40, 4, "line", 2)))
    o.append(label(6, 324, "3 · answer from the notes", 10))
    o.append(g(tl.show(10.6, dx=-10), t(6, 346, "› the answer, then how many parts", "mono acc", 11, weight=600)
               + t(6, 362, "  were read and how long it took", "mono acc", 11, weight=600, extra=' xml:space="preserve"')))
    o.append(_progress(4, 390, 332, tl, 1.6, 10.4))
    o.append(t(6, 620, "Expect about a minute and a half", "dim", 13))
    o.append(t(6, 640, "for 10,000 tokens.", "dim", 13))
    return svg(W, H, "narrow", LONG_TITLE, LONG_ALT, "ln", "".join(o))


# --- 5. afm bench at real speed ----------------------------------------------------------------------


def bench_numbers() -> tuple[float, float]:
    """Median first token and decode speed, worked out exactly as scripts/make-visuals.py does."""
    timed = [(n, f, tt, o) for n, f, tt, o in V.BENCH if o >= 8 and tt - f >= 0.05]
    speed = sum(o - 1 for _, _, _, o in timed) / sum(tt - f for _, f, tt, _ in timed)
    ttft = sorted(f for _, f, _, _ in V.BENCH)[len(V.BENCH) // 2]
    return ttft, speed


def _rate(f: float, tt: float, toks: int) -> str:
    return f"{(toks - 1) / (tt - f):.1f} tok/s" if toks >= 8 and tt - f >= 0.05 else "too short to time"


BENCH_TITLE = "afm bench on an Apple M1, every bar at its real speed"


def bench_alt() -> str:
    ttft, speed = bench_numbers()
    rows = "; ".join(f"{n}: first token {f:.2f} s, done at {tt:.2f} s, {o} tokens" for n, f, tt, o in V.BENCH)
    return (f"Five benchmark tasks drawn at the speed they really ran on an Apple M1 with macOS 27. {rows}. "
            f"Median time to first token {ttft:.2f} seconds; decode speed {speed:.1f} tokens a second.")


def _bench(W: int, x0: float, scale: float, top: float, row: float, size: float, narrow: bool, tl: Timeline) -> str:
    o = []
    start = 1.0
    span = 4 if not narrow else 4
    for s in range(span + 1):
        gx = x0 + s * scale
        o.append(f'<path class="hair dash" d="M{gx:g} {top - 24:g}V{top + row * len(V.BENCH) - 16:g}"/>')
        o.append(t(gx, top - 30, f"{s}s", "mono dim", 10.5, "middle"))
    for i, (name, f, tt, toks) in enumerate(V.BENCH):
        y = top + i * row
        if narrow:
            o.append(t(x0, y - 16, name, "", size))
        else:
            o.append(t(x0 - 16, y + 5, name, "", size, "end"))
        o.append(r(x0, y - 9, tt * scale, 18, "track", 5))
        o.append(r(x0, y - 9, f * scale, 18, "wait " + tl.grow(start, f), 5))
        if tt - f > 0.005:
            o.append(r(x0 + f * scale, y - 9, (tt - f) * scale, 18, "gen " + tl.grow(start + f, tt - f), 5))
        txt = f"{toks} tokens · {_rate(f, tt, toks)}"
        if narrow:
            o.append(g(tl.show(start + tt), t(W - 6, y - 16, txt, "mono dim", 10, "end")))
        else:
            o.append(g(tl.show(start + tt), t(x0 + tt * scale + 12, y + 4, txt, "mono dim", 11.5)))
    return "".join(o)


def bench_wide() -> str:
    W, H = 960, 380
    longest = max(tt for _, _, tt, _ in V.BENCH)
    tl = Timeline("be", round(1.0 + longest + 4.5, 2))
    ttft, speed = bench_numbers()
    o = [dots(W, H, "be-dots")]
    o.append(label(32, 40, "afm bench · Apple M1 · macOS 27 · each bar at its real speed"))
    o.append(_bench(W, 160, 170, 98, 48, 14.5, False, tl))
    ly = 346
    o.append(r(32, ly - 11, 14, 14, "wait", 3) + t(54, ly + 1, "waiting for the first token", "dim", 13))
    o.append(r(268, ly - 11, 14, 14, "gen", 3) + t(290, ly + 1, "generating", "dim", 13))
    o.append(g(tl.show(1.0 + longest + 0.3), t(928, ly + 1, f"median first token {ttft:.2f}s · {speed:.1f} tok/s", "mono acc", 13, "end", 700)))
    return svg(W, H, "wide", BENCH_TITLE, bench_alt(), "be", "".join(o))


def bench_narrow() -> str:
    W, H = 340, 470
    longest = max(tt for _, _, tt, _ in V.BENCH)
    tl = Timeline("bn", round(1.0 + longest + 4.5, 2))
    ttft, speed = bench_numbers()
    o = [dots(W, H, "bn-dots")]
    o.append(label(6, 20, "afm bench · Apple M1 · real speed", 10))
    o.append(_bench(W, 12, 76, 74, 64, 13, True, tl))
    ly = 412
    o.append(r(6, ly - 10, 12, 12, "wait", 3) + t(24, ly, "first token", "dim", 12))
    o.append(r(112, ly - 10, 12, 12, "gen", 3) + t(130, ly, "generating", "dim", 12))
    o.append(g(tl.show(1.0 + longest + 0.3), t(6, ly + 34, f"median first token {ttft:.2f}s · {speed:.1f} tok/s", "mono acc", 11.5, weight=700)))
    return svg(W, H, "narrow", BENCH_TITLE, bench_alt(), "bn", "".join(o))


# --- 6. afm in a terminal ---------------------------------------------------------------------------

TERM_TITLE = "afm in a terminal: the calculator tool, a sentiment recipe and JSON extraction"


def term_alt() -> str:
    parts = []
    for cmd, out, _ in V.SESSION:
        parts.append(f"$ {cmd} returns " + " ".join(s.strip() for s, _ in out))
    return "Three real afm runs on an Apple M1, replayed. " + " ".join(parts)


def _term_lines(cols: int) -> list[tuple[str, str, float]]:
    """(text, class, time) for each terminal line, long lines wrapped at cols."""
    out, at = [], 0.6
    for n, (cmd, lines, pause) in enumerate(V.SESSION):
        for k, w in enumerate(textwrap.wrap("$ " + cmd, cols, subsequent_indent="  ", break_on_hyphens=False)):
            out.append((w, "cmd", at + k * 0.05))
        at += 0.4 + pause
        for s, color in lines:
            cls = {V.ORANGE: "tool", V.FAINT: "faint"}.get(color, "")
            for k, w in enumerate(textwrap.wrap(s, cols, subsequent_indent="    ", drop_whitespace=False, break_on_hyphens=False) or [s]):
                out.append((w, cls, at))
            at += 0.12
        at += 1.6
        if n < len(V.SESSION) - 1:
            out.append(("", "", at))
    return out


def _term(W: int, H: int, x: float, y: float, w: float, size: float, lh: float, cols: int, tl: Timeline) -> str:
    o = [r(x, y, w, H - y - 8, "term", 14)]
    for i in range(3):
        o.append(f'<circle class="tdot" cx="{x + 20 + i * 16:g}" cy="{y + 18:g}" r="5"/>')
    o.append(t(x + w / 2, y + 22, "zsh · afm", "mono tdim", 11, "middle"))
    yy = y + 52
    for s, cls, at in _term_lines(cols):
        if s:
            o.append(g(tl.show(at, fade=0.15), t(x + 18, yy, s, f"mono tt {cls}", size, weight=600 if cls == "cmd" else 0, extra=' xml:space="preserve"')))
        yy += lh
    return "".join(o)


def term_wide() -> str:
    lines = _term_lines(78)
    loop = round(lines[-1][2] + 3.5, 2)
    W, H = 960, 60 + len(lines) * 20 + 40
    tl = Timeline("tm", loop)
    return svg(W, H, "wide", TERM_TITLE, term_alt(), "tm", _term(W, H, 16, 16, 928, 13, 20, 78, tl))


def term_narrow() -> str:
    lines = _term_lines(41)
    loop = round(lines[-1][2] + 3.5, 2)
    W, H = 340, 60 + len(lines) * 17 + 36
    tl = Timeline("tn", loop)
    return svg(W, H, "narrow", TERM_TITLE, term_alt(), "tn", _term(W, H, 2, 6, 336, 11.2, 17, 41, tl))


# --- 7. the API's four guards ----------------------------------------------------------------------

GUARDS = [
    ("A website after DNS rebinding", "Host: its own name, pointed at your Mac", "Host check", "only 127.0.0.1 or localhost"),
    ("A web page from another site", "fetch() from a page you have open", "Origin check", "no CORS headers either"),
    ("A POST that isn't JSON", "Content-Type isn't application/json", "JSON only", "browsers can't send it cross-site unasked"),
    ("A stalled connection", "never finishes sending its request", "30 s timeout", "can't use up the 32 slots"),
]
GUARD_TITLE = "afm serve's four guards, each stopping the request it exists for"
GUARD_ALT = (
    "afm serve listens only on 127.0.0.1. Four requests are turned away, each by its own guard: a website that used DNS "
    "rebinding to point its own name at your Mac fails the Host check; a web page from another site fails the Origin "
    "check; a POST whose Content-Type isn't application/json is refused; a connection that never finishes sending its "
    "request is closed after 30 seconds, so stalled connections can't use up the 32 slots. Your own script, using any "
    "OpenAI client with base_url http://127.0.0.1:11535/v1, passes and gets a streamed reply."
)


def guards_wide() -> str:
    W, H = 960, 440
    tl = Timeline("gu", 15)
    o = [dots(W, H, "gu-dots")]
    o.append(label(32, 36, "Callers"))
    o.append(label(400, 36, "Guard"))
    o.append(label(724, 36, "afm serve"))
    o.append(r(724, 50, 204, 344, "card srv"))
    o.append(t(744, 80, "127.0.0.1:11535", "mono", 13, weight=700))
    o.append(t(744, 98, "listens on this Mac only", "mono dim", 10.5))
    o.append(chip(744, 300, 164, 70, "gu-glow", [("on-device model", "", 13, 700)], tl, [(11.2, 12.2)]))
    for i, (who, sub, guard, why) in enumerate(GUARDS):
        y = 74 + i * 66
        on = 0.6 + i * 2.2
        o.append(t(32, y, who, "", 14.5, weight=600))
        o.append(t(32, y + 18, sub, "mono dim", 10.5))
        pts = [(310, y + 4), (400, y + 4)]
        o.append(f'<path class="wire" d="{poly(pts)}"/>')
        o.append(packet(tl, pts, on))
        o.append(r(400, y - 14, 232, 36, "gate " + tl.flash(arrival(pts, on) - 0.05, arrival(pts, on) + 1.2, "stroke", "var(--accent)", "var(--ink)"), 8))
        o.append(t(414, y + 2, guard, "mono", 11.5, weight=700))
        o.append(t(414, y + 16, why, "mono dim", 8.6))
        o.append(g(tl.show(arrival(pts, on) + 0.2), cross(648, y + 3) + t(662, y + 7, "refused", "mono acc", 11, weight=600)))
    y = 74 + 4 * 66 + 8
    o.append(t(32, y, "Your script, any OpenAI client", "", 14.5, weight=600))
    o.append(t(32, y + 18, "base_url=http://127.0.0.1:11535/v1", "mono dim", 10.5))
    pts = [(310, y + 4), (744, y + 4)]
    o.append(f'<path class="wire" d="{poly(pts)}"/>')
    o.append(packet(tl, pts, 9.4, 260))
    for k in range(4):
        o.append(g(tl.show(9.4 + (440 + k * 50 - 310) / 260), check(440 + k * 50, y)))
    o.append(packet(tl, [(744, y + 14), (310, y + 14)], 12.4, 260, cls="pkt ok"))
    o.append(g(tl.show(13.0), t(32, y + 40, "› passes all four, gets a streamed reply", "mono okf", 11.5, weight=600)))
    o.append(t(928, 428, "--token <secret> also asks programs running as you for a bearer token.", "mono dim", 10.5, "end"))
    return svg(W, H, "wide", GUARD_TITLE, GUARD_ALT, "gu", "".join(o))


def guards_narrow() -> str:
    W, H = 340, 690
    tl = Timeline("gn", 15)
    o = [dots(W, H, "gn-dots")]
    o.append(label(6, 20, "afm serve · 127.0.0.1:11535", 10))
    for i, (who, sub, guard, why) in enumerate(GUARDS):
        y = 52 + i * 110
        on = 0.6 + i * 2.2
        o.append(t(6, y, who, "", 14, weight=600))
        o.append(t(6, y + 17, sub, "mono dim", 10))
        pts = [(16, y + 30), (16, y + 46)]
        o.append(f'<path class="wire" d="{poly(pts)}"/>')
        o.append(packet(tl, pts, on, 40, 4))
        o.append(r(4, y + 46, 230, 42, "gate " + tl.flash(arrival(pts, on, 40) - 0.05, arrival(pts, on, 40) + 1.2, "stroke", "var(--accent)", "var(--ink)"), 8))
        o.append(t(16, y + 64, guard, "mono", 11.5, weight=700))
        o.append(t(16, y + 79, why, "mono dim", min(9, 206 / (len(why) * MONO_ADV))))
        o.append(g(tl.show(arrival(pts, on, 40) + 0.2), cross(248, y + 66) + t(260, y + 70, "refused", "mono acc", 11, weight=600)))
    y = 52 + 4 * 110
    o.append(t(6, y, "Your script, any OpenAI client", "", 14, weight=600))
    o.append(t(6, y + 17, "base_url=http://127.0.0.1:11535/v1", "mono dim", 10))
    pts = [(16, y + 30), (16, y + 120)]
    o.append(f'<path class="wire" d="{poly(pts)}"/>')
    o.append(packet(tl, pts, 9.4, 60))
    for k in range(4):
        o.append(g(tl.show(9.4 + (k * 18 + 18) / 60), check(36 + k * 22, y + 48)))
    o.append(t(130, y + 52, "all four guards", "mono dim", 10.5))
    o.append(chip(4, y + 120, 332, 56, "gn-glow", [("on-device model", "", 13, 700)], tl, [(11.2, 12.2)]))
    o.append(g(tl.show(13.0), t(6, y + 100, "› streamed reply", "mono okf", 11.5, weight=600)))
    return svg(W, H, "narrow", GUARD_TITLE, GUARD_ALT, "gn", "".join(o))


# --- 8. what leaves your Mac (interactive) ----------------------------------------------------------

SWITCH_TITLE = "What leaves your Mac, one switch per feature"
SWITCH_ALT = (
    "Your Mac on the left with the on-device model inside: prompts to it never leave. Six features can use the network, "
    "and every one starts off: the Fetch web page tool talks to the URL the model picks; the GitHub integration and "
    "update checks talk to api.github.com; the Jev integration talks to api.typesafe.ai; Claude features and blog drafts "
    "written by Claude talk to api.anthropic.com. With every switch off, as it starts, nothing leaves your Mac."
)


def switch_rows(rows: list[tuple[str, str, str]]) -> tuple[list[str], list[tuple[str, int]]]:
    """Hosts in first-seen order, and each feature's (name, host index)."""
    hosts: list[str] = []
    feats = []
    for feat, host, _how in rows:
        if host not in hosts:
            hosts.append(host)
        feats.append((feat, hosts.index(host)))
    return hosts, feats


def switch_wide(rows: list[tuple[str, str, str]]) -> str:
    hosts, feats = switch_rows(rows)
    W, H = 960, 420
    o = [dots(W, H, "sw-dots")]
    o.append(label(32, 36, "Your Mac"))
    o.append(r(16, 48, 470, 340, "mac", 20))
    o.append(chip(36, 140, 170, 126, "sw-glow", [("on-device model", "", 14, 700), ("prompts never", "mono dim", 10.5, 0), ("leave the Mac", "mono dim", 10.5, 0)]))
    ys = [74 + i * 52 for i in range(len(feats))]
    hy = [92 + j * 78 for j in range(len(hosts))]
    o.append(label(700, 36, "Talks to"))
    for i, (feat, j) in enumerate(feats):
        y = ys[i]
        o.append(f'<path class="link" data-f="{i}" pathLength="100" d="M486 {y:g}C580 {y:g} 600 {hy[j]:g} 690 {hy[j]:g}"/>')
        o.append(t(468, y + 4, feat, "feat", 13, "end", extra=f' data-f="{i}"'))
        o.append(f'<circle class="port" data-f="{i}" cx="486" cy="{y:g}" r="5"/>')
    for j, h in enumerate(hosts):
        y = hy[j]
        o.append(f'<g class="host" data-h="{j}">' + r(690, y - 24, 238, 48, "card", 10) + t(708, y + 5, h, "mono", 12.5, weight=600) + "</g>")
    o.append(t(250, 410, "Every switch starts off.", "mono dim", 11.5, "middle"))
    return svg(W, H, "wide switchboard", SWITCH_TITLE, SWITCH_ALT, "sw", "".join(o))


def switch_narrow(rows: list[tuple[str, str, str]]) -> str:
    hosts, feats = switch_rows(rows)
    W, H = 340, 640
    o = [dots(W, H, "sv-dots")]
    o.append(label(6, 20, "Your Mac", 10))
    o.append(r(2, 30, 336, 344, "mac", 18))
    o.append(chip(18, 46, 304, 64, "sv-glow", [("on-device model", "", 13.5, 700), ("prompts never leave the Mac", "mono dim", 10, 0)]))
    ys = [140 + i * 38 for i in range(len(feats))]
    hy = [426 + j * 52 for j in range(len(hosts))]
    o.append(label(6, 404, "Talks to", 10))
    for i, (feat, j) in enumerate(feats):
        y = ys[i]
        lane = 312 - i * 6
        o.append(f'<path class="link" data-f="{i}" pathLength="100" d="M{lane:g} {y:g}H{lane:g}V{hy[j]:g}H300"/>' if False else
                 f'<path class="link" data-f="{i}" pathLength="100" d="M{lane - 20:g} {y:g}H{lane:g}V{hy[j] - 16:g}"/>')
        o.append(t(18, y + 4, feat, "feat", 12.5, extra=f' data-f="{i}"'))
        o.append(f'<circle class="port" data-f="{i}" cx="{lane - 20:g}" cy="{y:g}" r="4.5"/>')
    for j, h in enumerate(hosts):
        y = hy[j]
        o.append(f'<g class="host" data-h="{j}">' + r(18, y - 16, 320, 36, "card", 9) + t(32, y + 6, h, "mono", 12, weight=600) + "</g>")
    return svg(W, H, "narrow switchboard", SWITCH_TITLE, SWITCH_ALT, "sv", "".join(o))


# --- social card and still renders -----------------------------------------------------------------

LIGHT = {
    "--bg": "#f2f0e9", "--panel": "#faf9f5", "--clay": "#e6dfd2", "--clay2": "#d8cfbf", "--ink": "#161514",
    "--ink2": "#3d3c39", "--stone": "#5f5d57", "--rule": "#d8d4c9", "--accent": "#d9442a", "--accent-ink": "#b0331b",
    "--accent-wash": "#f6ddd3", "--ok": "#3f6b4a", "--ok-wash": "#dde9df", "--warn": "#94600f", "--warn-wash": "#f3e5c8",
    "--soft": "#e5e1d7", "--code": "#161514", "--code-ink": "#ece9e1",
    "--g1": "#2468b8", "--g2": "#5450cc", "--g3": "#c42f74", "--g4": "#a8620c",
}  # fmt: skip

# The art's static styles, with fixed colours, for renderers that see no page CSS (librsvg).
# Keep in step with the .art rules in style.css; tests/test_site.py checks every class here exists there.
STILL_RULES = (
    "text{font-family:'Schibsted Grotesk',sans-serif;fill:var(--ink)}.mono{font-family:'JetBrains Mono',monospace}"
    ".serif{font-family:'Source Serif 4',serif}.dim{fill:var(--stone)}.acc{fill:var(--accent)}.okf{fill:var(--ok)}"
    ".warnf{fill:var(--warn)}"
    ".card{fill:var(--panel);stroke:var(--ink);stroke-width:1}.card.srv{stroke-width:1.6}"
    ".hair{fill:none;stroke:var(--rule);stroke-width:1}.dash{stroke-dasharray:3 4}"
    ".mac{fill:none;stroke:var(--ink);stroke-width:1.2;stroke-dasharray:6 5}"
    ".bubble{fill:var(--bg);stroke:var(--rule)}.wire{fill:none;stroke:var(--clay2);stroke-width:1.4;stroke-dasharray:3 5}"
    ".chipbox{fill:var(--bg);stroke-width:2.5}.orbit,.pulse,.pkt,.hilite{opacity:0}"
    ".line{fill:var(--clay2)}.okline{fill:none;stroke:var(--ok);stroke-width:2.6;stroke-linecap:round;stroke-linejoin:round}"
    ".noline{fill:none;stroke:var(--accent);stroke-width:2.6;stroke-linecap:round}"
    ".tag rect{fill:var(--clay)}.tag text{fill:var(--ink2);font-family:'JetBrains Mono',monospace;font-weight:600}"
    ".tag.rw rect{fill:var(--ok-wash)}.tag.rw text{fill:var(--ok)}"
)


def still(markup: str, w: int, h: int, pad: int = 24) -> str:
    """A diagram as a standalone light-mode SVG with fixed colours, for librsvg (previews)."""
    inner = markup[markup.index("</desc>") + 7 : markup.rindex("</svg>")]
    rules = STILL_RULES + (HERE / "style.css").read_text().split("/* art:start */")[1].split("/* art:end */")[0]
    rules = re.sub(r"\.art ", "", rules)
    body = f'<style>{rules}</style><rect width="{w + 2 * pad}" height="{h + 2 * pad}" fill="var(--panel)"/><g transform="translate({pad} {pad})">{inner}</g>'
    body = re.sub(r"var\(--([a-z0-9-]+)(?:,[^)]*)?\)", lambda m: LIGHT[f"--{m.group(1)}"], body)
    body = re.sub(r"light-dark\(([^,]+),[^)]*\)", r"\1", body)
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="{w + 2 * pad}" height="{h + 2 * pad}" viewBox="0 0 {w + 2 * pad} {h + 2 * pad}">{body}</svg>'


def social_card(recipes: int, tools: int) -> str:
    """1200x630 still card for og:image, in the light palette with fixed colours (link previews show a
    PNG with no page CSS around it). It shows the recipe and tool counts but no version, so it only
    goes stale when the counts change, and tests/test_site.py catches that."""
    art = surfaces_wide()
    inner = art[art.index("</desc>") + 7 : art.rindex("</svg>")]
    rules = STILL_RULES + (HERE / "style.css").read_text().split("/* art:start */")[1].split("/* art:end */")[0]
    rules = re.sub(r"\.art ", "", rules)
    body = (
        f"<style>{rules}</style>"
        '<rect width="1200" height="630" fill="var(--bg)"/>'
        '<rect width="1200" height="8" fill="var(--accent)"/>'
        f'<g transform="translate(1088 42) scale(.3)"><path fill="var(--ink)" d="{RYOPS_PATH}"/></g>'
        '<text x="1070" y="80" text-anchor="end" class="mono" style="font-size:18px;letter-spacing:.4px">ry-ops.dev</text>'
        '<text x="64" y="80" class="mono dim" style="font-size:18px;letter-spacing:1.4px">000 / RY-OPS / OPEN SOURCE / MIT</text>'
        '<text x="61" y="156" style="font-size:70px;font-weight:700;letter-spacing:-2.6px">AFM Studio</text>'
        '<text x="64" y="204" class="dim" style="font-size:27px;font-weight:500">Apple\'s on-device model, everywhere</text>'
        '<text x="64" y="238" class="dim" style="font-size:27px;font-weight:500">you work on a Mac.</text>'
        '<path d="M64 276H460" style="stroke:var(--ink);stroke-width:1"/>'
    )
    for i, (n, what) in enumerate([(recipes, "recipes"), (tools, "MCP tools for Claude"), ("0", "prompts that leave the Mac")]):
        y = 340 + i * 80
        body += f'<text x="62" y="{y}" style="font-size:56px;font-weight:700;letter-spacing:-2px">{n}</text>'
        body += f'<text x="150" y="{y - 8}" class="dim" style="font-size:23px">{what}</text>'
        body += f'<path d="M64 {y + 20}H460" class="hair"/>'
    body += (
        '<text x="64" y="592" class="mono" style="font-size:17px">App · afm CLI · MCP · local API · Swift</text>'
        '<g transform="translate(500 220) scale(.68)">'
        '<rect x="0" y="0" width="960" height="590" rx="24" style="fill:var(--panel);stroke:var(--rule)"/>'
        f"{inner}</g>"
    )
    body = re.sub(r"var\(--([a-z0-9-]+)(?:,[^)]*)?\)", lambda m: LIGHT[f"--{m.group(1)}"], body)
    body = re.sub(r"light-dark\(([^,]+),[^)]*\)", r"\1", body)
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="630" viewBox="0 0 1200 630">{body}</svg>'


# --- small marks -----------------------------------------------------------------------------------

# The ry-ops mark, copied unchanged from ry-ops.dev (site/ry-ops.svg). Don't redraw it.
RYOPS_PATH = re.search(r' d="([^"]+)"', (HERE / "ry-ops.svg").read_text()).group(1)
RYOPS_BOX = "0 0 163.493 180.469"


def ryops(cls: str = "mark", title: str = "") -> str:
    """The ry-ops mark in the current text colour, so it follows light and dark mode."""
    lab = f'role="img" aria-label="{escape(title)}"' if title else 'aria-hidden="true"'
    return f'<svg class="{cls}" viewBox="{RYOPS_BOX}" {lab} focusable="false"><path fill="currentColor" d="{RYOPS_PATH}"/></svg>'


SUN = (
    '<svg class="sun ico" viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="4.5"/>'
    '<path d="M12 2v2.5M12 19.5V22M2 12h2.5M19.5 12H22M4.9 4.9l1.8 1.8M17.3 17.3l1.8 1.8M4.9 19.1l1.8-1.8M17.3 6.7l1.8-1.8"/></svg>'
)
MOON = '<svg class="moon ico" viewBox="0 0 24 24" aria-hidden="true"><path d="M20 14.5A8 8 0 1 1 9.5 4a6.5 6.5 0 0 0 10.5 10.5z"/></svg>'

# 44x44 line icons for the six surfaces, each with a small motion of its own.
ICONS = {
    "app": '<rect x="5" y="8" width="34" height="26" rx="3"/><path d="M5 14h34"/><circle cx="9" cy="11" r=".8"/><circle cx="12" cy="11" r=".8"/>'
    '<path d="M15 38h14M22 34v4"/><g class="blink"><path class="a" d="M11 21h12M11 26h18"/></g>',
    "cli": '<rect x="5" y="8" width="34" height="28" rx="3"/><path class="a" d="M11 17l5 4-5 4"/><path class="a blink" d="M19 26h9"/>',
    "mcp": '<circle cx="12" cy="22" r="6"/><circle cx="32" cy="22" r="6"/><path d="M18 22h8"/>'
    '<g class="sw"><circle class="a" cx="20" cy="22" r="2"/></g>',
    "api": '<path d="M8 14h28M8 22h28M8 30h28"/><path class="a" d="M14 10v8M26 18v8M18 26v8"/><circle class="a led1" cx="36" cy="14" r="1.4"/>'
    '<circle class="a led2" cx="36" cy="22" r="1.4"/><circle class="a led3" cx="36" cy="30" r="1.4"/>',
    "claude": '<path d="M22 6l3.5 10.5L36 20l-10.5 3.5L22 34l-3.5-10.5L8 20l10.5-3.5z"/><g class="spin"><path class="a" d="M22 2v4M22 34v4M4 20h4M36 20h4"/></g>',
    "plug": '<rect x="6" y="15" width="14" height="14" rx="3"/><rect x="24" y="15" width="14" height="14" rx="3"/>'
    '<g class="sw"><circle class="a" cx="13" cy="22" r="3"/></g><path d="M20 22h4"/><path class="a tick" d="M27 22l3 3 5-6"/>',
}


def icon(name: str) -> str:
    return f'<svg class="ico" viewBox="0 0 44 44" aria-hidden="true" focusable="false">{ICONS[name]}</svg>'
