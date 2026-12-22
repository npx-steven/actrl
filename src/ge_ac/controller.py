import asyncio
import json
from collections.abc import Awaitable, Callable
from typing import Any

import aiohttp
from gehomesdk import (
    EVENT_APPLIANCE_AVAILABLE,
    EVENT_APPLIANCE_INITIAL_UPDATE,
    EVENT_APPLIANCE_STATE_CHANGE,
    EVENT_APPLIANCE_UNAVAILABLE,
    EVENT_CONNECTED,
    EVENT_GOT_APPLIANCE_LIST,
    EVENT_STATE_CHANGED,
    EVENT_TOKEN_REFRESHED,
    GeAppliance,
    GeAuthFailedError,
    GeAuthMfaRequiredError,
    GeRequestError,
    GeSmartHqLogin,
    GeClientState,
    GeWebsocketClient,
    ErdCode,
    ErdOnOff,
)

from ge_ac.accounts import Account, load_token, save_token
from ge_ac.capabilities import (
    AC_TYPES,
    FAN_VALUES,
    FEATURE_CODES,
    MODE_VALUES,
    NO_TARGET_MODES,
    Capabilities,
    encode_target,
    read_capabilities,
    read_state,
    read_value,
)

COMMAND_SECONDS = 10  # how long the AC gets to confirm a change
CHECK_SECONDS = 0.1  # how often to look for the confirmation
LIST_SECONDS = 60  # how often to ask GE whether it can reach the AC


class LoginRequiredError(ConnectionError):
    """There is no saved login, or GE no longer accepts it."""

    def __init__(self) -> None:
        super().__init__("SmartHQ needs you to log in again")


class NoApplianceError(ConnectionError):
    """The account works, but it has no air conditioner on it."""

    def __init__(self) -> None:
        super().__init__("No air conditioner found on this account")


class CommandRejectedError(Exception):
    """GE refused a change."""

    def __init__(self) -> None:
        super().__init__("SmartHQ rejected the change")


class SmartHqClient(GeWebsocketClient):
    """GE's client, with two changes.

    No password login: the SDK falls back to one if the saved token is rejected.
    We don't keep the password, so the user has to log in again instead.

    Refused changes are remembered: the SDK only logs them, which would leave us
    waiting for a confirmation that never comes.
    """

    def __init__(self, *args: Any, **kwargs: Any) -> None:
        super().__init__(*args, **kwargs)
        self.rejected: set[str] = set()  # raw ERD codes, like "0x7a0f"

    async def _process_message(self, message: str) -> None:
        try:
            await super()._process_message(message)
        except GeRequestError:
            _, separator, code = str(json.loads(message).get("id")).partition("-setErd-")
            if separator:
                self.rejected.add(code.lower())
            raise

    async def _async_get_oauth2_token(self) -> dict:
        raise GeAuthMfaRequiredError("No password saved")


async def log_in(
    account: Account,
    ask_code: Callable[[], Awaitable[str]],
    on_bad_code: Callable[[GeAuthFailedError], None],
) -> None:
    """Log in with the password and save GE's token for later connections.

    ask_code: asks the user for the verification code, if GE wants one.
    on_bad_code: told when GE refuses a code, before ask_code is called again.
    """
    async with aiohttp.ClientSession() as session:
        smarthq = GeSmartHqLogin(session)
        result = await smarthq.async_login(account.email, account.password, account.region)
        token = result.token
        if result.mfa_required:
            await smarthq.async_send_code(result.mfa_methods[0])
            token = None
            while token is None:
                code = await ask_code()
                try:
                    token = await smarthq.async_submit_code(code)
                except GeAuthFailedError as e:
                    on_bad_code(e)
    save_token(account.email, token["refresh_token"])


class AcController:
    def __init__(
        self,
        account: Account,
        appliance_id: str | None = None,
        changed: asyncio.Event | None = None,
    ):
        """
        account: its password isn't used; the login must have been saved before.
        appliance_id: only use this AC. Without it, the first one to report in.
        changed: set whenever the connection or the AC's values may have changed.
        """
        self.email = account.email
        self.region = account.region
        self.appliance_id = appliance_id
        self.changed = changed or asyncio.Event()
        self.save_tokens = True  # turn off once the user has logged out

        self.client: SmartHqClient | None = None
        self.appliance: GeAppliance | None = None
        self.session: aiohttp.ClientSession | None = None
        self.task: asyncio.Task[None] | None = None

    @property
    def is_connected(self) -> bool:
        # client.available goes False while the SDK is reconnecting
        return (
            self.appliance is not None
            and self.client is not None
            and self.client.available
        )

    @property
    def is_online(self) -> bool:
        """Whether GE's cloud can currently reach the AC itself."""
        return self.is_connected and self.appliance.available

    def check_alive(self) -> None:
        """Raise if the background connection has stopped for good."""
        if self.task is None or not self.task.done():
            return
        assert self.client is not None

        error = self.task.exception() or self.client.last_error
        if isinstance(error, GeAuthMfaRequiredError):
            raise LoginRequiredError() from error
        if isinstance(error, GeAuthFailedError):
            raise error
        raise ConnectionError(f"SmartHQ connection closed ({error or 'no reason given'})")

    async def connect(self, timeout: float = 20) -> None:
        refresh_token = load_token(self.email)
        if refresh_token is None:
            raise LoginRequiredError()
        self.session = aiohttp.ClientSession()

        # GE can replace the token on any refresh, so always keep the newest
        async def on_token(new_token: str) -> None:
            if self.save_tokens:
                save_token(self.email, new_token)

        ready = asyncio.Event()
        listed = False

        async def on_ready(appliance: GeAppliance) -> None:
            if (
                self.appliance is None
                and appliance.appliance_type in AC_TYPES
                and self.appliance_id in (None, appliance.mac_addr)
            ):
                self.appliance = appliance
                ready.set()
            self.changed.set()

        async def on_list(items: list[dict]) -> None:
            nonlocal listed
            listed = True
            if not items:
                ready.set()  # nothing to wait for

        async def on_connected(_: None) -> None:
            # After a dropped connection, GE doesn't resend what we missed. That
            # includes the first values of any appliance that hadn't sent them yet.
            for appliance in list(client.appliances.values()):
                if appliance is self.appliance or not appliance.initialized:
                    await appliance.async_request_update()

        async def on_change(*_: Any) -> None:
            self.changed.set()

        client = self.client = SmartHqClient(
            self.email,
            password="",
            region=self.region,
            refresh_token=refresh_token,
            max_retries=None,  # keep trying
            list_frequency=LIST_SECONDS,
        )

        self.client.add_event_handler(EVENT_APPLIANCE_INITIAL_UPDATE, on_ready)
        self.client.add_event_handler(EVENT_GOT_APPLIANCE_LIST, on_list)
        self.client.add_event_handler(EVENT_CONNECTED, on_connected)
        for event in (
            EVENT_APPLIANCE_AVAILABLE,
            EVENT_APPLIANCE_STATE_CHANGE,
            EVENT_APPLIANCE_UNAVAILABLE,
            EVENT_STATE_CHANGED,
        ):
            self.client.add_event_handler(event, on_change)
        self.client.add_event_handler(EVENT_TOKEN_REFRESHED, on_token)
        self.task = asyncio.create_task(
            self.client.async_get_credentials_and_run(self.session)
        )

        # Stop waiting early if the connection fails (e.g. a rejected login)
        waiter = asyncio.create_task(ready.wait())
        try:
            await asyncio.wait(
                {waiter, self.task}, timeout=timeout, return_when=asyncio.FIRST_COMPLETED
            )
        finally:
            waiter.cancel()

        if self.appliance is None:
            self.check_alive()
            # Everything on the account has said what it is, and none of it is our AC
            if listed and all(a.initialized for a in self.client.appliances.values()):
                raise NoApplianceError()
            raise ConnectionError(
                f"AC didn't report in within {timeout}s (is it online?)"
            )

    async def disconnect(self) -> None:
        client, task, session = self.client, self.task, self.session
        self.client = self.task = self.session = self.appliance = None

        if task is not None and client.state == GeClientState.WAITING:
            # The SDK is sleeping until its next try. Don't sit that out. At any other
            # time it may be renewing the token, which mustn't be cut short.
            task.cancel()
        try:
            if client is not None:
                await client.disconnect()
            if task is not None:
                # Not wait_for: if we're cancelled, it cancels the SDK's task as
                # well, which swallows that, and then we'd carry on regardless.
                await asyncio.wait({task}, timeout=5)
        finally:
            if task is not None:
                task.cancel()  # does nothing if it ended by itself
                # check_alive() already reports why the connection failed
                await asyncio.gather(task, return_exceptions=True)
            if session is not None:
                await session.close()

    def get_capabilities(self) -> Capabilities:
        if self.appliance is None:
            raise ConnectionError("Not connected to SmartHQ")
        return read_capabilities(self.appliance)

    def get_state(self) -> dict[str, Any]:
        """The AC's current settings, in the Mac app's words."""
        capabilities = self.get_capabilities()
        return read_state(self.appliance, capabilities)

    async def apply(self, changes: dict[str, Any]) -> None:
        """Make changes given in the Mac app's words, like {"mode": "Cool", "target": 72}.

        Everything is checked before anything is sent. Changing a setting while the
        AC is off also turns it on.
        """
        self._check_online()
        state = self.get_state()
        check_changes(changes, state, self.get_capabilities())

        turn_on = bool(changes.keys() - {"on"}) and not state["on"]
        steps: list[tuple[ErdCode, Any]] = []
        if "on" in changes or turn_on:
            on = changes.get("on", True)
            steps.append((ErdCode.AC_POWER_STATUS, ErdOnOff.ON if on else ErdOnOff.OFF))
        if "mode" in changes:
            steps.append((ErdCode.AC_OPERATION_MODE, MODE_VALUES[changes["mode"]]))
        if "target" in changes:
            target = encode_target(self.appliance, changes["target"])
            steps.append((ErdCode.AC_TARGET_TEMPERATURE, target))
        if "fan" in changes:
            steps.append((ErdCode.AC_FAN_SETTING, FAN_VALUES[changes["fan"]]))
        for name, code in FEATURE_CODES.items():
            if name in changes:
                steps.append((code, ErdOnOff.ON if changes[name] else ErdOnOff.OFF))

        try:
            async with asyncio.timeout(COMMAND_SECONDS):
                for code, value in steps:
                    await self._set(code, value)
        except TimeoutError:
            raise TimeoutError("The AC didn't respond") from None

    def _check_online(self) -> None:
        if not self.is_connected:
            raise ConnectionError("Not connected to SmartHQ")
        if not self.is_online:
            raise ConnectionError("The AC is offline")

    async def _set(self, code: ErdCode, value: Any) -> None:
        """Send one change and wait until the AC confirms it. apply() sets the time limit."""
        self._check_online()
        assert self.client is not None and self.appliance is not None

        client, socket = self.client, self.client.websocket
        client.rejected.discard(code.value)
        await self.appliance.async_set_erd_value(code, value)

        while True:
            self._check_online()
            if code.value in client.rejected:
                raise CommandRejectedError()
            if read_value(self.appliance, code) == value:
                return
            if client.websocket is not socket:
                # Already reconnected, but GE's answer went to the old connection
                raise ConnectionError("The connection dropped before the AC confirmed")
            await asyncio.sleep(CHECK_SECONDS)


def check_changes(
    changes: dict[str, Any], state: dict[str, Any], capabilities: Capabilities
) -> None:
    """Raise ValueError unless this AC can make all of these changes together."""
    if not changes:
        raise ValueError("Nothing to change")

    for name, value in changes.items():
        if name == "on" or name in capabilities.features:
            if not isinstance(value, bool):
                raise ValueError(f"{name} must be true or false")
        elif name == "mode":
            if value not in capabilities.modes:
                raise ValueError(f"Mode must be one of: {', '.join(capabilities.modes)}")
        elif name == "fan":
            if not capabilities.fan_speeds:
                raise ValueError("This AC doesn't report any fan speeds")
            if value not in capabilities.fan_speeds:
                raise ValueError(f"Fan speed must be one of: {', '.join(capabilities.fan_speeds)}")
        elif name == "target":
            low, high = capabilities.set_range
            if type(value) is not int:  # True is an int too
                raise ValueError("The temperature must be a whole number")
            if not low <= value <= high:
                raise ValueError(f"{value}°F is out of range ({low} - {high})")
        else:
            raise ValueError(f"This AC doesn't support {name}")

    if changes.get("on") is False and len(changes) > 1:
        raise ValueError("Can't change other settings while turning the AC off")

    mode = changes.get("mode", state["mode"])
    if "target" in changes and mode in NO_TARGET_MODES:
        raise ValueError(f"The temperature can't be set in {mode} mode")
