<div align="center">

# Homeroom Orosa

**Joins your Grade 9 Orosa Teams classes with your mic and camera off. You choose whether to post in chat.**

### [Download for Windows](https://github.com/purevices/homeroom/releases/latest/download/Homeroom-Orosa-Setup.msi) &nbsp;·&nbsp; [Download for Mac](https://github.com/purevices/homeroom/releases/latest/download/Homeroom-Orosa-Mac.dmg)

Free · Windows 10 or 11 (64-bit) · macOS 14+ on Intel and Apple silicon · [All versions](https://github.com/purevices/homeroom/releases)

<img src="docs/home.jpg" alt="Homeroom on a Wednesday: Math is live, with the rest of the day's classes below" width="820">

</div>

## What it does

- **Joins on time.** It opens each class in Teams when it starts. If Teams ignores Join, Homeroom checks again. It makes up to four scheduled attempts and waits for the lobby or meeting before marking a class opened.
- **Mic and camera off.** It checks both before pressing Join. On Mac it checks again when you get in.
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
2. Open Homeroom. It's signed with the project's own certificate and hasn't been notarized by Apple. If macOS blocks it, [review Apple's instructions](https://support.apple.com/en-us/102445) and only proceed if you trust the download.
3. Open **System Settings → Privacy & Security** and allow Homeroom to control Teams. Without permission, finish joining yourself.
   - On **macOS 27.3 or later**, look for **System & App Protection Override**. If asked, [choose specific apps](https://support.apple.com/en-us/149699) and select **Microsoft Teams** only. **Ask First** waits for you to approve the request. Choose **At Any Time** for Teams if you want unattended joining.
   - On earlier versions, enable **Homeroom** under **Accessibility**. Existing permissions may already work.
4. Turn on **Settings → Start at login** in Homeroom. The bell in the menu bar opens the dashboard.

One download covers Intel and Apple silicon. [Microsoft supports Teams on the three newest macOS versions](https://learn.microsoft.com/en-us/microsoftteams/teams-client-system-requirements#teams-client-for-macos-desktop), currently [15, 26 and 27](https://support.apple.com/en-us/109033). Homeroom can also launch on macOS 14, where the Teams desktop app may no longer work.

> [!NOTE]
> The Mac tests use a stand-in for Teams. Joining and chat still need a trial in real Teams. Use **Teams → Practice run** with a meeting you control. It can join the meeting and never posts in chat.

## Before your first class

- Sign in to the **Teams desktop app** with your school account.
- Leave your computer on, awake and **unlocked** at class time.
- Open the **Teams** page in Homeroom and add the **Homeroom** class link. It's the only one that doesn't come with the installer.

The nine included meeting links are visible to anyone who downloads the installers. The meeting organizer and school manage admission.

When a green **Update** button appears, click it to download the latest version. On Windows the installer runs and reopens Homeroom. On Mac, quit Homeroom from the bell menu, replace the copy in Applications and check its Teams permission again.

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

Powers mix when you use one on what another left behind. Burn something and blow on it for a fire tornado, strike burning buttons for ball lightning, soak buttons and freeze them, or spray water before lightning so it chains. There are 18 combos to find.

Each power has its own sound. Hold to hear it build, then release when the ring fills. Use the speaker in the top bar to mute everything. In **Settings → Sound**, adjust **Interface** and **Powers** separately or click **Preview sounds** to hear each power in turn.

## Help

**It didn't join my class.** Check that your computer was on and unlocked, that the class has a link on the **Teams** page, and that **Auto-join** is on. On a Mac, check the Teams permission. It can still join up to 15 minutes after class starts.

**How do I check Mac permissions?** Open Teams, then choose **Save Teams diagnostic…** from the bell menu. The text file reports versions, access and recognized controls. It excludes names, chat text and links. Review it before sharing.

**It joined but didn't type anything.** Check that **Messages** is on **Auto-send**. It skips practice runs and existing drafts. On Mac, it also skips chat if it can't verify the mic and camera after admission.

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
powershell -NoProfile -ExecutionPolicy Bypass -File .\build-homeroom-automatic-msi.ps1 -Version 2.7.1 -AppFolder 'dist/Homeroom Automatic (Rust)'
```

**Mac:** see [mac/README.md](mac/README.md).

The Windows app is Rust (`host/src/`), the Mac app is Swift (`mac/`), and both show the same React and TypeScript dashboard (`Homeroom/src/automatic/`). `src/` is the original C# version, kept for reference.

</details>

---

<div align="center">

## Contributors

[purevices](https://github.com/purevices) created Homeroom for Grade 9 Orosa.

[OpenAI Codex](https://openai.com/codex/) contributed sound design, implementation and tests.

The sounds are real recordings shared on Freesound: [sound credits](Homeroom/src/automatic/audio/CREDITS.md).

</div>
