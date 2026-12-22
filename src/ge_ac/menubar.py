"""macOS menu bar app for the AC.

rumps owns the main thread. AcWorker keeps one connection open on a background
asyncio thread and publishes plain attributes, which a timer draws in the menu.
"""

import asyncio
import threading
from collections.abc import Awaitable, Callable
from concurrent.futures import Future

import rumps
from AppKit import NSApplication, NSApplicationActivationPolicyAccessory
from gehomesdk import GeAuthFailedError
from PyObjCTools import AppHelper

from ge_ac import dialogs, startup
from ge_ac.accounts import Account, forget, load_account, save_account
from ge_ac.controller import FAN_NAMES, MODES, AcController, AcStatus, LoginRequiredError

POLL_SECONDS = 1
RETRY_SECONDS = 30


class LoginCancelled(Exception):
    pass


class AcWorker:
    """Owns the AcController. Everything async runs on self.loop's thread."""

    def __init__(self):
        self.account: Account | None = None
        self.ac: AcController | None = None
        self.needs_login = False
        self.status: AcStatus | None = None  # None whenever the AC can't be controlled
        self.temp_range: tuple[int, int] | None = None
        self.message: str | None = "Connecting…"  # why there's no status
        self.notice: str | None = None  # progress or failure of the last change

        self.loop = asyncio.new_event_loop()
        self._retry = asyncio.Event()
        self._changing = asyncio.Lock()

    def start(self) -> None:
        threading.Thread(target=self.loop.run_forever, daemon=True).start()
        asyncio.run_coroutine_threadsafe(self._stay_connected(), self.loop)

    # Called from the main thread

    def reconnect(self) -> None:
        self.loop.call_soon_threadsafe(self._retry.set)

    def log_in(self, account: Account) -> Future[None]:
        return asyncio.run_coroutine_threadsafe(self._log_in(account), self.loop)

    def log_out(self) -> None:
        self.loop.call_soon_threadsafe(self._log_out)

    def set_power(self, on: bool) -> None:
        self._change(lambda: self.ac.set_power(on))

    def set_temp(self, temp: int) -> None:
        self._change(lambda: self.ac.set_temp(temp))

    def set_mode(self, mode: str) -> None:
        self._change(lambda: self.ac.set_mode(mode))

    def set_fan_speed(self, speed: str) -> None:
        self._change(lambda: self.ac.set_fan_speed(speed))

    def _change(self, action: Callable[[], Awaitable[float]]) -> None:
        asyncio.run_coroutine_threadsafe(self._apply(action), self.loop)

    # Run on the background thread

    async def _log_in(self, account: Account) -> None:
        await AcController(account, prompt_code=self._ask_code).login()
        self.account = Account(account.email, account.region)  # drops the password
        save_account(self.account)
        self.needs_login = False
        self._retry.set()

    def _log_out(self) -> None:
        if self.account is not None:
            forget(self.account)
        self.account = None
        self._retry.set()

    async def _ask_code(self) -> str:
        """Show the code dialog on the main thread and wait for the answer."""
        answer: Future[str | None] = Future()

        def ask() -> None:
            try:
                answer.set_result(dialogs.ask_code())
            except Exception as e:
                answer.set_exception(e)

        AppHelper.callAfter(ask)
        code = await asyncio.wrap_future(answer)
        if code is None:
            raise LoginCancelled()
        return code

    async def _apply(self, action: Callable[[], Awaitable[float]]) -> None:
        async with self._changing:  # one change at a time, in click order
            self.notice = "Updating…"
            try:
                await action()
                self.status = await self.ac.get_status()
                self.notice = None
            except Exception as e:
                self.notice = f"Failed: {describe(e)}"

    async def _stay_connected(self) -> None:
        self.account = load_account()
        while True:
            self._retry.clear()
            if self.account is None:
                self.message = "Not logged in"
                self.needs_login = True
                await self._retry.wait()
                continue

            self.ac = AcController(self.account, max_retries=None)
            self.message = "Connecting…"
            self.needs_login = False
            was_connected = False
            delay: float | None = RETRY_SECONDS
            try:
                await self.ac.connect()
                was_connected = True
                await self._poll()
            except (LoginRequiredError, GeAuthFailedError) as e:
                self.message = describe(e)
                # A dropped connection can come back with a newer saved token, so
                # try once more. After that, wait for the user to log in.
                delay = 0 if was_connected else None
                self.needs_login = not was_connected
            except Exception as e:
                self.message = describe(e)
            finally:
                self.status = None
                await self.ac.disconnect()

            try:
                await asyncio.wait_for(self._retry.wait(), delay)
            except TimeoutError:
                pass

    async def _poll(self) -> None:
        """Publish the AC's status until the connection stops for good."""
        while not self._retry.is_set():
            self.ac.check_alive()
            if self.ac.is_online:
                self.temp_range = self.ac.get_temp_range()
                self.status = await self.ac.get_status()
            else:
                self.status = None
                self.message = "AC is offline" if self.ac.is_connected else "Reconnecting…"
            await asyncio.sleep(POLL_SECONDS)


class AcMenuApp(rumps.App):
    def __init__(self, worker: AcWorker):
        super().__init__("AC", title="AC …")
        self.worker = worker

        self.info = rumps.MenuItem("Connecting…")
        self.notice = rumps.MenuItem("")
        self.power = rumps.MenuItem("Power")
        self.temp = rumps.MenuItem("Temperature")
        # Filled in once the AC reports its range. It needs a submenu from the start:
        # if the menu is opened before then, macOS greys the item out for good.
        self.temp.add("Loading…")
        self.mode = rumps.MenuItem("Mode")
        self.fan = rumps.MenuItem("Fan")
        self.login = rumps.MenuItem("Log In…", callback=self.toggle_login)
        self.start_at_login = rumps.MenuItem("Start at Login", callback=self.toggle_start_at_login)
        self.menu = [
            self.info,
            self.notice,
            None,
            self.power,
            self.temp,
            self.mode,
            self.fan,
            None,
            rumps.MenuItem("Reconnect", callback=lambda _: worker.reconnect()),
            self.login,
        ]
        if startup.IS_PACKAGED:
            self.menu.add(self.start_at_login)
            self.start_at_login.state = startup.is_enabled()

        # Maps each submenu value to its item, so the current one can be ticked
        self.temp_items: dict[int, rumps.MenuItem] = {}
        self.mode_items = self._fill(self.mode, MODES, worker.set_mode, str.capitalize)
        self.fan_items = self._fill(self.fan, FAN_NAMES.values(), worker.set_fan_speed, str.capitalize)

        self.logging_in: Future[None] | None = None
        self.attempted: Account | None = None  # refills the form after a failure
        self.offered_login = False

        self.refresh()
        self.timer = rumps.Timer(self.refresh, 0.5)

    def _fill(self, parent, values, choose, label) -> dict:
        items = {}
        for value in values:
            items[value] = rumps.MenuItem(label(value), callback=lambda _, v=value: choose(v))
            parent.add(items[value])
        return items

    def toggle_power(self, _) -> None:
        if self.worker.status is not None:
            self.worker.set_power(not self.worker.status.power)

    def toggle_login(self, _) -> None:
        if not self.worker.needs_login:
            self.worker.log_out()
            self.offered_login = True  # they just logged out, don't ask straight away
        elif self.logging_in is None:
            self.show_login()

    def show_login(self, error: str | None = None) -> None:
        self.offered_login = True
        account = dialogs.ask_account(error, self.attempted)
        if account is not None:
            self.attempted = Account(account.email, account.region)
            self.logging_in = self.worker.log_in(account)

    def finish_login(self) -> None:
        error = self.logging_in.exception()
        self.logging_in = None
        if error is None:
            self.attempted = None
            if startup.IS_PACKAGED:
                self.report_startup(startup.enable_by_default())
        elif not isinstance(error, LoginCancelled):
            self.show_login(describe(error))

    def toggle_start_at_login(self, _) -> None:
        self.report_startup(startup.set_enabled(not startup.is_enabled()))

    def report_startup(self, error: str | None) -> None:
        self.start_at_login.state = startup.is_enabled()
        if error is not None:
            dialogs.tell("Couldn't turn on Start at Login", error)

    def refresh(self, _=None) -> None:
        if self.logging_in is not None and self.logging_in.done():
            self.finish_login()
        elif self.worker.needs_login and self.worker.account is None and not self.offered_login:
            self.show_login()

        self.login.title = "Log In…" if self.worker.needs_login else "Log Out"

        status, notice = self.worker.status, self.worker.notice

        if not self.temp_items and self.worker.temp_range is not None:
            low, high = self.worker.temp_range
            self.temp.clear()
            self.temp_items = self._fill(
                self.temp, range(low, high + 1), self.worker.set_temp, lambda t: f"{t}°F"
            )

        self.notice.title = notice or ""
        self.notice.hidden = notice is None
        self.power.set_callback(self.toggle_power if status else None)
        for item in (self.temp, self.mode, self.fan):
            item.hidden = status is None

        if status is None:
            self.title = "AC …" if self.worker.message == "Connecting…" else "AC ⚠"
            self.info.title = self.worker.message or ""
            self.power.state = False
            return

        room = f"{'—' if status.room_temp is None else status.room_temp}°"
        self.title = room if status.power else "AC off"
        self.info.title = f"Room {room}F · Target {status.target_temp}°F"
        self.power.state = status.power
        for items, current in (
            (self.temp_items, status.target_temp),
            (self.mode_items, status.mode),
            (self.fan_items, status.fan_speed),
        ):
            for value, item in items.items():
                item.state = value == current

    def run(self, **options) -> None:
        self.worker.start()
        self.timer.start()
        super().run(**options)


def describe(error: Exception) -> str:
    # GE sometimes answers with a whole web page
    return (str(error) or type(error).__name__)[:200]


def main() -> None:
    # Menu bar only, no Dock icon
    NSApplication.sharedApplication().setActivationPolicy_(NSApplicationActivationPolicyAccessory)
    dialogs.install_edit_menu()

    if startup.IS_PACKAGED and not startup.is_installed():
        dialogs.tell(
            "Move AC Menu to Applications",
            "Drag AC Menu into your Applications folder, then open it from there.",
        )
        return

    AcMenuApp(AcWorker()).run()


if __name__ == "__main__":
    main()
