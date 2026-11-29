// Where the pointer goes as keyboard focus moves (the Pointer part), as niri's
// `warp-mouse-to-focus` in its default mode (niri.rs:1090-1123, 1186-1218): into the newly focused
// window where it settles on screen, moving only along the axis that takes it there, both axes to
// the middle when focus changed display, or to the middle of that display's work area when focus
// moves to an empty workspace there. It stays where it is when it is already in, and when it is
// outside every work area: on the bar, where a click picked the workspace.
import CoreGraphics

/// Follows focus through the model's revisions and says where the pointer goes.
public struct PointerFollower {
  private struct Focus: Equatable {
    let window: WindowID?
    let display: DisplayID?
  }

  /// The focus at the last revision; nil before the first, whose focus the pointer did not follow
  private var last: Focus?

  public init() {}

  /// Where the pointer, now at `pointer`, goes for `model`'s focus; nil to leave it.
  public mutating func target(for model: Model, pointer: CGPoint) -> CGPoint? {
    let layout = model.layout
    let display =
      layout.displays.indices.contains(layout.focusedDisplay)
      ? layout.displays[layout.focusedDisplay] : nil
    let focus = Focus(window: model.focusedWindow, display: display?.id)
    defer { last = focus }
    guard let last, focus != last,
      layout.displays.contains(where: { $0.spec.workArea.contains(pointer) })
    else { return nil }
    let crossed = focus.display != last.display
    let area: CGRect
    if let window = focus.window {
      // The part of the window on its display once the view settles (niri
      // `active_window_visual_rectangle`, scrolling.rs:2637-2651)
      guard window != last.window,
        let placement = layout.placements(at: 0).first(where: { $0.window == window }),
        let screen = layout.displays.first(where: { $0.id == placement.display })?.spec.frame
      else { return nil }
      area = placement.target.intersection(screen)
    } else {
      guard crossed, let workArea = display?.spec.workArea else { return nil }
      area = workArea
    }
    guard !area.isNull, !area.contains(pointer) else { return nil }
    let middle = CGPoint(x: area.midX, y: area.midY)
    if crossed { return middle }
    if (area.minY...area.maxY).contains(pointer.y) { return CGPoint(x: middle.x, y: pointer.y) }
    if (area.minX...area.maxX).contains(pointer.x) { return CGPoint(x: pointer.x, y: middle.y) }
    return middle
  }
}
