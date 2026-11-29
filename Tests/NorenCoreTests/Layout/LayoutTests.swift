import CoreGraphics
import Foundation
import NorenCore
import Testing

/// A display 1010 wide with no bar and gaps of 10, so a half-width column is (1010 - 10) / 2 - 10
/// = 490 wide and columns start every 500 points.
let top = DisplaySpec(
  id: DisplayID("top"), frame: CGRect(x: 0, y: 0, width: 1010, height: 800),
  workArea: CGRect(x: 0, y: 0, width: 1010, height: 800))
/// A second display below the first, where new columns open at two thirds.
let bottom = DisplaySpec(
  id: DisplayID("bottom"), frame: CGRect(x: 0, y: 800, width: 1010, height: 800),
  workArea: CGRect(x: 0, y: 800, width: 1010, height: 800), newColumnWidth: .proportion(2.0 / 3))

/// Long enough for any motion to have come to rest.
let rest = 3.0

/// A layout on `displays` with every command in `commands` applied at time 0.
func layout(_ commands: [LayoutCommand], displays: [DisplaySpec] = [top]) -> Layout {
  var layout = Layout(displays: displays, options: LayoutOptions(gaps: 10))
  for command in commands { layout.apply(command, at: 0) }
  return layout
}

extension Layout {
  func placement(_ window: WindowID, at time: Double = rest) -> Placement? {
    placements(at: time).first { $0.window == window }
  }

  func frame(_ window: WindowID, at time: Double = rest) -> CGRect? {
    placement(window, at: time)?.frame
  }

  /// The windows on screen once settled, left to right.
  func visibleWindows(at time: Double = rest) -> [WindowID] {
    placements(at: time).filter(\.isVisible).sorted { $0.frame.minX < $1.frame.minX }.map(\.window)
  }

  func workspaceCount(_ display: Int = 0) -> Int { displays[display].workspaces.count }
}

@Suite struct ColumnTests {
  @Test func `a new window opens as a column right of focus and takes focus`() {
    var layout = layout([.open(1), .open(2), .open(3), .focus(.left)])

    layout.apply(.open(4), at: 0)

    #expect(layout.displays[0].workspaces[0].windows == [1, 2, 4, 3])
    #expect(layout.focusedWindow == 4)
  }

  @Test func `two half-width columns fill the display with gaps around them`() {
    let layout = layout([.open(1), .open(2)])

    #expect(layout.frame(1) == CGRect(x: 10, y: 10, width: 490, height: 780))
    #expect(layout.frame(2) == CGRect(x: 510, y: 10, width: 490, height: 780))
  }

  @Test func `a column that does not fit scrolls the view only as far as needed`() {
    let layout = layout([.open(1), .open(2), .open(3)])

    #expect(layout.frame(3)?.minX == 510)
    #expect(layout.frame(2)?.minX == 10)
    #expect(layout.visibleWindows() == [2, 3])
  }

  @Test func `closing the window just opened returns focus and the view to where they were`() {
    var layout = layout([.open(1), .open(2), .open(3)])

    layout.apply(.close(3), at: 0)

    #expect(layout.focusedWindow == 2)
    #expect(layout.visibleWindows() == [1, 2])
  }

  @Test func `closing a window after focus moved focuses the column that takes its place`() {
    var layout = layout([.open(1), .open(2), .open(3), .focus(.left), .focus(.right)])

    layout.apply(.close(3), at: 0)

    #expect(layout.focusedWindow == 2)
  }

  @Test func `on overflow a column too wide to show beside its neighbour is centred`() {
    var layout = layout([
      .open(1), .setWidth(.proportion(2.0 / 3)), .open(2), .setWidth(.proportion(2.0 / 3)),
      .focus(.left),
    ])

    layout.apply(.focus(.right), at: 0)

    // Two thirds is (1000 * 2 / 3) - 10 wide, centred in 1010.
    let width = 1000 * 2.0 / 3 - 10
    let frame = try! #require(layout.frame(2))
    #expect(abs(frame.minX - (1010 - width) / 2) < 1e-6)
  }

  @Test func `the width key steps through the presets and wraps`() {
    var layout = layout([.open(1)])
    var widths: [Double] = []

    for _ in 0..<4 {
      layout.apply(.cycleWidth(forward: true), at: 0)
      widths.append(layout.frame(1)!.width)
    }

    #expect(widths.map { $0.rounded() } == [657, 990, 323, 490])
  }

  @Test func `new columns take the width set for their display`() {
    let layout = layout([.focusDisplay(1), .open(1)], displays: [top, bottom])

    #expect(abs(layout.frame(1)!.width - (1000 * 2.0 / 3 - 10)) < 1e-6)
  }

  @Test func `moving a column left swaps it with its neighbour and keeps it focused`() {
    var layout = layout([.open(1), .open(2)])

    layout.apply(.move(.left), at: 0)

    #expect(layout.displays[0].workspaces[0].windows == [2, 1])
    #expect(layout.focusedWindow == 2)
    #expect(layout.frame(2)?.minX == 10)
  }

  @Test func `consuming left stacks the window under its neighbour, sharing the height`() {
    var layout = layout([.open(1), .open(2)])

    layout.apply(.consumeOrExpel(.left), at: 0)

    #expect(layout.displays[0].workspaces[0].columns.count == 1)
    #expect(layout.frame(1) == CGRect(x: 10, y: 10, width: 490, height: 385))
    #expect(layout.frame(2) == CGRect(x: 10, y: 405, width: 490, height: 385))
    #expect(layout.focusedWindow == 2)
  }

  @Test func `expelling right gives the window its own column again`() {
    var layout = layout([.open(1), .open(2), .consumeOrExpel(.left)])

    layout.apply(.consumeOrExpel(.right), at: 0)

    #expect(layout.displays[0].workspaces[0].columns.map(\.tiles.count) == [1, 1])
    #expect(layout.frame(2) == CGRect(x: 510, y: 10, width: 490, height: 780))
  }

  @Test func `focus up and down moves within a column`() {
    var layout = layout([.open(1), .open(2), .consumeOrExpel(.left)])

    layout.apply(.focus(.up), at: 0)

    #expect(layout.focusedWindow == 1)
    #expect(layout.displays[0].activeWorkspace == 0)
  }

  @Test func `a fixed tile height comes out of the other tiles' share`() {
    var layout = layout([.open(1), .open(2), .consumeOrExpel(.left)])

    layout.apply(.setHeight(.fixed(200)), at: 0)

    #expect(layout.frame(2)?.height == 200)
    #expect(layout.frame(1)?.height == 570)
  }

  @Test func `a tabbed column shows only its active window, at full height`() {
    var layout = layout([.open(1), .open(2), .consumeOrExpel(.left)])

    layout.apply(.toggleTabbed, at: 0)

    #expect(layout.placement(1)?.isVisible == false)
    #expect(layout.placement(2)?.isVisible == true)
    #expect(layout.frame(2)?.height == 780)
  }

  @Test func `fullscreen fills the display and leaving it restores the view`() {
    var layout = layout([.open(1), .open(2)])

    layout.apply(.toggleFullscreen, at: 0)
    let fullscreen = layout.frame(2)
    layout.apply(.toggleFullscreen, at: rest)

    #expect(fullscreen == top.frame)
    #expect(layout.frame(2, at: 2 * rest)?.minX == 510)
    #expect(layout.visibleWindows(at: 2 * rest) == [1, 2])
  }

  @Test func `fullscreen stops at the menu bar, past the gaps and the Dock`() {
    let laptop = DisplaySpec(
      id: DisplayID("laptop"), frame: CGRect(x: 0, y: 0, width: 1010, height: 800),
      workArea: CGRect(x: 40, y: 30, width: 970, height: 770))
    var layout = layout([.open(1)], displays: [laptop])

    layout.apply(.toggleFullscreen, at: 0)

    #expect(layout.frame(1) == CGRect(x: 0, y: 30, width: 1010, height: 770))
  }
}

@Suite struct WorkspaceTests {
  @Test func `a display always has exactly one empty workspace at the bottom`() {
    var layout = layout([.open(1)])
    #expect(layout.workspaceCount() == 2)

    layout.apply(.focus(.down), at: 0)
    layout.apply(.open(2), at: 0)

    #expect(layout.workspaceCount() == 3)
    #expect(layout.displays[0].workspaces.last?.isEmpty == true)
  }

  @Test func `focus down past a column's last window goes to the workspace below`() {
    var layout = layout([.open(1)])

    layout.apply(.focus(.down), at: 0)

    #expect(layout.displays[0].activeWorkspace == 1)
    #expect(layout.placement(1)?.isVisible == false)
  }

  @Test func `a workspace left empty goes once focus has left it and the switch is over`() {
    var layout = layout([.open(1), .focus(.down), .open(2), .close(2)])
    #expect(layout.workspaceCount() == 3)

    layout.apply(.focus(.up), at: rest)
    layout.advance(to: rest + 0.05)
    #expect(layout.workspaceCount() == 3)
    layout.advance(to: 2 * rest)

    #expect(layout.workspaceCount() == 2)
    #expect(layout.displays[0].activeWorkspace == 0)
  }

  @Test func `moving a window down at the bottom of its column takes it to the next workspace`() {
    var layout = layout([.open(1), .open(2)])

    layout.apply(.move(.down), at: 0)

    #expect(layout.displays[0].workspaces.map(\.windows) == [[1], [2], []])
    #expect(layout.displays[0].activeWorkspace == 1)
    #expect(layout.focusedWindow == 2)
  }

  @Test func `named workspaces stay when empty`() {
    let named = DisplaySpec(
      id: top.id, frame: top.frame, workArea: top.workArea, namedWorkspaces: ["chat"])
    var layout = layout([.open(1)], displays: [named])

    layout.apply(.move(.down), at: 0)
    layout.advance(to: rest)

    #expect(layout.displays[0].workspaces.map(\.name) == ["chat", nil, nil])
    #expect(layout.displays[0].workspaces.map(\.windows) == [[], [1], []])
  }

  @Test func `a display's workspaces move to another while it is gone and come back`() {
    var layout = layout(
      [.open(1), .focusDisplay(1), .open(2)], displays: [top, bottom])

    layout.apply(.setDisplays([top]), at: 0)
    let whileGone = layout.placement(2)?.display
    layout.apply(.setDisplays([top, bottom]), at: 0)

    #expect(whileGone == top.id)
    #expect(layout.placement(2)?.display == bottom.id)
    #expect(layout.placement(1)?.display == top.id)
    #expect(layout.displays.allSatisfy { $0.workspaces.last?.isEmpty == true })
  }

  @Test func `moving a window to the display below follows it there`() {
    var layout = layout([.open(1), .open(2)], displays: [top, bottom])

    layout.apply(.moveTo(display: 1, workspace: nil, .window), at: 0)

    #expect(layout.placement(2)?.display == bottom.id)
    #expect(layout.focusedWindow == 2)
    #expect(layout.focusedDisplay == 1)
  }
}

@Suite struct MotionInLayoutTests {
  @Test func `no command makes a window jump`() {
    var layout = layout([.open(1), .open(2), .open(3)])
    let before = layout.placements(at: 0.05)

    layout.apply(.open(4), at: 0.05)

    for placement in before {
      #expect(layout.frame(placement.window, at: 0.05) == placement.frame)
    }
  }

  @Test func `the view glides to a newly focused column`() {
    var layout = layout([.open(1), .open(2), .open(3)])
    layout.advance(to: rest)

    layout.apply(.focus(.left), at: rest)
    layout.apply(.focus(.left), at: rest)

    let midway = try! #require(layout.frame(1, at: rest + 0.05)).minX
    #expect(midway < 10 && midway > -490)
    #expect(layout.frame(1, at: 2 * rest)?.minX == 10)
  }

  @Test func `a key pressed mid-slide carries the slide on at its speed`() {
    var layout = layout([.open(1), .open(2), .open(3), .open(4)])
    layout.advance(to: rest)
    layout.apply(.focus(.left), at: rest)
    layout.apply(.focus(.left), at: rest)
    let now = rest + 0.04
    let step = 1e-6
    let speedBefore =
      (layout.frame(2, at: now)!.minX - layout.frame(2, at: now - step)!.minX) / step

    layout.apply(.focus(.left), at: now)
    let speedAfter =
      (layout.frame(2, at: now + step)!.minX - layout.frame(2, at: now)!.minX) / step

    #expect(abs(speedAfter - speedBefore) < abs(speedBefore) * 0.01)
  }

  @Test func `with motion off everything is in place at once`() {
    var layout = Layout(displays: [top], options: LayoutOptions(gaps: 10).withoutMotion)
    layout.apply(.open(1), at: 0)
    layout.apply(.open(2), at: 0)
    layout.apply(.open(3), at: 0)

    layout.apply(.focus(.left), at: 1)
    layout.apply(.focus(.left), at: 1)

    #expect(layout.isSettled(at: 1))
    #expect(layout.frame(1, at: 1)?.minX == 10)
  }
}

@Suite struct GestureTests {
  /// Moves the view `travel` touchpad units in `steps` even readings over `duration`, starting
  /// at `start`, then waits `pause` before letting go.
  func swipe(
    _ layout: inout Layout, travel: Double, start: Double = rest, duration: Double = 0.5,
    steps: Int = 10, pause: Double = 0.3
  ) {
    layout.apply(.beginViewGesture(), at: start)
    for step in 1...steps {
      layout.trackView(
        delta: travel / Double(steps), at: start + duration * Double(step) / Double(steps))
    }
    layout.apply(.endViewGesture, at: start + duration + pause)
  }

  @Test func `the view follows the fingers one to one`() {
    var layout = layout([.open(1), .open(2), .open(3)])
    layout.advance(to: rest)
    let before = layout.frame(3)!.minX

    layout.apply(.beginViewGesture(), at: rest)
    layout.trackView(delta: -120, at: rest + 0.1)

    // 1200 units of travel is one working-area width.
    #expect(abs(layout.frame(3, at: rest + 0.1)!.minX - (before + 101)) < 1e-9)
  }

  @Test func `a swipe let go at rest snaps to the nearest column edge`() {
    var layout = layout([.open(1), .open(2), .open(3)])
    layout.advance(to: rest)

    // About half a display left, then still: the view comes to rest with the first column at
    // the left edge. A release with no speed counts as onward, as in niri, so focus goes to the
    // rightmost column fully shown.
    swipe(&layout, travel: -600)

    #expect(layout.focusedWindow == 2)
    #expect(layout.frame(1, at: 3 * rest)?.minX == 10)
    #expect(layout.visibleWindows(at: 3 * rest) == [1, 2])
  }

  @Test func `a swipe let go moving left focuses the leftmost column fully shown`() {
    var layout = layout([.open(1), .open(2), .open(3)])
    layout.advance(to: rest)

    // Still moving at 2000 units a second when let go, it would coast past the first column;
    // the view stops at the first column's edge rather than run past it.
    swipe(&layout, travel: -400, duration: 0.2, steps: 4, pause: 0.05)

    #expect(layout.focusedWindow == 1)
    #expect(layout.frame(1, at: 3 * rest)?.minX == 10)
  }

  @Test func `a fast flick goes further than where the fingers stopped`() {
    var slow = layout([.open(1), .open(2), .open(3), .open(4), .open(5)])
    var fast = slow
    slow.advance(to: rest)
    fast.advance(to: rest)

    swipe(&slow, travel: -400, duration: 0.5, pause: 0.3)
    swipe(&fast, travel: -400, duration: 0.05, pause: 0)

    #expect(fast.frame(1, at: 3 * rest)!.minX > slow.frame(1, at: 3 * rest)!.minX)
  }

  @Test func `catching the view mid-slide holds it where it is`() {
    var layout = layout([.open(1), .open(2), .open(3)])
    layout.advance(to: rest)
    layout.apply(.focus(.left), at: rest)
    layout.apply(.focus(.left), at: rest)
    let caught = layout.frame(2, at: rest + 0.05)

    layout.apply(.beginViewGesture(), at: rest + 0.05)

    #expect(layout.frame(2, at: rest + 0.5) == caught)
  }

  @Test func `a workspace swipe past two thirds of a workspace switches to it`() {
    var layout = layout([.open(1), .focus(.down), .open(2), .focus(.up)])
    layout.advance(to: rest)

    layout.apply(.beginWorkspaceGesture(), at: rest)
    layout.trackWorkspaces(delta: 200, at: rest + 0.5)
    layout.apply(.endWorkspaceGesture, at: rest + 1)

    #expect(layout.displays[0].activeWorkspace == 1)
    #expect(layout.focusedWindow == 2)
  }

  @Test func `swiping up from the top workspace meets the rubber band`() {
    var layout = layout([.open(1)])
    layout.advance(to: rest)

    layout.apply(.beginWorkspaceGesture(), at: rest)
    layout.trackWorkspaces(delta: -300, at: rest + 0.5)

    // One whole workspace of travel past the top shows as 0.045 of a workspace.
    let shown = layout.frame(1, at: rest + 0.5)!.minY
    #expect(abs(shown - (10 + 0.045_454 * 880)) < 0.01)
  }
}

@Suite struct DisplayEdgeTests {
  @Test func `a window sliding onto another display is hidden while it is there`() {
    var layout = layout([.focusDisplay(1), .open(1)], displays: [top, bottom])

    layout.apply(.focusWorkspace(1), at: 0)

    #expect(layout.placement(1, at: 0)?.isVisible == true)
    #expect(layout.placement(1, at: 0.1)?.isVisible == false)
  }
}

@Suite struct SavedLayoutTests {
  @Test func `a saved layout reads back with each window on its workspace, less closed ones`()
    throws
  {
    let before = layout([.open(1), .open(2), .moveTo(display: 0, workspace: 1, .window), .open(3)])
    let data = try JSONEncoder().encode(before)

    let after = try Layout(saved: data, options: before.options) { $0 == 3 }

    #expect(after.displays[0].workspaces.map(\.windows) == [[1], [2], []])
  }
}

@Suite struct SingleColumnTests {
  @Test func `a lone column sits in the middle when lone columns are centred`() {
    var layout = Layout(
      displays: [top], options: LayoutOptions(gaps: 10, centersSingleColumn: true))

    layout.apply(.open(1), at: 0)

    #expect(layout.frame(1)?.midX == 505)
  }
}
