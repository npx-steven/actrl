# ge-ac-cli

Control a GE portable air conditioner from your Mac's menu bar or the terminal.

Unofficial: not made by or affiliated with GE Appliances. It uses your SmartHQ
account, so set the AC up in GE's SmartHQ app first.

## Menu bar app

Needs macOS 13 or later.

1. Download the disk image from the [latest release](https://github.com/npx-steven/ge-ac-cli/releases/latest):
   `AC-Menu-arm64.dmg` for Apple silicon (M1 and later), `AC-Menu-x86_64.dmg` for Intel.
2. Open it and drag **AC Menu** into **Applications**.
3. Open AC Menu. The first time, macOS says it can't verify the app, because it isn't
   signed with a paid Apple developer account. Click **Done**, then go to
   **System Settings › Privacy & Security**, scroll down and click **Open Anyway**.
4. Log in with your SmartHQ email and password.

The room temperature appears in the menu bar. AC Menu then starts whenever you log in
to your Mac; untick **Start at Login** in its menu to stop that.

Your password is sent to GE and never saved. The login GE returns is kept in your Keychain.

To uninstall, choose **Log Out**, then **Quit**, and move AC Menu to the Trash.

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

## Building the app

`./packaging/build.sh` builds the disk image into `dist/`. Pushing a tag such as
`v0.1.0` builds it for both kinds of Mac and publishes a GitHub release.
