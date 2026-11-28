// Floating windows stay above tiled ones: tiled windows sit under the other windows of their level,
// as the Dock payload puts them (Dock/payload.m, NORMessageBelow), and a window that floats again
// comes back among the others (NORMessageNormal). Sent only as a window changes between the two.
import NorenCore

final class Layers: Part {
  private let world: World
  /// Tells the parts that follow the focused window that windows went to other levels
  private let relayered: () -> Void
  /// The tiled windows the payload was told to put under the others
  private var below: Set<WindowID> = []

  init(world: World, relayered: @escaping () -> Void) {
    self.world = world
    self.relayered = relayered
  }

  func start() {
    world.onRevision { [unowned self] model in follow(model) }
  }

  private func follow(_ model: Model) {
    let tiled = Set(model.layout.placements(at: 0).filter { !$0.isFloating }.map(\.window))
    let sink = tiled.subtracting(below)
    let lift = below.subtracting(tiled).filter { model.windows[$0] != nil }
    below = tiled
    guard !sink.isEmpty || !lift.isEmpty else { return }
    Task {
      _ = await DockPayload.send(.below, Array(sink))
      _ = await DockPayload.send(.normal, Array(lift))
      relayered()
    }
  }
}
