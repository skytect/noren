import NorenCore
import Testing

@Suite struct FramePacingTests {
  @Test func `the first notification redraws at once`() {
    var pacing = FramePacing()

    let now = pacing.notified()

    #expect(now)
  }

  @Test func `notifications after a redraw in the same frame wait for the next frame`() {
    var pacing = FramePacing()
    _ = pacing.notified()

    let now = [pacing.notified(), pacing.notified(), pacing.notified()]

    let next = pacing.frame()

    #expect(now == [false, false, false])
    #expect(next == .redraw)
  }

  @Test func `a frame with nothing waiting after a redraw keeps the frames one more`() {
    var pacing = FramePacing()
    _ = pacing.notified()

    let frames = [pacing.frame(), pacing.frame()]

    #expect(frames == [.idle, .stop])
  }

  @Test func `a notification after a quiet frame redraws at once again`() {
    var pacing = FramePacing()
    _ = pacing.notified()
    _ = pacing.frame()

    let now = pacing.notified()

    #expect(now)
  }

  @Test func `a steady stream redraws once a frame and never stops`() {
    var pacing = FramePacing()
    _ = pacing.notified()
    var frames: [FramePacing.Frame] = []

    for _ in 0..<3 {
      _ = pacing.notified()
      _ = pacing.notified()
      frames.append(pacing.frame())
    }

    #expect(frames == [.redraw, .redraw, .redraw])
  }

  @Test func `reset lets the next notification redraw at once without a frame tick`() {
    var pacing = FramePacing()
    _ = pacing.notified()
    _ = pacing.notified()

    pacing.reset()
    let now = pacing.notified()

    #expect(now)
  }
}
