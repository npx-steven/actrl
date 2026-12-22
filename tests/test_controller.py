"""Logging in, saving tokens, and the connection's life from connect to disconnect."""

import asyncio

import pytest
from gehomesdk import GeAuthFailedError

from ge_ac import accounts
from ge_ac.accounts import Account
from ge_ac.controller import AcController, LoginRequiredError, log_in
from simulated_ge import EMAIL, PASSWORD, SAVED_TOKEN, portable, run, wait_until

LOGGED_IN = Account(EMAIL, "US")
WITH_PASSWORD = Account(EMAIL, "US", PASSWORD)


def controlled(action):
    """Connect, run action(controller), and disconnect."""

    async def scenario():
        ac = AcController(LOGGED_IN)
        try:
            await ac.connect(timeout=3)
            return await action(ac)
        finally:
            await ac.disconnect()

    return run(scenario())


async def target(ac):
    return ac.get_state()["target"]


# Connection


def test_not_connected(cloud):
    ac = AcController(LOGGED_IN)
    assert not ac.is_connected
    assert not ac.is_online
    with pytest.raises(ConnectionError):
        ac.get_state()


def test_after_disconnect(cloud, logged_in):
    async def scenario():
        ac = AcController(LOGGED_IN)
        await ac.connect(timeout=3)
        assert ac.is_connected and ac.is_online
        await ac.disconnect()
        assert not ac.is_connected
        assert cloud.open_sockets == []
        with pytest.raises(ConnectionError):
            ac.get_state()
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
        controlled(target)
    assert not isinstance(error.value, (LoginRequiredError, TimeoutError))
    assert accounts.load_token(EMAIL) == SAVED_TOKEN


def test_is_connected_during_a_dropped_connection(cloud, logged_in):
    async def action(ac):
        cloud.go_offline()
        await wait_until(lambda: not ac.is_connected)
        cloud.internet = True
        await wait_until(lambda: ac.is_connected)
        return await target(ac)

    assert controlled(action) == 70


def test_offline_ac_is_not_online(cloud, ac, logged_in):
    async def action(controller):
        assert controller.is_online
        cloud.set_online(ac, False)
        await wait_until(lambda: not controller.is_online)
        assert controller.is_connected

    controlled(action)


# Logging in


def test_saved_token_needs_no_password(cloud, logged_in):
    controlled(target)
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

    controlled(action)


def test_no_saved_token(cloud):
    with pytest.raises(LoginRequiredError):
        controlled(target)
    assert cloud.logins == []


def test_rejected_token(cloud, logged_in):
    """The SDK would try the password next, but we never keep one."""
    cloud.tokens.clear()
    with pytest.raises(LoginRequiredError):
        controlled(target)
    assert cloud.logins == []


async def no_code_expected():
    raise AssertionError("asked for a code GE didn't want")


def log_in_as(account, ask_code=no_code_expected):
    """Log in and return the errors for codes that GE refused."""
    refused = []
    run(log_in(account, ask_code, refused.append))
    return refused


def test_login_saves_the_token(cloud, keychain):
    assert log_in_as(WITH_PASSWORD) == []
    assert accounts.load_token(EMAIL) == "token-1"
    assert PASSWORD not in repr(keychain)


def test_region_is_used(cloud):
    log_in_as(Account(EMAIL, "EU", PASSWORD))
    assert cloud.logins == [(EMAIL, "eu-west-1")]


def test_wrong_password(cloud):
    with pytest.raises(GeAuthFailedError) as error:
        log_in_as(Account(EMAIL, "US", "wrong-password"))
    assert "wrong-password" not in str(error.value)
    assert accounts.load_token(EMAIL) is None


def test_verification_code(cloud):
    cloud.code = "123456"

    async def ask():
        assert cloud.codes_sent == 1
        return "123456"

    assert log_in_as(WITH_PASSWORD, ask) == []
    assert accounts.load_token(EMAIL) == "token-1"


def test_wrong_verification_code_is_asked_again(cloud):
    cloud.code = "123456"
    codes = ["000000", "123456"]

    async def ask():
        assert accounts.load_token(EMAIL) is None, "saved before GE accepted the code"
        return codes.pop(0)

    [refused] = log_in_as(WITH_PASSWORD, ask)
    assert isinstance(refused, GeAuthFailedError)
    assert codes == [] and cloud.codes_sent == 1
    assert accounts.load_token(EMAIL) == "token-1"


def test_giving_up_on_the_code_saves_nothing(cloud):
    cloud.code = "123456"

    class GivingUp(Exception):
        pass

    async def ask():
        raise GivingUp

    with pytest.raises(GivingUp):
        log_in_as(WITH_PASSWORD, ask)
    assert accounts.load_token(EMAIL) is None


def test_second_portable_does_not_break_status(cloud, logged_in):
    second = portable("AABBCCDDEE99")
    cloud.acs[second.mac] = second
    assert controlled(target) == 70
