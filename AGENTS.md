# Homeroom Orosa

Tray app for Grade 9 Orosa students (Qatar). At each class time it joins the Teams meeting with mic and camera off and can post a short attendance line in the chat (off by default). Windows host is Rust (`host/`), Mac host is Swift (`mac/`), and the dashboard is React in a webview (`Homeroom/src/automatic/`). Between classes the dashboard has animated themes and "powers" (fire, water, ice…) that wreck its own buttons.

A sister repo, `purevices/homeroom-lite` (local `../homeroom-lite`), is the Windows-only edition that never writes in chat.

## Commands

From `Homeroom/`:

- Typecheck: `npx tsc --noEmit -p .`
- Tests: `npx vitest run`; one file: `npx vitest run src/automatic/scenes/burn.test.ts`
- Lint: `npx eslint src/automatic`
- Format: `npx prettier --write <files you touched>` (100 columns)
- After adding or renaming a CSS module class: `node dev/css-types.mjs`
- Dashboard screenshots with a fake host: `node dev/shoot.mjs <out folder>`
- Rebuild the sound bank: `node dev/sounds.mjs <raw folder>` (needs ffmpeg; also rewrites `audio/clips.ts`)

From the repo root:

- Windows app: `powershell -NoProfile -ExecutionPolicy Bypass -File .\build-homeroom-rust.ps1 -OutputFolder 'homeroom-build/<name>'` (runs `--self-test` itself)
- Then: `dist/homeroom-build/<name>/Homeroom.exe --verify-desktop <report file>`; it must exit 0
- Installer: `build-homeroom-automatic-msi.ps1 -Version <v> -AppFolder 'dist/homeroom-build/<name>' -IncludeMeetingLinks`
- Mac: CI only, `gh workflow run build-macos.yml -f version=<v> -f arch=universal -f release=true`

## Gotchas

- `shoot.mjs` uses headless Edge with software rendering, so it only shows the 2D fallback of the powers. To see the GPU look or time performance, use installed Chrome off-screen with a temp profile, or the real app.
- Powers draw with WebGL2 (`scenes/PowerGpu.ts`); the old 2D canvas is the fallback when WebGL2 or float textures are missing. A visual change to one usually needs the same change in the other.
- `Homeroom/src/automatic/scenes/`, `audio/` and `Homeroom/dev/sounds.mjs` must stay the same text in both repos. Copy changes across and check with `diff -rq --strip-trailing-cr`.
- `host/Cargo.lock` uses CRLF line endings, so exact-string edits fail. Edit it with a regex that allows `\r?\n`.
- The version number lives in 8 files: `Homeroom/src/automatic/update.ts`, `host/Cargo.toml`, `host/Cargo.lock`, `README.md`, `.github/workflows/build-macos.yml`, `mac/README.md`, `mac/Resources/Info.plist`, `mac/scripts/build-macos.sh` (2 spots).
- `bank.mp3` is inlined into the bundle as base64; a test fails if it passes 2.5 MB.
- Settings and logs live in `%LOCALAPPDATA%\Classbell\` (not "Homeroom"). `logs\classbell.log` is the first place to look when joining fails.
- A copy of the app started with Start-Process or WMI dies when the agent session ends. To open it for the user, launch through File Explorer: `Shell.Application`, open the folder, `ParseName('Homeroom.exe').InvokeVerb('open')`, then close the folder window.
- No Python on this machine. Write helper scripts in Node.
- `src/*.cs` is the old C# host, kept for reference only. The block in `Homeroom/AGENTS.md` is managed by Lovable; leave it as is.

## Boundaries

Always:

- Keep chat auto-send off on the user's own setup. Test chat code with Practice runs, which never post.
- Use only CC0 sounds, and add each one to `audio/CREDITS.md`.
- Keep effects at 60 fps, lightning under 3 flashes a second with no full-window flash, and calm mode showing end states only.
- Commit as `git -c user.name=purevices -c user.email=248665083+purevices@users.noreply.github.com commit …`, ending the message with a `Co-Authored-By:` line for each AI that did the work.

Ask first:

- Any commit, push, release or tag. The user says "ship it" when they want one.
- Any UI change they didn't ask for. Effects work stays inside `scenes/` and `audio/`.
- Any new dependency.
- Restarting the user's running copy within 15 minutes of a class start (07:00, 08:00, 09:10, 10:10, 11:10, 12:40, 13:40 Qatar time).

Don't:

- Commit `meeting-links.local.json`; installers get the links through `-IncludeMeetingLinks`.
- Put personal info in web requests; use generic names.
- Edit `Homeroom/src/components/liquid-glass/` (vendored) or `Homeroom/src/components/classbell/` (manual edition); extend a component in `components/hr/` instead.
- Change Windows or Edge policies.

## Pointers

- UI work: read `CLAUDE.md` (design system, tokens, Avoid list) and `Homeroom/src/components/hr/README.md` first.
- Joining: `host/src/teams.rs` (UI Automation) and `host/src/policy.rs` (timing, retries).
- Chat line: `host/src/generator.rs`; keep `Homeroom.exe --self-test` passing.
- Dashboard to host messages: handled in `host/src/main.rs`; the fake host for dev is `Homeroom/dev/mock-webview.ts`.

## Done means

- `tsc`, `vitest` and `eslint` pass, and touched files are formatted.
- For host or UI changes: the Windows build passes `--self-test`, `--verify-desktop` exits 0, and Home fits 1240 × 940 without scrolling.
- Shared folders match the Lite repo.
