"""The Python helper behind AC Control, a Mac menu bar app for GE air conditioners.

The Mac app is written in Swift (see ``mac/``). It starts this package as a
separate program, ``ac-helper``, and the two exchange JSON messages:

    AC Control  <- JSON lines ->  service  ->  controller  ->  GE  ->  the AC

Modules:
    service: The program itself. Reads commands from the app, sends updates back,
        and keeps the connection going. Start reading here.
    controller: Logs in to GE, holds one connection, and changes settings.
    capabilities: Translates GE's raw values into the words the app uses.
    accounts: Saves the login in the macOS Keychain.

Some words used throughout:
    SmartHQ: GE's cloud service and phone app. All control goes through it, never
        straight to the AC.
    SDK: ``gehomesdk``, the unofficial library that talks to SmartHQ for us.
    ERD: One value that an appliance reports or accepts, such as its power status.
        Each has a code, like ``0x7a0f``, which the SDK names in ``ErdCode``.
"""
