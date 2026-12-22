"""The `ac` command's output and exit codes."""

import json
import sys

import pytest
from gehomesdk import ErdCode

from ge_ac import accounts, cli
from simulated_ge import EMAIL, PASSWORD, bare, window


@pytest.fixture
def ac_command(cloud, cli_env, monkeypatch, capsys):
    """Run `ac <args>` and return (exit code, stdout, stderr)."""

    def command(*args):
        monkeypatch.setattr(sys, "argv", ["ac", *args])
        try:
            cli.main()
            code = 0
        except SystemExit as e:
            code = e.code
        out, err = capsys.readouterr()
        assert PASSWORD not in out + err
        return code, out, err

    return command


def test_status(ac_command):
    assert ac_command("status") == (
        0,
        "power: Off · mode: cool · fan speed: high · target 70°F · room 72°F\n",
        "",
    )


def test_status_json(ac_command):
    code, out, err = ac_command("status", "--json")
    assert (code, err) == (0, "")
    assert json.loads(out) == {
        "power": False,
        "mode": "cool",
        "fan_speed": "high",
        "target_temp": 70,
        "room_temp": 72,
    }


@pytest.mark.parametrize(
    "args, start",
    [
        (("power", "on"), "Power on (confirmed in "),
        (("set", "72"), "Target set to 72°F (confirmed in "),
        (("mode", "dry"), "Mode set to dry (confirmed in "),
        (("fan", "low"), "Fan set to low (confirmed in "),
    ],
)
def test_changes(ac_command, ac, args, start):
    ac.values[ErdCode.AC_POWER_STATUS] = "00" if args[0] == "power" else "01"
    code, out, err = ac_command(*args)
    assert (code, err) == (0, "")
    assert out.startswith(start) and out.endswith("s)\n")
    assert len(ac.writes) == 1


def test_power_off(ac_command, ac):
    ac.values[ErdCode.AC_POWER_STATUS] = "01"
    code, out, _ = ac_command("power", "off")
    assert code == 0 and out.startswith("Power off (confirmed in ")
    assert ac[ErdCode.AC_POWER_STATUS] == "00"


def test_out_of_range(ac_command, ac):
    code, out, err = ac_command("set", "200")
    assert (code, out) == (1, "")
    assert err.startswith("Error: 200°F is out of range")
    assert ac.writes == []


@pytest.mark.parametrize("args", [(), ("mode", "turbo"), ("fan", "x"), ("set", "warm"), ("power",)])
def test_bad_usage(ac_command, cloud, args):
    code, out, err = ac_command(*args)
    assert (code, out) == (2, "") and "usage: ac" in err
    assert cloud.sockets == []


def test_timeout(ac_command, ac, quick_timeout):
    ac.behavior = "ignore"
    code, out, err = ac_command("power", "on")
    assert (code, out) == (1, "") and err.startswith("Error: ")


def test_missing_env(ac_command, monkeypatch):
    monkeypatch.delenv("SMARTHQ_PASS")
    code, out, err = ac_command("status")
    assert (code, out) == (1, "") and "SMARTHQ_PASS" in err


def test_wrong_password(ac_command, monkeypatch):
    monkeypatch.setenv("SMARTHQ_PASS", "wrong-password")
    code, out, err = ac_command("status")
    assert (code, out) == (1, "") and err.startswith("Error: ")
    assert "wrong-password" not in err


def test_no_internet(ac_command, cloud):
    cloud.internet = False
    code, out, err = ac_command("status")
    assert (code, out) == (1, "") and err.startswith("Error: ")
    assert "Traceback" not in err


def test_login(ac_command):
    assert ac_command("login") == (0, "Logged in to SmartHQ\n", "")
    assert accounts.load_token(EMAIL) == "token-1"


def test_login_with_code(ac_command, cloud, monkeypatch):
    cloud.code = "123456"
    monkeypatch.setattr("builtins.input", lambda *_: " 123456 ")
    code, out, err = ac_command("login")
    assert (code, out) == (0, "Logged in to SmartHQ\n")
    assert "code" in err  # the prompt stays out of stdout


def test_login_then_status_uses_the_saved_token(ac_command, cloud):
    ac_command("login")
    assert ac_command("status")[0] == 0
    assert len(cloud.logins) == 1


def test_window_unit(ac_command, cloud, ac):
    del cloud.acs[ac.mac]
    unit = window()
    cloud.acs[unit.mac] = unit
    code, out, _ = ac_command("status")
    assert code == 0 and "target 70°F" in out


@pytest.mark.parametrize("args", [("status",), ("status", "--json")])
def test_missing_values(ac_command, cloud, ac, args):
    del cloud.acs[ac.mac]
    unit = bare()
    cloud.acs[unit.mac] = unit
    code, out, err = ac_command(*args)
    assert (code, err) == (0, "")
    if "--json" in args:
        assert json.loads(out)["target_temp"] is None


def test_no_ac_on_the_account(ac_command, cloud):
    cloud.acs.clear()
    code, out, err = ac_command("status")
    assert (code, out) == (1, "") and err.startswith("Error: ")
    assert "Traceback" not in err


def test_rejected_command(ac_command, ac):
    ac.behavior = "reject"
    code, out, err = ac_command("power", "on")
    assert (code, out) == (1, "") and err.startswith("Error: ")
    assert "Traceback" not in err


@pytest.mark.parametrize("code", [401, 403])
def test_command_refused_for_lack_of_a_login(ac_command, ac, code):
    ac.behavior, ac.reject_code = "reject", code
    exit_code, out, err = ac_command("power", "on")
    assert (exit_code, out) == (1, "") and err.startswith("Error: ")
    assert "Traceback" not in err
