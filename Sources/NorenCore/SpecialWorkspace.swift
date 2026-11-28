// The special workspace, as Hyprland's scratchpad: an AeroSpace workspace no key goes to, whose
// windows are shown floating over whichever workspace is focused, and put back when hidden
// (Sources/Noren/Special.swift). The bar leaves it out.
import CoreGraphics

public enum SpecialWorkspace {
  /// The AeroSpace workspace that holds the special windows while they are hidden
  public static let name = "special"

  /// Where the `index`th special window shown goes on a screen whose free area (without the menu
  /// bar and Dock) is `visible`: centred, at most four fifths of it each way, each window after
  /// the first a step down and right so all of them can be seen, the steps wrapping before the
  /// last would leave the area. In the window server's coordinates (y down).
  public static func frame(index: Int, in visible: CGRect) -> CGRect {
    let size = CGSize(width: visible.width * 0.8, height: visible.height * 0.8)
    let step: CGFloat = 28
    let room = min(visible.width - size.width, visible.height - size.height) / 2
    let steps = max(1, Int(room / step) + 1)
    let offset = CGFloat(index % steps) * step
    return CGRect(
      x: visible.midX - size.width / 2 + offset, y: visible.midY - size.height / 2 + offset,
      width: size.width, height: size.height)
  }
}
