<div align="center">

# Homeroom Orosa

**Joins your Grade 9 Orosa Teams classes for you, on time, with your mic and camera off. Then it says you're present.**

### [Download for Windows](https://github.com/purevices/homeroom/releases/latest/download/Homeroom-Orosa-Setup.msi) &nbsp;·&nbsp; [Download for Mac](https://github.com/purevices/homeroom/releases/latest/download/Homeroom-Orosa-Mac.dmg)

Free · Windows 10 or 11 (64-bit) · macOS 12 or later, Intel and Apple silicon · [All versions](https://github.com/purevices/homeroom/releases)

<img src="docs/home.jpg" alt="Homeroom on a Wednesday: Math is live, with the rest of the day's classes below" width="820">

</div>

## What it does

- **Joins on time.** It opens each class in Teams when it starts. If Teams is slow, it tries again, up to 4 times.
- **Mic and camera off.** Always, before it asks to join.
- **Says you're present.** Once you're in the meeting, it can type a short line in the chat, like "gm po, present". It's a new one every class, or write your own.
- **Knows your schedule.** The Grade 9 Orosa timetable is built in, and the installer comes with the links for 9 of the 10 subjects.
- **Runs in the background.** Close the window and it stays by the clock.

> [!IMPORTANT]
> **The chat line is off until you turn it on.** Open **Messages** and choose **Auto-send**, or **Draft only** to press send yourself. Want an app that can't type in chat at all? Get [Homeroom Lite](https://github.com/purevices/homeroom-lite) (Windows).

## Install on Windows

1. **[Download the installer](https://github.com/purevices/homeroom/releases/latest/download/Homeroom-Orosa-Setup.msi)** and open it.
2. If Windows says **"Windows protected your PC"**, click **More info**, then **Run anyway**. It says that because the installer isn't signed.
3. Open **Homeroom Orosa** from the Start menu.
4. In **Settings**, turn on **Start with Windows** so it's always ready.

## Install on Mac

1. **[Download the disk image](https://github.com/purevices/homeroom/releases/latest/download/Homeroom-Orosa-Mac.dmg)**, open it, and drag **Homeroom** to **Applications**.
2. Open it. If your Mac blocks it, go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. On older macOS versions, Control-click the app and choose **Open**. It's blocked because the app isn't notarized by Apple.
3. When it asks for **Accessibility**, turn on **Homeroom** in the list. That's what lets it press Join and type in Teams. Without it, Homeroom only opens the meeting.
4. In **Settings**, turn on **Start at login**. Homeroom lives in the menu bar, under the bell.

On an older Mac, install all macOS and Safari updates first. Teams itself may need a newer macOS than Homeroom does.

> [!NOTE]
> The Mac version is new. It's tested on Intel and Apple silicon Macs with a stand-in for Teams, not yet in a real class. Try **Test Teams link from clipboard** in the bell menu first.

## Before your first class

- Sign in to the **Teams desktop app** with your school account.
- Leave your computer on, awake and **unlocked** at class time.
- Open the **Teams** page in Homeroom and add the **Homeroom** class link. It's the only one that doesn't come with the installer.

When there's a new version, a green **Update** button shows up at the top. On Windows it updates itself. On a Mac it downloads the new version for you to drag to Applications, and you turn on Accessibility again.

## Themes and powers

There are ten animated themes: Rain, Fire, Snow, Aurora, Fireflies, Sakura, Ocean, Storm, Night Sky and Desert. You can also mess with the window while you wait for class.

<div align="center">
<img src="docs/fire.jpg" alt="The Fire theme, with flames climbing the window" width="820">
</div>

**Right-click** anywhere to pick a power, or press its number:

| Key | Power     | What it does                                              |
| :-: | --------- | --------------------------------------------------------- |
|  1  | Fire      | Hold to burn. Buttons catch fire and it spreads.          |
|  2  | Lightning | Click to strike.                                          |
|  3  | Water     | Hold to spray. Puts out fires.                            |
|  4  | Ice       | Hold to freeze things.                                    |
|  5  | Rewind    | Hold to undo the damage.                                  |
|  6  | Wind      | Hold to blow. Puts out buttons, but feeds the Fire theme. |
|  7  | Void      | Hold to open a black hole at your cursor.                 |

With a power on: **right-click** for its special shot, **G** to awaken it, **H** to see every control, and **Esc** to turn it off.

## Help

**It didn't join my class.** Check that your computer was on and unlocked, that the class has a link on the **Teams** page, and that **Auto-join** is on. On a Mac, also check the Accessibility permission. It can still join up to 15 minutes after class starts.

**It joined but didn't type anything.** Check that **Messages** is on **Auto-send**. It types one line per class, and never over something you've already typed.

**How do I uninstall it?** On Windows, go to **Settings → Apps → Installed apps → Homeroom Orosa → Uninstall**. On a Mac, turn off **Start at login**, quit it from the bell menu, then drag it from Applications to the Trash.

<details>
<summary><b>Days off and early dismissal</b></summary>

<br>

Create a file named `calendar.local.json` in the settings folder (below), then restart Homeroom:

```json
{
  "NoClassDates": ["2026-12-25", "2027-01-01"],
  "EarlyDismissal": { "2026-12-18": "12:00" }
}
```

It won't join anything on those dates, or any class that starts after an early dismissal. Dates are `yyyy-MM-dd` and times are 24-hour, Qatar time.

</details>

<details>
<summary><b>Where settings and logs are</b></summary>

<br>

|          | Windows                                       | Mac                                       |
| -------- | --------------------------------------------- | ----------------------------------------- |
| Settings | `%LOCALAPPDATA%\Classbell`                    | `~/Library/Application Support/Classbell` |
| Log      | `%LOCALAPPDATA%\Classbell\logs\classbell.log` | `~/Library/Logs/Classbell`                |

</details>

<details>
<summary><b>Build it yourself</b></summary>

<br>

**Windows:** you need Node.js and Rust with the MSVC toolchain.

```powershell
cd Homeroom; npm install; cd ..
powershell -NoProfile -ExecutionPolicy Bypass -File .\build-homeroom-rust.ps1
```

This makes `dist\Homeroom Automatic (Rust)\Homeroom.exe` and runs its self-test. For the installer, put WiX 3.14 in `dist\homeroom-build\wix3141` and run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\build-homeroom-automatic-msi.ps1 -Version 2.2.0 -AppFolder 'dist/Homeroom Automatic (Rust)'
```

**Mac:** see [mac/README.md](mac/README.md).

The Windows app is Rust (`host/src/`), the Mac app is Swift (`mac/`), and both show the same React and TypeScript dashboard (`Homeroom/src/automatic/`). `src/` is the original C# version, kept for reference.

</details>

---

<div align="center">

Made for Grade 9 Orosa by [purevices](https://github.com/purevices)

</div>
