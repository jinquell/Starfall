"""Whether a task names another app than the one in front, so the first turn
need not carry the front app's controls."""

import plistlib
import re
import unicodedata
from functools import lru_cache
from pathlib import Path

from .elements import element_name

LANGUAGES = ("en", "ko")
FOLDERS = ("/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities")
FINDER = "/System/Library/CoreServices/Finder.app"
# What Korean speakers call apps whose Korean name on the Mac is still the English one.
SPOKEN = {"Mail": "메일", "Safari": "사파리", "Finder": "파인더", "Google Chrome": "크롬", "FaceTime": "페이스타임"}
# The task is (also) about what is on the screen now: its controls are needed.
HERE = re.compile(
    r"(?<!\w)(?:이|저)\s(?!맥|컴퓨터|앱)|이거|이것|여기|선택한|\b(?:this(?! (?:mac|computer)\b)|these|here|selected)\b",
    re.I,
)


def _plain(s: str) -> str:
    return unicodedata.normalize("NFC", s)


def names_of(app: Path) -> frozenset[str]:
    """The file name of an app and its names in LANGUAGES."""
    names, resources = {app.stem}, app / "Contents" / "Resources"
    tables = []
    try:
        every = plistlib.loads((resources / "InfoPlist.loctable").read_bytes())
        tables += [every.get(x) for x in LANGUAGES]
    except Exception:  # most apps have none, and a broken one names nothing
        pass
    for language in LANGUAGES:
        try:
            tables.append(plistlib.loads((resources / f"{language}.lproj" / "InfoPlist.strings").read_bytes()))
        except Exception:
            pass
    for t in tables:
        if isinstance(t, dict):
            names |= {t[k] for k in ("CFBundleDisplayName", "CFBundleName") if isinstance(t.get(k), str)}
    names |= {SPOKEN[app.stem]} if app.stem in SPOKEN else set()
    return frozenset(n for n in (_plain(n).strip() for n in names) if len(n) > 1)


@lru_cache(1)  # shortcut: an app installed later is not known until a restart; its tasks carry the full list
def installed() -> tuple[frozenset[str], ...]:
    """The names of every app on this Mac, read once (about 0.2 s)."""
    folders = [Path(f) for f in (*FOLDERS, Path.home() / "Applications")]
    return tuple(names_of(a) for a in [Path(FINDER), *(a for f in folders for a in f.glob("*.app"))])


def _asked(task: str, name: str) -> bool:
    """Does the task send the work to the app `name`? The bare word is not
    enough: "사진", "메모" and "Messages" are also what a task is about."""
    n = re.escape(name).replace(r"\ ", r"\s*")
    if name.isascii():
        verb = r"(?:[Oo]pen|[Ll]aunch|[Ss]tart|[Ii]n|[Ii]nto|[Ff]rom|[Uu]sing|[Ww]ith|[Tt]o)"
        if re.search(rf"\b{verb}\s+(?:the\s+)?{n}(?!\w)|\b{n}\s+app\b", task):
            return True
    return bool(re.search(rf"(?<!\w){n}(?:에서|에\s|\s*앱|\s*화면|(?:을|를)?\s*(?:열|켜|켠|실행))", task))


def names_another(task: str, front: str | None, rows, apps) -> bool:
    """The task names an app of `apps`, and neither `front` nor anything on
    its screen (`rows`): what is in front is not what it is about."""
    if not front or not apps:
        return False
    task, front = _plain(task), _plain(front)
    fronts = {front}.union(*(names for names in apps if front in names))
    if HERE.search(task) or any(n.casefold() in task.casefold() for n in fronts):
        return False
    named = [names for names in apps if any(_asked(task, n) for n in names)]
    said = {n.casefold() for names in named for n in names}
    return bool(named) and not any(_plain(element_name(el) or "").casefold() in said for el in rows)
