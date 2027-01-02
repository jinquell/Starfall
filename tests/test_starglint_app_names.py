"""The first turn leaves out the controls of an app the task is not about."""

import asyncio
import plistlib
from pathlib import Path

import pytest

from freefall.app_names import names_another, names_of
from freefall.elements import ElementStore
from freefall.types import Frame
from test_brain import make
from test_kv_cache_and_ax_diff import _row, _table

APPS = tuple(
    map(
        frozenset,
        [
            {"TextEdit", "텍스트 편집기"},
            {"Calculator", "계산기"},
            {"Notes", "메모"},
            {"Messages", "메시지"},
            {"System Settings", "시스템 설정"},
            {"Safari"},
            {"Claude"},
        ],
    )
)


@pytest.mark.parametrize(
    "task, front, another",
    [
        ('텍스트 편집기에서 새 문서를 열고 "속도 시험"이라고 써 줘', "Claude", True),
        ("텍스트편집기 열어 줘", "Claude", True),
        ("지금 계산기 화면에 보이는 숫자가 뭔지 알려 줘", "Claude", True),
        ("시스템 설정에서 이 맥의 macOS 버전을 찾아 알려 줘", "Claude", True),
        ("Open TextEdit and write hello", "Claude", True),
        ("In the Notes app, find the shopping list", "Claude", True),
        # The front app is named, in either language, or no app is.
        ("계산기에서 3+4 눌러 줘", "계산기", False),
        ("Open Calculator and press 7", "계산기", False),
        ("Safari 주소를 메모에 적어 줘", "Safari", False),
        ("맨 위 버튼을 눌러 줘", "Claude", False),
        # The word is what the task is about, not where it goes.
        ("민수에게 메시지 보내 줘", "Claude", False),
        ("메모리 사용량 알려 줘", "Claude", False),
        ("turn on do not disturb for my notes", "Claude", False),
        # About what is on the screen now.
        ("이 내용을 메모에 적어 줘", "Safari", False),
        ("Copy this into Notes", "Safari", False),
        ("계산기 열어 줘", None, False),
    ],
)
def test_a_task_that_names_another_app(task, front, another):
    assert names_another(task, front, [], APPS) is another


def test_the_name_koreans_say_for_an_app_with_only_an_english_name():
    apps = (*APPS, names_of(Path("/none/Mail.app")))
    assert names_another("메일에서 새 메일을 열어 줘", "Claude", [], apps)
    assert not names_another("메일에서 새 메일을 열어 줘", "Mail", [], apps)
    assert not names_another("민수에게 메일 보내 줘", "Claude", [], apps)


def test_a_control_of_that_name_in_front_keeps_the_list():
    row = _row(1, "Messages")
    assert names_another("Go to Messages", "Claude", [], APPS)
    assert not names_another("Go to Messages", "Claude", [row], APPS)
    assert not names_another("Go to Messages", "Claude", [], ())  # the apps are not known


def test_names_of_an_app(tmp_path):
    res = tmp_path / "TextEdit.app" / "Contents" / "Resources"
    (res / "ko.lproj").mkdir(parents=True)
    assert names_of(tmp_path / "TextEdit.app") == {"TextEdit"}
    (res / "InfoPlist.loctable").write_bytes(b"broken")
    (res / "ko.lproj" / "InfoPlist.strings").write_bytes(plistlib.dumps({"CFBundleDisplayName": "텍스트 편집기"}))
    assert names_of(tmp_path / "TextEdit.app") == {"TextEdit", "텍스트 편집기"}


def test_the_list_is_left_out_once_and_its_numbers_press_nothing():
    brain, provider, _, _ = make(["press #3\nwait 10\n", 'done "ok"\n'], verify_done=False, max_turns=3)
    brain.app_names, brain.shortcuts = APPS, "Shortcuts in this app's menus: cmd+k Search"
    brain.elements = ElementStore()
    f = brain.ring.newest()
    rows = [_row(i, f"Row {i}") for i in range(1, 9)]
    brain.elements.put(_table(rows, seq=f.seq, app="Claude", size=(f.width, f.height)))
    ran, execute = [], brain.executor.execute

    async def on_exec(cmd, frame):
        ran.append(cmd.raw)
        done = await execute(cmd, frame)
        brain.ring.push(Frame(f.jpeg, f.width, f.height, 1.0, display=f.display))
        brain.elements.put(_table(rows, table_id="t2", seq=brain.ring.seq, app="Claude", size=(f.width, f.height)))
        return done

    brain.executor.execute = on_exec
    asyncio.run(brain.run("계산기 열어 줘"))
    first, second = (c["messages"][-1].content for c in provider.calls[:2])
    assert "Row 3" not in first and "cmd+k" not in first and 'controls of "Claude"' in first
    assert "Row 3" in second and "cmd+k" in second and "not listed: the task" not in second
    assert not any("#3" in r for r in ran)
