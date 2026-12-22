"""Native dialogs for the menu bar app. Call these on the main thread only."""

from AppKit import (
    NSAlert,
    NSAlertFirstButtonReturn,
    NSApp,
    NSMakeRect,
    NSMenu,
    NSMenuItem,
    NSPopUpButton,
    NSSecureTextField,
    NSTextField,
    NSView,
)

from ge_ac.accounts import Account

REGIONS = {"United States": "US", "Europe": "EU"}
WIDTH = 260


def install_edit_menu() -> None:
    """Make ⌘C, ⌘V and friends work: macOS routes them through an Edit menu,
    which a menu-bar-only app doesn't otherwise have."""
    edit = NSMenu.alloc().initWithTitle_("Edit")
    for title, action, key in (
        ("Cut", "cut:", "x"),
        ("Copy", "copy:", "c"),
        ("Paste", "paste:", "v"),
        ("Select All", "selectAll:", "a"),
    ):
        edit.addItemWithTitle_action_keyEquivalent_(title, action, key)
    item = NSMenuItem.alloc().init()
    item.setSubmenu_(edit)
    main_menu = NSMenu.alloc().init()
    main_menu.addItem_(item)
    NSApp().setMainMenu_(main_menu)


def ask_account(error: str | None = None, previous: Account | None = None) -> Account | None:
    """Ask for SmartHQ details. Returns None if the user cancels."""
    email = NSTextField.alloc().initWithFrame_(NSMakeRect(0, 64, WIDTH, 24))
    email.setPlaceholderString_("Email")
    password = NSSecureTextField.alloc().initWithFrame_(NSMakeRect(0, 34, WIDTH, 24))
    password.setPlaceholderString_("Password")
    region = NSPopUpButton.alloc().initWithFrame_pullsDown_(NSMakeRect(-2, 0, WIDTH + 4, 26), False)
    region.addItemsWithTitles_(list(REGIONS))
    email.setNextKeyView_(password)
    password.setNextKeyView_(email)

    if previous is not None:
        email.setStringValue_(previous.email)
        for title, code in REGIONS.items():
            if code == previous.region:
                region.selectItemWithTitle_(title)

    form = NSView.alloc().initWithFrame_(NSMakeRect(0, 0, WIDTH, 92))
    for view in (email, password, region):
        form.addSubview_(view)

    text = "Use the same login as GE's SmartHQ app. Your password is sent to GE and isn't saved."
    if error:
        text = f"{error}\n\n{text}"

    focus = password if previous is not None else email
    while _ask("Log in to SmartHQ", text, "Log In", form, focus):
        account = Account(
            email=email.stringValue().strip(),
            region=REGIONS[region.titleOfSelectedItem()],
            password=password.stringValue(),
        )
        if account.email and account.password:
            return account
        text = "Enter both your email and password."
    return None


def ask_code() -> str | None:
    """Ask for GE's verification code. Returns None if the user cancels."""
    code = NSTextField.alloc().initWithFrame_(NSMakeRect(0, 0, WIDTH, 24))
    code.setPlaceholderString_("Code")
    text = "GE just sent you a verification code. Enter it here to finish logging in."
    if not _ask("Enter your verification code", text, "Continue", code, code):
        return None
    return code.stringValue().strip() or None


def tell(title: str, text: str) -> None:
    alert = NSAlert.alloc().init()
    alert.setMessageText_(title)
    alert.setInformativeText_(text)
    NSApp().activateIgnoringOtherApps_(True)
    alert.runModal()


def _ask(title: str, text: str, ok: str, view, focus) -> bool:
    alert = NSAlert.alloc().init()
    alert.setMessageText_(title)
    alert.setInformativeText_(text)
    alert.addButtonWithTitle_(ok)
    alert.addButtonWithTitle_("Cancel")
    alert.setAccessoryView_(view)
    alert.window().setInitialFirstResponder_(focus)
    NSApp().activateIgnoringOtherApps_(True)
    return alert.runModal() == NSAlertFirstButtonReturn
