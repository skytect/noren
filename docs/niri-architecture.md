# noren's niri mode: architecture

noren places windows itself, in niri's model. AeroSpace is not used: it is neither started nor
asked anything. The plan and its sources are in the niri plan (sections 2 and 5); this page is the
contract the parts are built against.

## The rule

Visibility, position and motion go through the window server, applied by the Dock payload in one
SLS transaction per display frame. Only sizes and focus go through Accessibility, and Accessibility
is never on the path of a frame.

## One model, one loop

```
inputs ──► World (main actor) ──reduce──► Model' + [Effect] ──► windows part: sizes, focus (AX)
  windows part (AX facts)          │
  Dock payload (window-server facts)│ every display frame
  displays, keys, gestures, CLI    └──► Layout.placements ──► Frame (one Dock transaction)
                                                   └──► parts redraw once per revision
```

- `NorenCore/Layout`, the engine's: `Layout` holds the displays (vertical, dynamic workspaces,
  the last always empty), workspaces (columns and the view), columns (tiles, width, tabbed), and
  their motion. It is changed by `LayoutCommand` at a time, and `placements(at:)` answers where each
  tiled window is shown, where it settles, and whether it is visible.
- `NorenCore/World` holds the contract around it. The niri helper owns these types; ask before
  changing one.
  - `Model.swift`: `Model` is `layout`, plus `windows` (facts and flags per `WindowID`),
    `floating`, `specialShown`, `focusedWindow`, `mode` and `revision`.
  - `Event.swift`: the inputs.
  - `Command.swift`: `.layout(LayoutCommand)` plus noren's own (floating, special, sticky,
    swallowing, overview, modes).
  - `Effect.swift`: the AX effects, plus the Dock's `Frame` of `WindowOp`s and the `HideMethod`.
- Ids:
  - `WindowID` is the window server's CGWindowID.
  - `DisplayID` is the display's name and serial, stable across reconnects. `DisplayFacts.number`
    carries CGDirectDisplayID.
  - `WorkspaceID` is the Layout's stable number.
- Coordinates are the window server's: points, global, top-left, y down.

### Frames: target, actual, shown

- **target** is where the Layout settles a window (`Placement.target`).
- **actual** is where the window server says it is. It is written only from the Dock's
  `WindowFact`s.
- **shown** is where it is seen at a time (`Placement.frame`). The Layout's springs produce it,
  and it is asked once per display frame. A window whose shown frame differs from its actual one
  only in position is moved server-side (`WindowOp.origin`). One the Layout is resizing (shown size
  not yet its target's) is shown through its cover, crossfading into the live window as the size
  motion ends; at rest a window is seen as its app has it.

## Who owns what

| Area | Owner | Where | Exposes |
| --- | --- | --- | --- |
| Contract types, `reduce`, `World`, integration, app entry | niri | `NorenCore/World`, `Noren/World` | `reduce(_:_:at:) -> [Effect]`, `World` |
| Column layout, workspaces, focus and navigation, snap, springs, gesture tracker | engine | `NorenCore/Layout` | `Layout`, `LayoutCommand`, `Placement` |
| Dock commit and facts | dock | `Dock/`, `NorenPrivate/DockProtocol.h`, `Noren/Shared/DockLink.swift` | sends a `Frame`; turns facts into `Event.observed` |
| Window discovery, classification, AX sizes and focus, keys | windows | `NorenCore/Windows`, `NorenCore/Keys`, `Noren/Windows` | emits `windowAppeared`/`appFocused`/...; performs `Effect`s; keys emit `Command`s |
| Bar, border, dim, special, sticky, hints, restore, swallow, focus rules, pointer, layers on the model | flash | the parts' own files | read `Model`; send `Command`s |

### The engine (NorenCore/Layout)

`Layout` is pure: `apply(_:at:)`, `trackView`/`trackWorkspaces` during swipes, `advance(to:)` once a
frame, `placements(at:)`, `isSettled(at:)` and `focusedWindow`. `LayoutOptions` holds the gaps,
the presets, the centering mode and the springs. The engine helper owns all of it.

### reduce (NorenCore/World, niri helper)

`reduce(_ model: inout Model, _ event: Event, at now: Double) -> [Effect]`. It is pure and
synchronous, with no awaits. It bumps `revision` when anything changed. It emits `.setSize` for
every window whose target size changed, with a generation number. It never writes `actual` from
anything but `.observed`. Floating windows keep their own frame. A window that is special, or
belongs to another workspace, is hidden.

### The display frame (Noren/World, niri helper)

On each display-link tick, the World:
1. asks the Layout's placements for now;
2. diffs shown frames and visibility against what the Dock last applied;
3. works out the decorations (focus rings, tab indicators, the insert hint) around the windows as
   shown, after what the Dock applies this frame;
4. sends one `Frame` through the dock part when the windows or the decorations changed.

It steps at the fastest display's rate.

Motion waits on apps as niri's transactions do (NorenCore/Layout/Transaction.swift): a change that
asks tiles for new sizes, or opens one, holds the motion it starts until those apps have the sizes
or 300 ms pass, then the neighbours move, the sizes glide and a window just made grows in (niri's
open animation) from the same frame. A window just made is not seen before that; a window closing
shrinks and fades out from a capture the Dock keeps of each shown window. Hidden windows have their
ignore-events tag re-asserted on each frame that touches them; alpha 0 alone already keeps clicks
from them.

## Safe exit: no window is left hidden

The Dock payload hides windows (system alpha 0, the ignore-events tag, and with the `orderedOut`
hide method, out of the window list) only while noren's engine is on. Every way that stops gives
each window back as its app left it, through `Restore` in Dock/engine.m (alpha 1, no transform,
untagged, ordered back in, covers down):

| How noren's engine stops | What restores |
| --- | --- |
| noren quits, crashes or is killed | The payload's watch on noren's pid (`NOREngineFollow`) runs `Restore` |
| noren starts afresh on a config change (`execv`, same pid) | `DockLink.stop()` first sends `NORMessageEngine` with pid 0, which runs `Restore` |
| The Dock restarts | The new payload says `NORMessageHello`; noren turns the engine on again and resends every window, so the new Dock knows what it hid, to restore later |
| A message to the payload fails | `dockGone`, then `dockReady` on the next reach: every window is sent again |

While noren runs, no window is hidden for good:

- A new document window the payload hides as it is created shows after `NOR_HOLD_LIMIT` unless a
  frame has said otherwise; a window noren classifies `ignore` is shown at once (Commit.swift).
- A tiled or floating window found before any display is known is placed when the displays come
  (`placeStrays` in Reduce.swift).
- The model never hides a window it is not placing, special or swallowing.

A change to hiding must keep each row true. Check it live: hide a window on another workspace,
then quit, restart and reload noren and restart the Dock, and the window must come back each time.

## Focus and new windows

- **Focus** comes from the window server first: the Dock's `front` fact, within milliseconds of a
  click or a Cmd-Tab. An app's own Accessibility notice (`appFocused`) is the fallback for a change
  the window server does not report; it can come a second late (Chromium apps).
- **Opened** means the window server reported the window created (`WindowFact.created`) while noren
  ran, whether its app was already running or just launched. A window found already open, at start
  or as Accessibility finds it, is not opened. `Window.opened` says which; `OpenedWindows` hands
  each opened window to a part once. Sticky apps, swallowing and learned placement act only on
  these.
- **Learned placement** (`[placement]`) happens as the window opens: a window its app opened by
  itself, with no key or click within `WindowFacts.personActedWithin`, opens on the workspace
  holding most of its app's other windows (`Layout.open(on:)`), quietly. Until that workspace is
  shown, focus the app gives the window is given back.

## Parts in the niri mode

Every part `makeParts` made on main, and what it is on the niri branch. Strip and Overview belong
to the dock helper, with the gestures.

| Part | In niri mode | How |
| --- | --- | --- |
| Windows, HotKeys | new | the windows helper's: discovery, classification, sizes, focus, keys |
| Gestures (was Strip) | dock helper's | swipes go to the Layout as `Gesture`s |
| Overview | migrated (`Layout/Overview.swift`, `StackOverview`) | the Layout's progress, sprung by keys and followed by four fingers; Commit zooms windows by it; panels take workspace clicks and scrolling, the Drag tap presses on windows |
| Bar | migrated | `BarState(model:)`: a dot per workspace, labelled when named; a click sends `focusWorkspace` |
| Focus | migrated | the model's `focusedWindow`, told to the dim |
| Border | redone | gives the World the ring's colours and width; the World works out the focus rings, tab indicators and insert hint each frame (`Model.decorations`) and the Dock draws them in the frame's transaction (Dock/decoration.m) |
| Shade (dim) | migrated | follows `Focus`; the payload's shade.m |
| Special | migrated | dims the screen showing the special workspace (`Model.specialShown`) |
| Sticky | migrated | pins the `[sticky]` apps' opened windows (`toggleSticky`) |
| Swallow | migrated | an opened tile from a `[swallow]` terminal swallows the tile before it (`setSwallowed`) |
| Hints | migrated | letters on the visible placements (`WindowHints.windows(in:at:)`); typing one sends `focusWindow` |
| Recent windows (`RecentWindowsPanel`) | new | niri's Alt-Tab: the model keeps when each window took focus (`Model.recent`, debounced as niri's) and the open switcher (`Model.switcher`); the panel shows it on the focused display, takes the keys without activating noren, and confirms when every modifier is let go (flagsChanged) |
| Restore | migrated | snapshots the model; restored windows go to their workspaces with the quiet `moveWindowToWorkspace` |
| Pointer | migrated (`World/Pointer.swift`, `PointerFollower`) | the pointer goes to where the newly focused window settles, or to the display of an empty workspace focus moves to; it stays when outside the work areas (on the bar, where a click picked the workspace: main's "stay") |
| FocusRules | migrated | follows `focusedWindow`; a rule command running noren with an action (`noren mode passthrough`) goes to the World at once, anything else runs as a program |
| Drag | migrated (engine, `World/Drag.swift`) | the key and the left button: the Layout's interactive move; the key and the right button: the nearest edges; a gap pressed with no key: the edge of the tile beside it (`GapHit` on the placements); a tab indicator segment pressed: that tab is focused (`World.tab(at:)`); an edge pressed twice: full width or automatic height (`reduce`); the key and the middle button: the view or the workspaces (`PointerSwipe`, as `Gesture`s). Its events and the wheel bindings' come through the one event tap (`Shared/EventTap.swift`) |
| Placement (was in Dwindle) | migrated, into `reduce` | `Layout.open(on:)` at open; see above |
| Cursors | works unchanged | system cursors; no window state |
| LowBattery | works unchanged | IOKit power sources |
| Duplicates | works unchanged | app launches |
| Displays (wallpaper, arrangement) | works unchanged | CoreGraphics display configuration |
| Clock and status popups (in Bar) | works unchanged | the bar's items open macOS's own popups |
| Motion | works unchanged for now | tells the payload motion is on or off; the plan makes "off" zero-duration springs, after which it goes |
| Stay | dropped by plan | dynamic workspaces: there is no empty workspace to stay on |
| Dwindle (+ DwindleNesting) | dropped by plan | columns replace nesting; its placement moved into `reduce` |
| Overflow (+ TileFit, TileSpill) | dropped by plan | columns scroll; an app's least size is the Layout's |
| Layers | migrated (`World/Layers.swift`) | floating windows kept above tiled ones, on the World |
| Appear | dropped | the World holds new windows hidden until placed and sized |
| GapResize, EdgeResize, `noren resize` | dropped by plan | Drag's edge resize on the Layout; keys resize columns |

Nothing in the niri build is still AeroSpace-bound: its client, `noren close` (now a request the
World answers) and `noren keys` (only `[keys]`) moved over with the parts.
