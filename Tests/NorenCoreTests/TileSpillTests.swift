import CoreGraphics
import NorenCore
import Testing

@Suite struct TileSpillTests {
  let screen = CGRect(x: 0, y: 0, width: 1010, height: 800)
  // Two windows side by side, 10 points apart, filling the screen
  let left = CGRect(x: 0, y: 0, width: 500, height: 800)
  let right = CGRect(x: 510, y: 0, width: 500, height: 800)

  func overshoot(_ after: [CGRect]) -> Int {
    TileSpill.overshoot(from: [left, right], to: after, screens: [screen], along: .width)
  }

  @Test func `windows that keep to their tiles do not spill`() {
    #expect(TileSpill.extent([left, right], screens: [screen], along: .width) == 0)
  }

  @Test func `a resize the apps took whole overshoots nothing`() {
    let narrowed = CGRect(x: 0, y: 0, width: 400, height: 800)
    let widened = CGRect(x: 410, y: 0, width: 600, height: 800)

    #expect(overshoot([narrowed, widened]) == 0)
  }

  @Test func `a window kept at its least width overshoots by how far it covers its neighbour`() {
    let kept = CGRect(x: 0, y: 0, width: 450, height: 800)
    let widened = CGRect(x: 410, y: 0, width: 600, height: 800)

    #expect(overshoot([kept, widened]) == 40)
  }

  @Test func `a last window kept at its least width overshoots by how far it runs off the screen`()
  {
    let widened = CGRect(x: 0, y: 0, width: 700, height: 800)
    let kept = CGRect(x: 710, y: 0, width: 450, height: 800)

    #expect(overshoot([widened, kept]) == 150)
  }

  @Test func `a point off does not count`() {
    let touching = CGRect(x: 0, y: 0, width: 511, height: 800)

    #expect(overshoot([touching, right]) == 0)
  }

  @Test func `spilling the other way does not count along this one`() {
    let taller = CGRect(x: 0, y: 0, width: 500, height: 900)

    #expect(overshoot([taller, right]) == 0)
  }
}
