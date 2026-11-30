// The macOS menu bar items behind the bar's own: a click on a status item presses
// the real item through Accessibility, so macOS opens its own popup. Here, the pure part: which
// of the items Accessibility shows is the one meant, on the clicked screen, and where its popup
// goes so it opens under the bar's item rather than under the real one.
import CoreGraphics

/// A macOS menu bar item that a click on the bar presses.
public enum MenuExtra: Equatable, Sendable {
  /// One of macOS's own, by its Accessibility identifier, such as com.apple.menuextra.wifi.
  case system(identifier: String)
  /// The one the app `bundleId` puts in the menu bar.
  case app(bundleId: String)

  public static let wiFi = MenuExtra.system(identifier: "com.apple.menuextra.wifi")
  public static let sound = MenuExtra.system(identifier: "com.apple.menuextra.sound")
  public static let battery = MenuExtra.system(identifier: "com.apple.menuextra.battery")
  public static let focus = MenuExtra.system(identifier: "com.apple.menuextra.focusmode")
  /// Control Center, which also lists the apps using the microphone and the camera.
  public static let controlCenter = MenuExtra.system(
    identifier: "com.apple.menuextra.controlcenter")

  /// What to press when the screen's menu bar does not show this one: for one of macOS's own,
  /// which it can hide until it is in use, Control Center, which holds its controls and which
  /// every menu bar shows; for an app's, nothing.
  public var standIn: MenuExtra? {
    switch self {
    case .system where self != .controlCenter: .controlCenter
    case .system, .app: nil
    }
  }
}

/// A menu bar item as Accessibility shows it.
public struct MenuBarItem: Equatable, Sendable {
  /// Its Accessibility identifier; nil for none, as an app's item often has.
  public let identifier: String?
  /// In the window server's coordinates (y down).
  public let frame: CGRect

  public init(identifier: String?, frame: CGRect) {
    self.identifier = identifier
    self.frame = frame
  }
}

public enum MenuExtraPlacement {
  /// The place in `items` of the one named `identifier` (any, for nil) on the screen whose frame
  /// is `screen`, in the window server's coordinates: macOS gives each screen its own menu bar,
  /// and the popup opens under the item pressed. nil when that screen shows none.
  public static func item(
    _ identifier: String?, among items: [MenuBarItem], onScreen screen: CGRect
  ) -> Int? {
    items.firstIndex { item in
      (identifier == nil || item.identifier == identifier)
        && screen.contains(CGPoint(x: item.frame.midX, y: item.frame.midY))
    }
  }

  /// How far to move a popup whose visible part macOS put at `visible`, to move it by `shift`
  /// points across: as far as `screen` lets the visible part go, and never further off it than
  /// macOS put it. The popup's window can be wider than what it shows, past the screen's edge.
  public static func popupShift(_ shift: CGFloat, visible: CGRect, within screen: CGRect)
    -> CGFloat
  {
    let lowest = min(0, screen.minX - visible.minX)
    let highest = max(0, screen.maxX - visible.maxX)
    return min(max(shift, lowest), highest)
  }
}
