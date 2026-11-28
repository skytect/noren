import CoreGraphics
import NorenCore
import Testing

@Suite struct TileOverlapTests {
  // Two windows side by side, 10 points apart
  let left = CGRect(x: 0, y: 0, width: 500, height: 800)
  let right = CGRect(x: 510, y: 0, width: 500, height: 800)

  @Test func `windows side by side do not overlap`() {
    #expect(TileOverlap.area([left, right]) == 0)
  }

  @Test func `a window kept wider than its tile overlaps its neighbour`() {
    let kept = CGRect(x: 0, y: 0, width: 530, height: 800)

    #expect(TileOverlap.area([kept, right]) == 16_000)
  }

  @Test func `a point of overlap does not count`() {
    let touching = CGRect(x: 0, y: 0, width: 511, height: 800)

    #expect(TileOverlap.area([touching, right]) == 0)
  }

  @Test func `a resize that leaves a window spilling over its neighbour grew the overlap`() {
    let narrowed = CGRect(x: 0, y: 0, width: 400, height: 800)
    let widened = CGRect(x: 410, y: 0, width: 600, height: 800)
    let refused = CGRect(x: 0, y: 0, width: 450, height: 800)

    #expect(TileOverlap.grew(from: [left, right], to: [refused, widened]))
    #expect(!TileOverlap.grew(from: [left, right], to: [narrowed, widened]))
  }
}
