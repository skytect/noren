// Floating windows stay above tiled ones (WindowLayers): after each AeroSpace event that may move a
// window, open one or change its layout (all but a key pressed or a mode entered), the windows are
// listed again, compared with the levels the window server has them at, and the Dock payload
// (Dock/payload.m) puts the newly tiled ones under the other windows and brings back the ones
// floated, made fullscreen or minimized. Without the payload in the Dock, or with one from before
// noren knew to ask (the Dock loads a new one only when it restarts), nothing changes: only the
// Dock may change another app's window level (docs/dock.md).
import CoreGraphics
import NorenCore
import os

final class Layers: Part {
  private let log = Logger(subsystem: "local.noren", category: "layers")
  private let aeroSpace: AeroSpaceClient
  /// Tells the parts that follow the focused window that windows went to other levels
  private let relayered: () -> Void
  /// The looks, one at a time
  private let looks = SerialQueue()

  init(aeroSpace: AeroSpaceClient, relayered: @escaping () -> Void) {
    self.aeroSpace = aeroSpace
    self.relayered = relayered
  }

  func handle(_ event: AeroSpaceEvent) {
    switch event {
    // What a key does comes as its own events; focus changes never alter tiled vs floating state
    case .modeChanged, .bindingTriggered, .focusChanged: return
    default: break
    }
    refresh()
  }

  /// Re-checks window sublevels so tiled windows stay sunk below floating windows and Special's dim.
  func refresh() {
    looks.enqueue { [self] in await look() }
  }

  private func look() async {
    guard let skyLight = SkyLight.shared else { return }
    let windows: [ListedWindow]
    do {
      windows = try await aeroSpace.snapshot().windows
    } catch {
      log.error("could not list the windows: \(error, privacy: .public)")
      return
    }
    let current = Set(windows.compactMap(\.nativeId).filter(skyLight.isBelow))
    let layers = WindowLayers(from: current, to: windows)
    guard !layers.isEmpty else { return }
    async let sunk = DockPayload.send(.below, layers.below)
    async let raised = DockPayload.send(.normal, layers.normal)
    _ = await (sunk, raised)
    relayered()
  }
}
