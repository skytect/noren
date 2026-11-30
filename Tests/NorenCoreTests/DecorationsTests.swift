import CoreGraphics
import NorenCore
import Testing

@Suite struct DecorationsTests {
  let still = WorldConfig(layout: LayoutOptions().withoutMotion)
  let left = CGRect(x: 0, y: 0, width: 1200, height: 800)
  let right = CGRect(x: 1200, y: 0, width: 1200, height: 800)
  let style = DecorationStyle(
    width: 4, start: RGBA(red: 0, green: 0, blue: 1), end: RGBA(red: 1, green: 0, blue: 1))

  /// Displays at `frames`, with no bar
  func world(_ frames: [CGRect], config: WorldConfig) -> Model {
    var model = Model(config: config)
    _ = model.reduce(
      .displays(
        frames.enumerated().map { index, frame in
          DisplayFacts(
            id: DisplayID("\(index)"), number: UInt32(index + 1), frame: frame, workArea: frame)
        }), at: 0, config: config)
    return model
  }

  /// Window `window` found open with its top-left at `origin`, so on the display there
  func open(
    _ window: WindowID, in model: inout Model, at time: Double, config: WorldConfig,
    origin: CGPoint = .zero
  ) {
    _ = model.reduce(
      .windowAppeared(
        WindowFacts(
          id: window, pid: Int32(window), bundleID: "app\(window)", appName: "App",
          title: "\(window)", kind: .tile,
          frame: CGRect(origin: origin, size: CGSize(width: 300, height: 300)))), at: time,
      config: config)
  }

  /// The decorations at `time`, every window shown by the Dock, every corner 10 points
  func decorations(_ model: Model, at time: Double, isShown: (WindowID) -> Bool = { _ in true })
    -> [Decoration]
  {
    model.decorations(
      shown: model.shown(at: time), isShown: isShown, style: style,
      corners: { _, _ in WindowCorners(all: 10) }, at: time)
  }

  @Test func `the focus ring grows and fades in with a window opening`() throws {
    let config = WorldConfig(layout: LayoutOptions())
    var model = world([left], config: config)
    let app = CGRect(x: 0, y: 0, width: 300, height: 300)
    _ = model.reduce(
      .observed(WindowFact(window: 1, kind: .created, frame: app)), at: 1, config: config)
    open(1, in: &model, at: 1, config: config)
    let tile = model.layout.placements(at: 5)[0].target
    _ = model.reduce(
      .observed(WindowFact(window: 1, kind: .resized, frame: tile)), at: 1.1, config: config)

    let growing = try #require(model.shown(at: 1.12)[1]?.presented)
    let ring = try #require(decorations(model, at: 1.12).first { $0.shape == .ring(width: 4) })

    #expect(ring.frame == growing.insetBy(dx: -4, dy: -4))
    #expect(ring.start.alpha > 0 && ring.start.alpha < 1)
  }

  @Test func `the focus ring rides outside its window through a glide, in the same frame`() {
    let config = WorldConfig(layout: LayoutOptions())
    var model = world([left], config: config)
    for window: WindowID in 1...3 { open(window, in: &model, at: 0, config: config) }
    _ = model.reduce(.command(.layout(.focus(.left))), at: 10, config: config)
    _ = model.reduce(.command(.layout(.focus(.left))), at: 10, config: config)

    let midGlide = 10.05
    let window = model.shown(at: midGlide)[1]!.frame!
    let rings = decorations(model, at: midGlide).filter { $0.shape == .ring(width: 4) }

    #expect(window != model.shown(at: 20)[1]!.frame!)
    #expect(rings.count == 1)
    #expect(rings.first?.frame == window.insetBy(dx: -4, dy: -4))
    #expect(rings.first?.corners == WindowCorners(all: 14))
    #expect(rings.first?.start == style.start)
    #expect(rings.first?.window == 1)
  }

  @Test func `a window the Dock still holds hidden has no ring`() {
    var model = world([left], config: still)
    open(1, in: &model, at: 0, config: still)

    #expect(decorations(model, at: 1, isShown: { _ in false }).isEmpty)
  }

  @Test func `the active window of an unfocused display has a ring in niri's inactive colour`() {
    var model = world([left, right], config: still)
    open(1, in: &model, at: 0, config: still)
    open(2, in: &model, at: 0, config: still, origin: right.origin)
    _ = model.reduce(.command(.focusWindow(2)), at: 1, config: still)

    let rings = decorations(model, at: 2).filter { $0.shape == .ring(width: 4) }

    #expect(rings.map(\.window).sorted() == [1, 2])
    #expect(
      rings.first { $0.window == 1 }?.start == RGBA(red: 80 / 255, green: 80 / 255, blue: 80 / 255))
    #expect(rings.first { $0.window == 2 }?.start == style.start)
  }

  @Test func `a fullscreen window has no ring`() {
    var model = world([left], config: still)
    open(1, in: &model, at: 0, config: still)
    _ = model.reduce(.command(.layout(.toggleFullscreen)), at: 1, config: still)

    #expect(decorations(model, at: 2).isEmpty)
  }

  @Test
  func `a tabbed column has a segment per tab in the gap left of it, the active one coloured`() {
    var model = world([left], config: still)
    open(1, in: &model, at: 0, config: still)
    open(2, in: &model, at: 0, config: still)
    _ = model.reduce(.command(.layout(.consumeOrExpel(.left))), at: 1, config: still)
    _ = model.reduce(.command(.layout(.toggleTabbed)), at: 1, config: still)

    let column = model.shown(at: 2)[2]!.frame!
    let tabs = decorations(model, at: 2).filter { $0.focuses != nil }

    #expect(tabs.map(\.focuses) == [1, 2])
    #expect(column.height == 768)
    #expect(tabs.allSatisfy { $0.frame.minX == column.minX - 9 && $0.frame.width == 4 })
    #expect(tabs.map(\.frame.minY) == [column.minY + 192, column.minY + 384])
    #expect(tabs.map(\.frame.height) == [192, 192])
    #expect(tabs.map(\.start) == [DecorationStyle.inactive, style.start])
  }
}
