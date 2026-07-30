# niri-scroll

Hold **⌘ Cmd and scroll** to switch between macOS Spaces — scroll one way for
the next Space, the other way for the previous one. Same idea as scrolling
through workspaces in [niri](https://github.com/YaLTeR/niri), but on macOS.

Free, standalone, no dependencies: a single small Swift binary plus a
LaunchAgent so it starts at login. Normal scrolling is untouched — it only
acts while Cmd is held.

## How it works

A `CGEventTap` intercepts scroll-wheel events while ⌘ is held, swallows them,
and posts **Ctrl+← / Ctrl+→** — the built-in Mission Control
"Move left/right a space" shortcuts. Works with mouse wheels (one notch per
Space, with a cooldown so a fast flick doesn't skip several) and trackpads.

## Requirements

- macOS (tested on macOS 15; anything reasonably recent should work)
- Xcode Command Line Tools for the Swift compiler — `xcode-select --install`
  if you don't have them
- No other dependencies

## Install

```sh
git clone https://github.com/Marcus-TG/niri-scroll-on-mac.git
cd niri-scroll-on-mac
make cert     # optional but recommended, see "Code signing" below
make install
```

This builds the binary to `~/.local/bin/niri-scroll`, installs
`~/Library/LaunchAgents/com.marcus.niri-scroll.plist`, and starts it.

Then two things to check once:

1. **Accessibility permission** — a prompt should appear on first run. Enable
   `niri-scroll` under **System Settings → Privacy & Security →
   Accessibility**. (The tool waits and starts working as soon as it's
   granted.)
2. **Mission Control shortcuts** — make sure "Move left a space" / "Move
   right a space" (Ctrl+←/→) are enabled under **System Settings → Keyboard →
   Keyboard Shortcuts → Mission Control**. They are on by default.

## Usage

Hold ⌘ and scroll. That's it. Vertical or horizontal scrolling both work.

Note: while ⌘ is held, apps won't see the scroll (so e.g. Cmd+scroll zoom in
browsers is overridden — that's the point).

### Reverse the direction

If switching feels backwards, run it with `--invert`: edit
`~/Library/LaunchAgents/com.marcus.niri-scroll.plist` and add
`<string>--invert</string>` after the binary path in `ProgramArguments`,
then `make restart`.

### Tuning

Thresholds and the switch cooldown are constants in `Sources/main.swift`
(`Config` struct at the top). Edit and `make install` again.

## Commands

| Command | What it does |
|---|---|
| `make install` | Build, install, and (re)start |
| `make restart` | Restart the running agent |
| `make status` | Show launchd status |
| `make logs` | Tail the log (`~/Library/Logs/niri-scroll.log`) |
| `make uninstall` | Stop and remove binary + LaunchAgent |
| `make cert` | One-time: create the self-signed signing certificate |

## Code signing

The Makefile signs the binary with a self-signed certificate named
`niri-scroll signing` if one exists in the login keychain, falling back to
ad-hoc signing otherwise. With the certificate, the binary keeps a stable
identity across rebuilds, so the Accessibility grant survives `make install`.
To create it (one time):

```sh
make cert
```

With ad-hoc signing every rebuild changes the binary's identity, and you have
to remove and re-add `niri-scroll` in the Accessibility list each time — it
still works, it's just annoying.

## Troubleshooting

- **Nothing happens when I Cmd+scroll** — check `make status` and `make
  logs`. Usually it's the Accessibility permission not granted yet.
- **After rebuilding it stopped working** — macOS ties the permission to the
  binary's signature. With ad-hoc signing (no cert, see above) every rebuild
  breaks the grant: remove `niri-scroll` from the Accessibility list and
  re-add it.
- **Testing without a mouse** — `kill -USR1 <pid>` switches to the next
  space, `-USR2` to the previous one.
- **Conflicts** — if you use the system Accessibility zoom "scroll gesture
  with modifier key" set to ⌘, the two will fight; pick a different modifier
  for zoom.

## License

[MIT](LICENSE)
