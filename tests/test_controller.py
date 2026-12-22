"""AcController behaviour that existed before the helper, and must survive it."""

import asyncio

import pytest
from gehomesdk import ErdCode, GeAuthFailedError

from ge_ac import accounts
from ge_ac.accounts import Account
from ge_ac.controller import AcController, AcStatus, LoginRequiredError
from simulated_ge import EMAIL, PASSWORD, SAVED_TOKEN, portable, run, wait_until

LOGGED_IN = Account(EMAIL, "US")
WITH_PASSWORD = Account(EMAIL, "US", PASSWORD)


def controlled(action, account=LOGGED_IN, **options):
    """Connect, run action(controller), and disconnect."""

    async def scenario():
        ac = AcController(account, **options)
        try:
            await ac.connect(timeout=3)
            return await action(ac)
        finally:
            await ac.disconnect()

    return run(scenario())


# Status


def test_status(cloud, logged_in):
    status = controlled(lambda ac: ac.get_status())
    assert status == AcStatus(
        power=False, mode="cool", fan_speed="high", target_temp=70, room_temp=72
    )


def test_status_follows_changes_made_on_the_ac(cloud, ac, logged_in):
    async def action(controller):
        cloud.push(ac, ErdCode.AC_POWER_STATUS, "01")
        cloud.push(ac, ErdCode.AC_OPERATION_MODE, "04")
        cloud.push(ac, ErdCode.AC_FAN_SETTING, "02")
        cloud.push(ac, ErdCode.AC_TARGET_TEMPERATURE, "0041")
        await asyncio.sleep(0.05)
        return await controller.get_status()

    assert controlled(action) == AcStatus(True, "dry", "low", 65, 72)


def test_status_of_a_setting_we_do_not_offer(cloud, ac, logged_in):
    ac.values[ErdCode.AC_OPERATION_MODE] = "02"
    ac.values[ErdCode.AC_FAN_SETTING] = "03"
    status = controlled(lambda ac: ac.get_status())
    assert (status.mode, status.fan_speed) == ("energy_saver", "low_auto")


def test_temp_range(cloud, logged_in):
    async def action(ac):
        return ac.get_temp_range()

    assert controlled(action) == (61, 86)


# Changing settings


@pytest.mark.parametrize("on, raw", [(True, "01"), (False, "00")])
def test_set_power(cloud, ac, logged_in, on, raw):
    ac.values[ErdCode.AC_POWER_STATUS] = "00" if on else "01"
    seconds = controlled(lambda ac: ac.set_power(on))
    assert ac.writes == [(ErdCode.AC_POWER_STATUS, raw)]
    assert ac[ErdCode.AC_POWER_STATUS] == raw
    assert 0 <= seconds < 3


@pytest.mark.parametrize("temp", [61, 72, 86])
def test_set_temp(cloud, ac, logged_in, temp):
    ac.values[ErdCode.AC_POWER_STATUS] = "01"
    controlled(lambda ac: ac.set_temp(temp))
    assert ac.writes[-1] == (ErdCode.AC_TARGET_TEMPERATURE, f"{temp:04x}")


@pytest.mark.parametrize("temp", [60, 87, 0, -5, 1000])
def test_set_temp_out_of_range(cloud, ac, logged_in, temp):
    with pytest.raises(ValueError, match="61.*86"):
        controlled(lambda ac: ac.set_temp(temp))
    assert ac.writes == []


@pytest.mark.parametrize("mode, raw", [("cool", "00"), ("dry", "04"), ("fan", "01"), (" DRY ", "04")])
def test_set_mode(cloud, ac, logged_in, mode, raw):
    ac.values |= {ErdCode.AC_POWER_STATUS: "01", ErdCode.AC_OPERATION_MODE: "07"}
    controlled(lambda ac: ac.set_mode(mode))
    assert ac.writes[-1] == (ErdCode.AC_OPERATION_MODE, raw)


@pytest.mark.parametrize(
    "speed, raw", [("auto", "01"), ("low", "02"), ("med", "04"), ("medium", "04"), ("HIGH", "08")]
)
def test_set_fan_speed(cloud, ac, logged_in, speed, raw):
    ac.values |= {ErdCode.AC_POWER_STATUS: "01", ErdCode.AC_FAN_SETTING: "05"}
    controlled(lambda ac: ac.set_fan_speed(speed))
    assert ac.writes[-1] == (ErdCode.AC_FAN_SETTING, raw)


def test_unknown_mode_and_fan_speed(cloud, ac, logged_in):
    with pytest.raises(ValueError):
        controlled(lambda ac: ac.set_mode("turbo"))
    with pytest.raises(ValueError):
        controlled(lambda ac: ac.set_fan_speed("hurricane"))
    assert ac.writes == []


def test_waits_for_a_slow_ac(cloud, ac, logged_in):
    ac.delay = 0.5
    assert controlled(lambda ac: ac.set_power(True)) >= 0.4


def test_unanswered_command_times_out(cloud, ac, logged_in, quick_timeout):
    ac.behavior = "ignore"
    with pytest.raises(TimeoutError):
        controlled(lambda ac: ac.set_power(True))


# Connection


def test_not_connected(cloud):
    async def scenario():
        ac = AcController(LOGGED_IN)
        assert not ac.is_connected
        assert not ac.is_online
        for action in (
            ac.get_status,
            lambda: ac.set_power(True),
            lambda: ac.set_temp(70),
            lambda: ac.set_mode("cool"),
            lambda: ac.set_fan_speed("low"),
        ):
            with pytest.raises(ConnectionError):
                await action()

    run(scenario())


def test_after_disconnect(cloud, logged_in):
    async def scenario():
        ac = AcController(LOGGED_IN)
        await ac.connect(timeout=3)
        assert ac.is_connected and ac.is_online
        await ac.disconnect()
        assert not ac.is_connected
        assert cloud.open_sockets == []
        with pytest.raises(ConnectionError):
            await ac.get_status()
        await ac.disconnect()  # twice is harmless
        others = asyncio.all_tasks() - {asyncio.current_task()}
        assert not others, "disconnect left tasks running"

    run(scenario())


def test_silent_ac_times_out(cloud, ac, logged_in):
    ac.reports = False

    async def scenario():
        controller = AcController(LOGGED_IN)
        try:
            with pytest.raises(ConnectionError):
                await controller.connect(timeout=0.2)
        finally:
            await controller.disconnect()

    run(scenario())


def test_no_internet(cloud, logged_in):
    cloud.internet = False
    with pytest.raises(Exception) as error:
        controlled(lambda ac: ac.get_status())
    assert not isinstance(error.value, (LoginRequiredError, TimeoutError))
    assert accounts.load_token(EMAIL) == SAVED_TOKEN


def test_is_connected_during_a_dropped_connection(cloud, logged_in):
    async def action(ac):
        cloud.go_offline()
        await wait_until(lambda: not ac.is_connected)
        with pytest.raises(ConnectionError):
            await ac.get_status()
        cloud.internet = True
        await wait_until(lambda: ac.is_connected)
        return await ac.get_status()

    assert controlled(action, max_retries=None).target_temp == 70


def test_gives_up_after_max_retries(cloud, logged_in):
    async def action(ac):
        cloud.go_offline()
        await wait_until(ac.task.done, what="the client to give up")
        ac.check_alive()

    with pytest.raises(ConnectionError):
        controlled(action, max_retries=2)


def test_offline_ac_is_not_online(cloud, ac, logged_in):
    async def action(controller):
        assert controller.is_online
        cloud.set_online(ac, False)
        await wait_until(lambda: not controller.is_online)
        assert controller.is_connected

    controlled(action)


# Logging in


def test_saved_token_needs_no_password(cloud, logged_in):
    controlled(lambda ac: ac.get_status())
    assert cloud.logins == []
    assert cloud.refreshes == [SAVED_TOKEN]


def test_replaced_token_is_saved(cloud, logged_in):
    async def action(ac):
        await wait_until(lambda: accounts.load_token(EMAIL) != SAVED_TOKEN)

    controlled(action)
    assert accounts.load_token(EMAIL) == "token-1"


def test_token_replaced_on_reconnect_is_saved(cloud, logged_in):
    async def action(ac):
        cloud.drop()
        await wait_until(lambda: accounts.load_token(EMAIL) == "token-2")

    controlled(action, max_retries=None)


def test_password_login_saves_the_token(cloud, keychain):
    controlled(lambda ac: ac.get_status(), account=WITH_PASSWORD)
    assert [email for email, _ in cloud.logins] == [EMAIL]
    assert accounts.load_token(EMAIL) in cloud.tokens
    assert PASSWORD not in repr(keychain)


def test_region_is_used(cloud):
    run(AcController(Account(EMAIL, "EU", PASSWORD)).login())
    assert cloud.logins == [(EMAIL, "eu-west-1")]


def test_no_token_and_no_password(cloud):
    with pytest.raises(LoginRequiredError):
        controlled(lambda ac: ac.get_status())
    assert cloud.logins == []


def test_rejected_token_without_password(cloud, logged_in):
    cloud.tokens.clear()
    with pytest.raises(LoginRequiredError):
        controlled(lambda ac: ac.get_status())
    assert cloud.logins == []


def test_rejected_token_with_password(cloud, logged_in):
    cloud.tokens.clear()
    status = controlled(lambda ac: ac.get_status(), account=WITH_PASSWORD)
    assert status.target_temp == 70
    assert len(cloud.logins) == 1


def test_login_saves_the_token(cloud, keychain):
    run(AcController(WITH_PASSWORD).login())
    assert accounts.load_token(EMAIL) == "token-1"
    assert PASSWORD not in repr(keychain)


def test_wrong_password(cloud):
    with pytest.raises(GeAuthFailedError) as error:
        run(AcController(Account(EMAIL, "US", "wrong-password")).login())
    assert "wrong-password" not in str(error.value)
    assert accounts.load_token(EMAIL) is None


def test_verification_code(cloud):
    cloud.code = "123456"

    async def prompt():
        assert cloud.codes_sent == 1
        return "123456"

    run(AcController(WITH_PASSWORD, prompt_code=prompt).login())
    assert accounts.load_token(EMAIL) == "token-1"


def test_wrong_verification_code_saves_nothing(cloud):
    cloud.code = "123456"

    class GivingUp(Exception):
        pass

    asked = []

    async def prompt():
        asked.append(True)
        if len(asked) > 1:
            raise GivingUp  # asking again is fine
        return "000000"

    with pytest.raises((GeAuthFailedError, GivingUp)):
        run(AcController(WITH_PASSWORD, prompt_code=prompt).login())
    assert accounts.load_token(EMAIL) is None


def test_verification_code_with_nobody_to_ask(cloud):
    cloud.code = "123456"
    with pytest.raises(LoginRequiredError):
        run(AcController(WITH_PASSWORD).login())
    assert cloud.codes_sent == 0


def test_second_portable_does_not_break_status(cloud, logged_in):
    second = portable("AABBCCDDEE99")
    cloud.acs[second.mac] = second
    assert controlled(lambda ac: ac.get_status()).target_temp == 70
