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
  /// The sends to the payload, in order
  private let sends = SerialQueue()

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

  private var switchTask: Task<Void, Never>?
  private var sendGeneration: UInt64 = 0

  func handle(_ event: AeroSpaceEvent) {
    switch event {
    // The workspace's windows may still be coming back from their corner: again once they are
    case .focusedWorkspaceChanged:
      switchTask?.cancel()
      switchTask = Task { [weak self] in
        try? await Task.sleep(for: Self.afterSwitch)
        guard !Task.isCancelled else { return }
        self?.refresh()
      }
    default: break
    }
  }

  /// Puts the dimming under the focused window again: its level may have changed.
  func refresh() {
    send(focus.window)
  }

  /// Puts the dimming under `window`, or takes it away for nil, coalescing rapid bursts.
  private func send(_ window: CGWindowID?) {
    sendGeneration &+= 1
    let gen = sendGeneration
    sends.enqueue { [self, opacity] in
      guard gen == sendGeneration else { return }
      let shade = NORShade(window: window ?? 0, opacity: opacity, pid: getpid())
      _ = await DockPayload.send(.shade, value: shade)
    }
  }
}
