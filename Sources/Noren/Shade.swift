// The windows under the focused one shown darker, by the Dock payload (Dock/shade.m): after each
// event that may change the focused window, or its level, noren tells the payload which window it
// is. At once, with no fade: focus moves many times a day. A window filling its monitor, or no
// window focused, dims nothing. Without the payload nothing is dimmed.
import AppKit
import NorenCore
import NorenPrivate
import os

final class Shade: Part {
  private let log = Logger(subsystem: "local.noren", category: "shade")
  private let aeroSpace: AeroSpaceClient
  private static let afterSwitch = Duration.milliseconds(300)
  private let opacity: Float
  /// The latest focus read and sent; each waits for the one before
  private var following: Task<Void, Never>?

  init(config: DimConfig, aeroSpace: AeroSpaceClient) {
    self.aeroSpace = aeroSpace
    opacity = Float(config.opacity)
  }

  func start() {
    // A screen added, taken away or resized: the payload fits its dimming to the screens again
    NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [unowned self] _ in
      MainActor.assumeIsolated { refresh() }
    }
  }

  func handle(_ event: AeroSpaceEvent) {
    switch event {
    // A binding may have floated the window or made it fill its monitor
    case .connected, .focusChanged, .bindingTriggered: refresh()
    // The workspace's windows may still be coming back from their corner: again once they are
    case .focusedWorkspaceChanged:
      refresh()
      Task { [weak self] in
        try? await Task.sleep(for: Self.afterSwitch)
        self?.refresh()
      }
    default: break
    }
  }

  /// Puts the dimming under the focused window again: it or its level may have changed.
  func refresh() {
    following = Task { [previous = following, aeroSpace, log, opacity] in
      await previous?.value
      let window = await aeroSpace.focusedWindow(log: log) ?? 0
      let shade = NORShade(window: window, opacity: opacity, pid: getpid())
      _ = await DockPayload.send(.shade, value: shade)
    }
  }
}
