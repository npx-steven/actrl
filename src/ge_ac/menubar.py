"""macOS menu bar app for the AC.

rumps owns the main thread. AcWorker keeps one connection open on a background
asyncio thread and publishes plain attributes, which a timer draws in the menu.
"""

import asyncio
import sys
import threading
from collections.abc import Awaitable, Callable

import rumps
from AppKit import NSApplication, NSApplicationActivationPolicyAccessory
from gehomesdk import GeAuthFailedError

from ge_ac.controller import FAN_NAMES, MODES, AcController, AcStatus, LoginRequiredError

POLL_SECONDS = 1
RETRY_SECONDS = 30


class AcWorker:
    """Owns the AcController. Everything async runs on self.loop's thread."""

    def __init__(self, ac: AcController):
        self.ac = ac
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
        while True:
            self._retry.clear()
            self.message = "Connecting…"
            was_connected = False
            delay: float | None = RETRY_SECONDS
            try:
                await self.ac.connect()
                was_connected = True
                await self._poll()
            except (LoginRequiredError, GeAuthFailedError) as e:
                self.message = describe(e)
                # `ac login` may have saved a newer token since we connected, so
                # try once more. After that wait for the user: repeating a
                # rejected login could lock the account.
                delay = 0 if was_connected else None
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
        ]

        # Maps each submenu value to its item, so the current one can be ticked
        self.temp_items: dict[int, rumps.MenuItem] = {}
        self.mode_items = self._fill(self.mode, MODES, worker.set_mode, str.capitalize)
        self.fan_items = self._fill(self.fan, FAN_NAMES.values(), worker.set_fan_speed, str.capitalize)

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

    def refresh(self, _=None) -> None:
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

        self.title = f"{status.room_temp}°" if status.power else "AC off"
        self.info.title = f"Room {status.room_temp}°F · Target {status.target_temp}°F"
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
    return str(error) or type(error).__name__


def main() -> None:
    try:
        # No prompt_code: the menu can't ask for a verification code, `ac login` does
        worker = AcWorker(AcController(max_retries=None))
    except ValueError as e:
        print(f"Error: {e}", file=sys.stderr)
        sys.exit(1)

    # Menu bar only, no Dock icon
    NSApplication.sharedApplication().setActivationPolicy_(NSApplicationActivationPolicyAccessory)
    AcMenuApp(worker).run()


if __name__ == "__main__":
    main()
