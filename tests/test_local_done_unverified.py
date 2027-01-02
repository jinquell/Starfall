"""A done from a fully local setup is never reported as checked.

With no decider key the brain uses the offline `local` checker. Its
step_done used to answer a constant 0.5, which met done_threshold (0.5), so
every `done` a model wrote passed as verified whatever the screen showed.
A public review counted 31 false "done" with local Qwen with thinking off.
The local checker now gives no step_done verdict; the brain ends the task as
done but not confirmed (`unverified`) and says why.
"""

import asyncio
import json

import pytest

from freefall.decide.base import Question
from freefall.decide.local import LocalDecider
from freefall.providers.chatgpt_plan import ChatGPTPlanProvider

from test_brain import _screen_moves_after_each_action, clicks, make


def test_the_local_checker_gives_no_step_done_verdict():
    [a] = asyncio.run(LocalDecider().decide([Question("step_done", "predicate", "done?")], text="Task: x"))
    assert a.probability is None and a.backend == "local"


def test_a_local_only_done_is_reported_as_unverified_with_the_reason():
    brain, provider, backend, _ = make(
        'click 10 10\ndone "opened the video"\n', decider=LocalDecider(), dry_run=False, app_response_timeout_s=0.01
    )
    _screen_moves_after_each_action(brain)  # the click changed the screen, as a real one would
    result = asyncio.run(brain.run("open the video with the most views"))
    assert result.status == "unverified" and result.verified_p is None
    assert result.claim == "opened the video" and result.claim not in result.summary
    assert "offline 'local' checker cannot see the screen" in result.error
    assert result.error in result.summary
    # No retry: the action may have worked, so it is not repeated.
    assert len(provider.calls) == 1 and len(clicks(backend)) == 1


@pytest.mark.parametrize("p, status", [(0.95, "done"), (None, "unverified")])
def test_a_chatgpt_plan_judges_its_own_done(p, status):
    """A plan has no key for a decision model: its own model looks at the screen once."""
    brain, provider, backend, _ = make(
        'click 10 10\ndone "opened the video"\n', decider=LocalDecider(), dry_run=False, app_response_timeout_s=0.01
    )
    _screen_moves_after_each_action(brain)
    plan, asked = provider.stream, []

    async def stream(messages, *, images=(), **kw):
        if "Evaluate each question" not in messages[0].content:
            async for chunk in plan(messages, images=images, **kw):
                yield chunk
            return
        asked.append(len(images))
        row = {"name": "step_done", "type": "predicate", "probability": p}
        yield json.dumps({"answers": [row]}) if p else "I cannot tell"

    brain.provider = ChatGPTPlanProvider()
    brain.provider.stream = stream
    result = asyncio.run(brain.run("open the video with the most views"))
    assert (result.status, result.verified_p) == (status, p)
    assert asked == [1] and len(clicks(backend)) == 1


@pytest.mark.parametrize(
    "script, task, checks, status",
    [
        ('answer "7"\ndone "7"\n', "3 더하기 4는 얼마야?", 0, "done"),
        ('answer "7"\ndone "7"\n', "what is 3 plus 4?", 0, "done"),
        # An action ran, or was only tried: the screen is still looked at.
        ('click 10 10\nanswer "7"\ndone "7"\n', "what is 3 plus 4?", 1, "unverified"),
        # Not a question, though a drawing may do it: still looked at.
        ('circle 10 10 5\ndone "circled"\n', "circle the icon", 1, "unverified"),
    ],
)
def test_only_an_answer_to_a_question_skips_the_check(script, task, checks, status, monkeypatch):
    brain, _, _, _ = make(script, decider=LocalDecider(), dry_run=False, app_response_timeout_s=0.01)
    _screen_moves_after_each_action(brain)
    asked = []

    async def check(text, frame):
        asked.append(text)

    monkeypatch.setattr(brain, "_plan_done_check", check)
    result = asyncio.run(brain.run(task))
    assert (len(asked), result.status) == (checks, status)
