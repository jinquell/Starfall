"""A drawing takes several strokes planned on one frame: the ink of the strokes
before must not make the next one stale. Any other change still does, and a
scroll presses nothing, so a moving banner under it does not stop it."""

import asyncio
from io import BytesIO
from unittest.mock import AsyncMock

from PIL import Image, ImageDraw

from freefall.commands import parse_line
from freefall.config import Config
from freefall.server.dispatch import WireSink
from freefall.server.session import HEADER, Session


def ink(*lines, panel=None):
    img = Image.new("RGB", (1280, 800), "white")
    d = ImageDraw.Draw(img)
    for line in lines:
        d.line(line, fill="black", width=4)
    if panel:
        d.rectangle(panel, fill="red")
    out = BytesIO()
    img.save(out, "JPEG")
    return out.getvalue()


def run(*steps):
    """Each step is a line planned on the first picture, or a new picture."""

    async def go():
        s = Session(Config())
        s.local = False
        s.emit, s.label = AsyncMock(), AsyncMock()
        s.request = AsyncMock(return_value={"ok": True, "at": 1.0})
        sink = WireSink(s)
        try:
            s.media(HEADER.pack(1, 0.5, 1) + ink())
            first = s.ring.newest()
            first.t -= 10
            out = []
            for i, step in enumerate(steps):
                if isinstance(step, bytes):
                    s.media(HEADER.pack(1, 1.0 + i, 2 + i) + step)
                    continue
                s.cmd_id = f"c_{i}"
                out.append((await sink.execute(parse_line(step), first)).error)
            return out
        finally:
            s.tasks.close()

    return asyncio.run(go())


TOP, RIGHT = (430, 350, 700, 350), (700, 350, 700, 560)


def test_the_next_stroke_starts_where_the_last_one_ended():
    got = run("drag 430 350 700 350", ink(TOP), "drag 700 350 700 560", ink(TOP, RIGHT), "drag 700 560 430 350")
    assert got == [None, None, None]


def test_a_curve_goes_on_next_to_its_own_ink():
    got = run("move 600 200", "hold mouse left", "move 620 220", ink((600, 200, 620, 220)), "move 624 226")
    assert got == [None] * 4


def test_any_other_change_still_stops_the_stroke():
    got = run("drag 430 350 700 350", ink(TOP, panel=(690, 420, 800, 500)), "drag 700 350 700 560")
    assert got == [None, "stale_target"]


def test_a_click_on_the_ink_is_still_stale():
    assert run("drag 430 350 700 350", ink(TOP), "click 690 350") == [None, "stale_target"]


def test_a_hover_without_the_button_leaves_no_ink():
    got = run("move 600 200", "move 620 220", ink((600, 200, 620, 220)), "move 622 222")
    assert got == [None, None, "stale_target"]


def test_a_moving_banner_does_not_stop_a_scroll():
    banner = ink(panel=(0, 600, 1280, 700))
    assert run(banner, "scroll 750 650 0 613", "click 750 650") == [None, "stale_target"]
