"""Starglint asks for nothing: what runs without a question, and what is left to the user."""

from freefall.server.dispatch import CANNOT_TELL, CLOSE_REASON, EFFECTS, runs_unasked


def test_unclear_close_and_named_system_actions_run():
    for reason in (*CANNOT_TELL, CLOSE_REASON, *(f"this {e}" for e in EFFECTS.values())):
        assert runs_unasked(reason) and runs_unasked("always asks: " + reason), reason


def test_payment_and_password_never_run():
    for reason in ("payment: Buy now", "password field", "signature", ""):
        assert not runs_unasked("always asks: " + reason), reason
