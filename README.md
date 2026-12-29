<p align="center">
  <img src="docs/images/app-icon.png" alt="Retile app icon" width="112">
</p>

<h1 align="center">Retile</h1>

<p align="center">
  <strong>Every window lined up with one shortcut.</strong><br>
  A tiling window manager for macOS that never locks your windows in place.
</p>

<p align="center">
  <a href="#install"><strong>Install Retile</strong></a><br>
  <sub>macOS 14 or later · 4 MB · no account · works offline</sub>
</p>

<p align="center">
  <img src="docs/images/demo.gif" alt="Four overlapping windows snap into tiles. One window moves to the center on black, then everything comes back. Two saved workspaces rearrange all four windows at once" width="900">
</p>

<p align="center">
  <img src="docs/images/badge-platform.svg" alt="macOS 14 and later">
  <img src="docs/images/badge-swift.svg" alt="Swift">
  <img src="docs/images/badge-dependencies.svg" alt="No dependencies">
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#the-app">See the app</a> ·
  <a href="#shortcuts">Shortcuts</a> ·
  <a href="#agents">Agents</a> ·
  <a href="#development">Development</a>
</p>

Most tiling window managers take over: every window gets a slot, and it stays there. Retile tiles when you ask,
then lets go. Drag things around, resize them, pile them up, and press one shortcut when you want order back.

| Tile when you want | Focus on one thing | Switch whole setups |
| --- | --- | --- |
| Right ⌘T puts every window in a tile. Nothing moves until you press it. | Right ⌘F centers one window on black and hides the rest. Press it again, or switch to another app, and everything is back. | Save a layout once, then bring back every app and window in it with one shortcut. |

## The app

<p align="center">
  <img src="docs/images/panel.png" alt="Retile's menu bar panel: a miniature of the screen, the Retile button with five ways to tile, the Focus and Scratch Screen buttons, a grid of window moves, and two saved workspaces" width="374">
  &nbsp;&nbsp;
  <img src="docs/images/settings.png" alt="Retile's settings: the Focus style, size and shortcut, the apps on the scratch screen, the gap between windows, dimming, and opening at login" width="374">
</p>

Retile lives in the menu bar. Its panel shows your windows in miniature. Point at an action to see what it will do, click
a window to jump to it, or drag one onto another and the two trade places on screen.

- **Tiling.** Windows share the whole screen, with a gap you choose. Drop a window on another one's tile before you
  retile and the two swap.
- **Five ways to tile.** Split, grid, columns, or one main window on the left or in the center with the rest beside it.
  Point at one in the panel to see your own windows in it, click to use it, and the shortcut sticks with it.
- **Focus.** The window glides to the center at a comfortable size for your display. Pick your own size, or fill the screen.
- **Scratch screen.** An overlay for apps you only dip into, like music and mail. It comes up over whatever you're doing, on
  any space, already tiled. Press the shortcut again, click outside or switch apps, and it's gone.
- **Workspaces.** Reloading one opens the apps that aren't running and any windows missing from the space you're on,
  then puts everything in place.
- **Window moves.** Halves, corners, thirds, maximize, center and more, with the same shortcuts as Rectangle. Moving a
  window doesn't lose its tile, so retiling brings it back.
- **Dimming.** Darkens every window except the one you're using, by as much as you like.

## Install

You need Xcode 26 or later.

```sh
git clone https://github.com/csergiu/retile.git
cd retile
./scripts/build.sh
ditto build/Retile.app /Applications/Retile.app
open /Applications/Retile.app
```

A one-minute guide opens the first time and walks you through the rest.

| Permission | What it's for |
| --- | --- |
| Accessibility | Moving and resizing windows. |
| Screen Recording (optional) | Showing the real window in the Focus animation. Without it, you see the app's icon. |

Retile has no network code. Your windows, layouts and settings stay on your Mac.

## Shortcuts

| Action | Shortcut |
| --- | --- |
| Retile the space you're on | Right ⌘T |
| Focus on and off | Right ⌘F |
| Show or hide the scratch screen | Right ⌘S |
| Save a workspace | ⌃⌥⌘S |
| Reload workspaces 1 to 9 | ⌃⌥⌘1 to ⌃⌥⌘9 |
| Left, right, top or bottom half | ⌥⌘← · ⌥⌘→ · ⌥⌘↑ · ⌥⌘↓ |
| Top left, top right, bottom left, bottom right | ⌃⌥U · ⌃⌥I · ⌃⌥J · ⌃⌥K |
| First, center or last third | ⌃⌥D · ⌃⌥F · ⌃⌥G |
| First or last two thirds | ⌃⌥E · ⌃⌥T |
| Maximize, or full height only | ⌥⌘Return · ⌃⌥⇧↑ |
| Smaller, larger | ⌃⌥- · ⌃⌥= |
| Center, restore | ⌃⌥C · ⌃⌥⌫ |

Right ⌘ shortcuts leave the left ⌘ key alone, so ⌘S on that side still saves. Change any of them in `~/.config/retile/config.json`. The Focus key is in Settings too.

## Agents

Everything in Retile is a plain JSON file, so any agent that can edit files can run your desktop. Ask for *"make my
editor the big one"* or *"save this as my writing setup"*, and Retile applies the change as soon as the file is saved.

| In `~/.config/retile` | What's in it |
| --- | --- |
| `layout.json` | The windows on screen now. Edit it to rearrange them. |
| `workspaces.json` | Your saved workspaces. |
| `config.json` | Settings and shortcuts. |
| `AGENTS.md` | Instructions for your agent, written by Retile to match the version you're running. |

A layout is a tree. In `[1, [2, 3]]`, window 1 gets half the screen, and windows 2 and 3 share the other half. If an
edit has a mistake, Retile leaves your windows alone and explains the problem in `error.txt`.

## Development

```sh
swift test                  # layout, workspaces and file formats
./scripts/build.sh debug    # also builds Fixture.app, a set of throwaway test windows
```

To try changes without touching your real windows, quit Retile and limit a debug build to the test windows:

```sh
RETILE_ONLY=local.retile-fixture RETILE_DATA=/tmp/retile build/Retile.app/Contents/MacOS/Retile
```

<details>
<summary>More options for debug builds</summary>

| Variable | What it does |
| --- | --- |
| `RETILE_ONLY` | Only manages apps whose bundle ID starts with this. |
| `RETILE_DATA` | Uses this folder instead of `~/.config/retile`. |
| `RETILE_DEFAULTS` | Keeps preferences in a separate domain. |
| `RETILE_DARK=1` | Uses dark mode. |
| `RETILE_SCREEN=1512x982` | Draws Settings for another display. |
| `RETILE_ACCESS_FILE` | Acts as if Accessibility access is off until this file exists. |
| `RETILE_NO_PICTURES=1` | Acts as if Screen Recording access is off. |

`Fixture.app` takes commands on standard input. They're listed at the top of `Sources/Fixture/main.swift`.

</details>

Local builds are ad-hoc signed with a fixed identifier, so macOS keeps the Accessibility permission between builds.
Sign with a Developer ID before you distribute the app.

| Path | What's there |
| --- | --- |
| `Sources/TileCore` | The tiling tree and styles, workspace matching and file formats. No window access, and unit tested. |
| `Sources/Retile` | The app. `Tiler` decides what moves, `WindowSystem` moves it, and `SharedFolder` syncs the files. |
| `Sources/Fixture` | The test windows. |
| `Resources` | The app icon, which opens in Icon Composer, and `Info.plist`. |
