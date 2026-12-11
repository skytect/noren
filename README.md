<div align="center">

<img src="assets/icon.svg" width="96" height="96" alt="noren icon" />

# noren

**A complete Hyprland-style shell for macOS, built around [AeroSpace](https://github.com/nikitabobko/AeroSpace).**

<p>
  <a href="https://github.com/skytect/noren/releases"><img src="https://img.shields.io/github/v/release/skytect/noren?style=flat-square&color=2f5f9e&labelColor=1c1f26" alt="Release" /></a>
  <img src="https://img.shields.io/badge/macOS-26%2B%20Apple%20Silicon-1d3d6b?style=flat-square&labelColor=1c1f26" alt="macOS 26+ Apple Silicon" />
  <img src="https://img.shields.io/badge/Swift-6-61afef?style=flat-square&labelColor=1c1f26" alt="Swift 6" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-2f5f9e?style=flat-square&labelColor=1c1f26" alt="MIT License" /></a>
</p>

<p>
  <a href="#features">Features</a> ·
  <a href="#installing">Installing</a> ·
  <a href="#commands">Commands</a> ·
  <a href="#the-dock-payload">Dock Payload</a> ·
  <a href="docs/configuration.md">Configuration</a>
</p>

</div>

---

A *noren* (暖簾) is the split curtain hung across the top of a shop doorway. This one hangs across the top of your Mac's screen, wrapping a patched [AeroSpace](https://github.com/nikitabobko/AeroSpace) tiling window manager with a native bar, focus border, workspace gestures, fluid window motion, and desktop utilities — all in one app.

Every module can be toggled independently in [`noren.toml`](docs/configuration.md).

## Features

| Area | What's included |
| :--- | :--- |
| **Bundled AeroSpace** | Ships a patched AeroSpace (multi-monitor key-window focus, fast AX batching, focus-after-close, glide hooks) with a ready-to-use Alt-based Hyprland config ([`assets/aerospace.toml`](assets/aerospace.toml)) until you bring your own. |
| **Top Bar** | Replaces the menu bar with AeroSpace workspaces, focused app & window title, native status item popups, mic mute indicator, and clock. |
| **Strip & Overview** | Three-finger horizontal swipe strip between workspaces, and a three-finger swipe up for a live overview of every workspace's windows. |
| **Focus Border** | GPU-rendered gradient ring tracking the focused window's exact continuous corner radii, sublevel-aware so floating windows stay above tiled ones. |
| **Motion & Polish** | 120 Hz spring-driven window glides, workspace pans, grow-in on open, fade-out on close, and inactive-window dimming (via the optional [Dock payload](docs/dock.md)). |
| **Smart Tiling** | Dwindle-style nesting for new windows, automatic accordion fallback when windows hit min-width overflow (and re-tiling once they fit), plus `Alt+drag` window move and gap resize in any app. |
| **Focus & Pointer** | Keeps focus on the workspace when its last window closes, warps the pointer to follow keyboard focus, and runs custom focus-rule commands on window enter/leave. |
| **Session & Displays** | Preserves display arrangement and restores apps/windows onto their workspaces after a restart; includes custom glass cursors in the border's blue-to-purple gradient. |
| **Scratchpad Notes** | Optional floating plain-text notes panel with Vim keybindings (summoned over any app without stealing focus) and a [Vicinae](https://vicinae.com) search extension ([`extensions/vicinae`](extensions/vicinae)). |

## Requirements

- **Apple Silicon Mac** running **macOS 26 or later**
- noren launches its bundled AeroSpace as a login agent and quits any standalone AeroSpace instance so the two don't fight over windows.

## Installing

### Homebrew

```sh
brew install --cask skytect/tap/noren
open -a Noren
```

Add **Noren** under **System Settings → General → Login Items** to start at login, and enable it under **Allow in the Background** when macOS prompts (for the bundled AeroSpace agent).

### Nix (`home-manager` + `nix-darwin`)

The flake exposes both a `home-manager` module for `noren` and a `nix-darwin` module for the optional [Dock payload](docs/dock.md):

```nix
# flake.nix inputs
noren.url = "github:skytect/noren";

# home-manager
imports = [ inputs.noren.homeManagerModules.default ];
services.noren = {
  enable = true;
  settings.border.width = 3; # generates ~/.config/noren/noren.toml
};

# nix-darwin (optional Dock payload)
imports = [ inputs.noren.darwinModules.default ];
services.noren-dock.enable = true;
```

See [`examples/nix-darwin`](examples/nix-darwin) for a full setup combining `noren`, AeroSpace bindings, `kanata` keyboard layers, and macOS defaults.

> [!NOTE]
> **Permissions & Code Signing**
>
> noren requests three macOS permissions (plus Accessibility for its bundled AeroSpace):
> - **Accessibility** — window titles, menu bar status popups, `Alt+drag` / gap resize, and session restore
> - **Input Monitoring** — three-finger trackpad swipes
> - **Screen Recording** — screen cover while placing new windows and live thumbnails in the overview
>
> GitHub releases are signed with a consistent certificate so permissions persist across upgrades. Nix builds are ad-hoc signed unless `services.noren.app` points to a copy signed with your own local certificate.

## Configuration

Configured via `~/.config/noren/noren.toml` — see the full reference in **[`docs/configuration.md`](docs/configuration.md)**. Without a config file, every part runs with sensible defaults.

## Commands

The `noren` binary doubles as a CLI for bindings and scripts:

| Command | Description |
| :--- | :--- |
| `noren workspace next\|prev` | Step to the next/previous workspace with windows |
| `noren overview` | Show all populated workspaces and jump to one |
| `noren hints` | Overlay letter hints on every window to focus by key |
| `noren special` / `noren pin` | Toggle the special scratchpad workspace or pin a window across workspaces |
| `noren special open <url\|path>` | Open a link or file directly in the special workspace |
| `noren resize` | Move the window edge pointed to by an arrow key |
| `noren close` | Close the focused window (and quit apps listed in `[close]` on their last window) |
| `noren keys` | Show the running AeroSpace bindings as an on-screen cheat sheet |
| `noren notes [list --json]` | Toggle the Vim notes panel, or dump notes as JSON |
| `noren sidecar` | Connect or disconnect an iPad as a Sidecar display |
| `noren display-mode` | List or switch the built-in display resolution |
| `noren displays-off` / `noren lock` | Sleep all displays or lock the screen |
| `noren mic` | Mute or unmute every microphone system-wide |
| `noren wallpaper make` | Build a dynamic wallpaper that shifts with the time of day |

Run `noren --help` (or any unknown argument) for usage.

## The Dock Payload

`Dock/` contains an optional payload injected into macOS's `Dock` process to unlock window-server capabilities unavailable to normal apps:

- **Zero-flicker window open** — holds new windows hidden until AeroSpace places them, then grows them in
- **Fluid motion** — 120 Hz spring glides on re-tile, workspace pans, and shrink/fade-out on close
- **Window shadows off & dimming** — strips macOS shadows from tiled windows and dims inactive windows under the focused one

> [!IMPORTANT]
> The Dock payload requires System Integrity Protection partially disabled. See **[`docs/dock.md`](docs/dock.md)** for setup details. Without it, everything else in noren continues to work normally.

## Building from Source

```sh
# Full app bundle (result/Applications/Noren.app) + Dock payload + test suite
nix build
```

Or with Xcode / the Swift toolchain (builds the app binary and runs unit tests without the Nix-bundled Dock payload):

```sh
swift build
swift test
```

## License

MIT — see [`LICENSE`](LICENSE).

- `Dock/inject.m` is adapted from [yabai](https://github.com/asmvik/yabai)'s loader (MIT, quoted in file).
- The notes panel bundles [CodeMirror](https://codemirror.net) and [codemirror-vim](https://github.com/replit/codemirror-vim) (MIT; exact versions in [`notes/package-lock.json`](notes/package-lock.json), licenses written to `Noren.app/Contents/Resources/Notes/LICENSES.txt`).
