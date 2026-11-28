import CoreGraphics
import NorenCore
import Testing

@Suite struct OverviewLayoutTests {
  @Test func `one item of the area's shape fills it`() {
    let frames = OverviewLayout.pack([1.6], in: CGSize(width: 1600, height: 1000), gap: 20)

    #expect(frames == [CGRect(x: 0, y: 0, width: 1600, height: 1000)])
  }

  @Test func `four items of the area's shape make two rows of two`() {
    let frames = OverviewLayout.pack(
      [1.6, 1.6, 1.6, 1.6], in: CGSize(width: 1600, height: 1000), gap: 0)

    #expect(
      frames == [
        CGRect(x: 0, y: 0, width: 800, height: 500), CGRect(x: 800, y: 0, width: 800, height: 500),
        CGRect(x: 0, y: 500, width: 800, height: 500),
        CGRect(x: 800, y: 500, width: 800, height: 500),
      ])
  }

  @Test func `a last row short of items is centred`() {
    let frames = OverviewLayout.pack(
      [1.6, 1.6, 1.6], in: CGSize(width: 1600, height: 1000), gap: 0)

    #expect(frames.last == CGRect(x: 400, y: 500, width: 800, height: 500))
  }

  @Test func `cells sit the gap apart`() {
    let frames = OverviewLayout.pack([1, 1], in: CGSize(width: 210, height: 100), gap: 10)

    #expect(
      frames == [
        CGRect(x: 0, y: 0, width: 100, height: 100), CGRect(x: 110, y: 0, width: 100, height: 100),
      ])
  }

  @Test func `an item keeps its shape, centred in its cell`() {
    let frames = OverviewLayout.pack([0.5], in: CGSize(width: 400, height: 200), gap: 0)

    #expect(frames == [CGRect(x: 150, y: 0, width: 100, height: 200)])
  }

  @Test func `nothing to lay out gives no frames`() {
    #expect(OverviewLayout.pack([], in: CGSize(width: 400, height: 200), gap: 0).isEmpty)
  }
}
