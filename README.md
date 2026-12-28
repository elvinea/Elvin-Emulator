# Elvin Emulator

A Game Boy Advance, Game Boy and Game Boy Color emulator for iPhone and Android phones. It copies games from any GitHub repo you add in the app and has the cheats built in. The engine is [mGBA](https://github.com/mgba-emu/mgba) 0.10.5.

**No games live in this repo.** Keep them in a separate private repo, and only use games you own.

## Install on Android
Open [ElvinEmulator.apk](https://github.com/elvinea/Elvin-Emulator/releases/download/android/ElvinEmulator.apk) on the phone and allow the install when asked. New builds install over the old one and keep your games and saves. Uninstalling deletes them.

## Install on iPhone
1. Download [ElvinEmulator.ipa](https://github.com/elvinea/Elvin-Emulator/releases/download/iphone/ElvinEmulator.ipa) on your PC.
2. Install it with Sideloadly.

## Copy your games
1. Upload `.zip`, `.gba`, `.gb` or `.gbc` files to a private repo of yours. `.sav` and mGBA `.cheats` files with the same name as the game are copied too, unless the phone already has its own.
2. On GitHub: Settings > Developer settings > Personal access tokens > Fine-grained tokens. Choose only that repo, with **Contents: Read-only**.
3. In the app: **+** > **Copy from a repo**, paste the repo link and the key, **Add repo**.

No repo is built into the app. Games are copied onto the phone, so they keep working if you delete the repo later.

## Controllers
A and B match, X is also B, Y is Start, View/Options is Select, L and R match, and holding the right trigger fast-forwards. The Menu button opens the game menu.

## What's where
| Folder | What it is |
|---|---|
| `App` | The iPhone app (SwiftUI) |
| `Android` | The Android app (Kotlin, Compose) |
| `App/Resources` | Cheat library and its code |
| `Core/bridge` | The small C layer between the apps and mGBA |
| `Core/quickjs` | [quickjs-ng](https://github.com/quickjs-ng/quickjs) 0.9.0, runs the cheat library on Android (MIT) |
| `Core/mgba` | mGBA source, unchanged and trimmed to what's needed (MPL 2.0) |
| `Tests/engine/run.sh` | Engine checks, using a tiny original test program |
| `Tests/cheats/run.sh` | Loads every bundled cheat into the engine |
| `tools` | Rebuilds the cheat library |

Cheat sources: addresses from the [pret](https://github.com/pret) projects' symbol maps, and codes from the [libretro database](https://github.com/libretro/libretro-database).
