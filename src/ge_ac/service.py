"""The background helper behind the Mac app.

The app starts this program and talks to it in JSON, one message per line:
commands arrive on stdin; replies and live updates go out on stdout. It keeps one
connection to the AC open and closes when the app does. The other side of this
conversation is in ``mac/ACControl/Device/HelperClient.swift``, and the messages
are defined in ``Messages.swift`` next to it.

Commands, each answered once with {"id": …, "ok": true} or with
{"id": …, "ok": false, "code": "noAnswer", "error": "details for the log"}. The app
chooses its own words for each code: see ERROR_CODES.
    {"id": 1, "set": {"on": true, "mode": "Cool", "target": 72}}
    {"id": 2, "login": {"email": "…", "password": "…", "region": "US"}}
    {"id": 3, "loginCode": "123456"}
    {"id": 4, "cancelLogin": true}
    {"id": 5, "logout": true}
    {"id": 6, "reconnect": true}

Updates, sent when something changes:
    {"capabilities": {…}}  What the AC can do. See Capabilities.to_message().
    {"state": {…}}  What the AC is set to. See capabilities.read_state().
    {"connection": "connected"}  Or "connecting", "offline" or "loggedOut".
        "offline" means that GE can't be reached, unless it comes with
        "reason": "acOffline" or "reason": "noAppliance".
    {"account": {"email": "…", "region": "US"}}  Or null when logged out.
    {"needsCode": true}  GE sent the user a verification code. Sent again after
        a wrong code.

How it works: AcService.run() has two loops that run side by side.
_stay_connected() opens a connection, waits until it ends, and starts again.
_keep_publishing() sends the app whatever has changed. Commands run next to these
loops, each as its own asyncio task. Everything shares one thread, so code between
two ``await``s is never interrupted, and several comments below rely on that.
"""

import asyncio
import json
import os
import sys
import time
from collections.abc import Callable
from contextlib import suppress
from typing import Any

import aiohttp
from gehomesdk import (
    GeAuthFailedError,
    GeAuthMfaRequiredError,
    GeAuthTermsRequiredError,
    GeGeneralServerError,
)

from ge_ac.accounts import Account, forget_account, load_account
from ge_ac.controller import (
    AcController,
    AcOfflineError,
    CodeNotSentError,
    CommandRejectedError,
    KeychainError,
    LoginRequiredError,
    NoAnswerError,
    NoApplianceError,
    WrongCodeError,
    log_in,
)

OFFLINE_SECONDS = 30  # How long a lost connection counts as "connecting".
RETRY_SECONDS = (5, 10, 20, 30)  # Waits between attempts. The last one repeats.
MAX_LINE_BYTES = 64 * 1024  # The longest command we accept.

# What the app is told about each error. The first match counts, so an error comes
# before the more general one it is based on.
ERROR_CODES: tuple[tuple[type[Exception], str], ...] = (
    (NoAnswerError, "noAnswer"),
    (AcOfflineError, "acOffline"),
    (CommandRejectedError, "refused"),
    (WrongCodeError, "wrongCode"),
    (CodeNotSentError, "codeNotSent"),
    (GeAuthMfaRequiredError, "codeNotSent"),
    (GeAuthTermsRequiredError, "termsRequired"),
    (GeAuthFailedError, "loginRefused"),
    (KeychainError, "keychain"),
    # Everything that goes wrong on the way to GE. OSError includes ConnectionError
    # and TimeoutError.
    (aiohttp.ClientError, "unreachable"),
    (GeGeneralServerError, "unreachable"),
    (OSError, "unreachable"),
)

# The "connection" update while GE can be reached but the AC can't.
AC_OFFLINE = {"connection": "offline", "reason": "acOffline"}


class CommandError(Exception):
    """A command that can't be carried out."""


class AcService:
    """The helper's memory and behavior, separate from stdin and stdout.

    Attributes:
        send: Sends one message to the app.
        account: Who is logged in, without the password, or None.
        ac: The connection in use. None between connections, and as soon as the
            user leaves its account, even if it is still closing.
        rejected: Whether GE no longer accepts the saved login. We stop trying
            until the user logs in again.
        no_appliance: Whether the account turned out to have no AC.
        ac_offline: Whether the last attempt reached GE but not the AC.
        appliance_id: The AC we found first. Reconnecting looks for the same one,
            so an account with two doesn't switch between them.
        lost_at: When the connection was lost, or None while connected to GE.
    """

    def __init__(self, send: Callable[[dict[str, Any]], None]):
        """Set up the service without starting it: see run().

        Args:
            send: Sends one message to the app.
        """
        self.send = send
        self.account: Account | None = None
        self.ac: AcController | None = None

        self.rejected = False
        self.no_appliance = False
        self.ac_offline = False
        self.appliance_id: str | None = None
        self.lost_at: float | None = time.monotonic()

        self._sent: dict[str, Any] = {}  # The last update of each kind.
        self._changed = asyncio.Event()  # There may be something new to send.
        self._retry = asyncio.Event()  # Stop waiting and connect again now.
        self._setting = asyncio.Lock()  # Held while the AC's settings change.

        # A login that needs a code takes two commands. "login" starts the _login
        # task, which waits for _code. "loginCode" fills in _code, then waits for
        # _code_result to hear whether GE accepted it.
        self._login: asyncio.Task[None] | None = None
        self._code: asyncio.Future[str] | None = None
        self._code_result: asyncio.Future[None] | None = None

    async def run(self) -> None:
        """Stay connected and send updates until cancelled.

        Raises:
            Exception: Whatever crashed one of the loops, which never end normally.
        """
        self.account = load_account()
        tasks = [
            asyncio.create_task(work) for work in (self._stay_connected(), self._keep_publishing())
        ]
        try:
            done, _ = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
            for task in done:
                task.result()  # Raises the error if it crashed.
        finally:
            for task in tasks:
                task.cancel()
            await asyncio.gather(*tasks, return_exceptions=True)
            await self._end_login()

    # Commands

    async def handle(self, command: Any) -> None:
        """Carry out one command and send its reply.

        A command that fails gets a reply with the reason instead of raising an
        error, so one bad command can't stop the helper.

        Args:
            command: The decoded JSON, which may be anything at all.
        """
        reply = {"id": command.get("id") if isinstance(command, dict) else None}
        try:
            await self._run_command(command)
        except Exception as e:
            self.send(reply | failure(e))
        else:
            self.send(reply | {"ok": True})

    async def _run_command(self, command: Any) -> None:
        """Find the method for a command, run it, and wait until it's done.

        Raises:
            CommandError: This isn't a command we know.
            Exception: Whatever made the command fail.
        """
        actions = {
            "set": self._set,
            "login": self._log_in,
            "loginCode": self._submit_code,
            "cancelLogin": self._cancel_login,
            "logout": self._log_out,
            "reconnect": self._reconnect,
        }
        if not isinstance(command, dict):
            raise CommandError("A command must be a JSON object")
        names = command.keys() - {"id"}
        if len(names) != 1 or not names <= actions.keys():
            raise CommandError(f"A command needs exactly one of: {', '.join(actions)}")
        name = names.pop()
        waiting = actions[name](command[name])
        if waiting is not None:  # Only the async methods return something to wait for.
            await waiting

    async def _set(self, changes: Any) -> None:
        """Handle "set": change the AC's settings. See AcController.apply()."""
        if not isinstance(changes, dict):
            raise CommandError("set needs an object, like {\"on\": true}")
        ac = self.ac
        async with self._setting:  # One at a time, in the order they arrived.
            # While this one waited, someone may have logged in to another account.
            if ac is None or ac is not self.ac:
                raise ConnectionError("Not connected to SmartHQ")
            try:
                await ac.apply(changes)
            finally:
                # Send the AC's real settings before the reply. The app shows a change
                # until the reply comes, then goes by what was reported.
                self.publish()

    def _reconnect(self, _: Any = None) -> None:
        """Handle "reconnect": drop any connection and start a new one now."""
        self.lost_at = time.monotonic()
        self.no_appliance = False
        self.ac_offline = False
        self._retry.set()

    async def _log_in(self, details: Any) -> None:
        """Handle "login": log in, and return once that has fully succeeded.

        That includes the verification code, so this can take minutes. The login
        already in use stays connected until the new one succeeds.

        Raises:
            CommandError: The details are incomplete, or the login was cancelled.
            Exception: Whatever made the login fail.
        """
        account = read_account(details)
        self._cancel_login()
        # There is no await between these two lines, so the newest login always wins.
        login = self._login = asyncio.create_task(self._finish_login(account))
        try:
            # Without shield(), cancelling this command would cancel the login too.
            # That is up to _cancel_login().
            await asyncio.shield(login)
        except asyncio.CancelledError:
            # Either this command was cancelled, or only the login it waits for.
            if asyncio.current_task().cancelling():
                raise  # The helper is closing.
            raise CommandError("Login cancelled") from None

    async def _finish_login(self, account: Account) -> None:
        """Log in, then switch to the new account. Runs as the _login task.

        If the login fails, nothing changes.
        """
        try:
            await log_in(account, self._ask_code, on_bad_code=self._answer_code)
        except Exception as e:
            self._answer_code(e)
            raise
        self._answer_code(None)

        # The login worked. From here on there is no await, so no other command can
        # see a mix of the old account and the new one.
        self._drop_connection()
        account.password = ""  # From now on, the token is enough.
        self.account = account
        self.rejected = False
        self._reconnect()
        self.publish()

    async def _ask_code(self) -> str:
        """Ask the app for the verification code and wait for "loginCode"."""
        self._code = asyncio.get_running_loop().create_future()
        self.send({"needsCode": True})
        return await self._code

    async def _submit_code(self, code: Any) -> None:
        """Handle "loginCode": pass on the code and wait for GE's answer.

        Raises:
            CommandError: The code is empty, no login is waiting for one, or the
                login was cancelled.
            Exception: GE refused the code, or the login failed after it.
        """
        if not isinstance(code, str) or not code.strip():
            raise CommandError("Enter the verification code")
        if self._code is None or self._code.done():
            raise CommandError("No login is waiting for a code")
        self._code_result = asyncio.get_running_loop().create_future()
        self._code.set_result(code.strip())
        await self._code_result

    def _answer_code(self, error: Exception | None) -> None:
        """Pass GE's answer to the "loginCode" command that is waiting for it.

        Does nothing if no command is waiting.

        Args:
            error: Why the code didn't work, or None if it did.
        """
        if self._code_result is None or self._code_result.done():
            return
        if error is None:
            self._code_result.set_result(None)
        else:
            self._code_result.set_exception(error)

    def _cancel_login(self, _: Any = None) -> None:
        """Handle "cancelLogin": stop a login, if there is one."""
        if self._login is not None:
            self._login.cancel()
        self._answer_code(CommandError("Login cancelled"))
        self._login = self._code = self._code_result = None

    async def _end_login(self) -> None:
        """Cancel a login and wait until it has cleaned up. For closing the helper."""
        login = self._login
        self._cancel_login()
        if login is not None:
            await asyncio.gather(login, return_exceptions=True)

    def _log_out(self, _: Any = None) -> None:
        """Handle "logout": forget the account and disconnect.

        Raises:
            KeychainError: The login is still saved, and nothing has changed.
        """
        # This comes first. Otherwise the app would say that the user is logged out,
        # and log in again by itself at its next start.
        if self.account is not None and not forget_account():
            raise KeychainError("Couldn't delete the login from Keychain")
        self._cancel_login()
        self._drop_connection()
        self.account = None
        self.rejected = False
        self._retry.set()
        self.publish()

    def _drop_connection(self) -> None:
        """Have nothing more to do with the current login and its AC.

        The connection takes a moment to close. Until then it must not save a new
        token, take commands or be mistaken for the next account's connection.
        """
        if self.ac is not None:
            self.ac.save_tokens = False
        self.ac = None
        self.appliance_id = None
        self.no_appliance = False
        self.ac_offline = False
        for kind in ("capabilities", "state"):
            self._sent.pop(kind, None)  # Send them again after the next login.

    # Connection

    async def _stay_connected(self) -> None:
        """Connect, wait until the connection ends, and start again, forever.

        The SDK reconnects by itself after a short interruption. This loop is for
        everything else: the first connection, a failure the SDK gives up on, and
        a login, logout or "reconnect", which all set _retry.

        A logout or new login can happen at every ``await`` here. self.ac then no
        longer is the ``ac`` this round started with, which means that what we
        learn from it no longer matters. That is what the ``ac is self.ac`` checks
        are for.
        """
        failures = 0  # In a row, to wait longer after each one.
        while True:
            self._retry.clear()
            if self.account is None or self.rejected:
                # Nothing to connect with. Wait until the user logs in.
                await self._retry.wait()
                failures = 0
                continue

            ac = self.ac = AcController(
                self.account,
                appliance_id=self.appliance_id,
                changed=self._changed,
            )
            was_connected = False
            try:
                if await self._connect(ac):
                    was_connected = True
                    failures = 0
                    if ac is self.ac:
                        self.no_appliance = False
                        self.ac_offline = False
                        self.appliance_id = ac.appliance.mac_addr
                    await self._watch(ac)
            except (LoginRequiredError, GeAuthFailedError):
                # A dropped connection can come back with a newer saved token, so
                # try once more before asking the user to log in again.
                if not was_connected and ac is self.ac:
                    self.rejected = True
            except NoApplianceError:
                if ac is self.ac:
                    self.no_appliance = True
                    self.appliance_id = None
            except Exception as e:
                print(f"Connection failed: {describe(e)}", file=sys.stderr)
                if ac is self.ac:
                    self.ac_offline = isinstance(e, AcOfflineError)
            finally:
                await ac.disconnect()
                if ac is self.ac:
                    self.ac = None

            if self.rejected:
                continue  # Trying again won't help.
            delay = RETRY_SECONDS[min(failures, len(RETRY_SECONDS) - 1)]
            failures += 1
            with suppress(TimeoutError):  # Wait, unless _retry is set first.
                await asyncio.wait_for(self._retry.wait(), delay)

    async def _connect(self, ac: AcController) -> bool:
        """Connect, unless a login, logout or "reconnect" comes first.

        Returns:
            True once connected, or False if something else came first.

        Raises:
            Exception: Whatever AcController.connect() raises.
        """
        connecting = asyncio.create_task(ac.connect())
        interrupted = asyncio.create_task(self._retry.wait())
        try:
            await asyncio.wait({connecting, interrupted}, return_when=asyncio.FIRST_COMPLETED)
            if not connecting.done():
                return False
            await connecting  # Raises the error if it failed.
            return True
        finally:
            for task in (connecting, interrupted):
                task.cancel()
            await asyncio.gather(connecting, interrupted, return_exceptions=True)

    async def _watch(self, ac: AcController) -> None:
        """Wait until the connection stops for good, or the user wants a new one.

        Raises:
            Exception: Why the connection stopped. See AcController.check_alive().
        """
        while not self._retry.is_set():
            ac.check_alive()
            with suppress(TimeoutError):
                await asyncio.wait_for(self._retry.wait(), 1)

    # Updates

    async def _keep_publishing(self) -> None:
        """Publish whenever something may have changed, and at least every second.

        The regular check is for changes that come from time passing, such as
        "connecting" turning into "offline".
        """
        while True:
            self.publish()
            with suppress(TimeoutError):
                await asyncio.wait_for(self._changed.wait(), 1)
            self._changed.clear()

    def publish(self) -> None:
        """Send the app whatever changed since the last time.

        The AC's details go out before "connected", so the app never shows that it
        is connected without knowing to what.
        """
        connection = self._connection()
        if connection == {"connection": "connected"}:
            self._update({"capabilities": self.ac.get_capabilities().to_message()})
            self._update({"state": self.ac.get_state()})
        account = self.account and {"email": self.account.email, "region": self.account.region}
        self._update({"account": account})
        self._update(connection)

    def _update(self, message: dict[str, Any]) -> None:
        """Send an update, unless the app already has exactly this one."""
        kind = next(iter(message))  # The first key says what kind of update it is.
        if self._sent.get(kind) != message:
            self._sent[kind] = message
            self.send(message)

    def _connection(self) -> dict[str, str]:
        """Return the current "connection" update.

        A lost connection counts as "connecting" for the first OFFLINE_SECONDS, so
        that a short interruption doesn't look like a problem.
        """
        if self.account is None or self.rejected:
            return {"connection": "loggedOut"}
        if self.ac is not None and self.ac.is_connected:
            self.lost_at = None
            # GE answers, but it may not be able to reach the AC.
            return {"connection": "connected"} if self.ac.is_online else AC_OFFLINE
        if self.no_appliance:
            return {"connection": "offline", "reason": "noAppliance"}
        if self.lost_at is None:
            self.lost_at = time.monotonic()
        if time.monotonic() - self.lost_at < OFFLINE_SECONDS:
            return {"connection": "connecting"}
        return AC_OFFLINE if self.ac_offline else {"connection": "offline"}


def read_account(details: Any) -> Account:
    """Check the details of a "login" command and return them as an Account.

    Raises:
        CommandError: Something is missing or isn't valid.
    """
    if not isinstance(details, dict):
        raise CommandError("login needs an email, password and region")
    email, password = details.get("email"), details.get("password")
    region = details.get("region", "US")
    if not isinstance(email, str) or not email.strip():
        raise CommandError("Enter your SmartHQ email")
    if not isinstance(password, str) or not password:
        raise CommandError("Enter your SmartHQ password")
    if region not in ("US", "EU"):
        raise CommandError("The region must be US or EU")
    return Account(email.strip(), region, password)


def failure(error: Exception) -> dict[str, Any]:
    """Return what the app is told about a command that failed, without the "id"."""
    code = next((code for kind, code in ERROR_CODES if isinstance(error, kind)), "other")
    return {"ok": False, "code": code, "error": describe(error)}


def describe(error: Exception) -> str:
    """Return a short text for an error, for the log."""
    # GE sometimes answers with a whole web page, so cut it off.
    return (str(error) or type(error).__name__)[:200]


async def serve(send: Callable[[dict[str, Any]], None]) -> None:
    """Run commands from stdin until the app closes it.

    The app closing stdin is the only signal to stop. macOS also closes it if the
    app crashes, so the helper can't be left running.

    Args:
        send: Sends one message to the app.

    Raises:
        Exception: Whatever crashed the service.
    """
    reader = asyncio.StreamReader(limit=MAX_LINE_BYTES)
    await asyncio.get_running_loop().connect_read_pipe(
        lambda: asyncio.StreamReaderProtocol(reader), sys.stdin
    )
    service = AcService(send)
    running = asyncio.create_task(service.run())
    # If it ever crashes, act as if stdin closed. That ends this program, and the app
    # starts a new one.
    running.add_done_callback(lambda _: reader.feed_eof())
    commands: set[asyncio.Task[None]] = set()  # asyncio drops tasks nobody holds.
    try:
        while True:
            try:
                line = await reader.readline()
            except ValueError:  # Longer than MAX_LINE_BYTES.
                send({"id": None} | failure(CommandError("That command is too long")))
                continue
            if not line:  # Closed. An empty line would still have its line break.
                if running.done():
                    running.result()  # Raises whatever stopped it.
                return
            if not line.strip():
                continue
            try:
                command = json.loads(line)
            except (ValueError, RecursionError):
                # Don't repeat the line in the error: it could hold a password.
                send({"id": None} | failure(CommandError("That isn't valid JSON")))
                continue
            # Don't wait for it: a login needs the next command, the code, to finish.
            task = asyncio.create_task(service.handle(command))
            commands.add(task)
            task.add_done_callback(commands.discard)
    finally:
        for task in (*commands, running):
            task.cancel()
        await asyncio.gather(*commands, running, return_exceptions=True)


def main() -> None:
    """Run the helper. This is the ``ac-helper`` program."""
    # Only messages may reach the app. Keep the real stdout for them, and send
    # anything else that gets printed, here or in a library, to stderr.
    messages = os.fdopen(os.dup(sys.stdout.fileno()), "w", encoding="utf-8")
    sys.stdout = sys.stderr

    def send(message: dict[str, Any]) -> None:
        """Write one message to the app, as one line."""
        with suppress(BrokenPipeError):  # The app is gone, and stdin closes next.
            print(json.dumps(message, ensure_ascii=False), file=messages, flush=True)

    asyncio.run(serve(send))
