import CoreGraphics
import NorenCore
import Testing

/// How windows open and resize with niri's motion on, from the model to the Dock's ops.
@Suite struct WorldMotionTests {
  let config = WorldConfig()

  /// A 1200 by 800 display with nothing on it
  func empty() -> Model {
    var model = Model(config: config)
    let frame = CGRect(x: 0, y: 0, width: 1200, height: 800)
    _ = model.reduce(
      .displays([DisplayFacts(id: DisplayID("d"), number: 1, frame: frame, workArea: frame)]),
      at: 0, config: config)
    return model
  }

  /// Window `id` found by Accessibility where its app has it; `opened` when the window server
  /// said it was just made
  func appear(_ model: inout Model, _ id: WindowID, at frame: CGRect, opened: Bool, at now: Double)
  {
    if opened {
      _ = model.reduce(
        .observed(WindowFact(window: id, kind: .created, frame: frame)), at: now, config: config)
    }
    _ = model.reduce(
      .windowAppeared(
        WindowFacts(
          id: id, pid: 1, bundleID: nil, appName: "A", title: "", kind: .tile, frame: frame)),
      at: now, config: config)
  }

  /// The app reports window `id` at `frame`
  func report(_ model: inout Model, _ id: WindowID, at frame: CGRect, at now: Double) {
    _ = model.reduce(
      .observed(WindowFact(window: id, kind: .resized, frame: frame)), at: now, config: config)
  }

  func tile(_ model: Model, _ id: WindowID = 1) -> CGRect {
    model.layout.placements(at: 100).first { $0.window == id }!.target
  }

  /// One window found at rest in its tile, its app at that size
  func settled() -> Model {
    var model = empty()
    appear(&model, 1, at: CGRect(x: 0, y: 0, width: 10, height: 10), opened: false, at: 0)
    report(&model, 1, at: tile(model), at: 0)
    return model
  }

  @Test func `a new window is unseen until its app has the size, then grows in at its tile`() throws
  {
    var model = empty()
    let cascaded = CGRect(x: 270, y: 120, width: 400, height: 300)
    appear(&model, 1, at: cascaded, opened: true, at: 1)

    let waiting = model.shown(at: 1.1)[1]!
    report(&model, 1, at: CGRect(origin: cascaded.origin, size: tile(model).size), at: 1.1)
    let growing = model.shown(at: 1.15)[1]!

    #expect(!waiting.visible)
    #expect(growing.visible && growing.alpha > 0 && growing.alpha < 1)
    #expect(growing.frame == tile(model))
    let presented = try #require(growing.presented)
    #expect(presented.width < tile(model).width && tile(model).contains(presented))
    #expect(abs(presented.midX - tile(model).midX) < 0.001)
  }

  @Test func `a new window its app has not sized grows in after the limit, never stretched`() throws
  {
    var model = empty()
    appear(&model, 1, at: CGRect(x: 270, y: 120, width: 400, height: 300), opened: true, at: 1)

    let late = model.shown(at: 1 + Transaction.limit + 0.05)[1]!

    #expect(late.visible)
    let presented = try #require(late.presented)
    #expect(abs(presented.width / presented.height - 400.0 / 300) < 0.001)
  }

  @Test func `a resize shows the window as it was until its app has the size, then crossfades`() {
    var model = settled()
    var committer = Committer()
    let narrow = tile(model)
    _ = committer.ops(for: model.shown(at: 1), in: model, at: 1)

    _ = model.reduce(.command(.layout(.setWidth(.proportion(1)))), at: 2, config: config)
    let asked = committer.ops(for: model.shown(at: 2), in: model, at: 2)
    let waiting = committer.ops(for: model.shown(at: 2.1), in: model, at: 2.1)
    report(&model, 1, at: tile(model), at: 2.1)
    let fading = committer.ops(for: model.shown(at: 2.15), in: model, at: 2.15)
    let done = committer.ops(for: model.shown(at: 4), in: model, at: 4)

    #expect(asked == [WindowOp(window: 1, presented: narrow, covered: true, coverAlpha: 1)])
    #expect(waiting.isEmpty)
    #expect(fading.first?.coverAlpha.map { $0 > 0 && $0 < 1 } == true)
    #expect(done.first?.covered == false)
  }

  @Test func `a tile dragged by its left edge is shown at its app's size, its right edge kept`() {
    var model = settled()
    let before = tile(model)

    _ = model.reduce(.gesture(.resizeBegan(1, edges: .left)), at: 1, config: config)
    _ = model.reduce(
      .gesture(.resizeTracked(by: CGSize(width: -100, height: 0), time: 1.05)), at: 1.05,
      config: config)
    let laidOut = model.layout.placements(at: 1.05)[0].frame
    let shown = model.shown(at: 1.05)[1]!.frame!

    #expect(laidOut.width != before.width)
    #expect(shown.size == before.size)
    #expect(shown.maxX == laidOut.maxX)
  }
}
