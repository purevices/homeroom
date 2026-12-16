# Homeroom for Mac

A menu-bar app in Swift and AppKit around the same dashboard as Windows. One universal build runs on Intel and Apple silicon Macs with macOS 12 or later.

- `Sources/HomeroomCore/`: timetable, retries, preferences, chat lines and Teams wording, with no UI.
- `Sources/Homeroom/TeamsAutomation.swift`: presses Join with mic and camera off, follows the meeting and posts the chat line, through macOS Accessibility. Without that permission the app only opens the meeting in Teams.
- `Tests/FakeTeams/`: a stand-in for Teams. CI joins it and posts in it on three Macs.

Build on a Mac with Xcode 15 or later, after `npm ci` in `Homeroom/`:

```sh
mac/scripts/build-macos.sh --version 2.2.0                          # a universal DMG in dist/releases
mac/scripts/build-macos.sh --version 2.2.0 --include-meeting-links  # with dist/meeting-links.local.json inside
```

Or run the **Build macOS installers** workflow on GitHub. It takes the links from the `MEETING_LINKS_JSON` secret.

The build is signed ad hoc, not notarized, so macOS asks for the Accessibility permission again after an update. Pass `--sign` and `--notarize-profile` if you have an Apple Developer ID.

Settings are in `~/Library/Application Support/Classbell`, logs in `~/Library/Logs/Classbell`.
