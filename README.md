# ge-ac-cli

Control a GE portable air conditioner from your Mac's menu bar or the terminal.

Unofficial: not made by or affiliated with GE Appliances. It uses your SmartHQ
account, so set the AC up in GE's SmartHQ app first.

## Menu bar app

**AC Control** needs macOS 14 or later.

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

## Command line

Needs [uv](https://docs.astral.sh/uv/). Create a `.env` file:

```
SMARTHQ_EMAIL=you@example.com
SMARTHQ_PASS=your-password
SMARTHQ_REGION=US
```

Then:

```bash
uv run ac login        # once
uv run ac status       # add --json for scripts
uv run ac power on     # or off
uv run ac set 72
uv run ac mode cool    # or dry, fan
uv run ac fan auto     # or low, med, high
```

GE seems to keep only your newest login, so logging in here can log AC Control out.

## Building the app

`./packaging/build.sh` builds the app and its disk image into `dist/`. It needs Xcode.
Pushing a tag such as `v0.1.0` builds it for both kinds of Mac and publishes a GitHub release.
