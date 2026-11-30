import CoreGraphics
import Foundation
import NorenCore
import Testing

@Suite struct SavingTests {
  @Test func `a layout read back mid-motion shows every window where it was headed, at rest`()
    throws
  {
    var layout = layout([
      .open(1), .open(2), .open(3), .open(4, float: CGSize(width: 300, height: 200)),
    ])
    for _ in 0..<3 { layout.apply(.focus(.left), at: rest) }

    let data = try JSONEncoder().encode(layout)
    let restored = try Layout(saved: data, options: layout.options, isGone: { _ in false })

    #expect(restored.isSettled(at: 0))
    for placement in layout.placements(at: rest + 0.01) {
      #expect(restored.frame(placement.window, at: 0) == placement.target)
    }
    #expect(restored.focusedWindow == layout.focusedWindow)
  }

  @Test func `workspaces made after a restart get ids not used before it`() throws {
    let layout = layout([.open(1), .focus(.down), .open(2)])
    var restored = try Layout(
      saved: JSONEncoder().encode(layout), options: layout.options, isGone: { _ in false })

    restored.apply(.focus(.down), at: 0)
    restored.apply(.open(3), at: 0)

    let ids = restored.displays[0].workspaces.map(\.id)
    #expect(Set(ids).count == ids.count)
  }
}

@Suite struct FloatingTests {
  let dialog = CGSize(width: 400, height: 300)

  @Test func `a floating window opens centred over the columns, on top and focused`() throws {
    let layout = layout([.open(1), .open(2, float: dialog)])

    let placement = try #require(layout.placement(2))
    #expect(placement.frame == CGRect(x: 305, y: 250, width: 400, height: 300))
    #expect(placement.isFloating)
    #expect(layout.placements(at: rest).last?.window == 2)
    #expect(layout.focusedWindow == 2)
  }

  @Test func `a floating window larger than the display is held inside it`() {
    let layout = layout([.open(1, float: CGSize(width: 3000, height: 2000))])

    #expect(layout.frame(1) == top.workArea)
  }

  @Test func `a direction key from a floating window goes back to the columns`() {
    var layout = layout([.open(1), .open(2, float: dialog)])

    layout.apply(.focus(.right), at: 0)

    #expect(layout.focusedWindow == 1)
  }

  @Test func `a floating window stays with its workspace`() {
    var layout = layout([.open(1), .open(2, float: dialog), .focus(.left)])

    layout.apply(.focus(.down), at: 0)

    #expect(layout.placement(2)?.isVisible == false)
    #expect(layout.placement(2)?.workspace == layout.displays[0].workspaces[0].id)
  }

  @Test func `moving a floating window down takes it to the next workspace`() {
    var layout = layout([.open(1), .open(2, float: dialog)])

    layout.apply(.move(.down), at: 0)

    #expect(layout.displays[0].workspaces.map(\.windows) == [[1], [2], []])
    #expect(layout.focusedWindow == 2)
    #expect(layout.frame(2)?.size == dialog)
  }

  @Test func `a floating window dragged away stays where it was put, without gliding`() {
    var layout = layout([.open(1), .open(2, float: dialog)])
    let moved = CGRect(x: 100, y: 120, width: 400, height: 300)

    layout.apply(.observe(2, frame: moved), at: rest)

    #expect(layout.frame(2, at: rest) == moved)
    #expect(layout.frame(2, at: 2 * rest) == moved)
  }

  @Test func `a floating window the window server moves mid-switch keeps its place`() throws {
    var layout = layout([.open(1), .open(2, float: dialog)])
    let placed = try #require(layout.frame(2))
    layout.apply(.focusWorkspace(1), at: rest)

    // The window server keeps a window from going above the menu bar as it slides up and away
    layout.apply(
      .observe(2, frame: CGRect(origin: CGPoint(x: placed.minX, y: 25), size: placed.size)),
      at: rest + 0.05)
    layout.apply(.focusWorkspace(0), at: 2 * rest)

    #expect(layout.frame(2, at: 4 * rest) == placed)
  }
}

@Suite struct AppMinimumTests {
  @Test func `a tile whose app keeps it wider widens its column`() {
    var layout = layout([.open(1), .open(2), .focus(.left)])

    layout.apply(.kept(1, size: CGSize(width: 600, height: 780)), at: rest)

    #expect(layout.frame(1, at: 2 * rest)?.width == 600)
    #expect(layout.frame(2, at: 2 * rest)?.minX == 620)
  }

  @Test func `the app's size shows at once and its neighbours glide out of the way`() {
    var layout = layout([.open(1), .open(2), .focus(.left)])
    let actual = CGRect(x: 10, y: 10, width: 600, height: 780)

    layout.apply(.observe(1, frame: actual), at: rest)
    layout.apply(.kept(1, size: actual.size), at: rest)

    #expect(layout.frame(1, at: rest) == actual)
    #expect(layout.frame(2, at: rest)?.minX == 510)
  }

  @Test func `a size the window server reports teaches no least size`() {
    var layout = layout([.open(1), .open(2), .focus(.left)])

    layout.apply(.observe(1, frame: CGRect(x: 10, y: 10, width: 600, height: 780)), at: rest)

    #expect(layout.frame(1, at: 2 * rest)?.width == 490)
  }

  @Test func `a tile shown at the size laid out sets no minimum`() {
    var layout = layout([.open(1), .open(2), .focus(.left)])

    layout.apply(.kept(1, size: CGSize(width: 490.5, height: 780)), at: rest)

    #expect(layout.frame(1, at: 2 * rest)?.width == 490)
  }

  @Test func `setting the width again asks the app afresh`() {
    var layout = layout([.open(1), .open(2), .focus(.left)])
    layout.apply(.kept(1, size: CGSize(width: 600, height: 780)), at: rest)

    layout.apply(.setWidth(.proportion(0.5)), at: rest)

    #expect(layout.frame(1, at: 2 * rest)?.width == 490)
  }

  @Test func `a tile whose app keeps it taller takes height from the tile beside it`() {
    var layout = layout([.open(1), .open(2), .consumeOrExpel(.left)])

    layout.apply(.kept(2, size: CGSize(width: 490, height: 500)), at: rest)

    #expect(layout.frame(2, at: 2 * rest)?.height == 500)
    #expect(layout.frame(1, at: 2 * rest)?.height == 270)
  }
}

@Suite struct EdgeDragTests {
  @Test func `dragging a column's right edge widens it and pushes its neighbours 1 to 1`() {
    var layout = layout([.open(1), .open(2), .focus(.left)])
    layout.apply(.beginResize(1, edges: .right), at: rest)

    layout.trackResize(by: CGSize(width: 100, height: 0), at: rest + 0.1)

    #expect(layout.frame(1, at: rest + 0.1)?.width == 590)
    #expect(layout.frame(2, at: rest + 0.1)?.minX == 610)
  }

  @Test func `dragging the left edge keeps the right edge still`() {
    var layout = layout([.open(1), .open(2), .focus(.left)])
    layout.apply(.beginResize(1, edges: .left), at: rest)

    layout.trackResize(by: CGSize(width: -100, height: 0), at: rest + 0.1)

    #expect(layout.frame(1, at: rest + 0.1)?.maxX == 500)
    #expect(layout.frame(1, at: rest + 0.1)?.width == 590)
  }

  @Test func `letting go brings the dragged column into view`() {
    var layout = layout([.open(1), .open(2), .focus(.left)])
    layout.apply(.beginResize(1, edges: .left), at: rest)
    layout.trackResize(by: CGSize(width: -100, height: 0), at: rest + 0.1)

    layout.apply(.endResize, at: rest + 0.2)

    #expect(layout.frame(1, at: 2 * rest)?.minX == 10)
  }

  @Test func `dragging a tile's bottom edge sets its height`() {
    var layout = layout([.open(1), .open(2), .consumeOrExpel(.left), .focus(.up)])
    layout.apply(.beginResize(1, edges: .bottom), at: rest)

    layout.trackResize(by: CGSize(width: 0, height: 115), at: rest + 0.1)

    #expect(layout.frame(1, at: rest + 0.1)?.height == 500)
    #expect(layout.frame(2, at: rest + 0.1)?.height == 270)
  }
}

@Suite struct LookupTests {
  @Test func `a window's workspace and each display's shown workspace can be looked up`() {
    let layout = layout(
      [.open(1), .focusDisplay(1), .open(2), .focus(.down)], displays: [top, bottom])

    #expect(layout.workspace(of: 1) == layout.displays[0].workspaces[0].id)
    #expect(layout.workspace(of: 2) == layout.displays[1].workspaces[0].id)
    #expect(layout.workspace(of: 99) == nil)
    #expect(layout.shownWorkspace(on: bottom.id) == layout.displays[1].workspaces[1].id)
  }
}
