import CoreGraphics
import NorenCore
import Testing

/// noren started again over a layout it kept.
@Suite struct RestartTests {
  let config = WorldConfig(layout: LayoutOptions().withoutMotion)
  let screen = CGRect(x: 0, y: 0, width: 1200, height: 800)

  func isSizeAsk(_ effect: Effect, of window: WindowID) -> Bool {
    if case .setSize(window, _, _, _) = effect { return true }
    return false
  }

  @Test func `a kept window is asked for its size once its app reports it, not before`() {
    var kept = Layout(
      displays: [DisplaySpec(id: DisplayID("d"), frame: screen, workArea: screen)],
      options: config.layout)
    kept.apply(.open(1), at: 0)
    var model = Model(config: config, saved: kept)

    let early = model.reduce(
      .displays([DisplayFacts(id: DisplayID("d"), number: 1, frame: screen, workArea: screen)]),
      at: 1, config: config)
    let reported = model.reduce(
      .windowAppeared(
        WindowFacts(
          id: 1, pid: 1, bundleID: nil, appName: "A", title: "", kind: .tile,
          frame: CGRect(x: 0, y: 0, width: 300, height: 300))), at: 1, config: config)

    #expect(!early.contains { isSizeAsk($0, of: 1) })
    #expect(reported.contains { isSizeAsk($0, of: 1) })
  }
}
