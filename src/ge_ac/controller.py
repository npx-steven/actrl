"""Logs in to GE and controls one air conditioner over one connection.

This module sits between ``service``, which decides when to connect, and the SDK,
which does the actual talking to SmartHQ:

* ``log_in`` uses the password once, and saves the token GE returns.
* ``AcController`` connects with that token, keeps the AC's values up to date,
  and changes its settings.
* ``check_changes`` refuses changes the AC can't make, before anything is sent.

The SDK runs as a background task. It receives the AC's values as GE sends them,
renews the token, and reconnects by itself after most interruptions.
"""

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
    GeAuthTermsRequiredError,
    GeRequestError,
    GeSmartHqLogin,
    GeClientState,
    GeWebsocketClient,
    ErdCode,
    ErdOnOff,
)

from ge_ac.accounts import Account, save_account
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

COMMAND_SECONDS = 10  # How long the AC gets to confirm a change.
CHECK_SECONDS = 0.1  # How often to look for the confirmation.
LIST_SECONDS = 60  # How often to ask GE whether it can reach the AC.
LOGIN_SECONDS = 30  # How long GE gets to answer each step of a login.
TERMS_PATH = "/oauth2/terms/accept"  # Where the SDK sends that the user accepts GE's terms.


class LoginRequiredError(ConnectionError):
    """There is no saved login, or GE no longer accepts it."""

    def __init__(self) -> None:
        """Set the message to log."""
        super().__init__("SmartHQ needs you to log in again")


class NoApplianceError(ConnectionError):
    """The account works, but it has no air conditioner on it."""

    def __init__(self) -> None:
        """Set the message to log."""
        super().__init__("No air conditioner found on this account")


class AcOfflineError(ConnectionError):
    """GE answers, but it can't reach the AC."""

    def __init__(self) -> None:
        """Set the message to log."""
        super().__init__("The AC is offline")


class NoAnswerError(TimeoutError):
    """The AC didn't confirm a change in time."""

    def __init__(self) -> None:
        """Set the message to log."""
        super().__init__("The AC didn't respond")


class CodeNotSentError(GeAuthFailedError):
    """GE wants a verification code, but couldn't send one."""


class WrongCodeError(GeAuthFailedError):
    """GE refused the verification code."""


class KeychainError(Exception):
    """macOS didn't let us save the login, or delete it."""


class CommandRejectedError(Exception):
    """GE refused a change."""

    def __init__(self) -> None:
        """Set the message to log."""
        super().__init__("SmartHQ rejected the change")


class SmartHqClient(GeWebsocketClient):
    """GE's client, with two changes.

    No password login: the SDK falls back to one if the saved token is rejected.
    We don't keep the password, so the user has to log in again instead.

    Refused changes are remembered: the SDK only logs them, which would leave us
    waiting for a confirmation that never comes.

    Both changes override private methods of the SDK (their names start with an
    underscore), so check them when updating ``gehomesdk``.

    Attributes:
        rejected: The codes of the changes GE refused, like "0x7a0f".
    """

    def __init__(self, *args: Any, **kwargs: Any) -> None:
        """Take the same arguments as GeWebsocketClient."""
        super().__init__(*args, **kwargs)
        self.rejected: set[str] = set()

    async def _process_message(self, message: str) -> None:
        """Extend the SDK's handling of one message to remember refused changes."""
        try:
            await super()._process_message(message)
        except GeRequestError:
            # GE repeats the ID of our request, which the SDK builds as
            # "<MAC address>-setErd-<code>" when it changes a setting.
            _, separator, code = str(json.loads(message).get("id")).partition("-setErd-")
            if separator:
                self.rejected.add(code.lower())
            raise

    async def _async_get_oauth2_token(self) -> dict:
        """Override the SDK's password login, which we never have a password for."""
        raise GeAuthMfaRequiredError("No password saved")


async def keep_terms_for_user(
    request: aiohttp.ClientRequest, send: aiohttp.ClientHandlerType
) -> aiohttp.ClientResponse:
    """Stop the SDK from accepting GE's terms, and let any other request through.

    If GE has new terms, the SDK fills in the form and sends it without asking.
    The user has to read and accept them at GE instead.

    Args:
        request: What the SDK is about to send.
        send: Sends it.

    Raises:
        GeAuthTermsRequiredError: This would accept the terms. Nothing was sent.
    """
    if request.url.path == TERMS_PATH:
        raise GeAuthTermsRequiredError("SmartHQ has new terms that the user has to accept")
    return await send(request)


async def log_in(
    account: Account,
    ask_code: Callable[[], Awaitable[str]],
    on_bad_code: Callable[[WrongCodeError], None],
) -> None:
    """Log in with the password and save GE's token for later connections.

    The token is also filled in on the account. Nothing is saved unless the whole
    login succeeds.

    Args:
        account: Who to log in as, including the password.
        ask_code: Asks the user for the verification code. Only called if GE
            wants one, and again after every wrong code.
        on_bad_code: Told why GE refused a code, before ask_code is called again.

    Raises:
        CodeNotSentError: GE wants a code, but couldn't send one.
        GeAuthTermsRequiredError: The user has to accept new terms at GE first.
        GeAuthFailedError: GE refused the email or password.
        KeychainError: The login worked but couldn't be saved.
        aiohttp.ClientError: GE can't be reached.
        TimeoutError: GE didn't answer in time.
    """
    # Some of the SDK's requests have no time limit of their own.
    timeout = aiohttp.ClientTimeout(total=LOGIN_SECONDS)
    async with aiohttp.ClientSession(
        timeout=timeout, middlewares=[keep_terms_for_user]
    ) as session:
        smarthq = GeSmartHqLogin(session)
        result = await smarthq.async_login(account.email, account.password, account.region)
        token = result.token
        if result.mfa_required:
            # GE lists the ways it can send the code. Use the first one.
            # This also fails if the account still has to set up verification.
            try:
                await smarthq.async_send_code(result.mfa_methods[0])
            except GeAuthFailedError as e:
                raise CodeNotSentError(str(e)) from e
            token = None
            while token is None:
                code = await ask_code()
                try:
                    token = await smarthq.async_submit_code(code)
                except (GeAuthTermsRequiredError, GeAuthMfaRequiredError):
                    raise  # The code was right, but GE wants something else first.
                except GeAuthFailedError as e:
                    on_bad_code(WrongCodeError(str(e)))
    account.token = token["refresh_token"]
    if not save_account(account):
        raise KeychainError("Couldn't save the login to Keychain")


class AcController:
    """One connection to GE and the AC on it.

    Use each controller for a single connection: call connect() once, then
    disconnect(). To reconnect after that, make a new one.

    Attributes:
        account: Whose AC this is. Its token is replaced whenever GE sends a new one.
        appliance_id: The only AC to use, or None for the first one that reports.
        changed: Set whenever the connection or the AC's values may have changed.
        save_tokens: Whether to save new tokens. Turn it off once the user has
            logged out, so that a late one doesn't bring the login back.
        client: The SDK's client, while connecting or connected.
        appliance: The AC, once it has reported in.
        session: The HTTP session the SDK uses for logins.
        task: The SDK's background work. It ends only if the connection fails for
            good or is closed.
    """

    def __init__(
        self,
        account: Account,
        appliance_id: str | None = None,
        changed: asyncio.Event | None = None,
    ):
        """Prepare a connection without opening it.

        Args:
            account: Whose AC to control. Its password isn't used: log_in() must
                have filled in its token before.
            appliance_id: Only use this AC. Without it, the first one to report in.
            changed: An event to share with the caller. See the class attributes.
        """
        self.account = account
        self.appliance_id = appliance_id
        self.changed = changed or asyncio.Event()
        self.save_tokens = True

        self.client: SmartHqClient | None = None
        self.appliance: GeAppliance | None = None
        self.session: aiohttp.ClientSession | None = None
        self.task: asyncio.Task[None] | None = None

    @property
    def is_connected(self) -> bool:
        """Whether we are connected to GE and know the AC.

        The AC itself can still be out of GE's reach: see is_online.
        """
        # client.available goes False while the SDK is reconnecting.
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
        """Raise an error if the background connection has stopped for good.

        Returns normally while the SDK is still connected or trying to reconnect.

        Raises:
            LoginRequiredError: GE no longer accepts the saved token.
            GeAuthFailedError: GE refused the login for another reason.
            ConnectionError: The connection ended for any other reason.
        """
        if self.task is None or not self.task.done():
            return
        assert self.client is not None

        # The SDK raises some errors and only stores others.
        error = self.task.exception() or self.client.last_error
        if isinstance(error, GeAuthMfaRequiredError):
            raise LoginRequiredError() from error
        if isinstance(error, GeAuthFailedError):
            raise error
        raise ConnectionError(f"SmartHQ connection closed ({error or 'no reason given'})")

    async def connect(self, timeout: float = 20) -> None:
        """Connect to GE and wait until the AC has reported its values.

        Call disconnect() afterwards, even if this fails.

        Args:
            timeout: How many seconds to wait for the AC.

        Raises:
            LoginRequiredError: The account has no token, or GE no longer accepts it.
            NoApplianceError: The account has no AC that we can use.
            AcOfflineError: GE knows the AC, but the AC didn't report in time.
            ConnectionError: GE can't be reached.
        """
        if not self.account.token:
            raise LoginRequiredError()
        self.session = aiohttp.ClientSession()

        # The SDK calls the functions below when something happens. They are
        # defined here because they share the variables of this one attempt.

        async def on_token(new_token: str) -> None:
            """Save the newest token: GE can replace it on any refresh."""
            if self.save_tokens:
                self.account.token = new_token
                save_account(self.account)

        ready = asyncio.Event()  # Stop waiting: the AC is here, or never will be.
        listed = False  # Whether GE has sent the account's list of appliances.

        async def on_ready(appliance: GeAppliance) -> None:
            """Keep the first suitable AC. Called when an appliance says what it is."""
            if (
                self.appliance is None
                and appliance.appliance_type in AC_TYPES
                and self.appliance_id in (None, appliance.mac_addr)
            ):
                self.appliance = appliance
                ready.set()
            self.changed.set()

        async def on_list(items: list[dict]) -> None:
            """Note that GE sent its list, and stop waiting if it's empty."""
            nonlocal listed
            listed = True
            if not items:
                ready.set()

        async def on_connected(_: None) -> None:
            """Ask for fresh values, because GE doesn't resend what we missed.

            That includes the first values of any appliance that hadn't sent them
            before the connection dropped.
            """
            for appliance in list(client.appliances.values()):
                if appliance is self.appliance or not appliance.initialized:
                    await appliance.async_request_update()

        async def on_change(*_: Any) -> None:
            """Tell the caller that something may have changed."""
            self.changed.set()

        client = self.client = SmartHqClient(
            self.account.email,
            password="",
            region=self.account.region,
            refresh_token=self.account.token,
            max_retries=None,  # Keep trying after the first connection.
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

        # Wait for whichever comes first: the AC, the time limit, or the SDK's task
        # ending, which means the connection failed (e.g. a rejected login).
        waiter = asyncio.create_task(ready.wait())
        try:
            await asyncio.wait(
                {waiter, self.task}, timeout=timeout, return_when=asyncio.FIRST_COMPLETED
            )
        finally:
            waiter.cancel()

        if self.appliance is None:
            self.check_alive()  # Raises the real reason if the connection failed.
            # Everything on the account has said what it is, and none of it is our AC.
            if listed and all(a.initialized for a in self.client.appliances.values()):
                raise NoApplianceError()
            if listed and client.available:
                raise AcOfflineError()
            raise ConnectionError(f"SmartHQ didn't answer within {timeout}s")

    async def disconnect(self) -> None:
        """Close the connection and clean up. Harmless if there is none.

        This lets the SDK finish what it is doing for up to 5 seconds. If it is
        renewing the token, stopping it halfway could lose the new one when the old
        one no longer works, and the user would have to log in again.
        """
        # Clear these first, so that is_connected is False from here on.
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
                task.cancel()  # Does nothing if it ended by itself.
                # Collect its error without raising it: check_alive() already
                # reports why the connection failed.
                await asyncio.gather(task, return_exceptions=True)
            if session is not None:
                await session.close()

    def get_capabilities(self) -> Capabilities:
        """Return what the AC can do.

        Raises:
            ConnectionError: No AC has reported in.
        """
        if self.appliance is None:
            raise ConnectionError("Not connected to SmartHQ")
        return read_capabilities(self.appliance)

    def get_state(self) -> dict[str, Any]:
        """Return the AC's current settings. See capabilities.read_state().

        Raises:
            ConnectionError: No AC has reported in.
        """
        capabilities = self.get_capabilities()
        return read_state(self.appliance, capabilities)

    async def apply(self, changes: dict[str, Any]) -> None:
        """Change settings, and return once the AC has confirmed all of them.

        Everything is checked before anything is sent. Changing a setting while the
        AC is off also turns it on. If it fails halfway, the changes the AC already
        made stay in place.

        Args:
            changes: The new settings in the app's words, for example
                ``{"mode": "Cool", "target": 72}``.

        Raises:
            ValueError: This AC can't make these changes. Nothing was sent.
            CommandRejectedError: GE refused a change.
            NoAnswerError: The AC didn't confirm within COMMAND_SECONDS.
            AcOfflineError: GE can't reach the AC.
            ConnectionError: GE can't be reached.
        """
        self._check_online()
        state = self.get_state()
        check_changes(changes, state, self.get_capabilities())

        # The order matters. Power comes first, and the mode comes before the
        # temperature, because some modes don't take one.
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
            # One limit for all steps together, so the app never waits longer.
            async with asyncio.timeout(COMMAND_SECONDS):
                for code, value in steps:
                    await self._set(code, value)
        except TimeoutError:
            raise NoAnswerError() from None

    def _check_online(self) -> None:
        """Raise ConnectionError unless the AC can take a change right now."""
        if not self.is_connected:
            raise ConnectionError("Not connected to SmartHQ")
        if not self.is_online:
            raise AcOfflineError()

    async def _set(self, code: ErdCode, value: Any) -> None:
        """Send one change and wait until the AC reports the new value.

        This has no time limit of its own: apply() sets one.

        Args:
            code: The setting to change.
            value: The new value, as the SDK represents it.

        Raises:
            CommandRejectedError: GE refused the change.
            ConnectionError: The connection or the AC was lost while waiting.
        """
        self._check_online()
        assert self.client is not None and self.appliance is not None

        # Remember the socket we send on, to notice below if it was replaced.
        client, socket = self.client, self.client.websocket
        client.rejected.discard(code.value)  # An old refusal doesn't count.
        await self.appliance.async_set_erd_value(code, value)

        while True:
            self._check_online()
            if code.value in client.rejected:
                raise CommandRejectedError()
            if read_value(self.appliance, code) == value:
                return
            if client.websocket is not socket:
                # Already reconnected, but GE's answer went to the old connection.
                raise ConnectionError("The connection dropped before the AC confirmed")
            await asyncio.sleep(CHECK_SECONDS)


def check_changes(
    changes: dict[str, Any], state: dict[str, Any], capabilities: Capabilities
) -> None:
    """Check that this AC can make all of these changes together.

    Args:
        changes: The new settings, as given to AcController.apply().
        state: What the AC is set to now.
        capabilities: What the AC can do.

    Raises:
        ValueError: It can't, with the reason for the log.
    """
    if not changes:
        raise ValueError("Nothing to change")

    # First, each setting by itself.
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
            if type(value) is not int:  # Not isinstance: True is an int too.
                raise ValueError("The temperature must be a whole number")
            if not low <= value <= high:
                raise ValueError(f"{value}°F is out of range ({low} - {high})")
        else:
            raise ValueError(f"This AC doesn't support {name}")

    # Then, whether they make sense together.
    if changes.get("on") is False and len(changes) > 1:
        raise ValueError("Can't change other settings while turning the AC off")

    mode = changes.get("mode", state["mode"])
    if "target" in changes and mode in NO_TARGET_MODES:
        raise ValueError(f"The temperature can't be set in {mode} mode")
