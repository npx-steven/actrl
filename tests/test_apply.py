"""AcController.apply, and which AC it connects to."""

import asyncio
import time

import pytest
from gehomesdk import ErdCode

from ge_ac import controller as controller_module
from ge_ac.accounts import Account
from ge_ac.capabilities import read_capabilities, read_state
from ge_ac.controller import AcController, CommandRejectedError, NoApplianceError
from simulated_ge import (
    EMAIL,
    SimCloud,
    bare,
    celsius,
    fridge,
    portable,
    run,
    split,
    wait_until,
    window,
)

POWER = ErdCode.AC_POWER_STATUS
MODE = ErdCode.AC_OPERATION_MODE
TARGET = ErdCode.AC_TARGET_TEMPERATURE
FAN = ErdCode.AC_FAN_SETTING
SLEEP = ErdCode.SAC_SLEEP_MODE
SWING = ErdCode.SAC_AUTO_SWING_MODE

pytestmark = pytest.mark.usefixtures("logged_in")


@pytest.fixture
def connect(monkeypatch):
    """connect(acs, action): run action(controller, cloud) while connected to acs."""
    cloud = SimCloud()
    cloud.install(monkeypatch)

    def go(acs, action, timeout=3, **options):
        cloud.acs = {ac.mac: ac for ac in acs}

        async def scenario():
            controller = AcController(Account(EMAIL, "US"), max_retries=None, **options)
            try:
                await controller.connect(timeout=timeout)
                return await action(controller, cloud)
            finally:
                await controller.disconnect()

        return run(scenario())

    return go


@pytest.fixture
def apply(connect):
    """apply(ac, changes) with everything answered normally."""

    def go(ac, changes):
        return connect([ac], lambda controller, _: controller.apply(changes))

    return go


async def current_state(controller):
    return read_state(controller.appliance, read_capabilities(controller.appliance))


def on(make=portable, **changes):
    return make(AC_POWER_STATUS="01", **changes)


# Which AC


@pytest.mark.parametrize("kind", ["16", "0E", "0A", "1F", "14", "23"])
def test_connects_to_every_kind_of_ac(connect, kind):
    async def action(controller, _):
        return (await controller.get_status()).target_temp

    assert connect([portable(APPLIANCE_TYPE=kind)], action) == 70


def test_first_ac_is_kept(connect):
    first, second = portable("AABBCCDDEE01"), window("AABBCCDDEE02")

    async def action(controller, cloud):
        assert controller.appliance.mac_addr == first.mac
        cloud.acs[second.mac] = second
        cloud.set_online(second, True)  # GE's next list has it
        await wait_until(lambda: second.update_requests)
        await asyncio.sleep(0.05)
        assert controller.appliance.mac_addr == first.mac
        await controller.apply({"on": True})

    connect([first], action)
    assert first.writes and not second.writes


@pytest.mark.parametrize("wanted", ["AABBCCDDEE01", "AABBCCDDEE02"])
def test_appliance_id_pins_one_unit(connect, wanted):
    async def action(controller, _):
        return controller.appliance.mac_addr

    acs = [portable("AABBCCDDEE01"), window("AABBCCDDEE02")]
    assert connect(acs, action, appliance_id=wanted) == wanted


def test_other_appliances_are_skipped(connect):
    async def action(controller, _):
        return controller.appliance.mac_addr

    assert connect([fridge(), portable()], action) == portable().mac


def test_empty_account(connect):
    start = time.monotonic()
    with pytest.raises(NoApplianceError) as error:
        connect([], None, timeout=10)
    assert isinstance(error.value, ConnectionError) and str(error.value)
    assert time.monotonic() - start < 5, "should not wait for the whole timeout"


def test_only_other_appliances(connect):
    with pytest.raises(NoApplianceError):
        connect([fridge()], None, timeout=1)


def test_silent_ac_is_not_no_appliance(connect):
    silent = portable()
    silent.reports = False
    with pytest.raises(ConnectionError) as error:
        connect([fridge(), silent], None, timeout=0.3)
    assert not isinstance(error.value, NoApplianceError)


# What is sent


def test_changes_one_setting(apply):
    ac = on()
    apply(ac, {"target": 72})
    assert ac.writes == [(TARGET, "0048")]


@pytest.mark.parametrize(
    "changes, code, raw",
    [
        ({"on": False}, POWER, "00"),
        ({"mode": "Dry"}, MODE, "04"),
        ({"mode": "Fan"}, MODE, "01"),
        ({"fan": "Auto"}, FAN, "01"),
        ({"fan": "Low"}, FAN, "02"),
        ({"fan": "Med"}, FAN, "04"),
        ({"target": 61}, TARGET, "003d"),
        ({"target": 86}, TARGET, "0056"),
    ],
)
def test_values(apply, changes, code, raw):
    ac = on()
    apply(ac, changes)
    assert ac.writes == [(code, raw)]


def test_split_values(apply):
    ac = on(split)
    apply(ac, {"mode": "Heat", "sleep": True, "swing": True})
    assert ac.writes == [(MODE, "03"), (SLEEP, "01"), (SWING, "01")]
    ac.writes.clear()
    apply(ac, {"sleep": False, "swing": False})
    assert ac.writes == [(SLEEP, "00"), (SWING, "00")]


def test_order_whatever_the_order_of_the_keys(apply):
    ac = split()
    ac.delay = 0.02
    apply(
        ac,
        {"swing": True, "sleep": True, "fan": "Low", "target": 75, "mode": "Heat", "on": True},
    )
    assert ac.written == [POWER, MODE, TARGET, FAN, SLEEP, SWING]
    assert ac.max_in_flight == 1, "each change should be confirmed before the next"


@pytest.mark.parametrize("changes", [{"target": 75}, {"mode": "Dry"}, {"fan": "Low"}])
def test_changing_a_setting_turns_the_ac_on_first(apply, changes):
    ac = portable()
    ac.delay = 0.05
    apply(ac, changes)
    assert ac.writes[0] == (POWER, "01")
    assert len(ac.writes) == 2
    assert ac.max_in_flight == 1, "power should be confirmed first"


@pytest.mark.parametrize("behavior, error", [("ignore", TimeoutError), ("reject", Exception)])
def test_nothing_more_is_sent_if_power_fails(apply, quick_timeout, behavior, error):
    ac = portable()
    ac.behaviors[POWER] = behavior
    with pytest.raises(error):
        apply(ac, {"target": 75, "fan": "Low"})
    assert ac.written == [POWER]


def test_target_with_the_mode_that_allows_it(apply):
    ac = on(AC_OPERATION_MODE="04")
    apply(ac, {"target": 75, "mode": "Cool"})
    assert ac.written == [MODE, TARGET]


def test_bare_ac(apply):
    ac = bare()
    apply(ac, {"on": True})
    apply(ac, {"mode": "Cool", "target": 70})
    assert ac[TARGET] == "0046"


def test_state_after_apply(connect):
    async def action(controller, _):
        await controller.apply({"mode": "Dry", "fan": "Low"})
        return await current_state(controller)

    state = connect([portable()], action)
    assert (state["on"], state["mode"], state["fan"]) == (True, "Dry", "Low")


# Validation: nothing may be sent

INVALID = [
    {"colour": "red"},
    {"timer": 60},
    {"eco": True},
    {"on": 1},
    {"on": "true"},
    {"on": None},
    {"target": True},
    {"target": "70"},
    {"target": None},
    {"target": 70.5},
    {"target": [70]},
    {"target": float("nan")},
    {"target": 60},
    {"target": 87},
    {"target": -70},
    {"mode": "Heat"},
    {"mode": "Eco"},
    {"mode": None},
    {"mode": 0},
    {"mode": ["Cool"]},
    {"mode": {}},
    {"fan": "Turbo"},
    {"fan": None},
    {"fan": ["Low"]},
    {"sleep": True},
    {"swing": False},
    {"mode": "Dry", "target": 70},
    {"mode": "Fan", "target": 70},
    {"on": False, "target": 70},
    {"on": False, "mode": "Cool"},
    {"on": False, "fan": "Low"},
    # One bad change among good ones
    {"on": True, "mode": "Dry", "fan": "Nope"},
    {"mode": "Cool", "fan": "Low", "target": 200},
    {"fan": "Low", "colour": "red"},
]


@pytest.mark.parametrize("changes", INVALID, ids=repr)
@pytest.mark.parametrize("power", ["00", "01"], ids=["off", "on"])
def test_invalid_changes_send_nothing(apply, changes, power):
    ac = portable(AC_POWER_STATUS=power)
    with pytest.raises(ValueError):
        apply(ac, changes)
    assert ac.writes == []


@pytest.mark.parametrize("mode", ["01", "04"], ids=["Fan", "Dry"])
@pytest.mark.parametrize("extra", [{}, {"on": True}, {"fan": "Low"}], ids=repr)
def test_target_in_a_mode_without_one(apply, mode, extra):
    ac = on(AC_OPERATION_MODE=mode)
    with pytest.raises(ValueError):
        apply(ac, {"target": 70} | extra)
    assert ac.writes == []


@pytest.mark.parametrize("changes", [{"sleep": 1}, {"sleep": "on"}, {"swing": None}], ids=repr)
def test_sleep_and_swing_must_be_booleans(apply, changes):
    ac = on(split)
    with pytest.raises(ValueError):
        apply(ac, changes)
    assert ac.writes == []


def test_fan_when_the_ac_reports_no_speeds(apply):
    ac = bare()
    with pytest.raises(ValueError):
        apply(ac, {"fan": "Low"})
    assert ac.writes == []


def test_the_units_own_range(apply):
    ac = on(window)
    with pytest.raises(ValueError):
        apply(ac, {"target": 63})
    assert ac.writes == []


# °C


@pytest.mark.parametrize("fahrenheit, raw", [(61, "0010"), (71, "0016"), (72, "0016"), (86, "001e")])
def test_celsius_target(connect, quick_timeout, fahrenheit, raw):
    """71°F can only be set as 22°C, which reads back as 72°F. That's still a success."""
    ac = celsius(AC_POWER_STATUS="01")

    async def action(controller, _):
        await controller.apply({"target": fahrenheit})
        return (await current_state(controller))["target"]

    assert abs(connect([ac], action) - fahrenheit) <= 1
    assert ac.writes == [(TARGET, raw)]


def test_celsius_display_with_a_fahrenheit_target(apply):
    ac = celsius(AC_POWER_STATUS="01", AC_TARGET_TEMPERATURE="0046")
    apply(ac, {"target": 72})
    assert ac.writes == [(TARGET, "0048")]


# Failures


def test_command_seconds():
    assert controller_module.COMMAND_SECONDS == 10


@pytest.mark.parametrize("code", [400, 404, 500, 503])
def test_rejection_is_prompt(connect, code):
    ac = on()
    ac.behavior, ac.reject_code = "reject", code

    async def action(controller, _):
        start = time.monotonic()
        with pytest.raises(CommandRejectedError) as error:
            await controller.apply({"target": 75})
        assert time.monotonic() - start < 2
        assert str(error.value)
        assert (await current_state(controller))["target"] == 70

        ac.behavior = "accept"
        await controller.apply({"target": 75})
        assert (await current_state(controller))["target"] == 75

    connect([ac], action)


def test_rejection_stops_the_rest(apply):
    ac = on()
    ac.behaviors[MODE] = "reject"
    with pytest.raises(CommandRejectedError):
        apply(ac, {"mode": "Dry", "fan": "Low"})
    assert ac.written == [MODE]


def test_unanswered_command(connect, quick_timeout):
    ac = on()
    ac.behavior = "ignore"

    async def action(controller, _):
        start = time.monotonic()
        with pytest.raises(TimeoutError):
            await controller.apply({"target": 75})
        assert 0.2 < time.monotonic() - start < 1.5
        ac.behavior = "accept"
        await controller.apply({"fan": "Low"})

    connect([ac], action)
    assert ac.written == [TARGET, FAN]


def test_the_limit_covers_the_whole_apply(connect, quick_timeout):
    """Each change takes 0.15 s, so three can't finish within the 0.3 s limit."""
    ac = on()
    ac.delay = 0.15

    async def action(controller, _):
        start = time.monotonic()
        with pytest.raises(TimeoutError):
            await controller.apply({"mode": "Cool", "target": 75, "fan": "Low"})
        assert time.monotonic() - start < 1

    # Start in Dry so that every change is a real one
    ac.values[MODE] = "04"
    connect([ac], action)


def test_not_connected(cloud):
    with pytest.raises(ConnectionError):
        run(AcController(Account(EMAIL, "US")).apply({"on": True}))


def test_offline_ac(connect):
    ac = on()

    async def action(controller, cloud):
        cloud.set_online(ac, False)
        await wait_until(lambda: not controller.is_online)
        with pytest.raises(ConnectionError):
            await controller.apply({"target": 75})

    connect([ac], action)
    assert ac.writes == []


async def fails_with_connection_error(controller, event):
    """Start a command, make event() happen, and expect a prompt ConnectionError."""
    task = asyncio.create_task(controller.apply({"target": 75}))
    await asyncio.sleep(0.05)
    start = time.monotonic()
    event()
    with pytest.raises(ConnectionError):
        await task
    assert time.monotonic() - start < 3


def test_ac_goes_offline_during_a_command(connect):
    ac = on()
    ac.behavior = "ignore"
    connect(
        [ac],
        lambda controller, cloud: fails_with_connection_error(
            controller, lambda: cloud.set_online(ac, False)
        ),
    )


def test_internet_goes_during_a_command(connect):
    ac = on()
    ac.behavior = "ignore"
    connect(
        [ac],
        lambda controller, cloud: fails_with_connection_error(controller, cloud.go_offline),
    )


def test_brief_drop_during_a_command(connect, monkeypatch):
    """The SDK is back within 20 ms, but the answer to the command never comes.

    It reconnects without any delay when it renews its login ahead of time.
    """
    monkeypatch.setattr(controller_module, "COMMAND_SECONDS", 3)
    ac = on()
    ac.behavior = "ignore"
    connect(
        [ac], lambda controller, cloud: fails_with_connection_error(controller, cloud.drop)
    )


# After reconnecting


def test_full_update_after_reconnecting(connect):
    ac = on()

    async def action(controller, cloud):
        cloud.go_offline()
        await wait_until(lambda: not controller.is_connected)
        ac.values |= {TARGET: "0041", POWER: "00"}  # changed while we were away
        requests = ac.update_requests
        cloud.internet = True
        await wait_until(lambda: ac.update_requests > requests, what="a full update request")
        await wait_until(lambda: controller.is_connected)
        await asyncio.sleep(0.05)
        state = await current_state(controller)
        assert (state["target"], state["on"]) == (65, False)

    connect([ac], action)


# get_status


def test_get_status_with_missing_values(connect):
    status = connect([bare()], lambda controller, _: controller.get_status())
    assert status.power is False
    assert (status.mode, status.fan_speed) == (None, None)
    assert (status.target_temp, status.room_temp) == (None, None)
