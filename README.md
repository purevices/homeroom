# Homeroom

Homeroom shows the Grade 9 Orosa timetable in Qatar time (UTC+3) and can open the saved Microsoft Teams meeting at class time. Drag the gray handle in the header, or any empty part of the header, to move the window. Closing the window leaves the scheduler running in the Windows notification area. Right-click the tray icon to reopen the dashboard, pause auto-join, join a class manually, or enable **Start with Windows**.

The macOS edition uses the same dashboard in a native Swift/AppKit menu-bar app. Closing its window leaves auto-join running; use the menu-bar bell to reopen it. See [mac/README.md](mac/README.md) for the DMG build, install, login-item setup, and Mac limitations. Build it on macOS with `bash mac/scripts/build-macos.sh`.

The automatic edition is `dist/Homeroom Automatic/Homeroom.exe`. The manual edition is `dist/Homeroom Manual/Homeroom.exe`; a default `build-homeroom.ps1` run writes the manual edition to `dist/Homeroom/Homeroom.exe`.

## Auto-join

- A class is eligible for auto-join for 15 minutes after its start time. Change `CatchUpMinutes` in `preferences.json` to use a value between 1 and 60.
- A failed Teams launch is retried up to four times, 30 seconds apart. The class is recorded as launched only after Teams accepts the join request, so a transient Teams or UI Automation failure no longer disables auto-join for that class.
- Each edition has its own single-instance name and its own `Start with Windows` registry value. The first automatic Homeroom launch migrates the old shared `Classbell` startup entry when it points at the previous executable.
- Classbell keeps the last 64 launch and chat-attempt keys. A corrupt `preferences.json` is recovered from `preferences.json.bak`; if that also fails, the bad file is renamed to `preferences.json.corrupt-<timestamp>.json` and the seed links are used.

## Microsoft Teams

Sign in to the Teams desktop app with your school account. Homeroom requests to join when it can confirm that the microphone and camera are off. The tray reports when Teams shows the lobby or confirms you're in the meeting. Use **Open Teams** or **Open meeting in browser** if Teams needs your attention.

To practice, copy a Teams meeting link and select **Test Teams link from clipboard** from the tray. Practice runs leave the timetable, launch history, and meeting chat alone.

Choose the chat mode and wording on the **Messages** page. By default Homeroom makes up a new low-key Taglish line for every class ("gm po, present", "Present po for Math", "hapon po - nakajoin na po, Present."), changing greeting, casing and punctuation, and never repeating any of your last 20 lines. Switch to **My own words** to use a fixed message, optionally per subject. Paste each class's Teams link on the **Teams** page. Once Teams confirms you're in the meeting, it can leave a draft or submit the message, with one attempt per class. It verifies that Teams accepted the draft and that the send button became available before reporting success. Keep Windows unlocked so Homeroom can type into Teams.

## Calendar overrides

Create `calendar.local.json` in `%LOCALAPPDATA%\Classbell` (or beside the executable) to skip dates or dismiss classes early:

```json
{
  "NoClassDates": ["2026-12-25", "2027-01-01"],
  "EarlyDismissal": { "2026-12-18": "12:00" }
}
```

Dates use `yyyy-MM-dd` and times use 24-hour `H:mm` or `HH:mm`. Calendar overrides are merged with the `NoClassDates` and `EarlyDismissal` values already in `preferences.json`. A class that starts after an early-dismissal time is not joined.

## Local settings

- The timetable and Qatar clock are in `src/Schedule.cs`. Background scheduling, retries, startup, and join-status tracking are in `src/BackgroundHost.cs`, `src/JoinScheduler.cs`, and `src/MeetingTracker.cs`. Teams interaction is in `src/TeamsMeeting.cs` and `src/TeamsChat.cs`.
- The package reads its private `meeting-links.local.json` beside the executable. Existing preferences, custom links, calendar overrides, and launch and chat history are in `%LOCALAPPDATA%\Classbell\preferences.json`. Saved preferences take priority over the seed links. Keep both files private.
- Links and chat settings are edited in the dashboard. `MessageStyle` in `preferences.json` is `Generated` or `Custom`; `RecentMessages` holds the last 20 generated lines.
- Diagnostics are written to `%LOCALAPPDATA%\Classbell\logs\classbell.log`. The file rolls over to `classbell.previous.log` at 1 MB. Meeting passcodes are removed from logged links.

## macOS

The native macOS edition is in `mac/`. It uses Swift, AppKit, and WKWebView and shares the timetable, preferences format, Teams links, retry policy, and dashboard with Windows. The automatic edition runs from the menu bar and opens Teams through `msteams://`; the manual edition opens the dashboard directly and quits when it closes.

macOS does not expose the same Teams UI Automation APIs as Windows. The Mac edition therefore reports **Join requested** after handing the link to Teams, cannot confirm microphone/camera state or lobby/in-meeting status, and does not automate meeting chat. See [mac/README.md](mac/README.md) for details.

Build the DMG on a Mac with Xcode Command Line Tools. Install the dashboard dependencies first with `cd Homeroom && bun install --frozen-lockfile` (`npm install` also works), then run:

```sh
bash mac/scripts/build-macos.sh
```

The universal installer is written to `dist/releases/automatic-v1.0.0/Homeroom-Automatic-1.0.0-macos-universal.dmg`. Add `--manual`, `--arch arm64`, `--pkg`, or Developer ID signing and notarization options as described in [mac/README.md](mac/README.md).

The Mac app keeps preferences in `~/Library/Application Support/Classbell/preferences.json` and logs in `~/Library/Logs/Classbell/classbell.log`. Matching Windows preference files can be copied across.

## Build

Install the npm dependencies in `Homeroom`, then run `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\build-homeroom.ps1` from the workspace root. Add `-Automatic` to build the scheduler edition, or `-Manual -OutputFolder 'Homeroom Manual'` to build the manual edition into its own folder. Exit the running copy before rebuilding. Keep the dashboard folder and WebView2 DLLs alongside the executable.

Run `dist\Classbell.exe --self-test` (or the automatic Homeroom executable) to check the schedule, retry policy, preference recovery, calendar overrides, Teams link validation, and chat settings.
