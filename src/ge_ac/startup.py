"""Start at Login, for the packaged app only (macOS tracks the .app itself)."""

import sys

from Foundation import NSBundle, NSUserDefaults
from ServiceManagement import (
    SMAppService,
    SMAppServiceStatusEnabled,
    SMAppServiceStatusRequiresApproval,
)

IS_PACKAGED = getattr(sys, "frozen", False)
_CHOSEN = "startAtLoginChosen"


def is_enabled() -> bool:
    return SMAppService.mainAppService().status() == SMAppServiceStatusEnabled


def set_enabled(on: bool) -> str | None:
    """Turn Start at Login on or off. Returns an error message if it failed."""
    NSUserDefaults.standardUserDefaults().setBool_forKey_(True, _CHOSEN)
    service = SMAppService.mainAppService()
    if on:
        ok, error = service.registerAndReturnError_(None)
    else:
        ok, error = service.unregisterAndReturnError_(None)

    if on and service.status() == SMAppServiceStatusRequiresApproval:
        SMAppService.openSystemSettingsLoginItems()
        return "Allow AC Menu under Login Items in System Settings"
    return None if ok else str(error.localizedDescription())


def enable_by_default() -> str | None:
    """Turn it on the first time only, so turning it off sticks."""
    if NSUserDefaults.standardUserDefaults().boolForKey_(_CHOSEN):
        return None
    return set_enabled(True)


def is_installed() -> bool:
    """False when opened from the disk image, or from the temporary copy macOS
    makes of a downloaded app that hasn't been moved yet."""
    path = NSBundle.mainBundle().bundlePath()
    return not path.startswith("/Volumes/") and "/AppTranslocation/" not in path
