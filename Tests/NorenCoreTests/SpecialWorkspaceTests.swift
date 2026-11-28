import CoreGraphics
import NorenCore
import Testing

@Suite struct SpecialWorkspaceTests {
  // A 1000 by 800 point free area below a 40 point menu bar
  let visible = CGRect(x: 0, y: 40, width: 1000, height: 800)

  @Test func `the first special window is centred at four fifths of the free area`() {
    #expect(
      SpecialWorkspace.frame(index: 0, in: visible)
        == CGRect(x: 100, y: 120, width: 800, height: 640))
  }

  @Test func `each later special window steps down and right`() {
    #expect(
      SpecialWorkspace.frame(index: 2, in: visible)
        == CGRect(x: 156, y: 176, width: 800, height: 640))
  }

  @Test func `the steps wrap before a window would leave the free area`() {
    // 80 points of room each side at most, so steps 0, 28, 56, then back to 0
    #expect(
      SpecialWorkspace.frame(index: 3, in: visible) == SpecialWorkspace.frame(index: 0, in: visible)
    )
  }
}
