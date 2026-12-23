# AC Control

Control a GE air conditioner from your Mac's menu bar.

<img src="docs/ac-control.gif" width="404" alt="AC Control turning on a portable air conditioner: the power button lights up, the lid of the 3D model opens and snowflakes come out.">

Unofficial: not made by or affiliated with GE Appliances. It uses your SmartHQ
account, so set the AC up in GE's SmartHQ app first.

## Installing

AC Control needs macOS 14 or later. There is no download yet, so for now
[build it yourself](#building-the-app). Once there is a release:

1. Download the disk image from the [latest release](https://github.com/npx-steven/ge-ac-cli/releases/latest):
   `AC-Control-arm64.dmg` for Apple silicon (M1 and later), `AC-Control-x86_64.dmg` for Intel.
2. Open it and drag **AC Control** into **Applications**.
3. Open AC Control. The first time, macOS says it can't verify the app, because it isn't
   signed with a paid Apple developer account. Click **Done**, then go to
   **System Settings › Privacy & Security**, scroll down and click **Open Anyway**.
4. In the window that opens, click **Log In…** and enter your SmartHQ email and password.

Click the AC in the menu bar to control it. AC Control starts whenever you log in to your
Mac; turn off **Open at login** in its settings to stop that.

Your password is sent to GE and never saved. The login GE returns is kept in your Keychain.

To uninstall, choose **Log Out…** in Settings › Device, quit AC Control and move it to the Trash.

## The code

- `mac/` is the app you see, written in Swift. Start with `ACControl/App/AppDelegate.swift`:
  it says what each folder holds and how a change reaches the AC.
- `src/ge_ac/` is the Python helper inside it, which talks to GE. Start with
  `service.py`: it lists the messages that the app and the helper exchange.
- `tests/` tests the helper with a simulated AC. Run it with `uv run pytest`.
- `mac/ACControlTests/` tests the app. Open `mac/ACControl.xcodeproj` in Xcode and press ⌘U.
- `packaging/` puts the two together into one app.

At first, run `uv sync`: the app uses the helper it installs when you run it from Xcode.
To try the app without an AC, set `AC_SIMULATE=full` in the scheme's environment variables.

Python docstrings follow [Google's style](https://google.github.io/styleguide/pyguide.html#38-comments-and-docstrings).
Swift comments follow [Swift's guidelines](https://www.swift.org/documentation/api-design-guidelines/#fundamentals),
and Xcode shows them when you Option-click a name.

## Building the app

`./packaging/build.sh` builds the app and its disk image into `dist/`. It needs Xcode and
[uv](https://docs.astral.sh/uv/).
Pushing a tag such as `v0.1.0` builds it for both kinds of Mac and publishes a GitHub release.

## License

[MIT](LICENSE). The 3D view uses [three.js](https://threejs.org), which has its own MIT license.
