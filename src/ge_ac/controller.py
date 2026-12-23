import asyncio
import json
from collections.abc import Awaitable, Callable
from dataclasses import dataclass
from typing import Any

import time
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
    ErdAcOperationMode,
    ErdAcFanSetting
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
    read_target,
    read_value,
)

COMMAND_SECONDS = 10  # how long the AC gets to confirm a change
CHECK_SECONDS = 0.1  # how often to look for the confirmation

MODES = {
    "cool": ErdAcOperationMode.COOL,
    "dry": ErdAcOperationMode.DRY,
    "fan": ErdAcOperationMode.FAN_ONLY
}

FAN_SPEEDS = {
    "auto": ErdAcFanSetting.AUTO,
    "low": ErdAcFanSetting.LOW,
    "med": ErdAcFanSetting.MED,
    "medium": ErdAcFanSetting.MED,
    "high": ErdAcFanSetting.HIGH,
}

MODE_NAMES = {v: k for k, v in MODES.items()}
FAN_NAMES = {v: k for k , v in FAN_SPEEDS.items()}

class LoginRequiredError(ConnectionError):
    """GE wants a verification code, but there is nobody here to ask for it."""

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

    No password login when we don't have a password: the SDK falls back to one if
    the saved token is rejected. The menu bar app doesn't keep the password, so it
    has to ask the user instead.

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
        if not self.account_password:
            raise GeAuthMfaRequiredError("No password saved")
        return await super()._async_get_oauth2_token()


@dataclass
class AcStatus:
    power: bool
    mode: str | None  # None: the AC doesn't report it
    fan_speed: str | None
    target_temp: int | None
    room_temp: int | None


class AcController:
    def __init__(
        self,
        account: Account,
        prompt_code: Callable[[], Awaitable[str]] | None = None,
        on_bad_code: Callable[[GeAuthFailedError], None] | None = None,
        max_retries: int | None = 3,
        appliance_id: str | None = None,
        list_seconds: int = 600,
        changed: asyncio.Event | None = None,
    ):
        """
        account: the password may be empty once a login has been saved.
        prompt_code: asks the user for GE's verification code. Without it,
            connecting raises LoginRequiredError if a code is needed.
        on_bad_code: told when GE refuses a code, before prompt_code is asked for
            another. Without it, a refused code ends the login.
        max_retries: reconnect attempts after a dropped connection (None = forever).
        appliance_id: only use this AC. Without it, the first one to report in.
        list_seconds: how often to ask GE whether it can still reach the AC.
        changed: set whenever the connection or the AC's values may have changed.
        """
        self.email = account.email
        self.password = account.password
        self.region = account.region
        self.prompt_code = prompt_code
        self.on_bad_code = on_bad_code
        self.max_retries = max_retries
        self.appliance_id = appliance_id
        self.list_seconds = list_seconds
        self.changed = changed or asyncio.Event()
        self.save_tokens = True  # turn off once the user has logged out

        self.client: SmartHqClient | None = None
        self.appliance: GeAppliance | None  = None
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

    async def login(self) -> None:
        """Log in from scratch and save the token for later connections."""
        async with aiohttp.ClientSession() as self.session:
            token = await self._login()
        self.session = None
        save_token(self.email, token["refresh_token"])

    async def _login(self) -> dict:
        assert self.session is not None
        if not self.password:
            raise LoginRequiredError()

        smarthq = GeSmartHqLogin(self.session)
        result = await smarthq.async_login(self.email, self.password, self.region)

        # If GE need Authincation code
        if result.mfa_required:
            if self.prompt_code is None:
                raise LoginRequiredError()
            await smarthq.async_send_code(result.mfa_methods[0])
            while True:
                code = await self.prompt_code()
                try:
                    return await smarthq.async_submit_code(code)
                except GeAuthFailedError as e:
                    if self.on_bad_code is None:
                        raise
                    self.on_bad_code(e)

        return result.token

    async def connect(self, timeout: float = 20) -> None:
        # Check if there is already a connection
        if self.appliance is not None:
            return 

        self.session = aiohttp.ClientSession()
        refresh_token = load_token(self.email)
        if refresh_token is None:
            refresh_token = (await self._login())["refresh_token"]
            save_token(self.email, refresh_token)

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
            self.password,
            self.region,
            refresh_token=refresh_token,
            max_retries=self.max_retries,
            list_frequency=self.list_seconds,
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

    async def get_status(self) -> AcStatus:
        if not self.is_connected:
            raise ConnectionError("Not connected to SmartHQ")
        assert self.appliance is not None

        mode = read_value(self.appliance, ErdCode.AC_OPERATION_MODE)
        fan = read_value(self.appliance, ErdCode.AC_FAN_SETTING)

        return AcStatus(
            power=read_value(self.appliance, ErdCode.AC_POWER_STATUS) == ErdOnOff.ON,
            mode=mode and MODE_NAMES.get(mode, mode.name.lower()),
            fan_speed=fan and FAN_NAMES.get(fan, fan.name.lower()),
            target_temp=read_target(self.appliance),
            room_temp=read_value(self.appliance, ErdCode.AC_AMBIENT_TEMPERATURE),
        )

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

    async def set_power(self, on: bool) -> float:
        if not self.is_connected:
            raise ConnectionError("Not connected to SmartHQ")
        assert self.appliance is not None

        value = ErdOnOff.ON if on else ErdOnOff.OFF
        return await self._set(ErdCode.AC_POWER_STATUS, value)

    def get_temp_range(self) -> tuple[int, int]:
        if not self.is_connected:
            raise ConnectionError("Not connected to SmartHQ")
        assert self.appliance is not None

        return self.get_capabilities().set_range

    async def set_temp(self, temp: int) -> float:
        low, high = self.get_temp_range()
        assert self.appliance is not None

        if not low <= temp <= high:
            raise ValueError(f"{temp}°F is out of range ({low} - {high})")

        return await self._set(
            ErdCode.AC_TARGET_TEMPERATURE, encode_target(self.appliance, temp)
        )

    async def set_mode(self, mode: str) -> float:
        if not self.is_connected:
            raise ConnectionError("Not connected to SmartHQ")
        assert self.appliance is not None

        mode = mode.lower().strip()

        if mode not in MODES:
            raise ValueError(f"Mode must be one of: {', '.join(MODES)}")
        value = MODES[mode]

        return await self._set(ErdCode.AC_OPERATION_MODE, value)

    async def set_fan_speed(self, speed: str) -> float:
        if not self.is_connected:
            raise ConnectionError("Not connected to SmartHQ")
        assert self.appliance is not None

        speed = speed.lower().strip()
        if speed not in FAN_SPEEDS:
            raise ValueError(f"Fan speed must be one of: {', '.join(FAN_SPEEDS)}")

        return await self._set(ErdCode.AC_FAN_SETTING, FAN_SPEEDS[speed])

    def _check_online(self) -> None:
        if not self.is_connected:
            raise ConnectionError("Not connected to SmartHQ")
        if not self.is_online:
            raise ConnectionError("The AC is offline")

    async def _set(self, code: ErdCode, value: Any) -> float:
        """Send one change and return how many seconds the AC took to confirm it."""
        self._check_online()
        assert self.client is not None and self.appliance is not None

        client, socket = self.client, self.client.websocket
        client.rejected.discard(code.value)
        start = time.perf_counter()
        await self.appliance.async_set_erd_value(code, value)

        while time.perf_counter() - start < COMMAND_SECONDS:
            self._check_online()
            if code.value in client.rejected:
                raise CommandRejectedError()
            if read_value(self.appliance, code) == value:
                return time.perf_counter() - start
            if client.websocket is not socket:
                # Already reconnected, but GE's answer went to the old connection
                raise ConnectionError("The connection dropped before the AC confirmed")
            await asyncio.sleep(CHECK_SECONDS)

        raise TimeoutError(f"{code.name} didn't reach {value} within {COMMAND_SECONDS}s")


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
