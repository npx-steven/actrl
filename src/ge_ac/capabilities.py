"""What an AC can do, and what it is doing now, in the words the Mac app uses.

Everything here comes from values the AC reports, so there is no list of models
to keep. Only the GE Profile PPHV10WWF has been tried for real; other kinds of AC
are tested with simulated values. A control the AC doesn't report is left out, and
the app hides it.

There are two kinds of information:

* ``Capabilities``: what the AC offers, such as its modes. This rarely changes.
* The state, a plain dictionary: what the AC is set to now.

Functions here only read values the SDK already has. None of them contact GE.
All temperatures are in °F, unless a name or comment says otherwise.
"""

from dataclasses import dataclass
from typing import Any

from gehomesdk import (
    ErdAcFanSetting,
    ErdAcFilterStatus,
    ErdAcOperationMode,
    ErdApplianceType,
    ErdBrand,
    ErdCode,
    ErdMeasurementUnits,
    ErdOnOff,
    GeAppliance,
)

# GE's appliance type -> (the picture the app draws, the name it shows). This is
# also the list of appliances we accept: anything else on the account is ignored.
AC_TYPES = {
    ErdApplianceType.PORTABLE_AIR_CONDITIONER: ("portable", "Portable AC"),
    ErdApplianceType.AIR_CONDITIONER: ("window", "Window AC"),
    ErdApplianceType.SPLIT_AIR_CONDITIONER: ("split", "Split AC"),
    ErdApplianceType.BUILT_IN_AIR_CONDITIONER: ("window", "Built-In AC"),
    ErdApplianceType.ZONELINE: ("window", "Built-In AC"),
    ErdApplianceType.ZONELINE_VERTICAL: ("window", "Built-In AC"),
}

# The app's word -> the value to send to the AC. The words must match the Mode,
# FanSpeed and Feature types in mac/ACControl/Device/Messages.swift.
MODE_VALUES = {
    "Cool": ErdAcOperationMode.COOL,
    "Heat": ErdAcOperationMode.HEAT,
    "Dry": ErdAcOperationMode.DRY,
    "Fan": ErdAcOperationMode.FAN_ONLY,
}
FAN_VALUES = {
    "Auto": ErdAcFanSetting.AUTO,
    "Low": ErdAcFanSetting.LOW,
    "Med": ErdAcFanSetting.MED,
    "High": ErdAcFanSetting.HIGH,
}
# Extras that are simply on or off, and the ERD that holds each one.
FEATURE_CODES = {
    "sleep": ErdCode.SAC_SLEEP_MODE,
    "swing": ErdCode.SAC_AUTO_SWING_MODE,
}

# The set temperature does nothing in these modes.
NO_TARGET_MODES = ("Dry", "Fan")

# The lowest and highest set temperature if the AC doesn't report its own.
DEFAULT_RANGE = (61, 86)

# No AC can be set this low in °F or this high in °C, so it tells the two apart.
CELSIUS_BELOW = 45

# The same tables the other way around, for reading values.
_MODE_NAMES = {value: name for name, value in MODE_VALUES.items()}
_FAN_NAMES = {value: name for name, value in FAN_VALUES.items()} | {
    # Auto, plus the speed it has picked for itself.
    ErdAcFanSetting.LOW_AUTO: "Auto",
    ErdAcFanSetting.MED_AUTO: "Auto",
    ErdAcFanSetting.HIGH_AUTO: "Auto",
}


@dataclass(frozen=True)
class Capabilities:
    """What one AC is and which controls it has.

    Attributes:
        appliance_id: The AC's own ID at GE, its MAC address.
        appliance_type: The picture to draw: "portable", "window" or "split".
        model_name: A readable name, such as "GE Profile Portable AC".
        model_number: The exact model, such as "PPHV10WWF", or None if unknown.
        modes: The modes it offers, from the keys of MODE_VALUES. Never empty.
        fan_speeds: The speeds it offers, from the keys of FAN_VALUES.
        features: The extras it has, from the keys of FEATURE_CODES.
        set_range: The lowest and highest set temperature.
        room_temperature: Whether it measures the room's temperature.
        filter_alert: Whether it says when its filter needs cleaning.
    """

    appliance_id: str
    appliance_type: str
    model_name: str
    model_number: str | None
    modes: tuple[str, ...]
    fan_speeds: tuple[str, ...]
    features: tuple[str, ...]
    set_range: tuple[int, int]
    room_temperature: bool
    filter_alert: bool

    def to_message(self) -> dict[str, Any]:
        """Return this as the "capabilities" message the app expects.

        The keys must match ``Capabilities`` in Messages.swift.
        """
        low, high = self.set_range
        return {
            "applianceId": self.appliance_id,
            "applianceType": self.appliance_type,
            "modelName": self.model_name,
            "modelNumber": self.model_number,
            "modes": list(self.modes),
            "fanSpeeds": list(self.fan_speeds),
            "features": list(self.features),
            "setRange": {"min": low, "max": high},
            "roomTemperature": self.room_temperature,
            "filterAlert": self.filter_alert,
        }


def read_value(appliance: GeAppliance, code: ErdCode) -> Any:
    """Return the AC's last reported value, or None if it never reported one."""
    try:
        return appliance.get_erd_value(code)
    except KeyError:
        return None


def read_capabilities(appliance: GeAppliance) -> Capabilities:
    """Work out what an AC can do from the values it has reported."""
    kind, type_name = AC_TYPES.get(appliance.appliance_type, ("window", "AC"))
    brand = _read_brand(appliance)
    return Capabilities(
        appliance_id=appliance.mac_addr,
        appliance_type=kind,
        model_name=f"{brand} {type_name}" if brand else "GE air conditioner",
        model_number=read_value(appliance, ErdCode.MODEL_NUMBER) or None,
        modes=_read_modes(appliance),
        fan_speeds=_read_fan_speeds(appliance),
        # An AC that reports a feature's value, even "off", has that feature.
        features=tuple(
            name
            for name, code in FEATURE_CODES.items()
            if read_value(appliance, code) is not None
        ),
        set_range=_read_range(appliance),
        room_temperature=read_value(appliance, ErdCode.AC_AMBIENT_TEMPERATURE) is not None,
        # The SDK has a third status, DEFAULT, for a value it doesn't know.
        filter_alert=read_value(appliance, ErdCode.AC_FILTER_STATUS)
        in (ErdAcFilterStatus.OK, ErdAcFilterStatus.CLEAN),
    )


def read_state(appliance: GeAppliance, capabilities: Capabilities) -> dict[str, Any]:
    """Read what the AC is set to now.

    Args:
        appliance: The AC.
        capabilities: What this AC can do, from read_capabilities().

    Returns:
        The "state" message the app expects, for example::

            {"on": True, "mode": "Cool", "fan": "Low", "target": 72,
             "roomTemperature": 77}

        "sleep", "swing" and "filterDue" are only there if the AC has them. None
        means the AC hasn't said, or that it is set to something we don't offer,
        such as its energy saver mode.
    """
    power = read_value(appliance, ErdCode.AC_POWER_STATUS)
    mode = _MODE_NAMES.get(read_value(appliance, ErdCode.AC_OPERATION_MODE))
    fan = _FAN_NAMES.get(read_value(appliance, ErdCode.AC_FAN_SETTING))

    state: dict[str, Any] = {
        "on": None if power is None else power == ErdOnOff.ON,
        "mode": mode if mode in capabilities.modes else None,
        "fan": fan if fan in capabilities.fan_speeds else None,
        "target": read_target(appliance),
        "roomTemperature": read_value(appliance, ErdCode.AC_AMBIENT_TEMPERATURE),
    }
    for name in capabilities.features:
        state[name] = read_value(appliance, FEATURE_CODES[name]) == ErdOnOff.ON
    if capabilities.filter_alert:
        # CLEAN is an instruction, "clean the filter", not a description.
        state["filterDue"] = (
            read_value(appliance, ErdCode.AC_FILTER_STATUS) == ErdAcFilterStatus.CLEAN
        )
    return state


def read_target(appliance: GeAppliance) -> int | None:
    """Return the set temperature in °F, or None if the AC hasn't reported it."""
    target = read_value(appliance, ErdCode.AC_TARGET_TEMPERATURE)
    if target is None:
        return None
    return round(target * 9 / 5 + 32) if uses_celsius(appliance) else int(target)


def encode_target(appliance: GeAppliance, fahrenheit: int) -> int:
    """Convert a set temperature to the number to send, in the AC's own unit.

    Only whole degrees can be sent, so an AC that works in °C can end up 1°F away
    from what was asked for.
    """
    return round((fahrenheit - 32) * 5 / 9) if uses_celsius(appliance) else fahrenheit


def uses_celsius(appliance: GeAppliance) -> bool:
    """Return whether the AC's set temperature is in °C.

    The SDK says it follows the AC's display unit, which we couldn't check on a
    real AC. So the number has to look like °C as well.
    """
    target = read_value(appliance, ErdCode.AC_TARGET_TEMPERATURE)
    return (
        read_value(appliance, ErdCode.TEMPERATURE_UNIT) == ErdMeasurementUnits.METRIC
        and target is not None
        and target < CELSIUS_BELOW
    )


def _read_brand(appliance: GeAppliance) -> str | None:
    """Return the brand's name, such as "GE Profile", or None if it's unknown."""
    brand = read_value(appliance, ErdCode.BRAND)
    if not isinstance(brand, ErdBrand) or brand in (ErdBrand.UNKNOWN, ErdBrand.NOT_DEFINED):
        return None
    return brand.stringify()


def _read_modes(appliance: GeAppliance) -> tuple[str, ...]:
    """Return the modes the AC offers, in the order the app shows them.

    If it doesn't report its modes, we assume that it can at least cool. Modes we
    don't support, such as energy saver, are left out.
    """
    reported = read_value(appliance, ErdCode.AC_AVAILABLE_MODES)
    if reported is None:
        return ("Cool",)
    offered = {
        "Cool": reported.has_cool,
        "Heat": reported.has_heat,
        "Dry": reported.has_dry,
        "Fan": reported.has_fan,
    }
    return tuple(name for name, has in offered.items() if has) or ("Cool",)


def _read_fan_speeds(appliance: GeAppliance) -> tuple[str, ...]:
    """Return the fan speeds the AC offers. Empty if it doesn't report any."""
    reported = read_value(appliance, ErdCode.AC_AVAILABLE_FAN_SPEEDS)
    if reported is None:
        return ()
    offered = {
        "Auto": reported.has_auto,
        "Low": reported.has_low,
        "Med": reported.has_medium,
        "High": reported.has_high,
    }
    return tuple(name for name, has in offered.items() if has)


def _read_range(appliance: GeAppliance) -> tuple[int, int]:
    """Return the lowest and highest set temperature.

    This decodes the raw value itself, because the SDK swaps a bad range for
    60-86, which hides that it was bad. The value is text in hexadecimal, one
    byte per limit: "3D56" is 61 and 86.
    """
    raw = appliance.get_raw_erd_value(ErdCode.SAC_TARGET_TEMPERATURE_RANGE)
    try:
        low, high = bytes.fromhex(raw or "")[:2]
    except ValueError:  # Not hexadecimal, or fewer than two bytes.
        return DEFAULT_RANGE
    # The SDK treats 0xFF as "no value" here too.
    return (low, high) if low < high < 0xFF else DEFAULT_RANGE
