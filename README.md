<div align="center">

<img src="docs/icon.png" width="128" alt="The ACtrl app icon: a black air conditioner blowing air.">

# ACtrl

**Control your GE air conditioner from your Mac's menu bar.**

[![macOS 14 or later](https://img.shields.io/badge/macOS-14%2B-black)](#installation)
[![Swift 6](https://img.shields.io/badge/Swift-6-black?logo=swift&logoColor=white)](#building-from-source)
[![Python 3.13](https://img.shields.io/badge/Python-3.13-black?logo=python&logoColor=white)](#building-from-source)
[![MIT license](https://img.shields.io/badge/license-MIT-black)](LICENSE)

</div>

ACtrl is a free Mac app for people who have a GE air conditioner with Wi-Fi. It puts your AC in the
menu bar, with the temperature next to it. Click it to open the controls: turn the AC on or off, set
the temperature, or change the mode and fan speed, without looking for the remote or your phone.

It works through SmartHQ, GE's own service, so you need a SmartHQ account with your AC added to it.

<p align="center">
  <img src="docs/ac-control.gif" width="360" alt="ACtrl turning on a portable air conditioner: the power button lights up, the lid of the 3D model opens and snowflakes come out.">
</p>

> [!NOTE]
> ACtrl is an unofficial app. It isn't made by, or affiliated with, GE Appliances.

## Installation

You need:

- A Mac with macOS 14 or later, with Apple silicon or Intel. The Intel version hasn't been tried on
  a real Intel Mac yet.
- A GE air conditioner that you can already control in the SmartHQ phone app. If you can't yet,
  add it there first.
- The email and password of that SmartHQ account.

1. Download the disk image from the [latest release](https://github.com/npx-steven/actrl/releases/latest):
   `ACtrl-arm64.dmg` for Apple silicon (M1 or later), or `ACtrl-x86_64.dmg` for Intel.
2. Open it and drag **ACtrl** into **Applications**.
3. Open ACtrl. The first time, macOS says it can't verify the app, because it isn't signed with a
   paid Apple developer account. Close that message without moving the app to the Trash. Then go to
   **System Settings › Privacy & Security**, scroll down, click **Open Anyway** and confirm.
   [Apple explains this warning here](https://support.apple.com/en-us/102445).
4. In the Settings window that opens, click **Log In…**. Enter your SmartHQ email and password, and
   choose your region: United States or Europe. GE may send you a code to enter too.

ACtrl is now in your menu bar. Click it to control your AC, and click the gear at the bottom for the
settings or to quit. If you can't see it because your menu bar is full, open ACtrl again to get to
the settings.

ACtrl opens by itself when you log in to your Mac. To stop that, turn off **Open at login** in
Settings › General.

To update ACtrl, download the new version and replace the old one. macOS treats it as a new app, so
you may have to click **Open Anyway** again. It can also ask twice for your Mac's password, so that
ACtrl can use your saved login. That is normal: enter it and choose **Always Allow**.

## Features

- **Everything in one place.** Power, temperature, mode and fan speed are in one small window.
- **The temperature at a glance.** The menu bar shows the set temperature while your AC cools or
  heats, and the room's temperature otherwise. You can also pick one of them, or only the icon.
- **°F or °C.** ACtrl starts with the one your Mac uses.
- **A 3D model of your kind of AC.** Portable, window or split, it lights up and blows air when your
  AC runs.
- **Stays in sync.** Changes made with the remote or the SmartHQ app show up in ACtrl too.
- **Notifications.** ACtrl can tell you when the connection is lost, when the filter needs cleaning,
  or when the room reaches your temperature. That last one is off until you turn it on.
- **Works with the keyboard.** Record a shortcut in Settings › General that opens ACtrl from any app,
  then use Tab, Space and the arrow keys.

## Compatible air conditioners

ACtrl is made for GE air conditioners that work with the SmartHQ app. It has been tried on one real
AC so far:

| Air conditioner | Status |
| --- | --- |
| GE Profile portable, model PPHV10WWF | Works, tested on a real one |
| Other portable, window, split and built-in models, including Zoneline | Should work, tested only with simulated ACs |

ACtrl asks your AC what it can do and shows only those controls:

| Control | When you see it |
| --- | --- |
| Power, temperature and Cool mode | Always |
| Dry and Fan modes | If your AC has them. The temperature can't be set in these modes |
| Fan speeds: Auto, Low, Med and High | If your AC has them |
| Heat mode, Sleep, Swing and the filter notification | If your AC reports them to SmartHQ. The PPHV10WWF doesn't, so these are tested only with simulated ACs |

Energy saver mode and timers aren't supported, and ACtrl controls one AC at a time.

Do you have another model? [Open an issue](https://github.com/npx-steven/actrl/issues) with its
model number and tell us what works and what doesn't.

## Privacy

- Your password goes to GE to log you in, and ACtrl never saves it.
- The login that GE returns is kept in your Mac's Keychain, with your email and region.
- ACtrl only talks to GE's service. It has no ads, analytics or tracking.

## Questions

**Does it work when I'm not at home?**
Yes. ACtrl reaches your AC over the internet, so your Mac and your AC both need to be online, but
not on the same network.

**ACtrl can't find my air conditioner. What now?**
Check that you can control it in the SmartHQ phone app, and that you use the same account and region
in ACtrl.

**I have two air conditioners. Which one does ACtrl use?**
The first one that answers, until you log out or quit ACtrl. You can't choose which one yet.

**How do I uninstall it?**
Choose **Log Out…** in Settings › Device, which removes your login from the Keychain. Then quit
ACtrl and move it to the Trash. Your settings stay behind in a small file that you can delete:
`~/Library/Preferences/io.github.npx-steven.ac-control.plist`.

## Building from source

You need [uv](https://docs.astral.sh/uv/) and Xcode 26 or later, in your Applications folder. Xcode
needs a newer macOS than ACtrl does: macOS 15.6 or later.

```bash
git clone https://github.com/npx-steven/actrl.git
cd actrl
./packaging/build.sh
```

This puts `ACtrl.app` and its disk image into `dist/`. Drag the app into **Applications**, open it and
continue with step 4 of the [installation](#installation).

<details>
<summary><b>Working on the code</b></summary>

ACtrl is a SwiftUI app with a small Python helper inside, which talks to GE.

| Folder | What it holds |
| --- | --- |
| `mac/ACControl/` | The app you see. Start with [`AppDelegate.swift`](mac/ACControl/App/AppDelegate.swift), which says what each folder is for and how a change reaches the AC. |
| `src/ge_ac/` | The helper. Start with [`service.py`](src/ge_ac/service.py), which lists the messages that it exchanges with the app. |
| `mac/ACControlTests/` | The app's tests. Open `mac/ACControl.xcodeproj` in Xcode and press ⌘U. |
| `tests/` | The helper's tests, which use a simulated AC. Run them with `uv run pytest`. |
| `packaging/` | Puts the two together into one app. |

Run `uv sync` once before you run the app from Xcode, because it uses the helper that this installs.
To try the app without an AC, set `AC_SIMULATE=full` in the scheme's environment variables.

Python docstrings follow [Google's style](https://google.github.io/styleguide/pyguide.html#38-comments-and-docstrings),
and Swift comments follow [Swift's guidelines](https://www.swift.org/documentation/api-design-guidelines/#fundamentals).

</details>

<details>
<summary><b>Publishing a release</b></summary>

1. Set the version in `pyproject.toml`, run `uv lock`, then commit and push both files.
2. To try the build, run the Release workflow by hand on GitHub's Actions page. That publishes nothing.
3. On GitHub's Releases page, draft a release with the same version as its tag, such as `v1.0`, and
   save it as a draft.
4. Push that tag. GitHub builds the app for both kinds of Mac and adds the disk images to the draft.
5. Try the disk images, then publish the draft.

</details>

## Credits

ACtrl talks to SmartHQ with [gehomesdk](https://github.com/simbaja/gehome) and draws the 3D models
with [three.js](https://threejs.org). The licenses of the software inside the app are in
`ACtrl.app/Contents/Resources/Licenses.txt`.

GE, GE Profile, SmartHQ and Zoneline are trademarks of their owners.

## License

ACtrl is free to use, change and share under the [MIT license](LICENSE).
