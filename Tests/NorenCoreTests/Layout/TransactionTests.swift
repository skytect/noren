import CoreGraphics
import NorenCore
import Testing

@Suite struct TransactionTests {
  /// Two half-width columns at rest, the left one focused, its width changed at `rest`
  func widened() -> (layout: Layout, neighbour: CGRect) {
    var layout = layout([.open(1), .open(2), .focus(.left)])
    let neighbour = layout.frame(2)!
    layout.apply(.setWidth(.proportion(2.0 / 3)), at: rest)
    return (layout, neighbour)
  }

  @Test func `a column's neighbour stays put while the column's app has not taken its new width`() {
    let (layout, neighbour) = widened()

    #expect(layout.frame(2, at: rest + 0.1) == neighbour)
    #expect(layout.frame(1, at: rest + 0.1)?.width == 490)
  }

  @Test func `the neighbour makes room once the app has taken the width`() {
    var (layout, neighbour) = widened()

    layout.release(at: rest + 0.1)

    #expect(layout.frame(2, at: rest + 0.15)!.minX > neighbour.minX)
    #expect(layout.frame(1, at: rest + 0.15)!.width > 490)
  }

  @Test func `the neighbour makes room after the limit when the app never answers`() {
    let (layout, neighbour) = widened()

    let late = rest + Transaction.limit + 0.05

    #expect(layout.frame(2, at: late)!.minX > neighbour.minX)
  }

  @Test func `a window its app just made is held unshown, then grows in once released`() {
    var layout = layout([.open(1)])
    layout.apply(.open(2, opening: true), at: rest)

    let held = layout.placement(2, at: rest + 0.1)?.opening
    layout.release(at: rest + 0.1)
    let growing = layout.placement(2, at: rest + 0.15)?.opening
    let grown = layout.placement(2, at: rest + 0.4)?.opening

    #expect(held == 0)
    #expect(growing.map { $0 > 0.5 && $0 < 1 } == true)
    #expect(grown == nil)
  }

  @Test func `a window found already open plays no open animation`() {
    let layout = layout([.open(1)])

    #expect(layout.placement(1, at: 0)?.opening == nil)
  }
}
