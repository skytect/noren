# Configuration

noren reads `~/.config/noren/noren.toml` (`$XDG_CONFIG_HOME/noren/noren.toml` when that is
set). Without the file, every part runs with its defaults.

Every key may be left out. Where a default says *worked out*, noren finds the value itself:
from the screens, from macOS's settings, or from AeroSpace's own config, which it asks AeroSpace
for (`aerospace config --config-path`).

A key noren does not know is an error, as is a value of the wrong type. noren names the key and
what is wrong in a notification and in its log, and keeps running as it was. Saving a file that
reads well restarts noren with it.

Colours are `"RRGGBB"` or `"#RRGGBB"`.

## Parts

Each part has `enable` (default `true`, but `[dim]`'s, `[placement]`'s and `[battery]`'s).

| Table | Part |
| --- | --- |
| `[bar]` | The bar over the menu bar: workspaces, the focused app, status items, the clock |
| `[status]` | The bar's status items: microphone, camera, network, volume, battery. A click opens the macOS menu bar's own popup for the item, as its item there would, or Control Center when the menu bar hides the item (with Accessibility); else its settings |
| `[strip]` | Three-finger swipes between workspaces, and the strip shown on a switch |
| `[pointer]` | The pointer following keyboard focus |
| `[border]` | The focused window's border |
| `[drag]` | Moving a window by dragging its title bar, or anywhere in it with a key held, and resizing it with the right button and the key |
| `[placement]` | A window an app opens by itself, with no key pressed or click just before, going quietly to the workspace holding most of the app's other windows. Off unless `enable = true` |
| `[swallow]` | A window started from a terminal taking the terminal window's tile, the terminal window coming back when it closes. Off until `terminals` names one |
| `[displays]` | Where the screens sit, and the wallpaper |
| `[restore]` | Apps and their windows brought back after a restart |
| `[layers]` | Floating windows kept above tiled ones; a fullscreen window covers them (needs the [Dock payload](dock.md)) |
| `[special]` | The special workspace, as Hyprland's scratchpad: `noren special` shows its windows over the focused workspace until shown again, that workspace leaves its screen (focusing another screen keeps them) or the last of them closes; `noren special send` puts the focused window in it and shows it, or takes a window showing back out |
| `[hints]` | `noren hints`: a letter on each window on screen; typing one focuses its window, Escape takes them away |
| `[overview]` | Every workspace with windows, with a picture of each window: a three-finger swipe up (with `[strip]`) or `noren overview` shows it; a click on a workspace, or typing its name, goes there; a swipe down or Escape takes it away. The pictures need Screen Recording; without it, each window shows its app's icon |
| `[sticky]` | Windows pinned to every workspace, floating: `noren pin` pins the focused one or unpins it |
| `[motion]` | Windows gliding to where AeroSpace puts them, the screen panning on a workspace switch, growing in as they appear, and fading out as they close (needs the [Dock payload](dock.md)). Turned off, or with Reduce Motion on, they move at once |
| `[dim]` | The windows under the focused one shown darker (needs the [Dock payload](dock.md)). Off unless `enable = true` |
| `[battery]` | Meows when the battery runs low: as it drops to `warn-at` on battery, and as the Mac goes to sleep that low. Off unless `enable = true` |
| `[duplicates]` | A notice when an app starts while another copy of it, from another place, is running |
| `[cursors]` | noren's cursors in every app: glass in the border's blue to purple. Turned off, the system's come back |

## `[bar]`

| Key | Default | |
| --- | --- | --- |
| `height` | worked out | In points, more than 0: each screen's own menu bar height. Set, the least on every screen |
| `accent` | the system blue | The focused workspace |
| `text` | `d9d9d9` | |
| `dim` | `808080` | Workspaces without windows |
| `warn` | the system yellow | Status items that need a look |
| `base` | `000000` | Behind the bar on workspaces with windows |
| `notification-center-key` | worked out | The key code the clock presses to open Notification Center; by default the shortcut set for it in Keyboard settings. A configured key, from 0 to 127, is pressed with fn, as an F key is |

## `[close]`

What `noren close` does, the command noren's AeroSpace config binds to Alt+Q. It closes the
focused window, as AeroSpace's `close` does.

| Key | Default | |
| --- | --- | --- |
| `quit-apps` | `[]` | Bundle ids of apps that quit when their last window closes, instead of running on with none, such as `["com.example.chat"]`. Also for an app that refuses a plain close of its one window |

## `[border]`

| Key | Default | |
| --- | --- | --- |
| `width` | `2` | In points, inside the window's edge |
| `opacity` | `1` | From 0 to 1 |
| `color` | the system accent colour | At the top-left corner |
| `color-end` | `color` | At the bottom-right corner, blended from `color` |

## `[swallow]`

| Key | Default | |
| --- | --- | --- |
| `terminals` | `[]` | Bundle ids of the terminals, as `["com.mitchellh.ghostty"]` |

## `[battery]`

| Key | Default | |
| --- | --- | --- |
| `enable` | `false` | |
| `warn-at` | `5` | The charge, in percent |
| `sound` | noren's own meows | A sound file to play instead |

## `[dim]`

| Key | Default | |
| --- | --- | --- |
| `enable` | `false` | |
| `opacity` | `0.15` | How dark, from 0 to 1 |

## `[sticky]`

| Key | Default | |
| --- | --- | --- |
| `apps` | `[]` | Bundle ids of apps whose windows are pinned as they open, such as `["com.apple.PIPAgent"]` |

## `[drag]`

| Key | Default | |
| --- | --- | --- |
| `modifier` | `"alt"` | The key held: `"alt"`, `"ctrl"` or `"cmd"` |

A drag with the key held moves the window under the pointer, in any app; so does a drag of a
window's title bar, with the mouse or a finger on a touchscreen. Dragged far enough, the window
leaves its place, and where it is let go it becomes a new column or joins one, on whichever display
it is over; a hint shows where. Held near the left or right edge of a display, the view scrolls. A
right-button drag with the key held resizes the window from its nearest edges. A middle-button
(wheel) drag with the key held moves the view sideways, or switches workspaces up and down, on the
display under the pointer, and glides on when let go, as a three-finger swipe does.

It needs noren allowed Accessibility, which it asks for when it starts, and Input Monitoring for a
touchscreen. A click with the key held over a window no longer reaches the app (with Ctrl: no
right-click).

Dragging the gap between two tiled windows, with no key held, resizes the column left of it, or
the window above it; where gaps cross, both ways when one window has both edges. Over a gap the
pointer turns into a resize arrow.

Either edge, a gap's or one held with the right button and the key, clicked twice quickly (within
400 ms, as niri) does what niri's double click on an edge does: a left or right edge toggles the
column to the full width of the display and back, a top or bottom edge gives the window an
automatic height again. A floating window's edges have neither.

## `[displays]`

| Key | Default | |
| --- | --- | --- |
| `wallpaper` | none | An image put on every screen, and on each screen that arrives; a dynamic one changes with the time of day |
| `place` | none | Where displays are kept, relative to the built-in screen |

Each `[[displays.place]]` has:

- `display`: a monitor as `{ vendor = …, model = …, serial = … }` (CGDisplayVendorNumber,
  ModelNumber and SerialNumber), or `"sidecar"` for an iPad.
- `position`: `above`, `below`, `left` or `right`.
- `align`: which edges line up. Use `left`, `right` or `center` with `above` and `below`, and
  `top`, `bottom` or `center` with `left` and `right`. The default is `center`.

A display that is connected and out of place is moved back after any change to the screens.

`noren wallpaper make OUT.heic HH:MM=IMAGE...` makes a dynamic wallpaper from images of one
size: each image shows from its time until the next, the last until the first the next day.
With the appearance instead of the time, Light shows the image of noon and Dark the one of
midnight.

macOS shows a wallpaper by the time of day only when Dynamic is chosen in its menu in System
Settings; set by an app, it follows the appearance instead. So for a `wallpaper` that changes with
the time of day, noren shows each image itself: it writes the images once as stills, in
`~/Library/Caches/noren/wallpaper`, and puts the one due on every screen, and the next at its
time.

The bar paints the wallpaper under itself, over the menu bar. For a dynamic wallpaper that
changes with the time of day, it paints the frame of the time; one that follows the sun's
position or the appearance shows its first frame there.

## `[restore]`

While noren runs, it keeps a snapshot of the running apps and each window's workspace in
`~/Library/Application Support/noren/snapshot.json`. After a restart or a logout, it reopens
those apps hidden, moves their windows back to their workspaces, and closes any extra window
(through Accessibility). When AeroSpace restarts (an update), which puts every window on the
workspaces on screen, noren puts each window back on its workspace and in its layout, and each
screen back on the workspace it showed, in one step.

Turn off macOS's own reopening of windows, or both reopen the apps. That is the "Reopen windows
when logging back in" box in the restart dialog, or:

```sh
defaults write com.apple.loginwindow TALLogoutSavesState -bool false
```

## Focus rules

Commands run as keyboard focus moves into and out of matching windows. For example, these rules
pass every key to a remote desktop's session windows:

```toml
[[focus-rule]]
if = { app-id = "com.example.remote-desktop", title-regex = "^(office|lab)$" }
enter = [["aerospace", "mode", "passthrough"]]
leave = [["aerospace", "mode", "main"]]
```

- `if`: `app-id`, `title-regex` (a regular expression the title must contain a match of), or
  both.
- `enter`: commands run when focus moves into a matching window from one that is not.
- `leave`: commands run when focus moves out of a matching window to one that is not.

Each command is a list: the program, then its arguments. An `aerospace` command goes straight
to AeroSpace. Any other program is looked up on `PATH` unless it is a path, and runs without a
shell.

When noren starts, and when AeroSpace comes back, noren cannot know what ran before. So every
rule runs `enter` if the focused window matches it, and `leave` if not. Write `leave` commands
that do no harm when nothing was entered.

## Keys

`[keys]` binds keys for the whole system, in modes. Each mode is a list of bindings; `main` is on
from the start, and `noren mode NAME` changes to another, which a focus rule can do to hand every
key to a remote desktop and back.

```toml
[[keys.main]]
key = "ctrl-h"
command = "focus-column-left"

[[keys.main]]
key = "ctrl-enter"
run = ["open", "-a", "Terminal"]

[[keys.main]]
key = "ctrl-backslash"
command = "lock"

[[keys.main]]
key = "ctrl-wheelScrollDown"
command = "focus-workspace-down"
cooldown-ms = 150

[[keys.passthrough]]
key = "f18"
command = "mode main"
```

- `key`: modifiers (`ctrl`, `alt`, `shift`, `cmd`), then a key, joined by `-`, as AeroSpace
  writes them. Keys are the physical keys of a US keyboard: letters, digits, `f1` to `f20`,
  `enter`, `esc`, `tab`, `space`, `backspace`, `left`, `right`, `up`, `down`, `minus`, `equal`,
  `leftSquareBracket`, `rightSquareBracket`, `semicolon`, `quote`, `comma`, `period`, `slash`,
  `backslash`, `backtick`, `home`, `end`, `pageUp`, `pageDown`, `forwardDelete`, `keypadEnter`.
  A step of a mouse wheel is a key too: `wheelScrollUp`, `wheelScrollDown`, `wheelScrollLeft`,
  `wheelScrollRight`. While the modifiers of a wheel binding are held, every wheel step on its axis
  (up and down, or sideways) is noren's, bound or not; the other axis still reaches the app. The
  direction is the scroll's, so it turns with natural scrolling. A trackpad or a Magic Mouse
  scrolls without steps, and sets off no wheel binding.
- `cooldown-ms`: once run, the binding does nothing for this many milliseconds, as niri's
  `cooldown-ms` (niri's own wheel bindings for workspaces take 150).
- `command`: one of niri's actions by its niri name (`focus-column-left`, `focus-workspace 2`,
  `switch-preset-column-width`; `noren keys` lists the ones bound), or any other `noren` command,
  the same words as on the command line (`lock`, `mode main`).
- `run`: a program and its arguments, run without a shell; a program that is not a path is looked
  up on `PATH`. For a shell, run it: `["/bin/sh", "-c", "..."]`.

A key bound twice in one mode is an error. A key another app has taken already is reported, and
the rest still work. `noren keys` prints the bindings as a cheat sheet. Mode names are one word.

## `[windows]`

Which apps' windows tile and which float, whatever the windows themselves suggest. noren tiles a
standard window that can go full screen and floats dialogs, panels and windows without a full
screen button, by the rules AeroSpace uses.

- `tile-apps`: bundle ids of apps whose windows always tile, for example a browser whose pop-up
  sign-in windows would otherwise float.
- `float-apps`: bundle ids of apps whose windows always float.

Popups, menus and tooltips are never tiled or floated, whatever these say.

## `[layout]`

The scrolling layout: windows sit in columns on a strip wider than the display.

- `gaps`: points between columns, between windows, and around the edges (16).
- `preset-widths`: the widths `switch-preset-column-width` steps through (`["1/3", "1/2", "2/3",
  "1"]`).
- `new-column-width`: the width a new column opens at (`"1/2"`).
- `workspaces`: workspaces by name, top first, which every display keeps even when empty.
- `always-center-single-column`: a workspace's only column sits in the middle of the display,
  as niri's option of that name (`false`).

A width is a share of the display, as a fraction or a percentage (`"2/3"`, `"50%"`), or points as
a number (`1200`). A display can open new columns at a width of its own; its name is the one
macOS gives it followed by its serial number, as `noren windows` lists them:

```toml
[[layout.display]]
name = "DELL U2723QE 12345"
new-column-width = "1/2"
```

## Trackpads

The strip follows three-finger swipes on every trackpad, which needs the Input Monitoring
permission; swipes up and down open and close the overview. Turn off macOS's own three-finger
swipes between full-screen apps and to Mission Control (Trackpad settings, More Gestures), or
both follow the same swipe.

macOS stops sending a trackpad's touches after sleep, a screen lock, or the trackpad settings
being applied again. noren attaches the trackpads afresh after the first two by itself. Whatever
applies trackpad settings can have it do so too, by posting a Darwin notification:

```sh
notifyutil -p local.noren.reattach-trackpads
```

## Logs

```sh
log stream --predicate 'subsystem == "local.noren"' --info
```
