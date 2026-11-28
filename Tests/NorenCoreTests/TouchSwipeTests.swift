import NorenCore
import Testing

@Suite struct TouchSwipeTests {
  func frame(_ fingers: Int, x: Double = 0.5, y: Double = 0.5, t: Double = 0) -> TouchFrame {
    TouchFrame(device: 1, fingers: fingers, x: x, y: y, time: t)
  }

  @Test func `three fingers sideways move the view the other way, and lifting ends it`() {
    var swipe = TouchSwipe()

    let gestures =
      swipe.follow(frame(3)) + swipe.follow(frame(3, x: 0.45, t: 0.01))
      + swipe.follow(frame(3, x: 0.40, t: 0.02)) + swipe.follow(frame(0, t: 0.03))

    #expect(
      gestures.map(\.rounded) == [
        .viewBegan, .viewMoved(delta: 60, time: 0.01), .viewMoved(delta: 60, time: 0.02),
        .viewEnded,
      ])
  }

  @Test func `three fingers up switch workspaces downward`() {
    var swipe = TouchSwipe()

    let gestures = swipe.follow(frame(3)) + swipe.follow(frame(3, y: 0.6, t: 0.01))

    #expect(gestures.map(\.rounded) == [.workspaceBegan, .workspaceMoved(delta: 60, time: 0.01)])
  }

  @Test func `a fourth finger landing after three makes a four-finger touch`() {
    var swipe = TouchSwipe()

    let gestures =
      swipe.follow(frame(3)) + swipe.follow(frame(4, y: 0.52))
      + swipe.follow(frame(4, y: 0.52 + TouchSwipe.overviewTravel, t: 0.1))

    #expect(gestures == [.overview])
  }

  @Test func `another trackpad's frames leave an armed touch be`() {
    var swipe = TouchSwipe()

    let gestures =
      swipe.follow(frame(3)) + swipe.follow(TouchFrame(device: 2, fingers: 0, x: 0, y: 0, time: 0))
      + swipe.follow(frame(3, x: 0.40, t: 0.01))

    #expect(gestures.first == .viewBegan)
  }

  @Test func `a small wobble takes no direction`() {
    var swipe = TouchSwipe()

    #expect((swipe.follow(frame(3)) + swipe.follow(frame(3, x: 0.51, y: 0.51))).isEmpty)
  }

  @Test func `four fingers up open the overview once per touch`() {
    var swipe = TouchSwipe()

    let gestures =
      swipe.follow(frame(4)) + swipe.follow(frame(4, y: 0.65)) + swipe.follow(frame(4, y: 0.8))

    #expect(gestures == [.overview])
  }

  @Test func `a finger added mid-swipe ends it, and nothing follows until all lift`() {
    var swipe = TouchSwipe()
    _ = swipe.follow(frame(3))
    _ = swipe.follow(frame(3, x: 0.4))

    let ended = swipe.follow(frame(4, x: 0.3))
    let after = swipe.follow(frame(3, x: 0.1))

    #expect(ended == [.viewEnded])
    #expect(after.isEmpty)
  }
}

extension Gesture {
  /// Rounded to micro-units, so float sums compare equal
  var rounded: Gesture {
    switch self {
    case .viewMoved(let delta, let time):
      .viewMoved(delta: (delta * 1e6).rounded() / 1e6, time: time)
    case .workspaceMoved(let delta, let time):
      .workspaceMoved(delta: (delta * 1e6).rounded() / 1e6, time: time)
    default: self
    }
  }
}
