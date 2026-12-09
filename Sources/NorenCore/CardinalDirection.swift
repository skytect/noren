// A direction of AeroSpace's `move` and `focus-monitor`, and the screen it leads to, chosen as
// AeroSpace chooses it (MonitorInfo.findRelativeMonitor in Sources/AppBundle/command/impl/
// FocusMonitorCommand.swift at the commit nix/aerospace/package.nix pins), so a key that sends a
// tiled window to a screen sends noren's floating ones to the same screen.
import CoreGraphics

/// left, down, up or right, as AeroSpace's commands spell them.
public enum CardinalDirection: String, Sendable, CaseIterable {
  case left, down, up, right

  /// The screen this way from the screen at `current`, among the screens at `screens` (frames in
  /// the window server's coordinates, y down, `current` among them); nil when none lies this way.
  /// As AeroSpace: the screens beside `current` (sharing some of its height) count for left and
  /// right, the others for up and down; with `current`, they are ordered by their left edge, then
  /// their top, and the next one in that order is the screen this way.
  public func screen(from current: CGRect, among screens: [CGRect]) -> CGRect? {
    let sideways = self == .left || self == .right
    let inLine = screens.filter {
      $0.origin == current.origin || Self.beside($0, current) == sideways
    }
    .sorted { ($0.minX, $0.minY) < ($1.minX, $1.minY) }
    guard let here = inLine.firstIndex(where: { $0.origin == current.origin }) else { return nil }
    let there = here + (self == .right || self == .down ? 1 : -1)
    return inLine.indices.contains(there) ? inLine[there] : nil
  }

  /// Whether `screen` and `other` share some height, so lie side by side
  private static func beside(_ screen: CGRect, _ other: CGRect) -> Bool {
    max(screen.minY, other.minY) < min(screen.maxY, other.maxY)
  }
}
