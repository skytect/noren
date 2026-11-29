"""Holds what the screen showed (record.log) against where noren put each window (trace.ndjson)
for each scripted action (actions.log), and reports the frames that flashed and how long each
action took to settle.

A swatch's colour on screen is a flash when its window was meant to be hidden both before and
after the action, or when it lies outside the band between where its window was and where it
goes (a slide or a switch passes only through that band), give or take SLACK. At rest, after the
action, every window meant to show must show inside its frame and every other must not.

Usage: analyze.py DIR"""
import json
import statistics
import sys
from pathlib import Path

SLACK = 8  # points, for an edge or a spring's overshoot
MIN_PIXELS = 4  # at the capture's scale: fewer is noise


def rect(text):
    x, y, size = text.split(',')
    w, h = size.split('x')
    return (int(x), int(y), int(x) + int(w), int(y) + int(h))


def union(a, b):
    return (min(a[0], b[0]), min(a[1], b[1]), max(a[2], b[2]), max(a[3], b[3]))


def inside(box, band, slack=SLACK):
    return (box[0] >= band[0] - slack and box[1] >= band[1] - slack
            and box[2] <= band[2] + slack and box[3] <= band[3] + slack)


def centre_in(box, frame):
    cx, cy = (box[0] + box[2]) / 2, (box[1] + box[3]) / 2
    return frame[0] <= cx <= frame[2] and frame[1] <= cy <= frame[3]


def read_frames(path):
    frames = []
    for line in path.read_text().splitlines():
        if line.startswith('start'):
            continue
        t, _, rest = line.partition(' ')
        colours = {}
        for item in rest.split():
            index, values = item.split(':')
            x0, y0, x1, y1, n = map(int, values.split(','))
            if n >= MIN_PIXELS:
                colours[int(index)] = (x0, y0, x1, y1)
        frames.append((float(t), colours))
    return frames


def read_revisions(path):
    revisions = []
    for line in path.read_text().splitlines():
        try:
            message = json.loads(line).get('eventMessage', '')
        except json.JSONDecodeError:
            continue
        if not message.startswith('rev '):
            continue
        words = message.partition(' by ')[0].split()
        windows = {}
        for item in words[3:]:
            wid, frame, visible = item.split(':')
            windows[int(wid)] = (rect(frame), visible == '1')
        revisions.append((float(words[1]), windows))
    return revisions


def read_actions(path):
    actions = []
    for line in path.read_text().splitlines():
        kind, t, *name = line.split()
        actions.append((float(t), kind, ' '.join(name)))
    return actions


def at(revisions, t):
    """The windows as of the last revision before `t`."""
    found = {}
    for when, windows in revisions:
        if when > t:
            break
        found = windows
    return found


def frames_between(frames, start, end):
    """The frames shown from `start` to `end`: the one showing at `start`, then each change."""
    before = [f for f in frames if f[0] <= start]
    return before[-1:] + [f for f in frames if start < f[0] < end]


def learn_windows(frames, revisions, actions):
    """Which window each colour is, from the frames at rest just before each action."""
    colours = {}
    for t, _, _ in actions:
        shown = frames_between(frames, t - 0.01, t)
        if not shown:
            continue
        windows = at(revisions, t)
        for colour, box in shown[-1][1].items():
            if colour in colours:
                continue
            matches = [w for w, (frame, visible) in windows.items() if visible and centre_in(box, frame)]
            if len(matches) == 1:
                colours[colour] = matches[0]
    return colours


def main():
    root = Path(sys.argv[1])
    frames = read_frames(root / 'record.log')
    revisions = read_revisions(root / 'trace.ndjson')
    actions = read_actions(root / 'actions.log')
    colours = learn_windows(frames, revisions, actions)
    print(f'{len(frames)} frames, {len(revisions)} revisions, {len(actions)} actions; '
          f'colours known as windows: {colours}')
    flashes = []
    latencies = {}
    for i, (t0, kind, name) in enumerate(actions):
        t1 = actions[i + 1][0] if i + 1 < len(actions) else frames[-1][0] + 1
        before = at(revisions, t0)
        after = at(revisions, t1 - 0.001)
        shown = frames_between(frames, t0, t1)
        for t, seen in shown[1:]:
            for colour, box in seen.items():
                window = colours.get(colour)
                if window is None:
                    flashes.append((t, kind, name, colour, 'colour of no known window', box))
                    continue
                if window not in before or window not in after:
                    continue
                (start, was), (end, will) = before[window], after[window]
                if not was and not will:
                    flashes.append((t, kind, name, colour, 'hidden window shown', box))
                elif not inside(box, union(start, end)):
                    flashes.append((t, kind, name, colour, f'outside {union(start, end)}', box))
        rest = shown[-1][1] if shown else {}
        for colour, window in colours.items():
            if window not in after:
                continue
            frame, visible = after[window]
            box = rest.get(colour)
            if visible and box is not None and not inside(box, frame):
                flashes.append((t1, kind, name, colour, f'at rest outside {frame}', box))
            if not visible and box is not None:
                flashes.append((t1, kind, name, colour, 'at rest shown while hidden', box))
        changes = [t for t, _ in shown[1:]]
        latencies.setdefault(kind, []).append(changes[-1] - t0 if changes else None)
    print(f'\nflash frames: {len(flashes)}')
    for t, kind, name, colour, what, box in flashes:
        print(f'  {t:.3f} {kind} {name}: colour {colour} (window {colours.get(colour)}) {what}: {box}')
    print('\naction to settled, seconds (the last change on screen):')
    for kind, values in latencies.items():
        moved = sorted(v for v in values if v is not None)
        still = len(values) - len(moved)
        if not moved:
            print(f'  {kind}: nothing moved in {len(values)}')
            continue
        p95 = moved[min(len(moved) - 1, int(len(moved) * 0.95))]
        print(f'  {kind}: n={len(moved)} median {statistics.median(moved):.3f} p95 {p95:.3f} '
              f'max {moved[-1]:.3f}' + (f'; {still} changed nothing on screen' if still else ''))


main()
