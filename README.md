# Homeroom Orosa

**Never miss a Teams class again.** Homeroom Orosa sits in your Windows tray, joins each Grade 9 Orosa class in Microsoft Teams on time, and posts a short attendance line in the meeting chat for you.

**[Download for Windows](https://github.com/purevices/homeroom/releases/latest/download/Homeroom-Orosa-Setup.msi)** · [all releases](https://github.com/purevices/homeroom/releases) Â· Windows 10 or 11, 64-bit Â· free

---

## What it does

- **Joins on time.** At each class's start time it opens the saved Teams meeting with your microphone and camera off. If Teams is slow, it tries again, up to four times, 30 seconds apart.
- **Says you're present.** Once Teams confirms you're in the meeting, it types a short attendance line in the chat. By default it's a new low-key Taglish line every class ("gm po, present", "Present po for Math"), never one of your last 20. You can also write your own.
- **Knows the timetable.** The Grade 9 Orosa schedule is built in, on Qatar time (UTC+3). The Teams links for every class come pre-filled.
- **Stays out of the way.** Close the window and it keeps running in the tray. Turn on **Start with Windows** and you never have to think about it again.
- **Looks good doing it.** A dark dashboard with your week, today's classes and what's next, plus ten animated themes: Rain, Fire, Snow, Aurora, Fireflies, Sakura, Ocean, Storm, Night Sky and Desert.

### Powers

Right-click anywhere on the dashboard to open the power wheel, or press **1** to **7**. Then play with the window:

| Power     | What it does                                                      |
| --------- | ----------------------------------------------------------------- |
| Fire      | Hold to burn. Buttons catch, char and spread to their neighbours. |
| Lightning | Click to strike. Bolts land where you point.                      |
| Water     | Hold to spray. Puts out fire, with steam.                         |
| Ice       | Hold to freeze. Frost creeps across buttons.                      |
| Rewind    | Hold to undo marks, scorch and frost.                             |
| Wind      | Hold to blow. Blows out burning buttons and fans the Fire theme.  |
| Void      | Hold to pull in. A small black hole at the cursor.                |

Each power is stronger in the theme that suits it. **Right-click** fires its alt-fire (a fireball, a bolt from above, an ice lance and more), and holding the button charges a burst. **G** awakens the power: twice as strong, with its own act. It stays awake as you switch powers, and in the Fire theme the whole window burns. **H** shows every control, **Alt** lets you click the app under a power, and **0** or **Esc** turns it off.

The powers respect Windows' "reduce motion" setting.

## Install

1. Open the **[latest release](https://github.com/purevices/homeroom/releases/latest)** and download `Homeroom-Orosa-â€¦-windows-x64.msi`.
2. Run it. It installs for your account only, so it doesn't ask for an admin password.
3. Windows may show **"Windows protected your PC"** because the installer isn't signed. Click **More info**, then **Run anyway**.
4. Open **Homeroom Orosa** from the Start menu.

When a new version is out, a green **Update** button appears at the top right: click it and Homeroom installs the update and opens again. You can also use **Check for updates** in Settings. Updating keeps your settings. To remove it, go to **Settings â†’ Apps â†’ Installed apps â†’ Homeroom Orosa â†’ Uninstall**.

### Before your first class

- Sign in to the **Teams desktop app** with your school account.
- Keep Windows **unlocked** during class, so Homeroom can type in the chat.
- On the **Teams** page, check that every class has its link. Paste in any that are missing.
- To practice, copy a Teams meeting link and choose **Test Teams link from clipboard** from the tray icon. Practice runs don't touch your timetable or chat history.

## Questions

**It didn't join a class.** A class can be auto-joined for 15 minutes after it starts. Check that the class has a link on the **Teams** page and that auto-join isn't paused in the tray. The log is in `%LOCALAPPDATA%\Classbell\logs\classbell.log`.

**Can I stop it posting in the chat?** Yes. On the **Messages** page, set the chat to **Auto-send**, **Draft only** (it types the line, you press send) or **Off**.

**There's no class today.** Add the date to `calendar.local.json` (below) and it won't join anything that day.

**Where are my settings?** In `%LOCALAPPDATA%\Classbell\preferences.json`. Links and messages you save in the app win over the built-in ones. If the file is damaged, it's restored from `preferences.json.bak`.

### Days off and early dismissal

Create `calendar.local.json` in `%LOCALAPPDATA%\Classbell`:

```json
{
  "NoClassDates": ["2026-12-25", "2027-01-01"],
  "EarlyDismissal": { "2026-12-18": "12:00" }
}
```

Dates are `yyyy-MM-dd` and times are 24-hour. A class that starts after an early-dismissal time is not joined.

## Build from source

You need Node.js and Rust with the MSVC toolchain. WebView2 already comes with Windows.

```powershell
cd Homeroom; npm install; cd ..
powershell -NoProfile -ExecutionPolicy Bypass -File .\build-homeroom-rust.ps1
```

This writes `dist\Homeroom Automatic (Rust)\Homeroom.exe`, one file with the dashboard inside it, and runs its self-test. Close any running copy first. To build the installer (WiX 3.14 in `dist\homeroom-build\wix3141`), run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\build-homeroom-automatic-msi.ps1 -Version 2.2.0 -AppFolder 'dist/Homeroom Automatic (Rust)' -IncludeMeetingLinks
```

Useful checks:

- `Homeroom.exe --self-test` checks the schedule, retry policy, preference recovery, calendar overrides, link validation and the chat line generator.
- `Homeroom.exe --verify-desktop <file.png>` renders the dashboard at its desktop size and saves a screenshot.
- `cd Homeroom; npx vitest run` runs the dashboard tests.

### How it's made

| Part                                                 | Where                                                           |
| ---------------------------------------------------- | --------------------------------------------------------------- |
| Rust host: window, tray, scheduler, Teams automation | `host/src/`                                                     |
| Dashboard: Vite, React 19, TypeScript                | `Homeroom/src/automatic/`                                       |
| Themes and powers (WebGL2 and Canvas)                | `Homeroom/src/automatic/scenes/`                                |
| Shared components and design tokens                  | `Homeroom/src/components/hr/`, `Homeroom/src/styles/tokens.css` |
| Taglish attendance lines                             | `host/src/generator.rs`                                         |
| macOS edition (Swift, AppKit)                        | `mac/`, see [mac/README.md](mac/README.md)                      |
| Original C# host, kept for reference                 | `src/`                                                          |

The macOS edition opens Teams through `msteams://` and reports **Join requested**. macOS doesn't offer the same Teams automation as Windows, so it can't check your microphone and camera or post in the chat.

---

Made for Grade 9 Orosa by [purevices](https://github.com/purevices).
