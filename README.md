# Lasting Damage

**Your car stays damaged until you get it repaired.**

A single-player mod for GTA VI on PC.

<!-- Screenshots go here -->

In the base game, loading a save, dying or getting arrested hands your car back as new. With this mod, it comes back the way you left it.

## Features

- Keeps the engine, body, tyres, windows and torn-off doors.
- Dents come back too. They are not the exact same ones: the mod makes new ones around the car, more of them the worse the body was.
- A paid repair clears everything.
- The engine always keeps enough health to reach a garage.

## Requirements

- GTA VI **1.0.2.1**. Other versions are not supported.
- [VISE](https://github.com/letilav0/VISE). Developed with 0.9.5.
- Linux with **PengVIn**. For Windows, see below.

## Install

### Linux (PengVIn)

1. Download `lasting-damage-0.2.9-pengvin.zip` from the **Releases** page.
2. Extract the `degats` folder into PengVIn's `mods` folder, usually `~/.local/share/PengVIn/mods`.
3. Turn on VISE and Lasting Damage in PengVIn, then restart the game.

### Windows

**Experimental: not tested yet.** The mod is made of VISE scripts only, and VISE runs on Windows, so it should work.

1. Download `lasting-damage-0.2.9-vise-scripts.zip` from the **Releases** page.
2. Extract it into the folder that already holds VISE's `scripts` folder, and let the folders merge.

If you try it, please open an issue to say how it went.

## Settings

Settings are at the top of the scripts. The names and comments in the code are in French.

- `degats/scripts/lib/degats_bosses.luau`: `FORCE`, `SOUPLESSE` and `FOIS` control how strong the dents are.

## Known limits

- Beta. The dents are the part still being tuned: the hood may look cleaner than the rest of the car.
- Dents are put back during the black loading screen, which can last a moment longer.

## Build from source

`./build.sh` compiles the small native module with any C compiler and puts the archives in `dist/`.

## Credits

- PengVIn (GPL-3.0): `pengvin_mod.h`, the mod interface
- [VISE](https://github.com/letilav0/VISE) by letilav0 (MIT): the script engine this mod runs on

Made with the help of Claude.

## Licence

[GPL-3.0-or-later](LICENSE).

This is an unofficial fan project, not affiliated with Rockstar Games or Take-Two Interactive. It contains no game files.
