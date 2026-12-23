"""What an AC can do, and what it is doing now, in the words the Mac app uses.

Everything here comes from values the AC reports. A control the AC doesn't
report is left out, so the app hides it. All temperatures are °F.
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

# How the app draws each kind of AC, and what it calls it
AC_TYPES = {
    ErdApplianceType.PORTABLE_AIR_CONDITIONER: ("portable", "Portable AC"),
    ErdApplianceType.AIR_CONDITIONER: ("window", "Window AC"),
    ErdApplianceType.SPLIT_AIR_CONDITIONER: ("split", "Split AC"),
    ErdApplianceType.BUILT_IN_AIR_CONDITIONER: ("window", "Built-In AC"),
    ErdApplianceType.ZONELINE: ("window", "Built-In AC"),
    ErdApplianceType.ZONELINE_VERTICAL: ("window", "Built-In AC"),
}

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
FEATURE_CODES = {
    "sleep": ErdCode.SAC_SLEEP_MODE,
    "swing": ErdCode.SAC_AUTO_SWING_MODE,
}

# The set temperature does nothing in these modes
NO_TARGET_MODES = ("Dry", "Fan")

DEFAULT_RANGE = (61, 86)

# No AC can be set this low in °F or this high in °C
CELSIUS_BELOW = 45

_MODE_NAMES = {value: name for name, value in MODE_VALUES.items()}
_FAN_NAMES = {value: name for name, value in FAN_VALUES.items()} | {
    # Auto, plus the speed it has picked for itself
    ErdAcFanSetting.LOW_AUTO: "Auto",
    ErdAcFanSetting.MED_AUTO: "Auto",
    ErdAcFanSetting.HIGH_AUTO: "Auto",
}


@dataclass(frozen=True)
class Capabilities:
    appliance_id: str
    appliance_type: str
    brand: str | None
    model_name: str
    model_number: str | None
    modes: tuple[str, ...]
    fan_speeds: tuple[str, ...]
    features: tuple[str, ...]
    set_range: tuple[int, int]
    room_temperature: bool
    filter_alert: bool

    def to_message(self) -> dict[str, Any]:
        low, high = self.set_range
        return {
            "applianceId": self.appliance_id,
            "applianceType": self.appliance_type,
            "brand": self.brand,
            "modelName": self.model_name,
            "modelNumber": self.model_number,
            "modes": list(self.modes),
            "fanSpeeds": list(self.fan_speeds),
            "features": list(self.features),
            "setRange": {"min": low, "max": high},
            "roomTemperature": self.room_temperature,
            "filterAlert": self.filter_alert,
            "wifiName": False,  # GE doesn't report the network's name
        }


def read_value(appliance: GeAppliance, code: ErdCode) -> Any:
    """The AC's last reported value, or None if it never reported one."""
    try:
        return appliance.get_erd_value(code)
    except KeyError:
        return None


def read_capabilities(appliance: GeAppliance) -> Capabilities:
    kind, type_name = AC_TYPES.get(appliance.appliance_type, ("window", "AC"))
    brand = _read_brand(appliance)
    return Capabilities(
        appliance_id=appliance.mac_addr,
        appliance_type=kind,
        brand=brand,
        model_name=f"{brand} {type_name}" if brand else "GE air conditioner",
        model_number=read_value(appliance, ErdCode.MODEL_NUMBER) or None,
        modes=_read_modes(appliance),
        fan_speeds=_read_fan_speeds(appliance),
        features=tuple(
            name
            for name, code in FEATURE_CODES.items()
            if read_value(appliance, code) is not None
        ),
        set_range=_read_range(appliance),
        room_temperature=read_value(appliance, ErdCode.AC_AMBIENT_TEMPERATURE) is not None,
        filter_alert=read_value(appliance, ErdCode.AC_FILTER_STATUS)
        in (ErdAcFilterStatus.OK, ErdAcFilterStatus.CLEAN),
    )


def read_state(appliance: GeAppliance, capabilities: Capabilities) -> dict[str, Any]:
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
        state["filterDue"] = (
            read_value(appliance, ErdCode.AC_FILTER_STATUS) == ErdAcFilterStatus.CLEAN
        )
    return state


def read_target(appliance: GeAppliance) -> int | None:
    """The set temperature in °F."""
    target = read_value(appliance, ErdCode.AC_TARGET_TEMPERATURE)
    if target is None:
        return None
    return round(target * 9 / 5 + 32) if uses_celsius(appliance) else int(target)


def encode_target(appliance: GeAppliance, fahrenheit: int) -> int:
    """The number to send for a set temperature, in the AC's own unit."""
    return round((fahrenheit - 32) * 5 / 9) if uses_celsius(appliance) else fahrenheit


def uses_celsius(appliance: GeAppliance) -> bool:
    """Whether the set temperature is in °C.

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
    brand = read_value(appliance, ErdCode.BRAND)
    if not isinstance(brand, ErdBrand) or brand in (ErdBrand.UNKNOWN, ErdBrand.NOT_DEFINED):
        return None
    return brand.stringify()


def _read_modes(appliance: GeAppliance) -> tuple[str, ...]:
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
    """Read the raw value: the SDK swaps a bad range for 60-86, hiding that it was bad."""
    raw = appliance.get_raw_erd_value(ErdCode.SAC_TARGET_TEMPERATURE_RANGE)
    try:
        low, high = bytes.fromhex(raw or "")[:2]
    except ValueError:
        return DEFAULT_RANGE
    return (low, high) if low < high < 0xFF else DEFAULT_RANGE
