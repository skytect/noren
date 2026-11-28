# flash-count

Counts the frames in which noren's niri build shows a window where it should not, and how long
each workspace switch and column slide takes to settle on screen.

- `swatch FIRST COUNT` opens solid-colour windows (`palette.swift`), one colour each.
- `record SECONDS` finds each colour on the main display at up to 60 frames a second through
  ScreenCaptureKit and logs its bounding box; nothing of the screen is kept. It needs Screen
  Recording.
- noren's `Trace` part logs, at debug level, where the World puts each window at each revision.
- `analyze.py DIR` holds the two against the actions `run.sh` took. A frame flashes when a
  window meant to be hidden before and after an action shows, or when a window shows outside the
  band between where it was and where it goes; at rest every window must be in its frame or not
  shown.

`run.sh OUT [SWITCHES] [SLIDES]` does it all: 4 swatch windows on each of two workspaces, 50
switches between them and 50 slides along the first one's columns, then the report in
`OUT/report.txt`.
