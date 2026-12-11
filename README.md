# PinDock

Keeps the macOS Dock on one display.

macOS moves the Dock to whichever display you push the pointer against the
bottom edge of. PinDock is a small menu bar app that stops this: on every
display except the one you choose, the pointer can't reach the bottom edge,
so the Dock never gets the "move here" gesture.

## How it works

PinDock watches mouse movement through an event tap. When the pointer comes
within 60 pixels of the bottom edge of a display that isn't the Dock's,
PinDock takes over the cursor: it detaches the cursor from the mouse and
moves it itself, following the mouse but never letting it closer than a
couple of pixels to the edge. Because macOS no longer moves the cursor there,
it never touches the bottom row the Dock reacts to. Moving back up, or onto
the Dock's display, hands the cursor back to the mouse.

A bottom edge that borders another display below is left alone, so you can
still move between stacked screens.

## Requirements

- macOS 11 or later
- Xcode Command Line Tools, to build (`xcode-select --install`)
- Accessibility permission, to watch and steer the pointer

## Build and install

```sh
./build.sh
```

This creates `PinDock.app` in the project folder. Then:

1. Move `PinDock.app` to `/Applications`.
2. Open it. A Dock icon appears in the menu bar.
3. Allow PinDock under System Settings → Privacy & Security → Accessibility.

Each build gets a new ad-hoc signature, so after rebuilding: quit PinDock,
replace the copy in `/Applications`, and allow it under Accessibility again
(remove the old PinDock entry first if it's still listed).

## Usage

Click the menu bar icon to:

- **Pin Dock**: turn pinning on or off.
- **Keep Dock on**: choose the display the Dock stays on. The built-in
  display is the default.
- **Open at Login**: start PinDock automatically (macOS 13 or later).
- **Grant Accessibility Access…**: shown while the permission is missing.

## Troubleshooting

- **The Dock still moves:** PinDock probably lost its Accessibility grant
  (typical after a rebuild). Remove it under Accessibility and add it again.
- **"You can't use this version of the application":** the app was built for
  a newer macOS than the one running. `build.sh` sets the deployment target
  to macOS 11; keep it in sync with `LSMinimumSystemVersion` if you change it.
- **The pointer stops responding near the bottom of a screen:** this could
  happen if PinDock is force-quit or crashes while it controls the cursor.
  Reopen PinDock or quit it with the keyboard (Spotlight or Cmd+Option+Esc).

## License

CC0 1.0 Universal. See [LICENSE](LICENSE).
