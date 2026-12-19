# Fogbound

A 3D asymmetric horror survival game in the style of Dead by Daylight, made by eternal (with Claude).

Repair generators, loop the killer with pallets and windows, hide in lockers, open chests, pick perks, and escape through the exit gates, with 3 bot teammates, 6 maps and 3 killer difficulties.

## Fogbound (Godot) — multiplayer

The Godot version (`godot/`) is the new main version. Download it from **Releases** (latest `godot-build-N`).

**Play together (up to 5 players):** one player clicks **HOST GAME**, everyone else types the host's IP and clicks **JOIN**.
The host picks the killer: the **AI killer**, or one of the players. Then **START MATCH**.

Connecting over the internet: everyone installs the same free VPN app (**Tailscale** or **Radmin VPN**) and joins with the host's VPN IP.
Or the host forwards **UDP port 24565** on their router and shares their public IP.

Killer controls: WASD · left click lunge · Space pick up / break pallet / vault window · E hook.

## Download the browser version (Windows)

1. Open the **Actions** tab, click the latest **Build Windows exe** run, and download **Fogbound-windows** from Artifacts.
2. Unzip it. `Fogbound-x.y.z-portable.exe` runs without installing; `Fogbound-x.y.z-setup.exe` installs it.
3. Windows may warn that the app is unrecognized (it isn't code-signed): click **More info → Run anyway**.

Pushing a tag like `v1.0.1` also attaches the exe files to a GitHub Release.

## Updates

The app loads the live version from GitHub Pages whenever you're online, so it updates itself; offline it uses the copy built into the app.
Play in the browser: https://hahayesthegoat-cmyk.github.io/use-this-poopy-claude-fogbound/

## Controls

| Key | Action |
| --- | --- |
| WASD | Walk |
| Shift | Sprint (leaves scratch marks) |
| C | Crouch |
| Mouse | Look (click to lock) |
| E | Repair / open chest / open gate; tap for active perk |
| Space | Skill checks, drop pallet, vault |
| R / right mouse | Use item |
| H | Healing Instinct |
| F | Hide in / leave a locker |
| V | Let the bot play / take over |
| T | Talk to the bot |
| ` | Admin panel |
| F11 | Fullscreen (desktop app) |

## Run from source

```
npm install
npm start          # play in a window
npm run dist       # build the exe (on Windows)
```

## Notes

- The desktop version works offline. The Claude-powered features (real Claude replies when you coach the bot, voice input and spoken replies) only work in the claude.ai version; offline the bot understands keyword tips.
- 3D engine: [three.js](https://threejs.org) r128 (MIT license), bundled in `game/lib`.
- Fogbound is a fan-made game inspired by Dead by Daylight. It is not affiliated with Behaviour Interactive.
