import CoreGraphics
import NorenCore
import os

extension AeroSpaceClient {
  /// The focused window's window server id (%{window-id-native}; AeroSpace's events number windows
  /// their own way); nil when no window is focused, when it fills its monitor, or when AeroSpace
  /// could not be asked, which goes to `log`.
  nonisolated func focusedWindow(log: Logger) async -> CGWindowID? {
    let window: ListedWindow?
    do {
      window = try await run(
        ["list-windows", "--focused", "--json", "--format", ListedWindow.format],
        as: [ListedWindow].self
      ).first
    } catch AeroSpaceError.noWindowFocused {
      return nil
    } catch {
      log.error("could not read the focused window: \(error, privacy: .public)")
      return nil
    }
    guard let window, !window.isFullscreen else { return nil }
    return window.nativeId
  }
}
