import CoreGraphics
import NorenCore
import Testing

@Suite struct WorldCommitTests {
  let config = WorldConfig(layout: LayoutOptions().withoutMotion)

  /// A display and one tiled window, the window's app having it at `size`
  func world(size: CGSize) -> Model {
    var model = Model(config: config)
    let frame = CGRect(x: 0, y: 0, width: 1200, height: 800)
    _ = model.reduce(
      .displays([DisplayFacts(id: DisplayID("d"), number: 1, frame: frame, workArea: frame)]),
      at: 0, config: config)
    _ = model.reduce(
      .windowAppeared(
        WindowFacts(
          id: 1, pid: 1, bundleID: nil, appName: "A", title: "", kind: .tile,
          frame: CGRect(origin: .zero, size: size))), at: 0, config: config)
    return model
  }

  func target(_ model: Model) -> CGRect { model.shown(at: 1)[1]!.frame! }

  func resized(_ model: inout Model, to size: CGSize) {
    _ = model.reduce(
      .observed(WindowFact(window: 1, kind: .resized, frame: CGRect(origin: .zero, size: size))),
      at: 1, config: config)
  }

  @Test func `a new window shows once its app has it at the size asked, moved there first`() {
    var model = world(size: CGSize(width: 10, height: 10))
    var committer = Committer()

    let early = committer.ops(for: model.shown(at: 1), in: model, at: 1)
    resized(&model, to: target(model).size)
    let sized = committer.ops(for: model.shown(at: 1.05), in: model, at: 1.05)
    let after = committer.ops(for: model.shown(at: 1.1), in: model, at: 1.1)

    #expect(early == [WindowOp(window: 1, origin: target(model).origin)])
    #expect(sized == [WindowOp(window: 1, visible: true)])
    #expect(after.isEmpty)
  }

  @Test func `a new window whose app keeps another size shows after the limit regardless`() {
    let model = world(size: CGSize(width: 10, height: 10))
    var committer = Committer()

    _ = committer.ops(for: model.shown(at: 1), in: model, at: 1)
    let before = committer.ops(for: model.shown(at: 1.2), in: model, at: 1.2)
    let limit = committer.ops(
      for: model.shown(at: 1 + Committer.revealLimit), in: model, at: 1 + Committer.revealLimit)

    #expect(before.isEmpty)
    #expect(limit.contains { $0.visible == true })
  }

  @Test func `a new window hidden before it was revealed leaves the committer idle`() {
    let model = world(size: CGSize(width: 10, height: 10))
    var committer = Committer()
    _ = committer.ops(for: model.shown(at: 1), in: model, at: 1)

    _ = committer.ops(for: [1: Shown(frame: nil, visible: false)], in: model, at: 1.1)

    #expect(committer.isIdle)
  }

  @Test func `a shown window is covered while its app resizes it, uncovered once it has`() {
    var model = world(size: .zero)
    var committer = Committer()
    resized(&model, to: target(model).size)
    _ = committer.ops(for: model.shown(at: 1), in: model, at: 1)

    resized(&model, to: CGSize(width: 50, height: 50))
    let resizing = committer.ops(for: model.shown(at: 2), in: model, at: 2)
    resized(&model, to: target(model).size)
    let done = committer.ops(for: model.shown(at: 3), in: model, at: 3)

    #expect(resizing == [WindowOp(window: 1, presented: target(model), covered: true)])
    #expect(done == [WindowOp(window: 1, covered: false)])
  }

  @Test func `a cover comes down after its limit when the app keeps another size, and stays down`()
  {
    var model = world(size: .zero)
    var committer = Committer()
    resized(&model, to: target(model).size)
    _ = committer.ops(for: model.shown(at: 1), in: model, at: 1)
    resized(&model, to: CGSize(width: 50, height: 50))
    _ = committer.ops(for: model.shown(at: 2), in: model, at: 2)

    let late = 2 + Committer.coverLimit
    let limit = committer.ops(for: model.shown(at: late), in: model, at: late)
    let after = committer.ops(for: model.shown(at: late + 1), in: model, at: late + 1)

    #expect(limit.contains { $0.covered == false })
    #expect(after.isEmpty)
    #expect(committer.isIdle)
  }

  @Test func `a window moved by someone else is moved back, one moved by the Dock is not`() {
    var model = world(size: .zero)
    var committer = Committer()
    resized(&model, to: target(model).size)
    _ = committer.ops(for: model.shown(at: 1), in: model, at: 1)
    let origin = target(model).origin

    committer.observe(
      WindowFact(window: 1, kind: .moved, frame: CGRect(origin: origin, size: .zero)))
    let ours = committer.ops(for: model.shown(at: 2), in: model, at: 2)
    committer.observe(
      WindowFact(window: 1, kind: .moved, frame: CGRect(x: 5, y: 5, width: 0, height: 0)))
    let theirs = committer.ops(for: model.shown(at: 3), in: model, at: 3)

    #expect(ours.isEmpty)
    #expect(theirs == [WindowOp(window: 1, origin: origin)])
  }

  @Test func `a move the Dock made a frame ago, rounded to whole points, is still its own`() {
    var model = world(size: .zero)
    var committer = Committer()
    resized(&model, to: target(model).size)
    var shown = model.shown(at: 1)
    _ = committer.ops(for: shown, in: model, at: 1)
    let first = target(model)
    shown[1]?.frame = first.offsetBy(dx: 40, dy: 0)
    _ = committer.ops(for: shown, in: model, at: 1.02)

    let late = committer.observe(
      WindowFact(window: 1, kind: .moved, frame: first.offsetBy(dx: 0.4, dy: -0.3)))
    let other = committer.observe(
      WindowFact(window: 1, kind: .moved, frame: first.offsetBy(dx: 7, dy: 0)))

    #expect(late)
    #expect(!other)
  }

  @Test func `a window noren does not place is shown once, where its app has it`() {
    var model = world(size: .zero)
    _ = model.reduce(
      .windowAppeared(
        WindowFacts(
          id: 2, pid: 1, bundleID: nil, appName: "A", title: "", kind: .ignore,
          frame: CGRect(x: 5, y: 5, width: 50, height: 50))), at: 1, config: config)
    var committer = Committer()

    let first = committer.ops(for: model.shown(at: 1), in: model, at: 1).filter { $0.window == 2 }
    let second = committer.ops(for: model.shown(at: 2), in: model, at: 2).filter { $0.window == 2 }

    #expect(first == [WindowOp(window: 2, visible: true)])
    #expect(second.isEmpty)
  }

  @Test func `a hidden window is hidden once`() {
    var model = world(size: .zero)
    var committer = Committer()
    _ = model.reduce(.command(.moveToSpecial(1)), at: 1, config: config)

    let first = committer.ops(for: model.shown(at: 1), in: model, at: 1)
    let second = committer.ops(for: model.shown(at: 2), in: model, at: 2)

    #expect(first == [WindowOp(window: 1, visible: false)])
    #expect(second.isEmpty)
  }

  @Test func `a hidden window reported created again is hidden again`() {
    var model = world(size: .zero)
    var committer = Committer()
    _ = model.reduce(.command(.moveToSpecial(1)), at: 1, config: config)
    _ = committer.ops(for: model.shown(at: 1), in: model, at: 1)

    committer.observe(WindowFact(window: 1, kind: .created, frame: .zero))
    let again = committer.ops(for: model.shown(at: 2), in: model, at: 2)

    #expect(again == [WindowOp(window: 1, visible: false)])
  }

  @Test func `the overview zooms a shown window where it is, and closing it puts it back`() {
    var model = world(size: .zero)
    var committer = Committer()
    resized(&model, to: target(model).size)
    let frame = target(model)
    _ = committer.ops(for: model.shown(at: 1), in: model, at: 1)

    _ = model.reduce(.command(.toggleOverview), at: 2, config: config)
    let opened = committer.ops(for: model.shown(at: 2), in: model, at: 2)
    _ = model.reduce(.command(.toggleOverview), at: 3, config: config)
    let closed = committer.ops(for: model.shown(at: 3), in: model, at: 3)

    // The 1200 by 800 display's middle is 600, 400: half the frame's offset from it, half its size
    let zoomed = CGRect(
      x: 600 + (frame.minX - 600) / 2, y: 400 + (frame.minY - 400) / 2, width: frame.width / 2,
      height: frame.height / 2)
    #expect(opened == [WindowOp(window: 1, presented: zoomed)])
    #expect(closed == [WindowOp(window: 1, presented: WindowOp.unpresented)])
  }

  @Test func `closing the overview clears the zoom of a window that is hidden once it closes`() {
    var model = world(size: .zero)
    var committer = Committer()
    resized(&model, to: target(model).size)
    _ = committer.ops(for: model.shown(at: 1), in: model, at: 1)
    _ = model.reduce(.command(.toggleOverview), at: 2, config: config)
    _ = committer.ops(for: model.shown(at: 2), in: model, at: 2)

    _ = model.reduce(.command(.toggleOverview), at: 3, config: config)
    _ = model.reduce(.command(.moveToSpecial(1)), at: 3, config: config)
    let closed = committer.ops(for: model.shown(at: 3), in: model, at: 3)

    #expect(closed == [WindowOp(window: 1, visible: false, presented: WindowOp.unpresented)])
  }

  @Test func `closing the overview clears the zoom of a window its app kept shorter than asked`() {
    var model = world(size: .zero)
    var committer = Committer()
    let asked = target(model).size
    resized(&model, to: CGSize(width: asked.width, height: asked.height - 24))
    _ = committer.ops(for: model.shown(at: 1), in: model, at: 1)

    _ = model.reduce(.command(.toggleOverview), at: 2, config: config)
    _ = committer.ops(for: model.shown(at: 2), in: model, at: 2)
    _ = model.reduce(.command(.toggleOverview), at: 3, config: config)
    let closed = committer.ops(for: model.shown(at: 3), in: model, at: 3)

    #expect(closed.first?.presented == WindowOp.unpresented)
  }
}
