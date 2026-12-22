"""Runs the real ac-helper program, but against a simulated GE cloud.

Started by test_helper_process.py. Options come as JSON in SIM_OPTIONS:
    saved      start with a saved login
    code       GE asks for this verification code
    crash      break the background work once connected
"""

import json
import logging
import os
import sys

import pytest

from protections import protect
from simulated_ge import EMAIL, SAVED_TOKEN, SimCloud, portable

options = json.loads(os.environ.get("SIM_OPTIONS", "{}"))
monkeypatch = pytest.MonkeyPatch()
saved, blocked = protect(monkeypatch)

from ge_ac import accounts, service  # noqa: E402

logging.basicConfig(level=logging.DEBUG, stream=sys.stderr)

cloud = SimCloud([portable()])
cloud.code = options.get("code")
cloud.install(monkeypatch)

if options.get("saved"):
    accounts.save_account(accounts.Account(EMAIL, "US"))
    accounts.save_token(EMAIL, SAVED_TOKEN)

if options.get("crash"):

    def crash(_):
        raise RuntimeError("simulated crash")

    monkeypatch.setattr(service.AcController, "get_state", crash)

try:
    service.main()
finally:
    if blocked:
        print(f"REAL NETWORK: {blocked}", file=sys.stderr, flush=True)
        os._exit(99)
