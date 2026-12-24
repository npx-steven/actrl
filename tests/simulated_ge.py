"""A simulated GE cloud with simulated air conditioners.

Only the network edge is replaced: aiohttp's requests, and the `connect` that
opens the SDK's websocket. Everything above it is real, including the SDK's
login pages, token refresh, reconnect loop and message parsing, and our own
SmartHqClient subclass.

    cloud = SimCloud([portable()])
    cloud.install(monkeypatch)
"""

import asyncio
import json
from collections.abc import Callable
from types import SimpleNamespace
from urllib.parse import urlsplit

import aiohttp
from aiohttp.client_middlewares import build_client_middlewares
from gehomesdk import ErdCode, GeAppliance
from gehomesdk.clients import base_client, websocket_client
from gehomesdk.clients.const import (
    API_URL,
    LOGIN_URL,
    MFA_SENDTOTP_PATH,
    MFA_VERIFY_PATH,
    OAUTH2_REDIRECT_URI,
)
from websockets.exceptions import ConnectionClosedError
from websockets.protocol import State
from yarl import URL

from ge_ac import accounts

EMAIL = "name@example.com"
PASSWORD = "test-password"
SAVED_TOKEN = "saved-token"
USER_ID = "SIMUSER"


def saved_token() -> str | None:
    """The refresh token in the fake Keychain, or None if no login is saved."""
    account = accounts.load_account()
    return account.token if account else None


def model_number(text: str) -> str:
    """Encode the way GE does: a length byte, then the text padded with zeros."""
    return (bytes([32]) + text.encode("ascii").ljust(32, b"\0")).hex()


class SimAc:
    """One appliance: its raw values and how it answers commands.

    behavior is one of:
        accept   apply the value, acknowledge it and publish it
        ignore   never answer
        reject   GE answers success=false with reject_code
        drop     the connection breaks instead of an answer
    behaviors overrides it for single codes.
    """

    def __init__(self, mac: str, values: dict[ErdCode, str], online: bool = True):
        self.mac = mac
        self.values = dict(values)
        self.online = online
        self.behavior = "accept"
        self.behaviors: dict[ErdCode, str] = {}
        self.reject_code = 500
        self.reject_reason = "simulated rejection"
        self.delay = 0.0  # seconds before a command is answered
        self.reports = True  # False: never answers a request for its values
        self.report_error: int | None = None  # GE refuses such requests with this code
        self.writes: list[tuple[ErdCode, str]] = []  # every command, in order
        self.update_requests = 0
        self.in_flight = 0
        self.max_in_flight = 0
        self.owner: str | None = None  # email of the only account it is on

    def __getitem__(self, code: ErdCode) -> str:
        return self.values[code]

    @property
    def written(self) -> list[ErdCode]:
        return [code for code, _ in self.writes]


PORTABLE = {
    ErdCode.APPLIANCE_TYPE: "16",
    ErdCode.MODEL_NUMBER: model_number("PPHV10WWF"),
    ErdCode.TEMPERATURE_UNIT: "00",
    ErdCode.BRAND: "06",
    ErdCode.AC_POWER_STATUS: "00",
    ErdCode.AC_OPERATION_MODE: "00",
    ErdCode.AC_FAN_SETTING: "08",
    ErdCode.AC_TARGET_TEMPERATURE: "0046",
    ErdCode.AC_AMBIENT_TEMPERATURE: "0048",
    ErdCode.AC_AVAILABLE_MODES: "C2",
    ErdCode.AC_AVAILABLE_FAN_SPEEDS: "0F",
    ErdCode.SAC_TARGET_TEMPERATURE_RANGE: "3D56",
}


def _make(mac: str, values: dict[ErdCode, str], online: bool, changes: dict[str, str | None]):
    """changes replaces values by ErdCode name; None removes one."""
    merged = values | {ErdCode[name]: raw for name, raw in changes.items()}
    return SimAc(mac, {c: raw for c, raw in merged.items() if raw is not None}, online)


def portable(mac: str = "AABBCCDDEE01", online: bool = True, **changes: str | None) -> SimAc:
    """The real PPHV10WWF's values."""
    return _make(mac, PORTABLE, online, changes)


def window(mac: str = "AABBCCDDEE02", online: bool = True, **changes: str | None) -> SimAc:
    """GE window unit: cool, fan and energy saver, with a filter status."""
    values = PORTABLE | {
        ErdCode.APPLIANCE_TYPE: "0A",
        ErdCode.BRAND: "05",
        ErdCode.MODEL_NUMBER: model_number("WINDOWTEST"),
        ErdCode.AC_AVAILABLE_MODES: "C4",
        ErdCode.SAC_TARGET_TEMPERATURE_RANGE: "4056",
        ErdCode.AC_FILTER_STATUS: "00",
    }
    return _make(mac, values, online, changes)


def split(mac: str = "AABBCCDDEE03", online: bool = True, **changes: str | None) -> SimAc:
    """Haier split: heat, dry, auto, cool and fan, with sleep and swing."""
    values = PORTABLE | {
        ErdCode.APPLIANCE_TYPE: "0E",
        ErdCode.BRAND: "02",
        ErdCode.MODEL_NUMBER: model_number("SPLITTEST"),
        ErdCode.AC_AVAILABLE_MODES: "E3",
        ErdCode.SAC_SLEEP_MODE: "00",
        ErdCode.SAC_AUTO_SWING_MODE: "00",
    }
    return _make(mac, values, online, changes)


def bare(mac: str = "AABBCCDDEE04") -> SimAc:
    """Reports nothing but its type and power."""
    return SimAc(mac, {ErdCode.APPLIANCE_TYPE: "0A", ErdCode.AC_POWER_STATUS: "00"})


def celsius(mac: str = "AABBCCDDEE05", **changes: str | None) -> SimAc:
    """The portable set to °C, with a 21°C target."""
    values = {"TEMPERATURE_UNIT": "01", "AC_TARGET_TEMPERATURE": "0015"} | changes
    return portable(mac, **values)


def fridge(mac: str = "AABBCCDDEE06") -> SimAc:
    return SimAc(mac, {ErdCode.APPLIANCE_TYPE: "03", ErdCode.BRAND: "05"})


class _NoClient:
    client_priority = 0


def appliance(ac: SimAc) -> GeAppliance:
    """A real SDK appliance holding the AC's values, without any connection."""
    result = GeAppliance(ac.mac, _NoClient())
    result.update_erd_values({code.value: raw for code, raw in ac.values.items()})
    result.initialized = True
    if ac.online:
        result.set_available()
    return result


class SimCloud:
    def __init__(self, acs: list[SimAc] = ()):
        self.acs = {ac.mac: ac for ac in acs}

        # Accounts and logins
        self.passwords = {EMAIL: PASSWORD}
        self.code: str | None = None  # set it to make logins ask for this code
        self.codes_sent = 0
        self.new_terms = False  # True: logins end at a page with terms to accept
        self.terms_accepted = 0
        self.tokens = {SAVED_TOKEN: EMAIL}  # refresh tokens GE accepts
        self.revoke_used = False  # True: each refresh token works only once
        self.replaced: dict[str, str | None] = {}  # new token -> the one it replaced
        self.logins: list[tuple[str, str]] = []  # (email, region cookie) per password login
        self.refreshes: list[str] = []  # refresh tokens used
        self.login_gate: asyncio.Event | None = None  # holds password logins until set
        self.refresh_gate: asyncio.Event | None = None  # holds refresh answers until set
        self.refresh_seconds = 0.0  # how long the answer to a refresh takes
        self.connect_gate: asyncio.Event | None = None  # holds new sockets until set
        self._issued = 0
        self._logging_in = ""
        self.current_account = ""  # whose token was used last

        # Network
        self.internet = True
        self.retry_delay = 0.02  # replaces the SDK's 5 to 60 seconds
        self.sockets: list[SimSocket] = []
        self.frames: list[dict] = []  # everything sent over the socket, in order
        self._tasks: set[asyncio.Task] = set()

    def install(self, monkeypatch) -> None:
        cloud = self

        async def request(session, method, url, **kwargs):
            async def answer(request):
                return await cloud._http(session, request.method, str(request.url), **kwargs)

            # aiohttp runs these inside the method that this one replaces.
            send = build_client_middlewares(answer, session._middlewares)
            return await send(SimpleNamespace(method=method.upper(), url=URL(url)))

        monkeypatch.setattr(aiohttp.ClientSession, "_request", request)
        monkeypatch.setattr(websocket_client, "connect", lambda *_, **__: _Connect(cloud))
        monkeypatch.setattr(
            base_client.GeBaseClient, "_get_retry_delay", lambda _: cloud.retry_delay
        )

    # What happens in the world

    @property
    def open_sockets(self) -> list["SimSocket"]:
        return [s for s in self.sockets if s.state is State.OPEN]

    def first_token(self, token: str) -> str:
        """The token that this one goes back to, through every refresh."""
        while (older := self.replaced.get(token)) is not None:
            token = older
        return token

    def push(self, ac: SimAc, code: ErdCode, raw: str) -> None:
        """Someone changes a setting on the AC itself."""
        ac.values[code] = raw
        for socket in self.open_sockets:
            socket.deliver(_publish(ac, code, raw))

    def set_online(self, ac: SimAc, online: bool) -> None:
        """GE loses or regains contact with the AC."""
        ac.online = online
        for socket in self.open_sockets:
            socket.deliver(self._appliance_list())

    def drop(self) -> None:
        for socket in self.open_sockets:
            socket.drop()

    def go_offline(self) -> None:
        """The Mac loses its internet connection."""
        self.internet = False
        self.drop()

    # HTTP

    async def _http(self, session, method: str, url: str, **kwargs) -> "_Response":
        await asyncio.sleep(0)
        if not self.internet:
            raise aiohttp.ClientConnectionError("simulated: no internet")
        parts = urlsplit(url)
        host, path = f"{parts.scheme}://{parts.netloc}", parts.path
        data = kwargs.get("data") or {}

        if host == API_URL and path == "/v1/websocket":
            return _Response(200, {"endpoint": "wss://simulated.invalid", "userId": USER_ID})
        if host != LOGIN_URL:
            raise AssertionError(f"Request to an unexpected address: {url}")

        if path == "/oauth2/auth":
            return _Response(200, '<form id="frmsignin"><input name="_csrf" value="c1"></form>')

        if path == "/oauth2/g_authenticate":
            cookies = {c.key: c.value for c in session.cookie_jar}
            self.logins.append((data["username"], cookies.get("abgea_region", "")))
            if self.login_gate is not None:
                await self.login_gate.wait()
            if self.passwords.get(data["username"]) != data["password"]:
                return _Response(200, '<div id="alert_pane">Wrong email or password</div>')
            self._logging_in = data["username"]
            if self.code is not None:
                return _Response(
                    200,
                    '<form id="verifyOptionForm"><input name="_csrf" value="c2">'
                    '<button name="email_btn" value="email"></button></form>',
                )
            return self._logged_in()

        if path == "/oauth2/terms":
            return _Response(
                200,
                '<form action="/oauth2/terms/accept"><input name="_csrf" value="c5">'
                '<input type="checkbox" name="developerTerms"></form>',
            )

        if path == "/oauth2/terms/accept":
            self.terms_accepted += 1
            return _redirect()

        if path.startswith(MFA_SENDTOTP_PATH):
            self.codes_sent += path.endswith("/process")
            return _Response(200, '<input name="_csrf" value="c3">')

        if path == urlsplit(MFA_VERIFY_PATH).path:
            if data["totpCode"] == self.code:
                return self._logged_in()
            return _Response(200, '<input name="_csrf" value="c4">')

        if path == "/oauth2/token":
            email, used = self._logging_in, None
            if data["grant_type"] == "refresh_token":
                self.refreshes.append(data["refresh_token"])
                if data["refresh_token"] not in self.tokens:
                    return _Response(401, "revoked")
                used = data["refresh_token"]
                email = self.tokens[used]
                if self.revoke_used:
                    del self.tokens[used]
            self.current_account = email
            self._issued += 1
            token = f"token-{self._issued}"
            self.tokens[token] = email
            self.replaced[token] = used
            if used is not None:
                # GE has already replaced the token; its answer is on the way
                await asyncio.sleep(self.refresh_seconds)
                if self.refresh_gate is not None:
                    await self.refresh_gate.wait()
            return _Response(
                200, {"access_token": "access", "refresh_token": token, "expires_in": 3600}
            )

        raise AssertionError(f"Unexpected login request: {method} {url}")

    def _logged_in(self) -> "_Response":
        """Where GE sends the browser after the right password or code."""
        if self.new_terms:
            return _Response(302, "", {"Location": "/oauth2/terms"})
        return _redirect()

    # Websocket

    def _receive(self, socket: "SimSocket", frame: dict) -> None:
        self.frames.append(frame)
        if frame["kind"] != "websocket#api":
            return
        method, path = frame["method"], frame["path"]

        if (method, path) == ("GET", "/v1/appliance"):
            socket.deliver(self._appliance_list())
            return

        _, _, _, mac, action, *rest = path.split("/")
        ac = self.acs[mac]
        if (method, action) == ("GET", "erd"):
            ac.update_requests += 1
            if ac.report_error is not None:
                socket.deliver(_refusal(frame, ac.report_error, "simulated: no values"))
            elif ac.reports:
                items = [{"erd": c.value, "value": raw} for c, raw in ac.values.items()]
                body = {"kind": "appliance#erdList", "applianceId": mac, "items": items}
                socket.deliver(_reply(frame, body))
        elif (method, action) == ("GET", "feature"):
            body = {"kind": "appliance#applianceFeature", "applianceId": mac, "features": []}
            socket.deliver(_reply(frame, body))
        elif (method, action) == ("POST", "erd"):
            body = frame["body"]
            assert body["applianceId"] == mac and body["userId"] == USER_ID, body
            assert body["erd"] == rest[0], body
            task = asyncio.get_running_loop().create_task(self._command(socket, ac, frame))
            self._tasks.add(task)
            task.add_done_callback(self._tasks.discard)
        else:
            raise AssertionError(f"Unexpected request: {method} {path}")

    async def _command(self, socket: "SimSocket", ac: SimAc, frame: dict) -> None:
        code, raw = ErdCode(frame["body"]["erd"].lower()), frame["body"]["value"]
        ac.writes.append((code, raw))
        ac.in_flight += 1
        ac.max_in_flight = max(ac.max_in_flight, ac.in_flight)
        await asyncio.sleep(ac.delay)
        ac.in_flight -= 1

        behavior = ac.behaviors.get(code, ac.behavior)
        if behavior == "accept":
            ac.values[code] = raw
            socket.deliver(_reply(frame, {}))
            for other in self.open_sockets:
                other.deliver(_publish(ac, code, raw))
        elif behavior == "reject":
            socket.deliver(_refusal(frame, ac.reject_code, ac.reject_reason))
        elif behavior == "drop":
            socket.drop()
        elif behavior != "ignore":
            raise AssertionError(behavior)

    def _appliance_list(self) -> dict:
        items = [
            {
                "applianceId": ac.mac,
                "type": "simulated",
                "brand": "Unknown",
                "nickname": "Simulated",
                "online": "ONLINE" if ac.online else "OFFLINE",
            }
            for ac in self.acs.values()
            if ac.owner in (None, self.current_account)
        ]
        body = {"kind": "appliance#applianceList", "userId": USER_ID, "items": items}
        return _reply({"id": "List-appliances"}, body)


class SimSocket:
    """The parts of websockets' ClientConnection that the SDK uses."""

    def __init__(self, cloud: SimCloud):
        self.state = State.OPEN
        self._cloud = cloud
        self._incoming: asyncio.Queue[str | None] = asyncio.Queue()
        self._ending: Exception = StopAsyncIteration()

    def deliver(self, message: dict) -> None:
        if self.state is State.OPEN:
            self._incoming.put_nowait(json.dumps(message))

    def _end(self, ending: Exception) -> None:
        if self.state is State.OPEN:
            self.state = State.CLOSED
            self._ending = ending
            self._incoming.put_nowait(None)

    def drop(self) -> None:
        self._end(ConnectionClosedError(None, None))

    async def send(self, payload: str) -> None:
        if self.state is not State.OPEN:
            raise ConnectionClosedError(None, None)
        self._cloud._receive(self, json.loads(payload))

    async def close(self) -> None:
        self._end(StopAsyncIteration())

    def __aiter__(self) -> "SimSocket":
        return self

    async def __anext__(self) -> str:
        item = await self._incoming.get()
        if item is None:
            self._incoming.put_nowait(None)
            raise self._ending
        return item


class _Connect:
    def __init__(self, cloud: SimCloud):
        self.cloud = cloud

    async def __aenter__(self) -> SimSocket:
        await asyncio.sleep(0)
        if self.cloud.connect_gate is not None:
            await self.cloud.connect_gate.wait()
        if not self.cloud.internet:
            raise OSError("simulated: no internet")
        self.socket = SimSocket(self.cloud)
        self.cloud.sockets.append(self.socket)
        return self.socket

    async def __aexit__(self, *_) -> None:
        await self.socket.close()


class _Response:
    def __init__(self, status: int, body: str | dict, headers: dict[str, str] | None = None):
        self.status = status
        self.headers = headers or {}
        self._body = body

    async def text(self) -> str:
        return self._body if isinstance(self._body, str) else json.dumps(self._body)

    async def json(self) -> dict:
        assert isinstance(self._body, dict)
        return self._body

    async def __aenter__(self) -> "_Response":
        return self

    async def __aexit__(self, *_) -> None:
        pass


def _redirect() -> _Response:
    return _Response(302, "", {"Location": f"{OAUTH2_REDIRECT_URI}?code=authorization-code"})


def _reply(frame: dict, body: dict) -> dict:
    return {
        "kind": "websocket#api",
        "id": frame["id"],
        "success": True,
        "code": 200,
        "body": body,
    }


def _refusal(frame: dict, code: int, reason: str) -> dict:
    return {
        "kind": "websocket#api",
        "id": frame["id"],
        "success": False,
        "code": code,
        "reason": reason,
    }


def _publish(ac: SimAc, code: ErdCode, raw: str) -> dict:
    return {
        "kind": "publish#erd",
        "userId": USER_ID,
        "resource": f"/appliance/{ac.mac}/erd/{code.value}",
        "item": {"applianceId": ac.mac, "erd": code.value, "value": raw},
    }


async def wait_until(condition: Callable[[], object], timeout: float = 5, what: str = "") -> object:
    """Wait for condition() to be truthy and return its value."""
    loop = asyncio.get_running_loop()
    deadline = loop.time() + timeout
    while not (value := condition()):
        if loop.time() > deadline:
            raise AssertionError(f"Timed out after {timeout}s waiting for {what or condition}")
        await asyncio.sleep(0.005)
    return value


def run(coroutine, timeout: float = 15):
    """asyncio.run with a limit, so a hang fails instead of blocking the suite."""

    async def limited():
        async with asyncio.timeout(timeout):
            return await coroutine

    return asyncio.run(limited())
