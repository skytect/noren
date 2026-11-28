import CoreGraphics
import NorenCore
import Testing

@Suite struct DockCommitTests {
  private static let frame = CGRect(x: 100, y: 50, width: 800, height: 600)
  private static let shown = WindowShowing(
    origin: frame.origin, presented: frame, visible: true)

  /// A commit that has already shown `windows` as they are in `showings`
  private static func commit(showing showings: [WindowID: WindowShowing]) -> DockCommit {
    var commit = DockCommit()
    _ = commit.ops(to: showings)
    return commit
  }

  @Test func `a window shown for the first time gets every change`() {
    var commit = DockCommit()

    let ops = commit.ops(to: [7: Self.shown])

    #expect(ops.map(\.changes) == [[.move, .visibility, .present]])
  }

  @Test func `nothing is sent when nothing changed`() {
    var commit = Self.commit(showing: [7: Self.shown, 8: Self.shown])

    #expect(commit.ops(to: [7: Self.shown, 8: Self.shown]).isEmpty)
  }

  @Test func `a slide moves only the windows that moved, in window order`() {
    var commit = Self.commit(showing: [9: Self.shown, 7: Self.shown, 8: Self.shown])
    var moved = Self.shown
    moved.origin.x -= 40
    moved.presented.origin.x -= 40

    let ops = commit.ops(to: [9: moved, 7: moved, 8: Self.shown])

    #expect(ops.map(\.window) == [7, 9])
    #expect(ops.allSatisfy { $0.changes == [.move, .present] })
    #expect(ops.allSatisfy { $0.origin == CGPoint(x: 60, y: 50) })
  }

  @Test func `hiding a window changes only its visibility`() {
    var commit = Self.commit(showing: [7: Self.shown])
    var hidden = Self.shown
    hidden.visible = false

    let ops = commit.ops(to: [7: hidden])

    #expect(ops.map(\.changes) == [.visibility])
    #expect(ops.map(\.visible) == [false])
  }

  @Test func `a cover going up carries its reach, and the window's visibility and frame`() {
    var commit = Self.commit(showing: [7: Self.shown])
    var covered = Self.shown
    covered.cover = CGSize(width: 1200, height: 600)

    let ops = commit.ops(to: [7: covered])

    #expect(ops.map(\.changes) == [[.cover, .visibility, .present]])
    #expect(ops.map(\.reach) == [CGSize(width: 1200, height: 600)])
  }

  @Test func `a hidden window stays hidden as its cover comes down`() {
    var covered = Self.shown
    covered.visible = false
    covered.cover = CGSize(width: 1200, height: 600)
    var commit = Self.commit(showing: [7: covered])
    var uncovered = covered
    uncovered.cover = nil

    let ops = commit.ops(to: [7: uncovered])

    #expect(ops.map(\.changes) == [[.uncover, .visibility, .present]])
    #expect(ops.map(\.visible) == [false])
  }

  @Test func `a growing cover is presented again without a new cover`() {
    var covered = Self.shown
    covered.cover = CGSize(width: 1200, height: 600)
    var commit = Self.commit(showing: [7: covered])
    covered.presented.size.width = 1000

    let ops = commit.ops(to: [7: covered])

    #expect(ops.map(\.changes) == [.present])
  }

  @Test func `a window left out and shown again gets every change`() {
    var commit = Self.commit(showing: [7: Self.shown])
    _ = commit.ops(to: [:])

    let ops = commit.ops(to: [7: Self.shown])

    #expect(ops.map(\.changes) == [[.move, .visibility, .present]])
  }

  @Test func `after forgetting, every window gets every change again`() {
    var commit = Self.commit(showing: [7: Self.shown])

    commit.forget()

    #expect(commit.ops(to: [7: Self.shown]).map(\.changes) == [[.move, .visibility, .present]])
  }
}
