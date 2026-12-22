import asyncio
from collections.abc import Awaitable, Callable
from dataclasses import dataclass

import time
import aiohttp
from gehomesdk import (
    EVENT_APPLIANCE_INITIAL_UPDATE,
    EVENT_TOKEN_REFRESHED,
    ErdApplianceType,
    GeAppliance,
    GeAuthFailedError,
    GeAuthMfaRequiredError,
    GeSmartHqLogin,
    GeWebsocketClient,
    ErdCode,
    ErdOnOff,
    ErdAcOperationMode,
    ErdAcFanSetting
)

from ge_ac.accounts import Account, load_token, save_token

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


class SmartHqClient(GeWebsocketClient):
    """GE's client, minus the password login when we don't have a password.

    The SDK falls back to a password login if the saved token is rejected. The
    menu bar app doesn't keep the password, so it has to ask the user instead.
    """

    async def _async_get_oauth2_token(self) -> dict:
        if not self.account_password:
            raise GeAuthMfaRequiredError("No password saved")
        return await super()._async_get_oauth2_token()


@dataclass 
class AcStatus:
    power: bool
    mode: str
    fan_speed: str
    target_temp: int
    room_temp: int


class AcController:
    def __init__(
        self,
        account: Account,
        prompt_code: Callable[[], Awaitable[str]] | None = None,
        max_retries: int | None = 3,
    ):
        """
        account: the password may be empty once a login has been saved.
        prompt_code: asks the user for GE's verification code. Without it,
            connecting raises LoginRequiredError if a code is needed.
        max_retries: reconnect attempts after a dropped connection (None = forever).
        """
        self.email = account.email
        self.password = account.password
        self.region = account.region
        self.prompt_code = prompt_code
        self.max_retries = max_retries

        self.client: GeWebsocketClient | None = None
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
            return await smarthq.async_submit_code(await self.prompt_code())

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
            save_token(self.email, new_token)

        ready = asyncio.Event()
        async def on_ready(appliance: GeAppliance) -> None:
            if appliance.appliance_type == ErdApplianceType.PORTABLE_AIR_CONDITIONER:
                self.appliance = appliance
                ready.set()

        self.client = SmartHqClient(
            self.email,
            self.password,
            self.region,
            refresh_token=refresh_token,
            max_retries=self.max_retries,
        )

        self.client.add_event_handler(EVENT_APPLIANCE_INITIAL_UPDATE, on_ready)
        self.client.add_event_handler(EVENT_TOKEN_REFRESHED, on_token)
        self.task = asyncio.create_task(
            self.client.async_get_credentials_and_run(self.session)
        )

        # Stop waiting early if the connection fails (e.g. a rejected login)
        waiter = asyncio.create_task(ready.wait())
        await asyncio.wait(
            {waiter, self.task}, timeout=timeout, return_when=asyncio.FIRST_COMPLETED
        )
        waiter.cancel()

        if not ready.is_set():
            self.check_alive()
            raise ConnectionError(
                f"AC didn't report in within {timeout}s (is it online?)"
            )

    async def disconnect(self) -> None:
        if self.client is not None:
            await self.client.disconnect()

        if self.task is not None:
            try:
                await asyncio.wait_for(self.task, 5)
            except Exception:
                pass  # check_alive() already reports why the connection failed

        if self.session is not None:
            await self.session.close()
        
        self.session = None
        self.client = None
        self.task = None
        self.appliance = None

    async def get_status(self) -> AcStatus:
        if not self.is_connected:
            raise ConnectionError("Not connected to SmartHQ")
        assert self.appliance is not None

        power = self.appliance.get_erd_value(ErdCode.AC_POWER_STATUS)
        mode = self.appliance.get_erd_value(ErdCode.AC_OPERATION_MODE)
        fan = self.appliance.get_erd_value(ErdCode.AC_FAN_SETTING)
        target = self.appliance.get_erd_value(ErdCode.AC_TARGET_TEMPERATURE)
        room = self.appliance.get_erd_value(ErdCode.AC_AMBIENT_TEMPERATURE)

        return AcStatus(
            power=power == ErdOnOff.ON,
            mode=MODE_NAMES.get(mode, mode.name.lower()),
            fan_speed=FAN_NAMES.get(fan, fan.name.lower()),
            target_temp=int(target),
            room_temp=int(room)
        )

    async def set_power(self, on: bool) -> float:
        if not self.is_connected:
            raise ConnectionError("Not connected to SmartHQ")
        assert self.appliance is not None

        value = ErdOnOff.ON if on else ErdOnOff.OFF
        await self.appliance.async_set_erd_value(ErdCode.AC_POWER_STATUS, value)
        return await self._wait_for(ErdCode.AC_POWER_STATUS, value)

    def get_temp_range(self) -> tuple[int, int]:
        if not self.is_connected:
            raise ConnectionError("Not connected to SmartHQ")
        assert self.appliance is not None

        rng = self.appliance.get_erd_value(ErdCode.SAC_TARGET_TEMPERATURE_RANGE)
        return int(rng.min), int(rng.max)

    async def set_temp(self, temp: int) -> float:
        low, high = self.get_temp_range()
        assert self.appliance is not None

        if not low <= temp <= high:
            raise ValueError(f"{temp}°F is out of range ({low} - {high})")

        await self.appliance.async_set_erd_value(ErdCode.AC_TARGET_TEMPERATURE, temp)
        return await self._wait_for(ErdCode.AC_TARGET_TEMPERATURE, temp)

    async def set_mode(self, mode: str) -> float:
        if not self.is_connected:
            raise ConnectionError("Not connected to SmartHQ")
        assert self.appliance is not None

        mode = mode.lower().strip()

        if mode not in MODES:
            raise ValueError(f"Mode must be one of: {', '.join(MODES)}")
        value = MODES[mode]

        await self.appliance.async_set_erd_value(ErdCode.AC_OPERATION_MODE, value)
        return await self._wait_for(ErdCode.AC_OPERATION_MODE, value)

    async def set_fan_speed(self, speed: str) -> float:
        if not self.is_connected:
            raise ConnectionError("Not connected to SmartHQ")
        assert self.appliance is not None

        speed = speed.lower().strip()
        if speed not in FAN_SPEEDS:
            raise ValueError(f"Fan speed must be one of: {', '.join(FAN_SPEEDS)}")

        value = FAN_SPEEDS[speed]

        await self.appliance.async_set_erd_value(ErdCode.AC_FAN_SETTING, value)
        return await self._wait_for(ErdCode.AC_FAN_SETTING, value)
    

    async def _wait_for(self, code: ErdCode, expected: object, timeout: float = 15) -> float:
        if not self.is_connected:
            raise ConnectionError("Not connected to SmartHQ")
        assert self.appliance is not None

        start = time.perf_counter()
        while time.perf_counter() - start < timeout:
            if self.appliance.get_erd_value(code) == expected:
                return time.perf_counter() - start
            await asyncio.sleep(0.25)

        raise TimeoutError(f"{code.name} didn't reach {expected} within {timeout}s")

