# Homeroom for macOS

Homeroom for macOS is a native menu-bar app built with Swift, AppKit, and
WKWebView. It reuses the same React dashboard and timetable as the Windows
edition, and it opens saved Microsoft Teams meetings at class time.

The automatic edition lives in the menu bar. Closing its dashboard hides the
window and leaves auto-join running. The manual edition is a regular app: it
opens the dashboard directly and quits when the window closes.

## Requirements

- macOS 14 Sonoma or later.
- Xcode 15 or later with Command Line Tools (`xcode-select --install`).
- Node.js 22.12 or later (Node 24 LTS recommended) and the dashboard
  dependencies. The repository ships a `bun.lock`; install with Bun for the
  exact dependency set:

  ```sh
  cd Homeroom
  bun install --frozen-lockfile
  cd ..
  ```

  `npm install` also works when Bun is unavailable.

## Build the installer

From the repository root:

```sh
bash mac/scripts/build-macos.sh
```

This builds the dashboard, compiles a universal (Apple silicon + Intel) Swift
binary, runs the core self-test, creates the app bundle, and produces:

```text
dist/releases/automatic-v1.0.0/Homeroom-Automatic-1.0.0-macos-universal.dmg
dist/releases/automatic-v1.0.0/Homeroom-Automatic-1.0.0-macos-universal.dmg.sha256
```

Useful variations:

```sh
# Manual edition
bash mac/scripts/build-macos.sh --manual

# Faster local build for the current Mac only
bash mac/scripts/build-macos.sh --arch arm64

# Use an already-built dashboard
bash mac/scripts/build-macos.sh --skip-dashboard

# Add a .pkg installer
bash mac/scripts/build-macos.sh --pkg

# Bundle private links from dist/meeting-links.local.json
bash mac/scripts/build-macos.sh --include-meeting-links
```

The DMG contains the app and an Applications shortcut. Open it, drag
Homeroom to Applications, and launch it from there. For the automatic edition,
look for the bell in the menu bar. Its menu opens the dashboard, pauses
auto-join, joins a class manually, tests a Teams link from the clipboard, or
exits the app.

If the DMG is unsigned, Gatekeeper blocks the first launch. Right-click the app
and choose **Open**. On recent macOS versions, use **System Settings > Privacy &
Security > Open Anyway** if that option is still blocked. Do not disable
Gatekeeper globally.

If you do not have a Mac, push the repository to GitHub and run the
**Build macOS installer** workflow from the Actions tab. It builds on a macOS
runner and uploads the unsigned DMG and checksum as workflow artifacts. The
workflow can also be started for a `mac-v*` tag.

### Add meeting links

Homeroom does not edit class links from the dashboard. Quit Homeroom, add them
to `~/Library/Application Support/Classbell/preferences.json`, then relaunch:

```json
{
  "AutoJoin": true,
  "Links": {
    "Filipino": "https://teams.microsoft.com/l/meetup-join/...",
    "Math": "https://teams.microsoft.com/meet/..."
  }
}
```

Create the `Classbell` folder and `preferences.json` if they do not exist yet.
If the file already exists, add or update only the `Links` object and leave the
other keys alone. The `Links` keys are the subject names shown in the
timetable. Missing settings are filled with defaults when the file is read.
Keep the file private because the meeting links are join credentials.

Alternatively, before the first launch, create the folder and put a
`{"Filipino": "https://..."}` map in
`~/Library/Application Support/Classbell/meeting-links.local.json`. That seed
is used only when `preferences.json` does not exist.
`--include-meeting-links` bundles the same seed from
`dist/meeting-links.local.json` into the app.

### Universal binaries

`--arch universal` builds both `arm64` and `x86_64` and combines them with
`lipo`. Use `--arch arm64` or `--arch x86_64` if one slice is not needed or if
the matching SDK is unavailable.

## Signing and notarization

Create a Developer ID Application identity in your Apple developer account,
then build with:

```sh
bash mac/scripts/build-macos.sh \
  --sign "Developer ID Application: Your Name (TEAMID)" \
  --pkg \
  --installer-sign "Developer ID Installer: Your Name (TEAMID)" \
  --notarize-profile homeroom-notary
```

Create the notary profile once:

```sh
xcrun notarytool store-credentials homeroom-notary \
  --apple-id "you@example.com" \
  --team-id "TEAMID" \
  --password "app-specific-password"
```

The script enables the hardened runtime, signs the app, submits the DMG (and a
signed PKG when requested) to Apple, and staples the tickets. A signed but
unnotarized build still triggers a Gatekeeper warning.

## Where Homeroom keeps files

| What | Location |
| --- | --- |
| Saved settings and links | `~/Library/Application Support/Classbell/preferences.json` |
| Last-good settings backup | `~/Library/Application Support/Classbell/preferences.json.bak` |
| Corrupt settings | `~/Library/Application Support/Classbell/preferences.json.corrupt-<timestamp>.json` |
| Optional seed links | `~/Library/Application Support/Classbell/meeting-links.local.json` or the copy inside the app bundle |
| Calendar overrides | `~/Library/Application Support/Classbell/calendar.local.json` |
| Diagnostics | `~/Library/Logs/Classbell/classbell.log` |
| Rolled-over log | `~/Library/Logs/Classbell/classbell.previous.log` |

The preference keys match the Windows edition, so a `preferences.json` from
Windows can be copied into the macOS folder before launching Homeroom. The
automatic and manual editions share the same settings.

Create `calendar.local.json` to skip school dates or dismiss classes early:

```json
{
  "NoClassDates": ["2026-12-25", "2027-01-01"],
  "EarlyDismissal": { "2026-12-18": "12:00" }
}
```

Dates use `yyyy-MM-dd`; times use 24-hour `H:mm` or `HH:mm`. Classes that start
at or after an early-dismissal time are not joined.

The build script does not include `dist/meeting-links.local.json` unless you
pass `--include-meeting-links`. Keep meeting links and saved preferences
private. Calendar overrides are also copied only with that flag.

## Behavior and macOS limitations

The automatic edition checks the timetable every second and opens the saved
Teams link when a class becomes eligible:

- A class is eligible for 15 minutes after its start time by default. Change
  `CatchUpMinutes` in `preferences.json` (1–60). The change is applied on the
  next launch.
- If macOS cannot open the `msteams://` link, Homeroom opens the original
  Teams web link in the default browser and still treats the hand-off as a
  join request.
- Failed hand-offs are retried up to four times, 30 seconds apart. A successful
  hand-off is recorded once per class.
- Logs redact meeting passcodes. The log rolls over at 1 MB.

macOS does not provide a supported UI Automation equivalent for Microsoft
Teams. As a result, the Mac edition intentionally differs from Windows in these
ways:

- It cannot confirm that Teams turned the microphone or camera off.
- It cannot detect the lobby, in-meeting, or ended states.
- It reports **Join requested** after macOS hands the link to Teams; check
  Teams if the meeting does not open.
- It cannot automate meeting chat. The dashboard hides the chat settings, and
  `chatAvailable` is `false` in the macOS state.
- The pre-join microphone and camera toggles do not change Teams devices. Set
  the microphone, camera, and speaker inside Teams.

Auto-join keeps running while the dashboard is closed. Use the menu-bar bell
to reopen it. In the automatic edition, closing the window is not the same as
quitting: choose **Exit Homeroom** from the menu-bar menu.

**Start at login** uses `SMAppService`. The first time you enable it, macOS may
ask you to approve Homeroom in **System Settings > General > Login Items**.
Keep the app in `/Applications`; moving the bundle can invalidate the login
item. The manual edition does not start at login.

## Verification

Run the shared core checks without opening a window:

```sh
"/Applications/Homeroom.app/Contents/MacOS/Homeroom" --self-test
```

Or from the package:

```sh
cd mac
swift test
```

The checks cover the timetable and Qatar clock, catch-up and early-dismissal
boundaries, retries, Teams link validation, preference recovery and
quarantining, calendar overrides, and chat-preference migration. Chat
automation itself is Windows-only.

A manual smoke test on a real Mac should cover:

1. Launch from Applications and confirm the dashboard fits without scrollbars.
2. Drag the gray handle in the header, then close the window; reopen it from the
   menu bar (or the Dock icon in the manual edition). In the manual edition,
   check that Hide and the Dock icon work.
3. Toggle **Start at login** and approve it in System Settings.
4. Save a valid link in `preferences.json`, then use **Join a class**.
5. Close and relaunch; confirm the timetable and links survive.

The macOS app cannot be compiled or tested from this Windows checkout. Build it
on a Mac and run the self-test and smoke test there before distributing it.

## Troubleshooting

- **The app opens but the dashboard is blank.** Rebuild the dashboard with
  `vite.desktop.config.ts` (it uses relative asset URLs) and rebuild the app.
  Check `~/Library/Logs/Classbell/classbell.log`.
- **Start at login is enabled but the app does not launch.** Approve it in
  **System Settings > General > Login Items**. Remove and re-add the login item
  after moving the app.
- **Teams does not open.** Install the Microsoft Teams desktop app and sign in,
  or use **Open meeting in browser** from the menu bar. Confirm the saved link
  is a `https://teams.microsoft.com/...` or `https://teams.cloud.microsoft/...`
  meeting link.
- **No notifications.** Allow Homeroom in **System Settings > Notifications**.
  The menu bar and log still report status when notifications are off.
