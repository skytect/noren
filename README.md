# noren

A noren is the split curtain hung across the top of a shop doorway. This one hangs across the top
of a Mac's screen, around the [AeroSpace](https://github.com/nikitabobko/AeroSpace) tiling window
manager, which comes inside it:

- AeroSpace, built with fixes it does not have yet, and a Hyprland-like config on the Alt key
  that it runs with until you write your own ([assets/aerospace.toml](assets/aerospace.toml));
- a bar over the menu bar: AeroSpace's workspaces, the focused app, status items and the clock;
- a strip that follows three-finger swipes between workspaces, and an overview of every
  workspace's windows a swipe up away;
- a border around the focused window;
- focus kept on a workspace whose last window closed, and the pointer following keyboard focus;
- Alt+drag to move a window, in any app, and new windows nesting as in a dwindle layout;
- a row of windows too wide for the screen, their apps refusing to go narrower, stacked as an
  accordion instead of spilling over each other, and tiled again once they fit;
- the screens kept where they belong, and the apps and their windows brought back after a restart;
- commands run as focus moves into and out of chosen windows;
- its own cursors in every app, glass in the border's blue to purple;
- windows that glide to their places, pan between workspaces, grow in as they open and fade out
  as they close;
- a floating panel of plain text notes, edited with vim keys, that a key brings up over any app
  without taking focus from it (off unless turned on), and a [Vicinae](https://vicinae.com)
  extension that searches them ([extensions/vicinae](extensions/vicinae)).

Every part can be turned off; see [docs/configuration.md](docs/configuration.md).

## Requirements

A Mac with Apple silicon, on macOS 26 or later. noren runs the AeroSpace inside it, as a login
agent of its own, and quits any other AeroSpace it finds running: two would fight over the
windows.

## Installing

With [Homebrew](https://brew.sh):

```sh
brew install --cask skytect/tap/noren
open -a Noren
```

Then add Noren to System Settings > General > Login Items to start it at login, and turn it on
under "Allow in the Background" there when macOS asks: that is AeroSpace's agent.

With [Nix](https://nixos.org), the flake has a home-manager module for the app and a nix-darwin
module for the [Dock payload](docs/dock.md):

```nix
# flake inputs
noren.url = "github:skytect/noren";

# home-manager
imports = [ inputs.noren.homeManagerModules.default ];
services.noren = {
  enable = true;
  settings.border.width = 3; # noren.toml
};

# nix-darwin, for the Dock payload
imports = [ inputs.noren.darwinModules.default ];
services.noren-dock.enable = true;
```

The nix build is ad-hoc signed, so macOS asks for noren's permissions again after each update,
unless `services.noren.app` points at a copy signed with a certificate of your own. Releases
are signed with one certificate, so their permissions carry over.

noren asks for three permissions: Accessibility (window titles on the bar, the menu bar's popups
from the bar's status items, dragging windows, closing extra windows on restore), Input
Monitoring (trackpad swipes) and Screen Recording (the still cover over the screen while a new
window is placed, and the overview's pictures of windows). AeroSpace asks for Accessibility of
its own.

[examples/nix-darwin](examples/nix-darwin) is one whole setup as a nix-darwin flake: noren with
AeroSpace's bindings, kanata's keyboard layers and the macOS settings they need.

## Building

```sh
nix build      # result/Applications/Noren.app; runs the tests too
```

With Xcode or the Swift toolchain:

```sh
swift build
swift test
```

`swift build` builds the app's binary alone; the bundle, with the Dock payload, comes from
`nix build`.

## Configuration

`~/.config/noren/noren.toml`; see [docs/configuration.md](docs/configuration.md). Without it,
every part runs with its defaults.

## Commands

The same binary runs a few one-shot commands instead of the app: `noren sidecar` (connect or
disconnect an iPad as a screen), `noren mic` (mute or unmute every microphone, for every app at
once), `noren lock` (lock the screen), `noren displays-off` (put the
displays to sleep), `noren display-mode` (list or change the built-in screen's size),
`noren resize` (move the edge an arrow points at), `noren close` (close the focused window,
quitting the apps `[close]` names with their last window), `noren special` and `noren pin` (the
special workspace and pinned windows), `noren special open` (open files or web links straight in the
special workspace), `noren hints` (a letter on each window, typed to focus
it), `noren overview` (every workspace with windows, to go to one), `noren workspace next|prev`
(the next workspace with windows), `noren keys` (the running AeroSpace's bindings as a cheat
sheet), `noren wallpaper make` (a dynamic wallpaper that changes with the time of day) and
`noren notes` (the notes panel, or with `list --json` the notes for other tools). Any
other argument prints the usage.

## The Dock payload

`Dock/` holds an optional payload that noren puts into the Dock: it hides each new window until
AeroSpace has put it in place, turns off window shadows, moves windows with motion and dims the
windows under the focused one. It needs System Integrity Protection partly off; see [docs/dock.md](docs/dock.md).

## License

MIT; see [LICENSE](LICENSE). `Dock/inject.m` is adapted from
[yabai](https://github.com/asmvik/yabai)'s loader, under yabai's MIT license, quoted in the file.
The notes panel bundles [CodeMirror](https://codemirror.net) and
[codemirror-vim](https://github.com/replit/codemirror-vim) with their dependencies, all MIT
(the exact packages are in [notes/package-lock.json](notes/package-lock.json)); the build writes
their licenses to `Noren.app/Contents/Resources/Notes/LICENSES.txt`.
