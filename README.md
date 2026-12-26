# Retile

A menu bar tiling window manager for macOS 14 and later.

- **Automatic tiling.** A new window splits the tile of the window you were using. Closing one gives its space back.
- **Free windows.** Windows are resized to fit, never held in place. Move or resize one and it stays there until its own tile changes or you retile.
- **Retile Active Space** (`⌃⌥⌘T`) puts every window back in a tile. Drag a window onto another tile first and they swap.
- **Window actions.** Rectangle's halves, corners, thirds, maximize, resize, center and restore, with its shortcuts. They
  move the current window without touching its tile, so retiling brings it back.
- **Focus** (right `⌘F`) centers the current window on a black background and hides the rest. Its size suits the display it is on, unless you pick
  your own or have it fill the screen. Press it again to put everything back. Settings has both options, and a choice of key.
  The animation shows the real window if you allow Screen Recording there, or its app icon if you don't.
- **Dimming.** Optionally darkens every window except the one you're using, by as much as you like.
- **Workspaces.** `⌃⌥⌘S` saves the windows on the current space. `⌃⌥⌘1`–`9` reload them, opening
  the apps and windows that are missing from the space you're on.
- **Editable by agents.** Windows, workspaces and settings are plain files in `~/.config/retile`, applied as soon as
  they are saved. Retile writes an `AGENTS.md` there that explains them, and `error.txt` when an edit has a mistake.
- **Panel.** The menu bar panel shows your windows in miniature. Point at an action to preview it, or click a window to
  switch to it. The gear has Settings and Replay Guide.

## Build

    ./scripts/build.sh          # build/Retile.app
    ditto build/Retile.app /Applications/Retile.app
    swift test                  # layout and workspace logic

A short guide opens on first launch and asks for Accessibility access.

Local builds are ad-hoc signed with a fixed identifier so the permission survives rebuilds. Any app claiming
that identifier would share it, so sign with a Developer ID before distributing.

## Trying changes safely

    ./scripts/build.sh debug
    RETILE_ONLY=local.retile-fixture RETILE_DATA=/tmp/retile build/Retile.app/Contents/MacOS/Retile

Debug builds also accept `RETILE_DEFAULTS` (a separate settings domain), `RETILE_DARK=1`, `RETILE_SCREEN=1512x982`
(draws Settings for another display), and `RETILE_ACCESS_FILE`
(acts as if access is off until that file exists). `RETILE_ONLY` limits a debug build to apps whose bundle ID starts with it, such as the test windows in `build/Fixture.app`. Commands are listed in
`Sources/Fixture/main.swift`.

## Code

- `Sources/TileCore`: the BSP tree, window reconciliation, workspace matching and the file formats. Pure and tested.
- `Sources/Retile`: `Tiler` decides what moves, `WindowSystem` moves it, `SharedFolder` syncs the files agents
  edit, `Panel` and `Guide` are
  the interface, and `AppDelegate` connects them.
- `Resources/AppIcon.icon`: the app icon. Opens in Icon Composer.
