"""AcService: replies, updates, connection states and logins."""

import asyncio
import json
import logging
import time

import aiohttp
import keyring
import pytest
from gehomesdk import (
    ErdCode,
    GeAuthFailedError,
    GeAuthTermsRequiredError,
    GeClientState,
    GeGeneralServerError,
    GeSmartHqLogin,
)
from keyring.errors import KeyringError, PasswordDeleteError

from ge_ac import accounts, service
from ge_ac.accounts import Account
from ge_ac.controller import AcOfflineError, CommandRejectedError, NoAnswerError
from ge_ac.service import AcService
from simulated_ge import (
    EMAIL,
    PASSWORD,
    SAVED_TOKEN,
    portable,
    run,
    saved_token,
    wait_until,
    window,
)

POWER = ErdCode.AC_POWER_STATUS
TARGET = ErdCode.AC_TARGET_TEMPERATURE
FAN = ErdCode.AC_FAN_SETTING

LOGIN = {"email": EMAIL, "password": PASSWORD, "region": "US"}
OTHER_EMAIL = "other@example.com"
OTHER_LOGIN = {"email": OTHER_EMAIL, "password": "other-password", "region": "EU"}
CONNECTED = {"connection": "connected"}
CONNECTING = {"connection": "connecting"}
OFFLINE = {"connection": "offline"}
NO_APPLIANCE = {"connection": "offline", "reason": "noAppliance"}
AC_OFFLINE = {"connection": "offline", "reason": "acOffline"}
LOGGED_OUT = {"connection": "loggedOut"}
CODES = {code for _, code in service.ERROR_CODES} | {"other"}


@pytest.fixture(autouse=True)
def quick_retries(monkeypatch):
    monkeypatch.setattr(service, "RETRY_SECONDS", (0.05,))


@pytest.fixture
def sessions(monkeypatch):
    """Every aiohttp session opened during the test."""
    opened = []
    original = aiohttp.ClientSession.__init__

    def init(self, *args, **kwargs):
        original(self, *args, **kwargs)
        opened.append(self)

    monkeypatch.setattr(aiohttp.ClientSession, "__init__", init)
    return opened


class Helper:
    """A running AcService and everything it sent."""

    def __init__(self):
        self.sent: list[dict] = []
        self.service = AcService(self._send)
        self.on_send = lambda message: None  # called the moment a message is sent
        self._next_id = 0
        self._names: dict[int, str] = {}  # command id -> "login", "set"…

    def _send(self, message: dict) -> None:
        self.sent.append(json.loads(json.dumps(message)))  # a snapshot, and must be JSON
        self.on_send(message)

    async def __aenter__(self) -> "Helper":
        self.before = asyncio.all_tasks()
        self.running = asyncio.create_task(self.service.run())
        self.commands: list[asyncio.Task] = []
        return self

    async def __aexit__(self, error, *_) -> None:
        crashed = self.running.done() and not self.running.cancelled()
        self.running.cancel()
        await asyncio.wait([self.running, *self.commands], timeout=8)
        if error is not None:
            print("The helper sent:", *self.sent, sep="\n")  # pytest shows it on failure
        else:
            assert not crashed or self.running.exception() is None, self.running.exception()
            self.check()

    def check(self) -> None:
        """Rules that hold in every scenario."""
        assert PASSWORD not in json.dumps(self.sent)
        last: dict[str, dict] = {}
        for message in self.sent:
            if "id" in message:
                if not message["ok"]:
                    assert message["code"] in CODES
                    assert message["error"] and type(message["error"]) is str
                if message["ok"] and self._names.get(message["id"]) in ("login", "logout"):
                    # Only these make the helper forget the AC and send it again
                    last.pop("capabilities", None)
                    last.pop("state", None)
                continue
            assert len(message.keys() - {"reason"}) == 1, message
            kind = next(iter(message))
            assert kind in ("capabilities", "state", "connection", "account", "needsCode")
            if kind != "needsCode":
                assert last.get(kind) != message, f"sent again without a change: {message}"
                last[kind] = message
            if message == CONNECTED:
                assert last.keys() >= {"capabilities", "state"}, "connected, but to what?"
        ids = [m["id"] for m in self.sent if "id" in m]
        assert len(ids) == len(set(ids)), "a command got more than one reply"

    def start(self, **command) -> int:
        """Send a command without waiting for its reply. Returns its id."""
        self._next_id += 1
        message = {"id": self._next_id} | command
        self._names[self._next_id] = next(iter(command))
        self.commands.append(asyncio.create_task(self.service.handle(message)))
        return self._next_id

    def replies(self, command_id: int) -> list[dict]:
        return [m for m in self.sent if m.get("id", "") == command_id]

    async def reply(self, command_id: int, timeout: float = 5) -> dict:
        found = await wait_until(
            lambda: self.replies(command_id), timeout, f"a reply to command {command_id}"
        )
        return found[0]

    async def do(self, **command) -> dict:
        return await self.reply(self.start(**command))

    async def succeed(self, **command) -> None:
        reply = await self.do(**command)
        assert reply == {"id": self._next_id, "ok": True}

    async def fail(self, **command) -> str:
        reply = await self.do(**command)
        assert reply["ok"] is False and reply.keys() == {"id", "ok", "code", "error"}
        return reply["code"]

    def updates(self, kind: str) -> list[dict]:
        return [m for m in self.sent if kind in m]

    async def until(self, message: dict, timeout: float = 5, after: int = 0) -> int:
        """Wait for exactly this message at or after an index. Returns the next index."""

        def find():
            return message in self.sent[after:]

        await wait_until(find, timeout, f"{message}; got {self.sent[after:]}")
        return self.sent.index(message, after) + 1

    async def connection(self, message: dict, timeout: float = 5) -> None:
        """Wait until this is the current connection state."""
        await wait_until(
            lambda: (self.updates("connection") or [None])[-1] == message,
            timeout,
            f"{message}; got {self.updates('connection')}",
        )


def scenario(action):
    """Run action(helper) against a running service."""

    async def go():
        async with Helper() as helper:
            return await action(helper)

    return run(go())


# Connecting


def test_connecting(cloud, logged_in):
    async def action(helper):
        await helper.connection(CONNECTED)
        kinds = [next(iter(m)) for m in helper.sent]
        end = helper.sent.index(CONNECTED)
        assert kinds.index("capabilities") < end and kinds.index("state") < end
        assert helper.updates("connection") == [CONNECTING, CONNECTED]
        assert helper.updates("account") == [{"account": {"email": EMAIL, "region": "US"}}]
        [capabilities] = helper.updates("capabilities")
        assert capabilities["capabilities"]["modelName"] == "GE Profile Portable AC"
        assert capabilities["capabilities"]["setRange"] == {"min": 61, "max": 86}
        assert helper.updates("state") == [
            {
                "state": {
                    "on": False,
                    "mode": "Cool",
                    "fan": "High",
                    "target": 70,
                    "roomTemperature": 72,
                }
            }
        ]

    scenario(action)


def test_not_logged_in(cloud):
    async def action(helper):
        await helper.connection(LOGGED_OUT)
        await asyncio.sleep(0.1)
        assert helper.updates("connection") == [LOGGED_OUT]
        assert cloud.sockets == []

    scenario(action)


def test_rejected_login(cloud, logged_in):
    cloud.tokens.clear()

    async def action(helper):
        await helper.connection(LOGGED_OUT)
        attempts = len(cloud.refreshes)
        await asyncio.sleep(0.3)
        assert len(cloud.refreshes) == attempts, "keeps trying a login GE refused"

    scenario(action)


def test_login_revoked_while_connected(cloud, logged_in):
    async def action(helper):
        await helper.connection(CONNECTED)
        cloud.tokens.clear()
        cloud.drop()
        await helper.connection(LOGGED_OUT)

    scenario(action)


def test_changes_made_on_the_ac(cloud, ac, logged_in):
    async def action(helper):
        await helper.connection(CONNECTED)
        cloud.push(ac, POWER, "01")
        await wait_until(lambda: helper.updates("state")[-1]["state"]["on"] is True)
        cloud.push(ac, TARGET, "004B")
        await wait_until(lambda: helper.updates("state")[-1]["state"]["target"] == 75)
        assert len(helper.updates("capabilities")) == 1

    scenario(action)


def test_unchanged_values_send_nothing(cloud, ac, logged_in):
    async def action(helper):
        await helper.connection(CONNECTED)
        count = len(helper.sent)
        cloud.push(ac, TARGET, "0046")
        cloud.push(ac, ErdCode.AC_CUMULATIVE_ENERGY, "0001")
        await asyncio.sleep(1.2)  # longer than any periodic check
        assert helper.sent[count:] == []

    scenario(action)


def test_filter(cloud, ac, logged_in):
    del cloud.acs[ac.mac]
    unit = window()
    cloud.acs[unit.mac] = unit

    async def action(helper):
        await helper.connection(CONNECTED)
        assert helper.updates("state")[-1]["state"]["filterDue"] is False
        cloud.push(unit, ErdCode.AC_FILTER_STATUS, "01")
        await wait_until(lambda: helper.updates("state")[-1]["state"]["filterDue"])

    scenario(action)


# Losing the connection


def test_offline_seconds():
    assert service.OFFLINE_SECONDS == 30


def test_lost_connection(cloud, ac, logged_in, monkeypatch):
    monkeypatch.setattr(service, "OFFLINE_SECONDS", 0.5)

    async def action(helper):
        await helper.connection(CONNECTED)
        start = time.monotonic()
        cloud.go_offline()
        await helper.connection(CONNECTING)
        await helper.connection(OFFLINE)
        assert time.monotonic() - start >= 0.45

        ac.values[TARGET] = "004B"  # changed while we were away
        cloud.internet = True
        await helper.connection(CONNECTED)
        await wait_until(lambda: helper.updates("state")[-1]["state"]["target"] == 75)
        assert helper.updates("connection") == [
            CONNECTING,
            CONNECTED,
            CONNECTING,
            OFFLINE,
            CONNECTED,
        ]

    scenario(action)


def test_short_interruption_is_never_offline(cloud, logged_in):
    async def action(helper):
        await helper.connection(CONNECTED)
        cloud.go_offline()
        await helper.connection(CONNECTING)
        await asyncio.sleep(0.2)
        cloud.internet = True
        await helper.connection(CONNECTED)
        assert OFFLINE not in helper.sent
        await helper.succeed(set={"on": True})

    scenario(action)


def test_connection_drops_before_the_ac_reports(cloud, ac, logged_in):
    """The SDK only asks a new AC for its values once, so we have to ask again."""
    ac.reports = False

    async def action(helper):
        await wait_until(lambda: ac.update_requests)
        ac.reports = True
        cloud.drop()
        await helper.connection(CONNECTED)

    scenario(action)


@pytest.mark.parametrize("answer", [None, 404, 500], ids=["silent", "404", "500"])
def test_ac_offline_without_any_values(cloud, ac, logged_in, monkeypatch, answer):
    """GE lists the AC as offline and has no values for it."""
    monkeypatch.setattr(service, "OFFLINE_SECONDS", 0.5)
    monkeypatch.setattr(service.AcController.connect, "__defaults__", (0.2,))  # not 20 s
    ac.online, ac.reports, ac.report_error = False, False, answer

    async def action(helper):
        await helper.fail(set={"on": True})
        await helper.connection(AC_OFFLINE)
        await helper.fail(set={"on": True})
        await asyncio.sleep(1)  # several more tries
        await helper.fail(set={"target": 75})
        assert helper.updates("connection") == [CONNECTING, AC_OFFLINE]
        assert ac.writes == []

        ac.online, ac.reports, ac.report_error = True, True, None
        await helper.connection(CONNECTED)
        await helper.succeed(set={"on": True})

    scenario(action)


@pytest.mark.parametrize("command", ["reconnect", "logout"])
def test_commands_while_an_offline_ac_is_silent(cloud, ac, logged_in, keychain, command):
    """connect() is still waiting for values here, with its real 20 s limit."""
    ac.online = ac.reports = False

    async def action(helper):
        await wait_until(lambda: ac.update_requests)
        await helper.succeed(**{command: True})
        if command == "logout":
            await helper.connection(LOGGED_OUT, timeout=1)
            await wait_until(lambda: not cloud.open_sockets, 1)
            assert keychain == {}
        else:
            await wait_until(lambda: ac.update_requests == 2, 1)
            assert helper.updates("connection") == [CONNECTING]

    scenario(action)


def test_no_internet_at_the_start(cloud, logged_in, monkeypatch):
    monkeypatch.setattr(service, "OFFLINE_SECONDS", 0.3)
    cloud.internet = False

    async def action(helper):
        await helper.connection(OFFLINE)
        assert helper.updates("connection") == [CONNECTING, OFFLINE]
        cloud.internet = True
        await helper.connection(CONNECTED)

    scenario(action)
    assert accounts.load_account() == logged_in


def test_ac_offline_at_once(cloud, ac, logged_in):
    async def action(helper):
        await helper.connection(CONNECTED)
        cloud.set_online(ac, False)
        await helper.connection(AC_OFFLINE, timeout=2)
        assert await helper.fail(set={"on": True}) == "acOffline"
        assert ac.writes == []
        cloud.set_online(ac, True)
        await helper.connection(CONNECTED, timeout=2)
        assert helper.updates("connection") == [CONNECTING, CONNECTED, AC_OFFLINE, CONNECTED]

    scenario(action)


def test_ac_offline_from_the_start(cloud, ac, logged_in):
    ac.online = False

    async def action(helper):
        await helper.connection(AC_OFFLINE, timeout=3)
        assert CONNECTED not in helper.sent
        cloud.set_online(ac, True)
        await helper.connection(CONNECTED)
        kinds = [next(iter(m)) for m in helper.sent[: helper.sent.index(CONNECTED)]]
        assert "capabilities" in kinds and "state" in kinds

    scenario(action)


def test_no_ac_on_the_account(cloud, ac, logged_in):
    cloud.acs.clear()

    async def action(helper):
        await helper.connection(NO_APPLIANCE)
        await helper.fail(set={"on": True})
        cloud.acs[ac.mac] = ac
        await helper.succeed(reconnect=True)
        await helper.connection(CONNECTED)

    scenario(action)


def test_reconnect_while_connected(cloud, logged_in):
    async def action(helper):
        await helper.connection(CONNECTED)
        await helper.succeed(reconnect=True)
        await wait_until(lambda: len(cloud.sockets) == 2 and len(cloud.open_sockets) == 1)
        await helper.connection(CONNECTED)
        await wait_until(lambda: helper.service.ac and helper.service.ac.is_online)
        await helper.succeed(set={"on": True})

    scenario(action)


def test_reconnect_while_connecting(cloud, logged_in):
    async def action(helper):
        cloud.connect_gate = asyncio.Event()
        await helper.connection(CONNECTING)
        await wait_until(lambda: cloud.refreshes)
        await helper.succeed(reconnect=True)
        await helper.succeed(reconnect=True)
        cloud.connect_gate.set()
        await helper.connection(CONNECTED, timeout=8)
        await asyncio.sleep(0.2)
        assert len(cloud.open_sockets) == 1
        await helper.succeed(set={"on": True})

    scenario(action)


def test_reconnect_when_logged_out(cloud):
    async def action(helper):
        await helper.connection(LOGGED_OUT)
        await helper.do(reconnect=True)  # the spec doesn't say if this is an error
        await asyncio.sleep(0.1)
        assert helper.updates("connection") == [LOGGED_OUT]

    scenario(action)


# Set


def test_set_sends_the_state_before_the_reply(cloud, ac, logged_in):
    async def action(helper):
        await helper.connection(CONNECTED)
        start = len(helper.sent)
        await helper.succeed(set={"mode": "Dry", "fan": "Low"})
        *_, state, reply = helper.sent[start:]
        assert reply["ok"] is True
        assert state["state"]["on"] is True
        assert (state["state"]["mode"], state["state"]["fan"]) == ("Dry", "Low")

    scenario(action)


@pytest.mark.parametrize(
    "changes", [{"target": 200}, {"mode": "Heat"}, {"timer": 1}, {"target": True}, None, 5, []]
)
def test_invalid_set(cloud, ac, logged_in, changes):
    async def action(helper):
        await helper.connection(CONNECTED)
        await helper.fail(set=changes)
        assert ac.writes == []
        await helper.succeed(set={"on": True})

    scenario(action)


def test_sets_run_one_at_a_time_in_order(cloud, ac, logged_in):
    ac.values[POWER] = "01"
    ac.delay = 0.05

    async def action(helper):
        await helper.connection(CONNECTED)
        ids = [helper.start(set={"target": t}) for t in (75, 65, 80, 62)]
        ids.append(helper.start(set={"fan": "Low"}))
        for command_id in ids:
            assert (await helper.reply(command_id))["ok"] is True
        assert [raw for code, raw in ac.writes if code == TARGET] == ["004b", "0041", "0050", "003e"]
        assert ac.written[-1] == FAN
        assert ac.max_in_flight == 1
        replies = [m["id"] for m in helper.sent if "id" in m]
        assert replies == ids

    scenario(action)


def test_failed_set_does_not_block_the_next(cloud, ac, logged_in, quick_timeout):
    ac.values[POWER] = "01"
    ac.behaviors[TARGET] = "ignore"
    ac.behaviors[ErdCode.AC_OPERATION_MODE] = "reject"

    async def action(helper):
        await helper.connection(CONNECTED)
        ids = [helper.start(set=c) for c in ({"target": 75}, {"mode": "Dry"}, {"fan": "Low"})]
        assert [(await helper.reply(i))["ok"] for i in ids] == [False, False, True]
        state = helper.updates("state")[-1]["state"]
        assert (state["target"], state["mode"], state["fan"]) == (70, "Cool", "Low")

    scenario(action)


REFUSALS = [(401, "Unauthorized"), (403, "Forbidden"), (400, "Access token expired")]


@pytest.mark.parametrize("code, reason", REFUSALS)
def test_ge_refuses_a_command_for_lack_of_a_login(cloud, ac, logged_in, code, reason):
    """The SDK reacts by renewing the login and connecting again."""
    ac.behavior, ac.reject_code, ac.reject_reason = "reject", code, reason

    async def action(helper):
        await helper.connection(CONNECTED)
        for _ in range(2):
            sockets = len(cloud.sockets)
            ids = [helper.start(set={"on": True}), helper.start(set={"fan": "Low"})]
            assert [(await helper.reply(i, timeout=4))["ok"] for i in ids] == [False, False]
            await wait_until(lambda: len(cloud.sockets) > sockets and cloud.open_sockets)
            await helper.connection(CONNECTED)
            await wait_until(lambda: helper.service.ac and helper.service.ac.is_online)
        ac.behavior = "accept"
        await helper.succeed(set={"on": True})
        assert LOGGED_OUT not in helper.sent
        assert helper.updates("state")[0]["state"]["on"] is False

    scenario(action)
    assert saved_token() in cloud.tokens


@pytest.mark.parametrize("code, reason", REFUSALS)
def test_ge_refuses_a_command_and_the_login(cloud, ac, logged_in, code, reason):
    ac.behavior, ac.reject_code, ac.reject_reason = "reject", code, reason

    async def action(helper):
        await helper.connection(CONNECTED)
        cloud.tokens.clear()
        command = helper.start(set={"on": True})
        assert (await helper.reply(command, timeout=4))["ok"] is False
        await helper.connection(LOGGED_OUT)
        await helper.fail(set={"on": True})

    scenario(action)


def test_set_before_connecting(cloud, logged_in):
    async def action(helper):
        cloud.connect_gate = asyncio.Event()
        await helper.connection(CONNECTING)
        await helper.fail(set={"on": True})
        cloud.connect_gate.set()

    scenario(action)


def test_set_when_logged_out(cloud):
    async def action(helper):
        await helper.connection(LOGGED_OUT)
        await helper.fail(set={"on": True})

    scenario(action)


@pytest.mark.parametrize("order", ["set first", "drop first"])
def test_set_while_the_connection_drops(cloud, ac, logged_in, order):
    ac.values[POWER] = "01"
    ac.behavior = "ignore"

    async def action(helper):
        await helper.connection(CONNECTED)
        if order == "drop first":
            cloud.go_offline()
        command = helper.start(set={"target": 75})
        if order == "set first":
            await wait_until(lambda: ac.writes)
            cloud.go_offline()
        assert (await helper.reply(command, timeout=3))["ok"] is False

        ac.behavior = "accept"
        cloud.internet = True
        await helper.connection(CONNECTED)
        await helper.succeed(set={"target": 75})
        assert len(helper.replies(command)) == 1

    scenario(action)


def test_set_during_a_reconnect_command(cloud, ac, logged_in):
    ac.values[POWER] = "01"
    ac.behavior = "ignore"

    async def action(helper):
        await helper.connection(CONNECTED)
        command = helper.start(set={"target": 75})
        await wait_until(lambda: ac.writes)
        await helper.succeed(reconnect=True)
        assert (await helper.reply(command, timeout=4))["ok"] is False

    scenario(action)


# Bad commands


@pytest.mark.parametrize(
    "command",
    [
        {"id": 1},
        {"id": 1, "dance": True},
        {"id": 1, "set": {"on": True}, "logout": True},
        {"id": 1, "login": None},
        {"id": 1, "login": {}},
        {"id": 1, "login": {"email": EMAIL}},
        {"id": 1, "login": LOGIN | {"region": "Mars"}},
        {"id": 1, "login": LOGIN | {"email": 5}},
        {"id": 1, "login": LOGIN | {"password": ["x"]}},
        {"id": 1, "loginCode": "123456"},
        {"id": 1, "loginCode": 123456},
        {"id": 1, "loginCode": None},
        {"dance": True},
        ["set"],
        "set",
        5,
        None,
    ],
    ids=repr,
)
def test_bad_commands(cloud, logged_in, command):
    async def action(helper):
        await helper.connection(CONNECTED)
        count = len(helper.sent)
        await asyncio.wait_for(helper.service.handle(command), 5)
        [reply] = helper.sent[count:]
        assert reply["ok"] is False
        assert reply["id"] == (command.get("id") if isinstance(command, dict) else None)
        assert reply["error"]
        helper._next_id = 1
        await helper.succeed(set={"on": True})

    scenario(action)


# Logging in


def test_login(cloud, keychain):
    async def action(helper):
        await helper.connection(LOGGED_OUT)
        await helper.succeed(login=LOGIN)
        await helper.connection(CONNECTED)
        assert helper.updates("account")[-1] == {"account": {"email": EMAIL, "region": "US"}}
        assert helper.updates("needsCode") == []
        await helper.succeed(set={"on": True})

    scenario(action)
    assert accounts.load_account() == Account(EMAIL, "US")
    assert saved_token() in cloud.tokens
    assert PASSWORD not in repr(keychain)


def test_login_in_europe(cloud):
    async def action(helper):
        await helper.succeed(login=LOGIN | {"region": "EU"})
        await helper.until({"account": {"email": EMAIL, "region": "EU"}})

    scenario(action)
    assert cloud.logins == [(EMAIL, "eu-west-1")]
    assert accounts.load_account().region == "EU"


def test_login_with_code(cloud):
    cloud.code = "123456"

    async def action(helper):
        login = helper.start(login=LOGIN)
        await helper.until({"needsCode": True})
        await asyncio.sleep(0.05)
        assert helper.replies(login) == [], "replied before the login finished"
        await helper.succeed(loginCode="123456")
        assert (await helper.reply(login))["ok"] is True
        await helper.connection(CONNECTED)

    scenario(action)
    assert cloud.codes_sent == 1


def test_wrong_code_then_right_code(cloud):
    cloud.code = "123456"

    async def action(helper):
        login = helper.start(login=LOGIN)
        await helper.until({"needsCode": True})
        assert await helper.fail(loginCode="000000") == "wrongCode"
        assert await helper.fail(loginCode="111111") == "wrongCode"
        assert helper.replies(login) == []
        await helper.succeed(loginCode="123456")
        assert (await helper.reply(login))["ok"] is True

    scenario(action)


def test_wrong_password_when_logged_out(cloud, keychain):
    async def action(helper):
        await helper.connection(LOGGED_OUT)
        assert await helper.fail(login=LOGIN | {"password": "wrong-password"}) == "loginRefused"
        await asyncio.sleep(0.1)
        assert helper.updates("connection") == [LOGGED_OUT]
        assert "wrong-password" not in json.dumps(helper.sent)

    scenario(action)
    assert keychain == {}


@pytest.mark.parametrize("details", [LOGIN | {"password": "wrong-password"}, OTHER_LOGIN])
def test_failed_login_while_connected_changes_nothing(cloud, logged_in, details):
    async def action(helper):
        await helper.connection(CONNECTED)
        count = len(helper.sent)
        await helper.fail(login=details)
        await asyncio.sleep(0.1)
        assert [m for m in helper.sent[count:] if "id" not in m] == []
        await helper.succeed(set={"on": True})

    scenario(action)
    assert accounts.load_account() == logged_in
    assert saved_token() in cloud.tokens


def test_login_without_internet(cloud):
    cloud.internet = False

    async def action(helper):
        assert await helper.fail(login=LOGIN) == "unreachable"

    scenario(action)
    assert accounts.load_account() is None


def test_login_that_cannot_be_saved(cloud, monkeypatch):
    """Without the check, the app would say "logged in" and then ask to log in again."""

    def refuse(*_):
        raise KeyringError("the user said no")

    monkeypatch.setattr(keyring, "set_password", refuse)

    async def action(helper):
        assert await helper.fail(login=LOGIN) == "keychain"
        await asyncio.sleep(0.1)
        assert helper.updates("connection") == [LOGGED_OUT]

    scenario(action)


def test_code_that_cannot_be_sent(cloud, monkeypatch):
    cloud.code = "123456"

    async def refuse(*_):
        raise GeAuthFailedError("Missing session token for MFA; call async_login first")

    monkeypatch.setattr(GeSmartHqLogin, "async_send_code", refuse)

    async def action(helper):
        assert await helper.fail(login=LOGIN) == "codeNotSent"
        assert helper.updates("needsCode") == []

    scenario(action)


@pytest.mark.parametrize("code", [None, "123456"], ids=["password", "code"])
def test_new_terms_are_never_accepted_for_the_user(cloud, keychain, code):
    """The SDK would send the form by itself. Only the user may do that, at GE."""
    cloud.new_terms, cloud.code = True, code

    async def action(helper):
        login = helper.start(login=LOGIN)
        if code:
            await helper.until({"needsCode": True})
            assert await helper.fail(loginCode=code) == "termsRequired"
        assert (await helper.reply(login))["code"] == "termsRequired"
        assert cloud.terms_accepted == 0 and keychain == {}

        cloud.new_terms, cloud.code = False, None  # Accepted in the SmartHQ app.
        await helper.succeed(login=LOGIN)
        await helper.connection(CONNECTED)

    scenario(action)


def test_new_terms_after_the_code(cloud, monkeypatch):
    """This isn't a wrong code, so asking for another one would never end."""
    cloud.code = "123456"

    async def refuse(*_):
        raise GeAuthTermsRequiredError("Terms acceptance required.")

    monkeypatch.setattr(GeSmartHqLogin, "async_submit_code", refuse)

    async def action(helper):
        login = helper.start(login=LOGIN)
        await helper.until({"needsCode": True})
        assert await helper.fail(loginCode="123456") == "termsRequired"
        assert (await helper.reply(login))["code"] == "termsRequired"
        assert len(helper.updates("needsCode")) == 1

    scenario(action)


@pytest.mark.parametrize(
    ("error", "code"),
    [
        (NoAnswerError(), "noAnswer"),
        (AcOfflineError(), "acOffline"),
        (CommandRejectedError(), "refused"),
        (ConnectionError("Not connected to SmartHQ"), "unreachable"),
        (TimeoutError(), "unreachable"),
        (aiohttp.ServerDisconnectedError(), "unreachable"),
        (GeGeneralServerError("Server error (503)"), "unreachable"),
        (GeAuthFailedError("Login failed (400)"), "loginRefused"),
        (GeAuthTermsRequiredError("Terms acceptance required."), "termsRequired"),
        (ValueError("90°F is out of range"), "other"),
        (service.CommandError("Login cancelled"), "other"),
    ],
    ids=lambda value: value if isinstance(value, str) else type(value).__name__,
)
def test_error_codes(error, code):
    reply = service.failure(error)
    assert reply["ok"] is False and reply["code"] == code and reply["error"]


def test_cancel_login_waiting_for_a_code(cloud, logged_in):
    cloud.code = "123456"

    async def action(helper):
        await helper.connection(CONNECTED)
        login = helper.start(login=LOGIN)
        await helper.until({"needsCode": True})
        await helper.succeed(cancelLogin=True)
        assert (await helper.reply(login))["ok"] is False
        await helper.fail(loginCode="123456")  # nobody is waiting for it now
        assert helper.updates("connection")[-1] == CONNECTED

    scenario(action)
    assert accounts.load_account() == logged_in


def test_cancel_login_waiting_for_ge(cloud):
    async def action(helper):
        cloud.login_gate = asyncio.Event()
        login = helper.start(login=LOGIN)
        await wait_until(lambda: cloud.logins)
        await helper.succeed(cancelLogin=True)
        assert (await helper.reply(login))["ok"] is False
        cloud.login_gate.set()
        await asyncio.sleep(0.1)
        assert CONNECTED not in helper.sent

    scenario(action)
    assert accounts.load_account() is None


def test_two_logins_back_to_back(cloud, ac):
    """The first one is still waiting for GE when the second arrives."""
    cloud.passwords[OTHER_EMAIL] = "other-password"

    async def action(helper):
        first, second = helper.start(login=LOGIN), helper.start(login=OTHER_LOGIN)
        assert (await helper.reply(first))["ok"] is False
        assert (await helper.reply(second))["ok"] is True
        await helper.connection(CONNECTED)
        assert helper.updates("account")[-1]["account"]["email"] == OTHER_EMAIL
        await asyncio.sleep(0.1)
        assert len(helper.replies(first)) == len(helper.replies(second)) == 1

    scenario(action)
    assert accounts.load_account() == Account(OTHER_EMAIL, "EU")
    assert cloud.tokens[saved_token()] == OTHER_EMAIL


def test_three_logins_while_the_first_needs_a_code(cloud):
    cloud.code = "123456"

    async def action(helper):
        first = helper.start(login=LOGIN)
        await helper.until({"needsCode": True})
        second, third = helper.start(login=LOGIN), helper.start(login=LOGIN)
        assert (await helper.reply(first))["ok"] is False
        assert (await helper.reply(second))["ok"] is False
        await wait_until(lambda: len(helper.updates("needsCode")) >= 2)
        await asyncio.sleep(0.05)
        await helper.succeed(loginCode="123456")
        assert (await helper.reply(third))["ok"] is True

    scenario(action)


@pytest.mark.parametrize("command", ["cancelLogin", "logout"])
def test_login_right_after_cancelling_one(cloud, command):
    """The cancel is for the login before it, not for the one that follows."""
    cloud.code = "123456"

    async def action(helper):
        first = helper.start(login=LOGIN)
        await helper.until({"needsCode": True})
        cancel = helper.start(**{command: True})
        second = helper.start(login=LOGIN)
        assert (await helper.reply(first))["ok"] is False
        assert (await helper.reply(cancel))["ok"] is True
        await wait_until(lambda: len(helper.updates("needsCode")) == 2)
        await asyncio.sleep(0.05)
        assert helper.replies(second) == []
        await helper.succeed(loginCode="123456")
        assert (await helper.reply(second))["ok"] is True
        await helper.connection(CONNECTED)

    scenario(action)


def test_code_in_progress_when_the_login_is_cancelled(cloud):
    """The loginCode command still gets its one reply."""
    cloud.code = "123456"

    async def action(helper):
        login = helper.start(login=LOGIN)
        await helper.until({"needsCode": True})
        code, cancel = helper.start(loginCode="000000"), helper.start(cancelLogin=True)
        for command in (login, code):
            assert (await helper.reply(command))["ok"] is False
        assert (await helper.reply(cancel))["ok"] is True

    scenario(action)


def test_other_account_while_connected(cloud, ac, logged_in):
    cloud.passwords[OTHER_EMAIL] = "other-password"
    ac.owner = EMAIL
    unit = window()
    unit.owner = OTHER_EMAIL
    cloud.acs[unit.mac] = unit

    async def action(helper):
        await helper.connection(CONNECTED)
        await asyncio.sleep(0.1)  # the next test covers a login at this very moment
        await helper.succeed(login=OTHER_LOGIN)
        await helper.do(set={"on": True})  # straight away, whatever the answer
        await wait_until(
            lambda: helper.updates("capabilities")[-1]["capabilities"]["applianceId"] == unit.mac,
            what="the other account's AC",
        )
        await helper.connection(CONNECTED)
        await helper.succeed(set={"on": True, "fan": "Low"})
        await wait_until(lambda: len(cloud.open_sockets) == 1)
        assert helper.updates("account")[-1] == {
            "account": {"email": OTHER_EMAIL, "region": "EU"}
        }

    scenario(action)
    assert ac.writes == [], "a command went to the previous account's AC"
    assert unit[FAN] == "02"
    assert accounts.load_account() == Account(OTHER_EMAIL, "EU")


def test_other_account_logs_in_just_as_the_first_connects(cloud, ac, logged_in):
    """The new account must not go looking for the previous account's AC."""
    cloud.passwords[OTHER_EMAIL] = "other-password"
    ac.owner = EMAIL
    unit = window()
    unit.owner = OTHER_EMAIL
    cloud.acs[unit.mac] = unit

    async def action(helper):
        while CONNECTED not in helper.sent:
            await asyncio.sleep(0)
        await helper.succeed(login=OTHER_LOGIN)
        await wait_until(
            lambda: helper.updates("capabilities")[-1]["capabilities"]["applianceId"] == unit.mac,
            what="the other account's AC",
        )

    scenario(action)


# Logging out


def test_logout(cloud, logged_in, keychain):
    async def action(helper):
        await helper.connection(CONNECTED)
        await helper.succeed(logout=True)
        await helper.connection(LOGGED_OUT)
        await helper.until({"account": None})
        await wait_until(lambda: not cloud.open_sockets)
        await asyncio.sleep(0.3)
        assert keychain == {}
        after = helper.sent[helper.sent.index(LOGGED_OUT) + 1 :]
        assert not [m for m in after if "state" in m or "capabilities" in m or "connection" in m]
        await helper.fail(set={"on": True})

    scenario(action)
    assert keychain == {}


def test_logout_that_macos_refuses(cloud, logged_in, keychain, monkeypatch):
    """The login is still saved, so the helper must not say that it is gone."""
    delete = keyring.delete_password

    def refuse(*_):
        raise PasswordDeleteError("denied")

    async def action(helper):
        await helper.connection(CONNECTED)
        monkeypatch.setattr(keyring, "delete_password", refuse)
        assert await helper.fail(logout=True) == "keychain"
        assert LOGGED_OUT not in helper.sent and {"account": None} not in helper.sent
        assert len(keychain) == 1
        await helper.succeed(set={"on": True})  # Nothing changed.

        monkeypatch.setattr(keyring, "delete_password", delete)
        await helper.succeed(logout=True)
        await helper.connection(LOGGED_OUT)
        assert keychain == {}

    scenario(action)


@pytest.mark.parametrize("log_out_first", [True, False])
def test_ac_is_sent_again_after_a_login(cloud, logged_in, log_out_first):
    """The app clears its copy, so it needs everything again, even if unchanged."""

    async def action(helper):
        await helper.connection(CONNECTED)
        first = helper.updates("capabilities") + helper.updates("state")
        if log_out_first:
            await helper.succeed(logout=True)
            await helper.connection(LOGGED_OUT)
        start = len(helper.sent)
        await helper.succeed(login=LOGIN)
        end = await helper.until(CONNECTED, after=start)
        again = [m for m in helper.sent[start:end] if "capabilities" in m or "state" in m]
        assert again == first
        await helper.succeed(set={"on": True})

    scenario(action)


@pytest.mark.parametrize("how", ["reconnect", "dropped", "failed login", "cancelled login"])
def test_ac_is_not_sent_again_within_a_login(cloud, ac, logged_in, how):
    async def action(helper):
        await helper.connection(CONNECTED)
        requests = ac.update_requests
        if how == "reconnect":
            await helper.succeed(reconnect=True)
        elif how == "dropped":
            cloud.go_offline()
            await helper.connection(CONNECTING)
            cloud.internet = True
        elif how == "failed login":
            await helper.fail(login=LOGIN | {"password": "wrong-password"})
            await helper.succeed(reconnect=True)
        else:
            cloud.code = "123456"
            login = helper.start(login=LOGIN)
            await helper.until({"needsCode": True})
            await helper.succeed(cancelLogin=True)
            await helper.reply(login)
            await helper.succeed(reconnect=True)
        await wait_until(lambda: ac.update_requests > requests)
        await helper.connection(CONNECTED)
        await asyncio.sleep(1.2)  # longer than any periodic check
        assert len(helper.updates("capabilities")) == len(helper.updates("state")) == 1

    scenario(action)


def test_logout_cancels_a_login(cloud, logged_in, keychain):
    cloud.code = "123456"

    async def action(helper):
        login = helper.start(login=LOGIN)
        await helper.until({"needsCode": True})
        await helper.succeed(logout=True)
        assert (await helper.reply(login))["ok"] is False
        await helper.connection(LOGGED_OUT)

    scenario(action)
    assert keychain == {}


def test_logout_during_a_set(cloud, ac, logged_in):
    ac.values[POWER] = "01"
    ac.behavior = "ignore"

    async def action(helper):
        await helper.connection(CONNECTED)
        command = helper.start(set={"target": 75})
        await wait_until(lambda: ac.writes)
        await helper.succeed(logout=True)
        assert (await helper.reply(command, timeout=4))["ok"] is False
        await helper.connection(LOGGED_OUT)

    scenario(action)


def test_logout_while_opening_the_connection(cloud, logged_in, keychain):
    async def action(helper):
        cloud.connect_gate = asyncio.Event()
        await helper.connection(CONNECTING)
        await wait_until(lambda: cloud.refreshes)
        await asyncio.sleep(0.05)
        await helper.succeed(logout=True)
        await helper.connection(LOGGED_OUT)
        cloud.connect_gate.set()
        await asyncio.sleep(0.3)
        assert helper.updates("connection")[-1] == LOGGED_OUT
        assert not cloud.open_sockets

    scenario(action)
    assert keychain == {}


@pytest.mark.parametrize("how", ["logout", "other account"])
def test_token_arriving_after_logout_is_not_saved(cloud, logged_in, keychain, how):
    """GE answers the token refresh of the old connection only after the logout."""
    cloud.passwords[OTHER_EMAIL] = "other-password"

    async def action(helper):
        cloud.refresh_gate = asyncio.Event()
        await wait_until(lambda: cloud.refreshes)
        if how == "logout":
            await helper.succeed(logout=True)
        else:
            await helper.succeed(login=OTHER_LOGIN)
        cloud.refresh_gate.set()
        await asyncio.sleep(0.5)

    scenario(action)
    if how == "logout":
        assert keychain == {}
    else:
        assert accounts.load_account() == Account(OTHER_EMAIL, "EU")
        assert cloud.tokens[saved_token()] == OTHER_EMAIL


async def token_refresh_starts(helper, cloud, when: str) -> None:
    """Leave the connection waiting for GE's answer to a token refresh."""
    if when == "first connection":
        cloud.refresh_gate = asyncio.Event()
        await wait_until(lambda: cloud.refreshes)
    else:
        await helper.connection(CONNECTED)
        cloud.refresh_gate = asyncio.Event()
        count = len(cloud.refreshes)
        cloud.drop()
        await wait_until(lambda: len(cloud.refreshes) > count)


@pytest.mark.parametrize("when", ["first connection", "after a drop"])
@pytest.mark.parametrize("answer", ["during the login", "after the login"])
def test_same_account_login_during_a_token_refresh(cloud, logged_in, when, answer):
    """The old connection's late token must not replace the new login's."""
    cloud.revoke_used = True

    async def action(helper):
        await token_refresh_starts(helper, cloud, when)
        login = helper.start(login=LOGIN)
        if answer == "during the login":
            cloud.refresh_gate.set()
        assert (await helper.reply(login))["ok"] is True
        cloud.refresh_gate.set()
        await helper.connection(CONNECTED, timeout=8)
        await helper.succeed(set={"on": True})
        await asyncio.sleep(0.1)

    scenario(action)
    token = saved_token()
    assert cloud.first_token(token) != SAVED_TOKEN, "saved the old connection's token"
    assert token in cloud.tokens, "GE no longer accepts the saved token"

    async def next_start(helper):
        await helper.connection(CONNECTED)

    scenario(next_start)


@pytest.mark.parametrize("when", ["first connection", "after a drop"])
def test_reconnect_during_a_token_refresh(cloud, logged_in, when):
    """GE has replaced the token, so losing the new one would log the user out."""
    cloud.revoke_used = True

    async def action(helper):
        await token_refresh_starts(helper, cloud, when)
        old = saved_token()
        await helper.succeed(reconnect=True)
        await asyncio.sleep(0.05)
        cloud.refresh_gate.set()
        await wait_until(lambda: len(cloud.sockets) == (1 if when == "first connection" else 2))
        await helper.connection(CONNECTED)
        await helper.succeed(set={"on": True})
        assert saved_token() != old
        assert LOGGED_OUT not in helper.sent

    scenario(action)
    assert saved_token() in cloud.tokens


def test_quitting_during_a_token_refresh(cloud, logged_in):
    cloud.revoke_used = True

    async def action(helper):
        await token_refresh_starts(helper, cloud, "first connection")
        asyncio.get_running_loop().call_later(0.1, cloud.refresh_gate.set)

    scenario(action)
    assert saved_token() in cloud.tokens


# Leaving an AC behind


def two_accounts(cloud, ac):
    cloud.passwords[OTHER_EMAIL] = "other-password"
    ac.owner = EMAIL
    ac.values[POWER] = "01"
    unit = window()
    unit.owner = OTHER_EMAIL
    cloud.acs[unit.mac] = unit
    return unit


@pytest.mark.parametrize("command", [{"logout": True}, {"login": OTHER_LOGIN}], ids=["logout", "login"])
@pytest.mark.parametrize("moment", ["account", "ok"])
def test_set_right_after_leaving_never_reaches_the_old_ac(cloud, ac, logged_in, command, moment):
    """Send one at the exact moment the app hears about it, and more just after."""
    unit = two_accounts(cloud, ac)
    sets = []

    async def action(helper):
        await helper.connection(CONNECTED)

        def on_send(message):
            if moment in message and not sets:
                sets.append(helper.start(set={"target": 75}))

        helper.on_send = on_send
        leaving = helper.start(**command)
        await wait_until(lambda: sets)
        for _ in range(30):
            sets.append(helper.start(set={"target": 76}))
            await asyncio.sleep(0)
        assert (await helper.reply(leaving))["ok"] is True
        replies = [await helper.reply(i) for i in sets]
        assert replies[0]["ok"] is False
        if "logout" in command:
            assert not any(r["ok"] for r in replies)
            assert not unit.writes
        await asyncio.sleep(0.1)

    scenario(action)
    assert ac.writes == []


def test_set_in_the_same_moment_as_a_logout(cloud, ac, logged_in):
    ac.values[POWER] = "01"

    async def action(helper):
        await helper.connection(CONNECTED)
        logout, command = helper.start(logout=True), helper.start(set={"target": 75})
        assert (await helper.reply(logout))["ok"] is True
        assert (await helper.reply(command))["ok"] is False

    scenario(action)
    assert ac.writes == []


@pytest.mark.parametrize("command", [{"logout": True}, {"login": OTHER_LOGIN}], ids=["logout", "login"])
def test_sets_in_progress_stop_when_leaving(cloud, ac, logged_in, command):
    """Neither the rest of a change nor the ones queued behind it are sent.

    The simulated GE connects the next account within milliseconds, so its AC is
    ready before the queued changes get their turn. They still aren't for it.
    """
    unit = two_accounts(cloud, ac)
    unit.values[POWER] = "01"
    ac.delay = 0.3

    async def action(helper):
        await helper.connection(CONNECTED)
        sets = [
            helper.start(set={"mode": "Dry", "fan": "Low"}),
            helper.start(set={"on": False}),
            helper.start(set={"fan": "Med"}),
        ]
        await wait_until(lambda: ac.writes)
        await helper.succeed(**command)
        assert [(await helper.reply(i))["ok"] for i in sets] == [False] * 3
        await asyncio.sleep(0.5)
        assert ac.written == [ErdCode.AC_OPERATION_MODE]
        assert unit.writes == []
        if "login" in command:
            await helper.connection(CONNECTED)
            await helper.succeed(set={"fan": "Med"})  # one meant for it does arrive
            assert unit.written == [FAN]

    scenario(action)


def test_queued_set_when_the_next_ac_is_ready_first(cloud, ac, logged_in):
    """Wait for the new AC to be connected while a change still occupies the queue."""
    unit = two_accounts(cloud, ac)
    unit.values[POWER] = "01"

    async def action(helper):
        await helper.connection(CONNECTED)
        async with helper.service._setting:  # a change that is taking its time
            queued = [helper.start(set={"target": t}) for t in (75, 80)]
            await asyncio.sleep(0.02)
            start = len(helper.sent)
            await helper.succeed(login=OTHER_LOGIN)
            await helper.until(CONNECTED, after=start)
            assert not any(helper.replies(i) for i in queued)
            new = helper.start(set={"target": 66})
            await asyncio.sleep(0.02)
        assert [(await helper.reply(i))["ok"] for i in (*queued, new)] == [False, False, True]

    scenario(action)
    assert ac.writes == []
    assert unit.writes == [(TARGET, "0042")]


def test_other_account_without_an_ac(cloud, ac, logged_in):
    cloud.passwords[OTHER_EMAIL] = "other-password"
    ac.owner = EMAIL

    async def action(helper):
        await helper.connection(CONNECTED)
        start = len(helper.sent)
        await helper.succeed(login=OTHER_LOGIN)
        await helper.connection(NO_APPLIANCE)
        assert not [m for m in helper.sent[start:] if "state" in m or "capabilities" in m]

    scenario(action)


# Promptness: nothing should wait for a periodic check


@pytest.mark.parametrize("log_out_first", [True, False])
def test_updates_after_a_new_connection_are_prompt(cloud, ac, logged_in, log_out_first):
    async def action(helper):
        loop = asyncio.get_running_loop()
        await helper.connection(CONNECTED)
        for _ in range(5):
            await asyncio.sleep(0.13)  # land at different points of a periodic check
            if log_out_first:
                await helper.succeed(logout=True)
                assert helper.updates("connection")[-1] == LOGGED_OUT
            start, began = len(helper.sent), loop.time()
            await helper.succeed(login=LOGIN)
            await helper.until(CONNECTED, after=start)
            assert loop.time() - began < 0.4

    scenario(action)


def test_updates_after_a_reconnect_are_prompt(cloud, ac, logged_in):
    async def action(helper):
        loop = asyncio.get_running_loop()
        await helper.connection(CONNECTED)
        for target in range(75, 80):
            await asyncio.sleep(0.13)
            ac.values[TARGET] = f"{target:04x}"  # GE didn't tell us; the new connection will
            began = loop.time()
            await helper.succeed(reconnect=True)
            await wait_until(lambda: helper.updates("state")[-1]["state"]["target"] == target)
            assert loop.time() - began < 0.4
            await helper.connection(CONNECTED)

    scenario(action)


def test_lost_connection_is_reported_promptly(cloud, logged_in):
    async def action(helper):
        loop = asyncio.get_running_loop()
        await helper.connection(CONNECTED)
        began = loop.time()
        cloud.go_offline()
        await helper.connection(CONNECTING)
        assert loop.time() - began < 0.4

    scenario(action)


@pytest.mark.parametrize(
    "command",
    [{"reconnect": True}, {"login": LOGIN}, {"logout": True}, None],
    ids=["reconnect", "login", "logout", "quit"],
)
def test_nothing_waits_for_the_sdks_next_try(cloud, logged_in, sessions, command):
    """After an outage the SDK sleeps for up to a minute before it tries again."""

    async def go():
        loop = asyncio.get_running_loop()
        helper = Helper()
        async with helper:
            await helper.connection(CONNECTED)
            cloud.retry_delay = 60
            cloud.go_offline()
            await helper.connection(CONNECTING)
            await asyncio.sleep(0.1)
            cloud.internet = True

            began = loop.time()
            if command is None:
                helper.running.cancel()
                await asyncio.wait({helper.running}, timeout=8)
            else:
                await helper.succeed(**command)
                if "logout" in command:
                    await wait_until(lambda: all(s.closed for s in sessions), 8)
                else:
                    await helper.connection(CONNECTED, timeout=8)
            assert loop.time() - began < 0.7

    run(go())
    assert all(session.closed for session in sessions)


@pytest.mark.parametrize("command", ["reconnect", "quit"])
@pytest.mark.parametrize("wait", [0, 0.004], ids=["no wait", "timed wait"])
def test_token_survives_leaving_as_the_sdk_wakes_up(cloud, logged_in, command, wait):
    """Leave at every moment around the end of the wait, as the token refresh starts.

    GE accepts each token once, so a new one that isn't saved logs the user out.
    """
    cloud.revoke_used = True
    cloud.retry_delay = wait
    cloud.refresh_seconds = 0.003
    refreshing = []  # whether the refresh had started when we left

    async def lost_after(turns: int) -> bool:
        cloud.tokens[SAVED_TOKEN] = EMAIL
        accounts.save_account(logged_in)
        sent = []
        helper = AcService(sent.append)
        running = asyncio.create_task(helper.run())
        await wait_until(lambda: CONNECTED in sent)
        await asyncio.sleep(0.01)
        client, count = helper.ac.client, len(cloud.refreshes)
        cloud.drop()
        if wait:
            while client.state is not GeClientState.WAITING:
                await asyncio.sleep(0)
            await asyncio.sleep(wait - 0.0005)
        for _ in range(turns):
            await asyncio.sleep(0)
        refreshing.append(len(cloud.refreshes) > count)
        if command == "reconnect":
            sockets = len(cloud.sockets)
            await helper.handle({"id": 1, "reconnect": True})
            await wait_until(lambda: len(cloud.sockets) > sockets and cloud.open_sockets)
            await asyncio.sleep(0.02)
        running.cancel()
        await asyncio.wait({running}, timeout=6)
        assert running.done()
        return saved_token() not in cloud.tokens or LOGGED_OUT in sent

    async def go():
        lost = [turns for turns in range(0, 60, 1 if not wait else 3) if await lost_after(turns)]
        assert not lost, f"the new token was lost after this many turns: {lost}"
        assert len(set(refreshing)) == 2, "never left both before and after the refresh began"

    run(go(), timeout=60)


# Secrets and stopping


def test_password_is_never_logged(cloud, keychain, caplog, capfd):
    caplog.set_level(logging.DEBUG)
    cloud.code = "123456"

    async def action(helper):
        await helper.fail(login=LOGIN | {"password": "wrong-password"})
        login = helper.start(login=LOGIN)
        await helper.until({"needsCode": True})
        await helper.fail(loginCode="000000")
        await helper.succeed(loginCode="123456")
        await helper.reply(login)
        await helper.connection(CONNECTED)
        assert "wrong-password" not in json.dumps(helper.sent)

    scenario(action)
    out, err = capfd.readouterr()
    for text in (caplog.text, out, err, repr(keychain)):
        assert PASSWORD not in text and "wrong-password" not in text


def test_cancelling_run_cleans_up(cloud, logged_in):
    async def go():
        helper = Helper()
        async with helper:
            await helper.connection(CONNECTED)
        assert helper.running.done()
        assert cloud.open_sockets == []
        await asyncio.sleep(0.05)
        left = asyncio.all_tasks() - helper.before
        assert not left, f"tasks left running: {left}"

    run(go())


@pytest.mark.parametrize(
    "command", [{"logout": True}, {"reconnect": True}, {"login": LOGIN}], ids=lambda c: next(iter(c))
)
def test_cancelling_run_just_after_a_command(cloud, logged_in, sessions, command):
    """The app quits while the old connection is still being closed.

    The moment matters, so try many: cancel after 0, 1, 2… turns of the event loop.
    """

    async def still_running_after(turns: int) -> bool:
        accounts.save_account(logged_in)
        sent = []
        helper = AcService(sent.append)
        running = asyncio.create_task(helper.run())
        await wait_until(lambda: CONNECTED in sent)
        await helper.handle({"id": 1} | command)
        for _ in range(turns):
            await asyncio.sleep(0)
        running.cancel()
        # disconnect() may take its full 5 s, if GE was still answering a token
        # refresh. Ignoring the cancel means never ending at all.
        await asyncio.wait({running}, timeout=6)
        return not running.done()

    async def go():
        stuck = [turns for turns in range(15) if await still_running_after(turns)]
        assert not stuck, f"run() ignored being cancelled after this many turns: {stuck}"
        assert cloud.open_sockets == []
        unclosed = [i for i, session in enumerate(sessions) if not session.closed]
        assert not unclosed, f"sessions left open: {unclosed} of {len(sessions)}"

    run(go(), timeout=50)


def test_crash_ends_run(cloud, logged_in, monkeypatch):
    """A crash in the background must surface, not leave a helper that does nothing."""

    def crash(_):
        raise RuntimeError("simulated crash")

    async def go():
        sent = []
        helper = AcService(sent.append)
        running = asyncio.create_task(helper.run())
        await wait_until(lambda: CONNECTED in sent)
        monkeypatch.setattr(service.AcController, "get_state", crash)
        await asyncio.wait({running}, timeout=8)
        assert running.done() and running.exception() is not None

    run(go())


def test_keychain_is_read_only_once(cloud, logged_in, keychain, monkeypatch):
    """After an update, macOS asks the user about every read."""
    reads = []
    original = keyring.get_password

    def read(*args):
        reads.append(args)
        return original(*args)

    monkeypatch.setattr(keyring, "get_password", read)

    async def action(helper):
        await helper.connection(CONNECTED)
        sockets = len(cloud.sockets)
        await helper.succeed(reconnect=True)
        await wait_until(lambda: len(cloud.sockets) > sockets and cloud.open_sockets)
        await helper.succeed(login=LOGIN)
        await helper.connection(CONNECTED)

    scenario(action)
    assert reads == [(accounts.SERVICE, accounts.ACCOUNT_KEY)]
    assert len(keychain) == 1


def test_stays_logged_in_when_a_new_token_cannot_be_saved(cloud, logged_in, monkeypatch):
    """GE accepts each token once, so the next connection needs the unsaved one."""
    cloud.revoke_used = True

    def refuse(*_):
        raise KeyringError("locked")

    monkeypatch.setattr(keyring, "set_password", refuse)

    async def action(helper):
        await helper.connection(CONNECTED)
        await wait_until(lambda: helper.service.account.token != SAVED_TOKEN)
        sockets = len(cloud.sockets)
        await helper.succeed(reconnect=True)
        await wait_until(lambda: len(cloud.sockets) > sockets and cloud.open_sockets)
        await wait_until(lambda: helper.service.ac and helper.service.ac.is_online)
        await helper.succeed(set={"on": True})
        assert LOGGED_OUT not in helper.sent

    scenario(action)


def test_saved_login_without_a_token(cloud, keychain):
    """Versions before 1.0 kept the token in an entry of its own."""
    login = json.dumps({"email": EMAIL, "region": "US"})
    keychain[accounts.SERVICE, accounts.ACCOUNT_KEY] = login

    async def action(helper):
        await helper.connection(LOGGED_OUT)
        await helper.succeed(login=LOGIN)
        await helper.connection(CONNECTED)

    scenario(action)
    assert cloud.tokens[saved_token()] == EMAIL


def test_damaged_saved_login(cloud, keychain):
    """The user can log in again, which replaces it."""
    keychain[accounts.SERVICE, accounts.ACCOUNT_KEY] = "not JSON"

    async def action(helper):
        await helper.connection(LOGGED_OUT)
        await helper.succeed(login=LOGIN)
        await helper.connection(CONNECTED)

    scenario(action)
    assert cloud.tokens[saved_token()] == EMAIL


def test_saved_token_used_first(cloud, logged_in):
    async def action(helper):
        await helper.connection(CONNECTED)

    scenario(action)
    assert cloud.refreshes == [SAVED_TOKEN] and cloud.logins == []


def test_two_acs_stay_on_the_first(cloud, ac, logged_in):
    async def action(helper):
        await helper.connection(CONNECTED)
        other = portable("AABBCCDDEE00")
        cloud.acs = {other.mac: other} | cloud.acs  # now listed first
        await helper.succeed(reconnect=True)
        await wait_until(lambda: len(cloud.sockets) == 2 and other.update_requests)
        await helper.connection(CONNECTED)
        await wait_until(lambda: helper.service.ac and helper.service.ac.is_online)
        await helper.succeed(set={"on": True})
        assert ac.writes and not other.writes

    scenario(action)
