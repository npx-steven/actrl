"""ac-helper as a real process, talking JSON lines over pipes."""

import json
import os
import queue
import subprocess
import sys
import threading
import time
from pathlib import Path

import pytest

from simulated_ge import EMAIL, PASSWORD

SCRIPT = Path(__file__).with_name("helper_process.py")
LOGIN = {"email": EMAIL, "password": PASSWORD, "region": "US"}


class Process:
    def __init__(self, tmp_path, **options):
        env = {k: v for k, v in os.environ.items() if not k.startswith("SMARTHQ_")}
        env["SIM_OPTIONS"] = json.dumps(options)
        env["PYTHONPATH"] = os.pathsep.join(p for p in sys.path if p)
        self.errors = open(tmp_path / "stderr", "w+b")
        self.popen = subprocess.Popen(
            [sys.executable, str(SCRIPT)],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=self.errors,
            env=env,
            cwd=tmp_path,
        )
        self.output = b""
        self.messages: list[dict] = []
        self._lines: queue.Queue[bytes] = queue.Queue()
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self) -> None:
        for line in self.popen.stdout:
            self._lines.put(line)

    @property
    def stderr(self) -> str:
        self.errors.flush()
        return Path(self.errors.name).read_text(errors="replace")

    def write(self, data: bytes) -> None:
        self.popen.stdin.write(data)
        self.popen.stdin.flush()

    def send(self, *commands: dict) -> None:
        self.write(b"".join(json.dumps(c).encode() + b"\n" for c in commands))

    def until(self, condition, timeout: float = 6) -> dict:
        """Read lines until one satisfies condition. Every line must be a JSON object."""
        deadline = time.monotonic() + timeout
        while True:
            try:
                line = self._lines.get(timeout=max(0, deadline - time.monotonic()))
            except queue.Empty:
                raise AssertionError(
                    f"Timed out; got {self.messages}\nstderr: {self.stderr[-3000:]}"
                ) from None
            self.output += line
            message = json.loads(line)
            assert isinstance(message, dict)
            self.messages.append(message)
            if condition(message):
                return message

    def reply(self, command_id) -> dict:
        return self.until(lambda m: "ok" in m and m["id"] == command_id)

    def connected(self) -> None:
        self.until(lambda m: m.get("connection") == "connected")

    def close(self, timeout: float = 5) -> int:
        self.popen.stdin.close()
        return self.popen.wait(timeout)


@pytest.fixture
def helper(tmp_path):
    started = []

    def start(**options) -> Process:
        started.append(Process(tmp_path, **options))
        return started[-1]

    yield start
    for process in started:
        if process.popen.poll() is None:
            process.popen.kill()
            process.popen.wait()
        errors = process.stderr
        process.errors.close()
        assert "REAL NETWORK" not in errors
        assert PASSWORD not in errors, "the password was logged"
        assert PASSWORD.encode() not in process.output


def test_whole_session(helper):
    process = helper(saved=True)
    process.connected()
    process.send({"id": 1, "set": {"mode": "Cool", "target": 72}})
    assert process.reply(1) == {"id": 1, "ok": True}
    states = [m["state"] for m in process.messages if "state" in m]
    assert states[-1]["on"] is True and states[-1]["target"] == 72

    process.send({"id": "two", "set": {"target": 200}})
    assert process.reply("two")["ok"] is False

    process.send({"id": 3, "logout": True})
    process.reply(3)
    kinds = {json.dumps(m) for m in process.messages}
    if '{"account": null}' not in kinds:
        process.until(lambda m: m == {"account": None})
    assert process.close() == 0


def test_login_with_code_over_pipes(helper):
    process = helper(code="123456")
    process.until(lambda m: m.get("connection") == "loggedOut")
    process.send({"id": 1, "login": LOGIN})
    process.until(lambda m: m == {"needsCode": True})
    process.send({"id": 2, "loginCode": "000000"})
    assert process.reply(2)["ok"] is False
    process.send({"id": 3, "loginCode": "123456"})
    process.connected()
    replies = {m["id"]: m["ok"] for m in process.messages if "ok" in m}
    assert replies == {1: True, 2: False, 3: True}
    assert process.close() == 0


@pytest.mark.parametrize(
    "line",
    [
        b"{",
        b"not json",
        b'{"id": 1, "set": ',
        b"\xff\xfe\x00",
        b"[" * 50_000,
        b'"' + b"x" * 200_000 + b'"',
    ],
    ids=["brace", "words", "cut off", "not text", "nested", "huge"],
)
def test_bad_lines(helper, line):
    process = helper(saved=True)
    process.connected()
    process.write(line + b"\n")
    reply = process.reply(None)
    assert reply["ok"] is False and reply["error"]
    process.send({"id": 2, "set": {"on": True}})
    assert process.reply(2)["ok"] is True
    assert process.close() == 0


@pytest.mark.parametrize("line", [b"[]", b"5", b'"set"', b"null", b"true"])
def test_lines_that_are_not_objects(helper, line):
    process = helper()
    process.write(line + b"\n")
    assert process.reply(None)["ok"] is False
    process.send({"id": 2, "dance": True})
    assert process.reply(2)["ok"] is False
    assert process.close() == 0


def test_bad_line_with_a_password_is_not_repeated(helper):
    process = helper()
    process.write(json.dumps({"id": 1, "login": LOGIN}).encode()[:-1] + b"\n")
    assert process.reply(None)["ok"] is False
    assert process.close() == 0


def test_several_commands_in_one_write(helper):
    process = helper(saved=True)
    process.connected()
    process.send(*({"id": i, "set": {"target": 60 + i}} for i in range(1, 6)))
    for i in range(1, 6):
        assert process.reply(i)["ok"] is True
    states = [m["state"]["target"] for m in process.messages if "state" in m]
    assert states[-1] == 65


@pytest.mark.parametrize("options", [{}, {"saved": True}], ids=["logged out", "connected"])
def test_closing_stdin_ends_the_process(helper, options):
    process = helper(**options)
    process.until(lambda m: m.get("connection") in ("loggedOut", "connected"))
    start = time.monotonic()
    assert process.close() == 0
    assert time.monotonic() - start < 5
    assert "Traceback" not in process.stderr


def test_closing_stdin_straight_away(helper):
    assert helper(saved=True).close() == 0


def test_closing_stdin_during_a_login(helper):
    process = helper(code="123456")
    process.send({"id": 1, "login": LOGIN})
    process.until(lambda m: m == {"needsCode": True})
    assert process.close() == 0


def test_app_disappears(helper):
    """Both pipes close at once, as when the app is killed."""
    process = helper(saved=True)
    process.connected()
    # Closing our end while the reader thread waits on it would block, so hand
    # its descriptor to /dev/null instead: the pipe then has no reader left.
    null = os.open(os.devnull, os.O_RDONLY)
    os.dup2(null, process.popen.stdout.fileno())
    os.close(null)
    assert process.close() == 0


def test_crash_ends_the_process(helper):
    """stdin stays open: the helper has to notice by itself."""
    process = helper(saved=True, crash=True)
    assert process.popen.wait(timeout=10) not in (0, 99)
    assert "simulated crash" in process.stderr
