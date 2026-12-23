"""What an AC can do and its state, read from the SDK's real parsing."""

import json

import pytest
from gehomesdk import ErdCode

from ge_ac.capabilities import read_capabilities, read_state
from simulated_ge import SimAc, appliance, bare, celsius, portable, split, window


def capabilities(ac: SimAc) -> dict:
    message = read_capabilities(appliance(ac)).to_message()
    json.dumps(message)
    return message


def state(ac: SimAc) -> dict:
    unit = appliance(ac)
    result = read_state(unit, read_capabilities(unit))
    json.dumps(result)
    return result


# Whole units


def test_portable():
    assert capabilities(portable()) == {
        "applianceId": "AABBCCDDEE01",
        "applianceType": "portable",
        "brand": "GE Profile",
        "modelName": "GE Profile Portable AC",
        "modelNumber": "PPHV10WWF",
        "modes": ["Cool", "Dry", "Fan"],
        "fanSpeeds": ["Auto", "Low", "Med", "High"],
        "features": [],
        "setRange": {"min": 61, "max": 86},
        "roomTemperature": True,
        "filterAlert": False,
        "wifiName": False,
    }
    assert state(portable()) == {
        "on": False,
        "mode": "Cool",
        "fan": "High",
        "target": 70,
        "roomTemperature": 72,
    }


def test_window():
    result = capabilities(window())
    assert result["applianceType"] == "window"
    assert result["modelName"] == "GE Window AC"
    assert result["modes"] == ["Cool", "Fan"]  # it also has energy saver
    assert result["setRange"] == {"min": 64, "max": 86}
    assert result["features"] == []
    assert result["filterAlert"] is True


def test_split():
    result = capabilities(split())
    assert result["applianceType"] == "split"
    assert result["modelName"] == "Haier Split AC"
    assert result["modes"] == ["Cool", "Heat", "Dry", "Fan"]
    assert sorted(result["features"]) == ["sleep", "swing"]
    assert result["filterAlert"] is False


def test_bare_minimum():
    result = capabilities(bare())
    assert result["applianceType"] == "window"
    assert result["modelName"] == "GE air conditioner"
    assert result["modelNumber"] is None
    assert result["modes"] == ["Cool"]
    assert result["fanSpeeds"] == []
    assert result["features"] == []
    assert result["setRange"] == {"min": 61, "max": 86}
    assert result["roomTemperature"] is False
    assert result["filterAlert"] is False
    assert result["wifiName"] is False
    assert state(bare()) == {
        "on": False,
        "mode": None,
        "fan": None,
        "target": None,
        "roomTemperature": None,
    }


def test_nothing_reported_at_all():
    nothing = SimAc("AABBCCDDEE07", {})
    assert capabilities(nothing)["modes"] == ["Cool"]
    assert state(nothing)["target"] is None


# Capabilities, value by value


@pytest.mark.parametrize(
    "raw, expected, name",
    [
        ("16", "portable", "GE Profile Portable AC"),
        ("0E", "split", "GE Profile Split AC"),
        ("0A", "window", "GE Profile Window AC"),
        ("1F", "window", "GE Profile Built-In AC"),
        ("14", "window", None),  # the spec doesn't name the Zonelines
        ("23", "window", None),
    ],
)
def test_types(raw, expected, name):
    result = capabilities(portable(APPLIANCE_TYPE=raw))
    assert result["applianceType"] == expected
    assert result["modelName"].startswith("GE Profile ")
    if name is not None:
        assert result["modelName"] == name


@pytest.mark.parametrize("raw", [None, "", "00", "FE"])
def test_unknown_brand(raw):
    result = capabilities(portable(BRAND=raw))
    assert result["modelName"] == "GE air conditioner"
    assert result["brand"] not in ("Unknown", "Not Defined")


@pytest.mark.parametrize(
    "raw", [None, "", "00", "20" + "00" * 32, "20" + "FF" * 32], ids=lambda r: repr(r)[:10]
)
def test_missing_model_number(raw):
    assert capabilities(portable(MODEL_NUMBER=raw))["modelNumber"] is None


@pytest.mark.parametrize(
    "raw, expected",
    [
        ("C2", ["Cool", "Dry", "Fan"]),
        ("E3", ["Cool", "Heat", "Dry", "Fan"]),
        ("40", ["Cool"]),
        ("81", ["Heat", "Fan"]),
        ("FF", ["Cool", "Heat", "Dry", "Fan"]),
        ("3C", ["Cool"]),  # only eco, turbo, silent and auto
        ("00", ["Cool"]),
        ("", ["Cool"]),
        ("ZZ", ["Cool"]),
        (None, ["Cool"]),
    ],
)
def test_modes(raw, expected):
    assert capabilities(portable(AC_AVAILABLE_MODES=raw))["modes"] == expected


@pytest.mark.parametrize(
    "raw, expected",
    [
        ("0F", ["Auto", "Low", "Med", "High"]),
        ("0A", ["Low", "High"]),
        ("05", ["Auto", "Med"]),
        ("3F", ["Auto", "Low", "Med", "High"]),
        ("00", []),
        ("", []),
        (None, []),
    ],
)
def test_fan_speeds(raw, expected):
    assert capabilities(portable(AC_AVAILABLE_FAN_SPEEDS=raw))["fanSpeeds"] == expected


@pytest.mark.parametrize(
    "changes, expected",
    [
        ({"SAC_SLEEP_MODE": "00"}, ["sleep"]),
        ({"SAC_AUTO_SWING_MODE": "01"}, ["swing"]),
        ({"AC_AVAILABLE_MODES": "FF"}, []),  # eco is never a feature
    ],
)
def test_features(changes, expected):
    assert capabilities(portable(**changes))["features"] == expected


@pytest.mark.parametrize(
    "raw, low, high",
    [
        ("3D56", 61, 86),
        ("4050", 64, 80),
        (None, 61, 86),
        ("", 61, 86),
        ("FFFF", 61, 86),
        ("40FF", 61, 86),
        ("FF50", 61, 86),
        ("ZZZZ", 61, 86),
        ("40", 61, 86),
        ("563D", 61, 86),
        ("4646", 61, 86),
        ("0000", 61, 86),
    ],
)
def test_set_range(raw, low, high):
    result = capabilities(portable(SAC_TARGET_TEMPERATURE_RANGE=raw))
    assert result["setRange"] == {"min": low, "max": high}


# State


@pytest.mark.parametrize("raw, expected", [("00", False), ("01", True)])
def test_state_on(raw, expected):
    assert state(portable(AC_POWER_STATUS=raw))["on"] is expected


@pytest.mark.parametrize(
    "raw, expected",
    [
        ("00", "Cool"),
        ("01", "Fan"),
        ("04", "Dry"),
        ("02", None),  # energy saver
        ("05", None),
        ("06", None),
        ("07", None),
        ("09", None),
        ("63", None),
        ("", None),
    ],
)
def test_state_mode(raw, expected):
    assert state(portable(AC_OPERATION_MODE=raw))["mode"] == expected


def test_state_heat():
    assert state(split(AC_OPERATION_MODE="03"))["mode"] == "Heat"


@pytest.mark.parametrize(
    "raw, expected",
    [
        ("01", "Auto"),
        ("02", "Low"),
        ("04", "Med"),
        ("08", "High"),
        ("03", "Auto"),
        ("05", "Auto"),
        ("09", "Auto"),
        ("", None),
    ],
)
def test_state_fan(raw, expected):
    assert state(portable(AC_FAN_SETTING=raw))["fan"] == expected


def test_state_sleep_and_swing():
    result = state(split(SAC_SLEEP_MODE="01"))
    assert result["sleep"] is True and result["swing"] is False
    only_sleep = state(portable(SAC_SLEEP_MODE="00"))
    assert only_sleep["sleep"] is False and "swing" not in only_sleep


@pytest.mark.parametrize("raw, expected", [("00", False), ("01", True)])
def test_state_filter(raw, expected):
    assert state(window(AC_FILTER_STATUS=raw))["filterDue"] is expected


def test_empty_values_are_null():
    result = state(portable(AC_TARGET_TEMPERATURE="", AC_AMBIENT_TEMPERATURE="", AC_POWER_STATUS=""))
    assert result["target"] is None
    assert result["roomTemperature"] is None
    assert not result["on"]


@pytest.mark.parametrize(
    "raw, fahrenheit", [("0010", 61), ("0015", 70), ("0016", 72), ("001E", 86), ("0046", 70)]
)
def test_celsius_target(raw, fahrenheit):
    """The last one is already °F, though the AC shows °C."""
    target = state(celsius(AC_TARGET_TEMPERATURE=raw))["target"]
    assert target == fahrenheit and isinstance(target, int)


def test_low_fahrenheit_target_is_not_converted():
    assert state(portable(AC_TARGET_TEMPERATURE="0028"))["target"] == 40


def test_unit_not_reported():
    assert state(portable(TEMPERATURE_UNIT=None))["target"] == 70


def test_reading_does_not_change_the_appliance():
    unit = appliance(portable())
    before = dict(unit._property_cache)
    read_state(unit, read_capabilities(unit))
    assert unit._property_cache == before
    assert unit.get_erd_value(ErdCode.AC_TARGET_TEMPERATURE) == 70
