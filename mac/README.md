# Homeroom for Mac

The Swift menu-bar app hosts the shared React dashboard in WebKit. The universal DMG runs on Intel and Apple silicon with macOS 14 or newer. See [Mac setup and permissions](../README.md#install-on-mac) for the narrower Teams desktop requirements.

## Build

Use Xcode 15 or newer and Node.js on a Mac. From the repository root run

```sh
(cd Homeroom && npm ci)
bash mac/scripts/build-macos.sh --version 2.5.1 --with-test-fixture
```

The default build is ad hoc and leaves out local links. Add `--include-meeting-links` to include the configuration from `dist/`. Anyone with the resulting image can read it. For Apple distribution use `--sign` and `--notarize-profile` with your Developer ID.

The **Build macOS installers** workflow checks the version against the dashboard. Its **release** option uses the Orosa link configuration and the project's self-signed identity in a temporary keychain. The app checks its designated requirement when building. A stable certificate can help macOS recognize updates. Permissions may still need to be granted again.

## Verification

The packaged self-test checks scheduling, retry decisions, media checks, storage and chat rules. The CI fixture runs outside the app bundle and exercises an ignored Join press, a lobby, admission, draft-only chat and an occupied editor. No real Teams account is used. Only distribute the DMG and its checksum.

```sh
/Applications/Homeroom.app/Contents/MacOS/Homeroom --self-test
/Applications/Homeroom.app/Contents/MacOS/Homeroom --teams-diagnostic
```

The diagnostic reads the running Teams app without changing its UI or sending a message. **Save Teams diagnostic…** in the bell menu saves the same information. For a live trial, use **Practice run** with your own test meeting. It can join but never posts.

Settings are in `~/Library/Application Support/Classbell`. Logs are in `~/Library/Logs/Classbell`.
