// The windows under the focused one shown darker, by the Dock payload (Dock/shade.m): each time
// Focus tells the focused window, and after each event that may change its level, noren tells the
// payload which window it is. At once, with no fade: focus moves many times a day. A window filling its monitor, or no
// window focused, dims nothing. Without the payload nothing is dimmed.
import AppKit
import NorenCore
import NorenPrivate
import os

final class Shade: Part {
  private let focus: Focus
  private static let afterSwitch = Duration.milliseconds(300)
  private let opacity: Float
  /// The latest send to the payload; each waits for the one before
  private var sending: Task<Void, Never>?

  init(config: DimConfig, focus: Focus) {
    self.focus = focus
    opacity = Float(config.opacity)
  }

  func start() {
    focus.observe { [unowned self] in send($0) }
    // A screen added, taken away or resized: the payload fits its dimming to the screens again
    NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [unowned self] _ in
      MainActor.assumeIsolated { refresh() }
    }
  }

  func handle(_ event: AeroSpaceEvent) {
    switch event {
    // The workspace's windows may still be coming back from their corner: again once they are
    case .focusedWorkspaceChanged:
      Task { [weak self] in
        try? await Task.sleep(for: Self.afterSwitch)
        self?.refresh()
      }
    default: break
    }
  }

  /// Puts the dimming under the focused window again: its level may have changed.
  func refresh() {
    send(focus.window)
  }

  /// Puts the dimming under `window`, or takes it away for nil.
  private func send(_ window: CGWindowID?) {
    sending = Task { [previous = sending, opacity] in
      await previous?.value
      let shade = NORShade(window: window ?? 0, opacity: opacity, pid: getpid())
      _ = await DockPayload.send(.shade, value: shade)
    }
  }
}
