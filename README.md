# Game Shelf

A Game Boy, Game Boy Color, Game Boy Advance and Nintendo DS emulator for iPhone and Android phones. It copies games from any GitHub repo you add in the app and has the cheats built in. The engines are [mGBA](https://github.com/mgba-emu/mgba) 0.10.5 and [melonDS](https://github.com/melonDS-emu/melonDS) 1.1.

**No games live in this repo.** Keep them in a separate private repo, and only use games you own.

## Install on Android
Open [GameShelf.apk](https://github.com/elvinea/Elvin-Emulator/releases/download/android/GameShelf.apk) on the phone and allow the install when asked. New builds install over the old one and keep your games and saves. Uninstalling deletes them.

## Install on iPhone
1. Download [GameShelf.ipa](https://github.com/elvinea/Elvin-Emulator/releases/download/iphone/GameShelf.ipa) on your PC.
2. Install it with Sideloadly.

## Copy your games
1. Upload `.zip`, `.gba`, `.gb`, `.gbc` or `.nds` files to a private repo of yours. The website takes 25 MB per file. For anything bigger, go to **Releases > Draft a new release**, attach the games there (up to 2 GB each) and publish it. The app finds both. `.sav` and mGBA `.cheats` files with the same name as the game are copied too, unless the phone already has its own.
2. On GitHub: Settings > Developer settings > Personal access tokens > Fine-grained tokens. Choose only that repo, with **Contents: Read-only**.
3. In the app: **+** > **Copy from a repo**, paste the repo link and the key, **Add repo**.

No repo is built into the app. Games are copied onto the phone, so they keep working if you delete the repo later.

### From a link or your phone
**+** > **Download from a link** takes a direct https link to a `.zip`, `.gba`, `.gb`, `.gbc` or `.nds` file, including Dropbox, Google Drive and GitHub share links. Only download games you own or that are free to share. **Add from Files** (or **Add from this phone**) takes files you already have.

## Link two games
Open a game, tap **Link up**, then pick another game on the same phone, or **Host** on one phone and **Join** on the other. For GB, GBC and GBA, each phone runs both games in step and only swaps key presses, so a slow connection can't break the link. Both phones need a copy of both games. It works between iPhone and Android over the same Wi-Fi or a hotspot, or over Bluetooth. DS wireless is experimental: it passes the game's own packets across and needs a fast connection.

Saves are only written once both phones have got past them, and a save under way when the connection drops is played out on both.

### R4 cheat lists
In a DS game: Cheats, then Codes from the web, then **Choose usrcheat.dat**. The app keeps the file and shows the codes for the exact version of each game.

### The Pokémon bank
Tap the box on the shelf. Pick a game, tap a Pokémon, and move it to the bank or straight into another game. It reads the saves of every main game from Red and Blue to Black 2 and White 2 (not the Japanese or Korean ones).

- **Moving and sorting:** tap the hand, pick as many as you like, go to any box or game, and tap a space. The arrows button sorts one box or every box by number, name, level, generation or type. Tap a box's name to see them all and name the bank's own.
- Pictures aren't part of the app. Each is downloaded from [PokeAPI's collection](https://github.com/PokeAPI/sprites) the first time it's on screen and kept on the phone. They belong to The Pokémon Company.
- Pokémon move within a generation, or one generation up or down at a time. The app says what they'd lose or gain first.
- Gen 1 to 2, 3 to 4 and 4 to 5 follow the real games' rules, except that Pokémon keep HM moves. Gen 2 to 3, and coming back down from Gen 3, 4 or 5, never existed, so those rules are the app's own.
- **Evolve** does trade evolutions, including ones that need an item.
- **Event list** has real giveaways from Gen 1 to 5. Picking one downloads it from [Project Pokémon's events gallery](https://github.com/projectpokemon/EventsGallery). Gen 4 and 5 cards go into the game's own Mystery Gift, to collect and delete there. `Tests/bank/events.py` makes the list.
- **Events** also takes Wonder Cards (.pcd, .pgt, .pgf) and single Pokémon files (.pk1 to .pk5), and gives the Gen 3 ferry tickets and Crystal's GS Ball. It can also open a whole save file full of event Pokémon as its own place in the bank.
- **Pokédex** shows all 649 up to Gen 5: which you have, where they are, which are missing and how each one evolves.
- Every save is copied before it changes. Changed games that store Pokémon differently are refused.
- **Practise with pretend saves** is a safe place to try it.

### Over the internet
Tap **Host online** and send the link. Your friend taps it (or copies it, then **Link up**, **Join with a link**), picks their game, and the two phones connect straight to each other. There's no server. If a router gets in the way, the app gives them a link to send back.

- Whoever hosts should be on home Wi-Fi. Mobile data at both ends usually can't connect.
- The link holds your internet address and a one-time key, so only send it to the person you're playing with. It works once and stops when you leave the screen. Everything sent is encrypted.
- To find its own address, the app asks Cloudflare's or Google's free public STUN service. It sends them nothing about you or your games.
- Tapping a link needs GitHub Pages on for this repo (Settings, Pages, branch `main`, folder `/docs`). Without it, copy and paste works.
- Cheats are off whenever two games are linked.

## Saves
**Back up** on a game's page gives you its `.sav`, or a zip with its save states and cheats too. **Restore** takes either, from a file or a link, and keeps the old one so you can go back. **Settings** has one zip for everything.

## Controllers
A and B match. For GBA, X is also B and Y is Start. For DS, X and Y match and the left trigger is Start. View/Options is Select, L and R match, and holding the right trigger fast-forwards. The Menu button opens the game menu.

## What's where
| Folder | What it is |
|---|---|
| `App` | The iPhone app (SwiftUI) |
| `Android` | The Android app (Kotlin, Compose) |
| `App/Resources` | Cheat library and its code |
| `Core/bridge` | The small C layer between the apps and mGBA |
| `Core/quickjs` | [quickjs-ng](https://github.com/quickjs-ng/quickjs) 0.9.0, runs the cheat library on Android (MIT) |
| `Core/melonds` | melonDS source, unchanged and trimmed to what's needed (GPL 3) |
| `Core/mgba` | mGBA source, unchanged and trimmed to what's needed (MPL 2.0) |
| `Tests/engine/run.sh` | Engine checks, using a tiny original test program |
| `Tests/ds/run.sh` | DS engine checks, using a tiny original DS program |
| `Tests/link/routers.py` | Two phones behind pretend home routers and mobile networks (Linux only) |
| `docs` | The page an invite link opens |
| `Tests/bank/run.sh` | Checks the bank against PKHeX (needs .NET 10 and a built PKHeX.Core) |
| `Tests/link/run.sh` | Link cable, two-phone and DS wireless checks |
| `Tests/cheats/run.sh` | Loads every bundled cheat into the engine |
| `tools` | Rebuilds the cheat library |

Lettering: [Chakra Petch](https://fonts.google.com/specimen/Chakra+Petch) (OFL). Cheat sources: addresses from the [pret](https://github.com/pret) projects' symbol maps, and codes from the [libretro database](https://github.com/libretro/libretro-database).

## Licence
GPL 3, because the DS engine is. See `LICENSE`. The mGBA parts are MPL 2.0 and QuickJS is MIT.
