# Lasting Damage

**Your car stays damaged until you get it repaired.**

A single-player mod for GTA VI on PC.

<!-- Screenshots go here -->

> **Work in progress.** It is playable, but some things are not solved yet. See [Still to fix](#still-to-fix).

In the base game, loading a save, dying or getting arrested hands your car back as new. With this mod, it comes back the way you left it.

## Features

- Keeps the engine, body, tyres, windows and torn-off doors.
- Dents come back too. They are not the exact same ones: the mod makes new ones around the car, more of them the worse the body was.
- A paid repair clears everything.
- The engine always keeps enough health to reach a garage.

## New in 0.2.11

- Motorcycles, quads and bicycles no longer get dents put back: they were light enough to be thrown into the air. The rest of their damage still comes back.
- With two cars close to each other, the second one is no longer hit again and again.

## Requirements

- GTA VI **1.0.2.1**. Other versions are not supported.
- [VISE](https://github.com/letilav0/VISE) **0.9.5 or newer**. Developed with a lightly modified 0.9.5. Everything the mod asks of VISE also exists in 1.3.0, the latest version, but it has not been tested with it in the game.
- Linux with **PengVIn**. For Windows, see below.

## Install

### Linux (PengVIn)

1. Download `lasting-damage-0.2.11-pengvin.zip` from the **Releases** page.
2. Extract the `degats` folder into PengVIn's `mods` folder, usually `~/.local/share/PengVIn/mods`.
3. Turn on VISE and Lasting Damage in PengVIn, then restart the game.

### Windows

**Experimental: not tested yet.** The mod is made of VISE scripts only, and VISE runs on Windows, so it should work.

1. Download `lasting-damage-0.2.11-vise-scripts.zip` from the **Releases** page.
2. Extract it into the folder that already holds VISE's `scripts` folder, and let the folders merge.

If you try it, please open an issue to say how it went.

## Settings

Settings are at the top of the scripts. The names and comments in the code are in French.

- `degats/scripts/lib/degats_bosses.luau`: `FORCE`, `SOUPLESSE` and `FOIS` control how strong the dents are.

## Still to fix

- The hood often comes back too clean, even when the fenders are clearly dented.
- Dents after dying have been checked less than dents after loading or an arrest.

If you solve one of these, a pull request is very welcome.

## Known limits

- Dents are put back during the black loading screen, which can last a moment longer.

## Build from source

`./build.sh` compiles the small native module with any C compiler and puts the archives in `dist/`.

## Make it yours

Fork it, take it apart, fix what bothers you, or use it as the starting point for your own mod. You do not need to ask. The licence only asks that you keep the credits and share your version's source under the same terms.

## Credits

- PengVIn (GPL-3.0): `pengvin_mod.h`, the mod interface
- [VISE](https://github.com/letilav0/VISE) by letilav0 (MIT): the script engine this mod runs on

Vibe-coded with Claude, tested in the game by hand.

## Licence

[GPL-3.0-or-later](LICENSE).

This is an unofficial fan project, not affiliated with Rockstar Games or Take-Two Interactive. It contains no game files.
