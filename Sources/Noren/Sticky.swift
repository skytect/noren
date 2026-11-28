// Pinned windows, floating over every workspace of their display: `noren pin` pins the focused
// window or unpins it (the World does that, Command(request:in:)), and this part pins the windows
// of the apps [sticky] apps names as they open (picture in picture, a call). The World keeps them
// (Model's sticky flag): they float, and go along with each workspace shown.
import NorenCore
import os

final class Sticky: Part {
  private let log = Logger(subsystem: "local.noren", category: "sticky")
  private let world: World
  private let apps: Set<String>
  /// The windows already seen, so each is pinned once, as it opens
  private var seen: Set<WindowID> = []

  init(config: StickyConfig, world: World) {
    self.world = world
    apps = Set(config.apps)
  }

  func start() {
    world.onRevision { [unowned self] model in pinOpened(in: model) }
  }

  /// Pins each window of the [sticky] apps that opened since the last revision.
  private func pinOpened(in model: Model) {
    let windows = Set(model.windows.keys)
    // Seen before sending: a command sent here may come back as a revision at once
    let opened = windows.subtracting(seen)
    seen = windows
    for id in opened {
      guard let window = model.windows[id], let app = window.bundleID, apps.contains(app),
        !window.sticky
      else { continue }
      log.info("pinning window \(id) of \(app, privacy: .public) as it opens")
      world.send(.toggleSticky(id))
    }
  }
}
