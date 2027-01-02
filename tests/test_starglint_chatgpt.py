"""The ChatGPT plan planner in Starglint: it looks at the app it works in, never asks, and says what it left."""

import asyncio
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest

import brain_host
from freefall.brain.loop import search_page
from freefall.brain.prompt import system_prompt
from freefall.config import Config
from freefall.elements import parse_table
from freefall.open_links import link_error
from freefall.providers import chatgpt
from freefall.safety.gate import Verdict
from freefall.server.dispatch import LEFT_TO_USER_SAID, SENT_ONCE_SAID, TAB_UNREAD, WireGate
from freefall.server.session import APP_TURNS, Session


@pytest.fixture(autouse=True)
def mac(monkeypatch):
    brain_host.as_brain_host(monkeypatch, "macos")


def session(provider="chatgpt:", capabilities=("ax.query", "ax.elements", "frame.focus")):
    s = Session(Config(provider=provider, decider="local"), ws=AsyncMock())
    s.owner, s.local, s.mode, s.platform, s.capture_mode = True, False, "background", "macos", "screen"
    s.capabilities, s.current, s.user_tasks = set(capabilities), 1, {1}
    s.planning = SimpleNamespace()
    s.emit = AsyncMock()
    s.request = AsyncMock(return_value=False)
    return s


def test_codex_inside_the_chatgpt_app_is_looked_for_last(monkeypatch):
    monkeypatch.setattr(chatgpt, "_windows", lambda: False)  # a Mac's folders, on any machine
    dirs = chatgpt._candidate_dirs(Path("/home/x"))
    assert dirs[0] == str(Path("/home/x/.local/bin"))
    assert dirs[-2:] == [str(Path(a, chatgpt.CHATGPT_APP_CODEX)) for a in ("/Applications", "/home/x/Applications")]


@pytest.mark.parametrize(
    "reason, force, runs, said",
    [
        ("multiline text presses Return", True, True, None),  # forced only because the field was not read
        ('target is button "Delete"', False, True, None),
        ('always asks: payment: button "Pay"', True, False, LEFT_TO_USER_SAID),
        ('always asks: payment: button "Pay"; sends again: x', True, False, LEFT_TO_USER_SAID),
        ("sends again: a message was already sent in turn 1 of this task", True, False, SENT_ONCE_SAID),
    ],
)
@pytest.mark.parametrize("request_text, language", [("메일 보내 줘", 0), ("Send the mail", 1)])
def test_chatgpt_requests_never_ask(reason, force, runs, said, request_text, language):
    s = session()
    s.current = s.tasks.add(request_text, activate=True).id
    s.user_tasks = {s.current}
    assert s.chatgpt_acting()
    gate = WireGate(s, None)
    ok = asyncio.run(gate.ask(SimpleNamespace(verb="type", raw="x"), Verdict("confirm", reason, force=force)))
    assert ok is runs
    s.request.assert_not_awaited()
    assert [c.kwargs["text"] for c in s.emit.await_args_list if c.args[0] == "say"] == (
        [said[language]] if said else []
    )


def test_other_requests_still_ask():
    for s in (session("openai:gpt-6-luna"), session(capabilities=("ax.query",))):
        assert not s.chatgpt_acting()
    live = session()
    live.user_tasks = set()  # started by a model or an MCP client
    assert not live.chatgpt_acting()


def test_unread_field_runs_but_payment_does_not():
    gate = WireGate(session(), None)
    cmd = SimpleNamespace(verb="type", raw="x", args={"text": "x"})
    assert gate.ordered_verdict(cmd, Verdict("confirm", f"always asks: {TAB_UNREAD}", force=True)).action == "allow"
    assert gate.ordered_verdict(cmd, Verdict("confirm", "always asks: payment: Pay", force=True)).action == "confirm"


@pytest.mark.parametrize(
    "name, asks",
    [
        ("침착맨 @ChimChakMan 구독자 289만명", False),
        ("구독자 수 1천명", False),
        ("구독", True),
        ("구독하기", True),
        ("유료 구독자 되기", True),
    ],
)
def test_a_subscriber_count_is_not_a_payment(name, asks):
    from freefall.commands import parse_line

    gate = WireGate(session(), None)
    v = asyncio.run(
        gate.assess(parse_line("click 10 10"), targets=[dict(role="AXLink", title=name)], under=f'link "{name}"')
    )
    assert v.reason.startswith("always asks: payment") is asks


def test_named_browser_links():
    assert link_error("Safari https://www.youtube.com/@a/videos") is None
    assert link_error("Safari http://user:pw@example.com") == link_error("http://user:pw@example.com")
    assert search_page("Safari https://www.google.com/search?q=x") is search_page("https://www.google.com/search?q=x")


def test_switches_are_said_as_on_and_off():
    t = parse_table(
        dict(
            table="e1",
            frame_seq=1,
            frame=[100, 100],
            elements=[
                dict(n=1, role="AXSwitch", title="탭하여 클릭하기", value="0", x=1, y=1, w=9, h=9),
                dict(n=2, role="AXTextField", title="크기", value="0", x=1, y=20, w=9, h=9),
            ],
        )
    )
    text = "\n".join(t.lines(onoff=True))
    assert "off" in text and '"0"' in text


def test_prompt_tells_the_planner_to_look_first():
    text = system_prompt(platform="macos", app_client=True)
    for part in (
        'open "System Settings > Trackpad"',
        'open "Safari https://',
        "never reply with a list of tips",
        "선택됨",
    ):
        assert part.replace("never reply with a list of tips", "never reply with a list of") in text


def test_app_turns():
    assert session().brain(planning=False).cfg.max_turns == 6 < APP_TURNS


@pytest.mark.parametrize("kind", ["payment", "credentials", "signature"])
@pytest.mark.parametrize("provider", ["chatgpt:", "openai:local-test"])
def test_manual_handoff_never_authorizes_even_if_approval_is_available(kind, provider):
    from freefall.commands import parse_line

    s = session(provider)
    s.capabilities.add("manual.handoff")
    s.confirmations = False
    s.request = AsyncMock(return_value=True)
    gate = WireGate(s, None)
    for i in range(2):
        s.cmd_id = f"test_{i}"
        cmd = parse_line('type "FAKE_ONLY"')
        verdict = Verdict("confirm", f"always asks: {kind}: FAKE_ONLY", force=True)
        result = asyncio.run(gate.finalize(cmd, verdict))
        assert result.action == "deny" and result.reason == f"manual:{kind}"
        assert s.emit.await_args.kwargs["outcome"] == "block"
        assert s.emit.await_args.kwargs["reason"] == f"manual:{kind}"
    s.request.assert_not_awaited()
    assert "FAKE_ONLY" not in str(s.emit.await_args_list)


@pytest.mark.parametrize("name", ["로그인 아이디", "아이디", "회원번호", "사용자 ID", "Username"])
def test_identifiable_login_id_is_direct_entry(name):
    from freefall.safety.gate import always_ask_category

    assert always_ask_category(name) == "credentials"


@pytest.mark.parametrize(
    "shows_app, lines, pictures",
    [
        (True, ["press cmd+n", "press cmd+b"], 1),  # no open: the app the keys went to all the same
        (True, ['open "TextEdit"', 'open "Notes"', "press cmd+n"], 2),
        (False, ['open "TextEdit"', "press cmd+n"], 0),
    ],
)
def test_the_app_a_line_went_to_is_pictured_at_once(monkeypatch, shows_app, lines, pictures):
    from freefall.brain.loop import Brain
    from freefall.commands import parse_line

    async def ran(self, cmd, timing, *_):
        timing.extra["verdict"] = "allow"

    async def go():
        s = session()
        s.cmd_id = "c_1"
        b = s.brain(planning=True)
        b.shows_app, b.report, b._start_cmd = shows_app, AsyncMock(), AsyncMock(return_value=None)
        for line in lines:
            cmd = parse_line(line)
            await b._dispatch(cmd, SimpleNamespace(extra={}), None)
        return [c.kwargs for c in s.emit.await_args_list if c.args[0] == "starglint.frame.request"]

    monkeypatch.setattr(Brain, "_dispatch", ran)
    assert asyncio.run(go()) == [dict(app="last")] * pictures


@pytest.mark.parametrize("table_comes", [True, False])
def test_a_focus_read_keeps_one_picture_until_a_table_for_it_is_here(monkeypatch, table_comes):
    """Pictures keep coming and each table is read for the one before."""
    from freefall.elements import ElementStore
    from freefall.server import dispatch
    from freefall.types import DisplayGeometry, Frame

    monkeypatch.setattr(dispatch, "SCREEN_AFTER_READ_S", 0.3)
    shown = DisplayGeometry(display_id=1, x=0, y=0, width_pt=10, height_pt=10, scale=1)

    async def go():
        s = session()
        b = s.brain(planning=True)
        b.shows_app, b._stopping, b.elements = True, lambda: False, ElementStore()
        push = lambda: s.ring.push(Frame(b"", 10, 10, s.clock.now(), display=shown))  # noqa: E731
        push()
        old = s.ring.newest()

        async def screen():
            while True:
                await asyncio.sleep(0.01)
                push()
                seq = s.ring.newest().seq - 1 if table_comes else old.seq
                b.elements.put(parse_table(dict(table="e", frame_seq=seq, frame=[10, 10], elements=[])))

        task = asyncio.create_task(screen())
        got = await b._screen_after_read(s.clock.now(), old)
        task.cancel()
        requests = [c.kwargs for c in s.emit.await_args_list if c.args[0] == "starglint.frame.request"]
        assert requests == [dict(app="last")]
        return got and got[1].frame_seq >= got[0].seq > old.seq

    assert asyncio.run(go()) is (True if table_comes else None)


@pytest.mark.parametrize("shows_app", [True, False])
def test_a_turn_that_began_without_a_table_still_gets_the_screen_of_a_focus_read(shows_app):
    async def go():
        b = session().brain(planning=True)
        table = parse_table(dict(table="e2", frame_seq=7, frame=[10, 10], elements=[]))
        b.shows_app, b.table, b._screen_after_read = shows_app, None, AsyncMock(return_value=("new frame", table))
        cmd = SimpleNamespace(verb="type", args={"text": "x"}, raw='type "x"')
        _, frame, seq, _ = await b._screen_for_read(cmd, dict(role="AXTextArea"), {}, "old frame")
        return frame, seq

    assert asyncio.run(go()) == (("new frame", 7) if shows_app else ("old frame", None))
