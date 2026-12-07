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

Each part has `enable` (default `true`, but `[dim]`'s, `[placement]`'s, `[battery]`'s and `[notes]`'s).

| Table | Part |
| --- | --- |
| `[bar]` | The bar over the menu bar: workspaces, the focused app, status items, the clock |
| `[status]` | The bar's status items: microphone (slashed while `noren mic` has it muted), camera, network, volume, battery. A click opens the macOS menu bar's own popup for the item, as its item there would, or Control Center when the menu bar hides the item (with Accessibility); else its settings |
| `[strip]` | Three-finger swipes between workspaces, and the strip shown on a switch |
| `[stay]` | Staying on a workspace whose last window closed |
| `[pointer]` | The pointer following keyboard focus |
| `[border]` | The focused window's border |
| `[drag]` | Moving a window by dragging anywhere in it with a key held, and resizing tiled windows by dragging the gap between them |
| `[dwindle]` | New windows nesting as in a dwindle layout |
| `[overflow]` | A tiled container whose windows cannot all fit, their apps keeping them wider or taller than their tiles, becoming an accordion, and tiles again once they fit. An accordion you make, or a container you set back to tiles, is left as you made it |
| `[placement]` | A window an app opens by itself, with no key pressed or click just before, going quietly to the workspace holding most of the app's other windows (with `[dwindle]`). Off unless `enable = true` |
| `[swallow]` | A window started from a terminal taking the terminal window's tile, the terminal window coming back when it closes (with `[dwindle]`). Off until `terminals` names one |
| `[appear]` | New windows shown only once in place (needs the [Dock payload](dock.md)) |
| `[displays]` | Where the screens sit, and the wallpaper |
| `[restore]` | Apps and their windows brought back after a restart |
| `[layers]` | Floating windows kept above tiled ones; a fullscreen window covers them (needs the [Dock payload](dock.md)) |
| `[special]` | The special workspace, as Hyprland's scratchpad: `noren special` shows its windows over the focused workspace until shown again, that workspace leaves its screen (focusing another screen keeps them) or the last of them closes; `noren special send` puts the focused window in it and shows it, or takes a window showing back out; `noren special open [--app APP] PATH|URL...` opens the files or web links with APP, else the `[links]` browser for a link, else their default app, the window they open in (new, or one of the app's it focuses) shown in it without first being tiled |
| `[hints]` | `noren hints`: a letter on each window on screen; typing one focuses its window, Escape takes them away |
| `[overview]` | Every workspace with windows, with a picture of each window: a three-finger swipe up (with `[strip]`) or `noren overview` shows it; a click on a workspace, or typing its name, goes there; a swipe down or Escape takes it away. The pictures need Screen Recording; without it, each window shows its app's icon |
| `[sticky]` | Windows pinned to every workspace, floating: `noren pin` pins the focused one or unpins it |
| `[motion]` | Windows gliding to where AeroSpace puts them, the screen panning on a workspace switch, growing in as they appear, and fading out as they close (needs the [Dock payload](dock.md)). Turned off, or with Reduce Motion on, they move at once |
| `[dim]` | The windows under the focused one shown darker (needs the [Dock payload](dock.md)). Off unless `enable = true` |
| `[notes]` | A floating panel of plain text notes, edited with vim keys: `noren notes` shows the note last open or hides the panel, `noren notes new` a new note, `noren notes scratch` a note that empties when the panel hides, `noren notes open ID` one note, `noren notes list [--json]` lists them. Off unless `enable = true`; see [Notes](#notes) |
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

## `[stay]`

| Key | Default | |
| --- | --- | --- |
| `close-bindings` | worked out | AeroSpace bindings that close a window, such as `["alt-q"]`; by default those AeroSpace's config binds to `close` or to `exec-and-forget noren close` |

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

## `[links]`

With noren set as the Mac's browser (for web links, as `duti -s local.noren http`), each link goes
on to `browser`. A link clicked in one of the `background` apps opens behind it, so that app keeps
the focus, even with a browser that asks to come forward for every link.

| Key | Default | |
| --- | --- | --- |
| `browser` | none: off | Bundle id of the browser, as `"com.apple.Safari"` |
| `background` | `[]` | Bundle ids of the apps whose links open behind them, as `["net.whatsapp.WhatsApp"]` |

## `[battery]`

| Key | Default | |
| --- | --- | --- |
| `enable` | `false` | |
| `warn-at` | `5` | The charge, in percent |
| `sound` | noren's own meows | A sound file to play instead |

## `[notes]`

| Key | Default | |
| --- | --- | --- |
| `enable` | `false` | |
| `width` | `480` | The panel's width, in points |
| `max-height` | `600` | The tallest the panel grows to fit its note, in points; past it the note scrolls |
| `hide-from-capture` | `true` | Asks macOS to leave the panel out of screen sharing and recordings. macOS 15 and later still show it to apps that capture with ScreenCaptureKit, which most meeting and recording apps use |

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

A drag with the key held moves the window under the pointer, in any app. It needs noren allowed Accessibility,
which it asks for when it starts. With the [Dock payload](dock.md) the window moves as smoothly as
one dragged by its title bar; without it, through Accessibility, which a busy app answers late.
A click with the key held over a window no longer reaches the app (with Ctrl: no right-click).

Dragging the gap between two tiled windows, with no key held, resizes them; where gaps cross, both
ways. Over a gap the pointer turns into a resize arrow.

## `[appear]`

| Key | Default | |
| --- | --- | --- |
| `floating-apps` | worked out | Bundle ids of apps whose windows float, which are never hidden; by default those AeroSpace's config floats by app id alone |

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
(through Accessibility); once every app is back, each workspace's tiled windows go back in their
order, nested and sized as they were. When AeroSpace restarts (an update), which puts every window
on the workspaces on screen, noren puts each window back on its workspace, the tiled ones in their
order, nesting and sizes, and each screen back on the workspace it showed, in one step.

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

## Notes

Each note is a plain text file in `~/Library/Application Support/noren/notes`, named by an id
that never changes; its first line that is not blank is its title. The panel floats over every
app without taking focus from it, keeps its top edge where it was left and grows to fit the note.

The editor is vim: Escape leaves insert mode and never closes the panel. Notes save as you type,
and also on `:w`. `:q` hides the panel, `:ls` lists the notes, `:new` starts one, `:scratch`
opens the scratch note and `:rm` moves the note to the Trash. In the list, `j` and `k` move,
`/` searches titles and text, Enter opens, `o` starts a note, `p` pins or unpins, `dd` then `y`
moves a note to the Trash, and Escape goes back to the note. The scratch note is never written
to disk and empties each time the panel hides.

Bind `noren notes` to a key in AeroSpace to bring the panel up from anywhere:

```toml
[mode.main.binding]
ctrl-n = 'exec-and-forget noren notes'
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
