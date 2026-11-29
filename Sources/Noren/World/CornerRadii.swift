// A window's corner radii as macOS rounds them (NorenCore's WindowCorners has the model), for the
// focus ring around it.
//
// The window server's radius comes from SkyLight (Shared/SkyLight.swift), asked once per window
// while it is ringed. The standard window's radius is AppKit's private _cornerRadius of an unshown
// window of noren's own (16 points on macOS 27), and a screen's is NSScreen's private
// _cornerRadius.
import AppKit
import NorenCore
import os

enum CornerRadii {
  /// The radius the window server rounds `window`'s four corners by alike, 0 when it does not say.
  static func serverRadius(of window: CGWindowID) -> CGFloat {
    SkyLight.shared?.radius(of: window) ?? 0
  }

  /// The corners of a window at `frame`, in the window server's coordinates, that the window
  /// server rounds by `serverRadius` (0 when it does not say).
  static func corners(at frame: CGRect, serverRadius: CGFloat) -> WindowCorners {
    if serverRadius > 0 { return WindowCorners(all: serverRadius) }
    let screens = NSScreen.screens
    // AppKit's rule is in Cocoa coordinates: y up from the primary screen's bottom
    let primaryHeight = screens.first?.frame.height ?? 0
    let cocoa = CGRect(
      x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
    guard let index = cocoa.indexOfLargestOverlap(in: screens.map(\.frame)) else {
      return WindowCorners(all: standardRadius)
    }
    return WindowCorners(
      frame: cocoa, radius: standardRadius, screen: screens[index].frame,
      screenRadius: privateCornerRadius(of: screens[index]))
  }

  /// The radius AppKit gives a standard titled window.
  private static let standardRadius: CGFloat = {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: .titled,
      backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    return privateCornerRadius(of: window)
  }()

  private typealias CornerRadiusCall = @convention(c) (AnyObject, Selector) -> CGFloat
  private static var reportedMissingCornerRadius = Set<String>()

  /// AppKit's private _cornerRadius of `object` (an NSWindow or an NSScreen), or 0 if it has none,
  /// which is reported once for each class.
  private static func privateCornerRadius(of object: NSObject) -> CGFloat {
    let selector = NSSelectorFromString("_cornerRadius")
    guard object.responds(to: selector) else {
      let name = String(describing: type(of: object))
      if reportedMissingCornerRadius.insert(name).inserted {
        Problems.report("\(name) has no _cornerRadius; the focus ring's corners may not fit")
      }
      return 0
    }
    return unsafeBitCast(object.method(for: selector), to: CornerRadiusCall.self)(object, selector)
  }
}
