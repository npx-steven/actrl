"""The background helper behind the Mac app.

The app starts this program and talks to it in JSON, one message per line:
commands arrive on stdin; replies and live updates go out on stdout. It keeps one
connection to the AC open and closes when the app does.

Commands, each answered once with {"id": …, "ok": true} or an "error":
    {"id": 1, "set": {"on": true, "mode": "Cool", "target": 72}}
    {"id": 2, "login": {"email": "…", "password": "…", "region": "US"}}
    {"id": 3, "loginCode": "123456"}
    {"id": 4, "cancelLogin": true}
    {"id": 5, "logout": true}
    {"id": 6, "reconnect": true}

Updates, sent when something changes: "capabilities", "state", "connection",
"account" and "needsCode".
"""

import asyncio
import json
import os
import sys
import time
from collections.abc import Callable
from contextlib import suppress
from typing import Any

from gehomesdk import GeAuthFailedError

from ge_ac.accounts import Account, forget, load_account, save_account
from ge_ac.controller import AcController, LoginRequiredError, NoApplianceError

OFFLINE_SECONDS = 30  # how long a lost connection counts as "connecting"
RETRY_SECONDS = (5, 10, 20, 30)  # the last one repeats
LIST_SECONDS = 60  # how often to ask GE whether it can reach the AC
MAX_LINE_BYTES = 64 * 1024


class CommandError(Exception):
    """A command we can't carry out, with the reason to show."""


class AcService:
    def __init__(self, send: Callable[[dict[str, Any]], None]):
        self.send = send
        self.account: Account | None = None
        self.ac: AcController | None = None  # only while it's for the current account

        self.rejected = False  # GE no longer accepts the saved login
        self.no_appliance = False
        self.appliance_id: str | None = None  # the AC we found first
        self.lost_at: float | None = time.monotonic()  # None while connected to GE

        self._sent: dict[str, Any] = {}  # the last update of each kind
        self._changed = asyncio.Event()  # there may be something new to send
        self._closed = asyncio.Event()
        self._retry = asyncio.Event()
        self._setting = asyncio.Lock()
        self._login: asyncio.Task[None] | None = None
        self._code: asyncio.Future[str] | None = None  # waiting for the user's code
        self._code_result: asyncio.Future[None] | None = None  # GE's answer to it

    async def run(self) -> None:
        """Stay connected and send updates until cancelled or closed."""
        self.account = load_account()
        tasks = [
            asyncio.create_task(work)
            for work in (self._stay_connected(), self._keep_publishing(), self._closed.wait())
        ]
        try:
            done, _ = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
            for task in done:
                task.result()  # raises if it crashed
        finally:
            for task in tasks:
                task.cancel()
            await asyncio.gather(*tasks, return_exceptions=True)
            await self._end_login()

    async def close(self) -> None:
        self._closed.set()
        await self._end_login()

    # Commands

    async def handle(self, command: Any) -> None:
        """Carry out one command and send its reply."""
        reply = {"id": command.get("id") if isinstance(command, dict) else None}
        try:
            await self._run_command(command)
        except Exception as e:
            self.send(reply | {"ok": False, "error": describe(e)})
        else:
            self.send(reply | {"ok": True})

    async def _run_command(self, command: Any) -> None:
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
        if waiting is not None:  # the others are done at once
            await waiting

    async def _set(self, changes: Any) -> None:
        if not isinstance(changes, dict):
            raise CommandError("set needs an object, like {\"on\": true}")
        ac = self.ac
        async with self._setting:  # one at a time, in the order they arrived
            # While this one waited, someone may have logged in to another account
            if ac is None or ac is not self.ac:
                raise ConnectionError("Not connected to SmartHQ")
            try:
                await ac.apply(changes)
            finally:
                self.publish()  # the AC's real settings, before the reply

    def _reconnect(self, _: Any = None) -> None:
        self.lost_at = time.monotonic()
        self.no_appliance = False
        self._retry.set()

    async def _log_in(self, details: Any) -> None:
        account = read_account(details)
        self._cancel_login()
        # Nothing can run between these two lines, so the newest login always wins
        login = self._login = asyncio.create_task(self._finish_login(account))
        try:
            await asyncio.shield(login)
        except asyncio.CancelledError:
            if asyncio.current_task().cancelling():
                raise  # the helper is closing
            raise CommandError("Login cancelled") from None

    async def _finish_login(self, account: Account) -> None:
        try:
            await AcController(
                account, prompt_code=self._ask_code, on_bad_code=self._refuse_code
            ).login()
        except Exception as e:
            self._answer_code(e)
            raise
        self._answer_code(None)

        self._drop_connection()
        if self.account is not None and self.account.email != account.email:
            forget(self.account)
        self.account = Account(account.email, account.region)  # drops the password
        save_account(self.account)
        self.rejected = False
        self._reconnect()
        self.publish()

    async def _ask_code(self) -> str:
        self._code = asyncio.get_running_loop().create_future()
        self.send({"needsCode": True})
        return await self._code

    async def _submit_code(self, code: Any) -> None:
        if not isinstance(code, str) or not code.strip():
            raise CommandError("Enter the verification code")
        if self._code is None or self._code.done():
            raise CommandError("No login is waiting for a code")
        self._code_result = asyncio.get_running_loop().create_future()
        self._code.set_result(code.strip())
        await self._code_result

    def _refuse_code(self, error: GeAuthFailedError) -> None:
        self._answer_code(error)

    def _answer_code(self, error: Exception | None) -> None:
        """Pass GE's answer to whoever sent the last code."""
        if self._code_result is None or self._code_result.done():
            return
        if error is None:
            self._code_result.set_result(None)
        else:
            self._code_result.set_exception(error)

    def _cancel_login(self, _: Any = None) -> None:
        if self._login is not None:
            self._login.cancel()
        self._answer_code(CommandError("Login cancelled"))
        self._login = self._code = self._code_result = None

    async def _end_login(self) -> None:
        """Cancel a login and wait until it has cleaned up."""
        login = self._login
        self._cancel_login()
        if login is not None:
            await asyncio.gather(login, return_exceptions=True)

    def _log_out(self, _: Any = None) -> None:
        self._cancel_login()
        self._drop_connection()
        if self.account is not None:
            forget(self.account)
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
        for kind in ("capabilities", "state"):
            self._sent.pop(kind, None)  # send them again after the next login

    # Connection

    async def _stay_connected(self) -> None:
        failures = 0
        while True:
            self._retry.clear()
            if self.account is None or self.rejected:
                await self._retry.wait()
                failures = 0
                continue

            ac = self.ac = AcController(
                self.account,
                max_retries=None,
                appliance_id=self.appliance_id,
                list_seconds=LIST_SECONDS,
                changed=self._changed,
            )
            was_connected = False
            try:
                if await self._connect(ac):
                    was_connected = True
                    failures = 0
                    if ac is self.ac:  # not dropped in the meantime
                        self.no_appliance = False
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
            finally:
                await ac.disconnect()
                if ac is self.ac:
                    self.ac = None

            if self.rejected:
                continue
            delay = RETRY_SECONDS[min(failures, len(RETRY_SECONDS) - 1)]
            failures += 1
            with suppress(TimeoutError):
                await asyncio.wait_for(self._retry.wait(), delay)

    async def _connect(self, ac: AcController) -> bool:
        """Connect, unless a logout or reconnect comes first."""
        connecting = asyncio.create_task(ac.connect())
        interrupted = asyncio.create_task(self._retry.wait())
        try:
            await asyncio.wait({connecting, interrupted}, return_when=asyncio.FIRST_COMPLETED)
            if not connecting.done():
                return False
            await connecting
            return True
        finally:
            for task in (connecting, interrupted):
                task.cancel()
            await asyncio.gather(connecting, interrupted, return_exceptions=True)

    async def _watch(self, ac: AcController) -> None:
        """Wait until the connection stops for good, or the user wants a new one."""
        while not self._retry.is_set():
            ac.check_alive()
            with suppress(TimeoutError):
                await asyncio.wait_for(self._retry.wait(), 1)

    # Updates

    async def _keep_publishing(self) -> None:
        while True:
            self.publish()
            with suppress(TimeoutError):
                await asyncio.wait_for(self._changed.wait(), 1)
            self._changed.clear()

    def publish(self) -> None:
        """Send whatever changed since the last time."""
        connection = self._connection()
        if connection == {"connection": "connected"}:
            self._update({"capabilities": self.ac.get_capabilities().to_message()})
            self._update({"state": self.ac.get_state()})
        account = self.account and {"email": self.account.email, "region": self.account.region}
        self._update({"account": account})
        self._update(connection)

    def _update(self, message: dict[str, Any]) -> None:
        kind = next(iter(message))
        if self._sent.get(kind) != message:
            self._sent[kind] = message
            self.send(message)

    def _connection(self) -> dict[str, str]:
        if self.account is None or self.rejected:
            return {"connection": "loggedOut"}
        if self.ac is not None and self.ac.is_connected:
            self.lost_at = None
            # GE answers, but it may not be able to reach the AC
            return {"connection": "connected" if self.ac.is_online else "offline"}
        if self.no_appliance:
            return {"connection": "offline", "reason": "noAppliance"}
        if self.lost_at is None:
            self.lost_at = time.monotonic()
        lost = time.monotonic() - self.lost_at >= OFFLINE_SECONDS
        return {"connection": "offline" if lost else "connecting"}


def read_account(details: Any) -> Account:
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


def describe(error: Exception) -> str:
    # GE sometimes answers with a whole web page
    return (str(error) or type(error).__name__)[:200]


async def serve(send: Callable[[dict[str, Any]], None]) -> None:
    """Run commands from stdin until the app closes it."""
    reader = asyncio.StreamReader(limit=MAX_LINE_BYTES)
    await asyncio.get_running_loop().connect_read_pipe(
        lambda: asyncio.StreamReaderProtocol(reader), sys.stdin
    )
    service = AcService(send)
    running = asyncio.create_task(service.run())
    # If it ever crashes, stop as well: the app restarts a helper that has ended
    running.add_done_callback(lambda _: reader.feed_eof())
    commands: set[asyncio.Task[None]] = set()  # asyncio drops tasks nobody holds
    try:
        while True:
            try:
                line = await reader.readline()
            except ValueError:
                send({"id": None, "ok": False, "error": "That command is too long"})
                continue
            if not line:
                if running.done():
                    running.result()  # raises whatever stopped it
                return
            if not line.strip():
                continue
            try:
                command = json.loads(line)
            except (ValueError, RecursionError):  # don't repeat the line: it could hold a password
                send({"id": None, "ok": False, "error": "That isn't valid JSON"})
                continue
            task = asyncio.create_task(service.handle(command))
            commands.add(task)
            task.add_done_callback(commands.discard)
    finally:
        for task in (*commands, running):
            task.cancel()
        await asyncio.gather(*commands, running, return_exceptions=True)


def main() -> None:
    # Only messages may reach the app, so anything else printed goes to stderr
    messages = os.fdopen(os.dup(sys.stdout.fileno()), "w", encoding="utf-8")
    sys.stdout = sys.stderr

    def send(message: dict[str, Any]) -> None:
        with suppress(BrokenPipeError):  # the app is gone; stdin closes next
            print(json.dumps(message, ensure_ascii=False), file=messages, flush=True)

    asyncio.run(serve(send))


if __name__ == "__main__":
    main()
