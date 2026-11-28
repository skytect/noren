// Where the pointer goes as keyboard focus moves (the Pointer part): to the middle of where the
// newly focused window settles, or, when focus moves to an empty workspace on another display, to
// the middle of that display's work area. It stays where it is when it is already there, and when
// it is outside every work area: on the bar, where a click picked the workspace.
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
    let area: CGRect?
    if let window = focus.window {
      guard window != last.window else { return nil }
      area = layout.placements(at: 0).first { $0.window == window }?.target
    } else {
      guard focus.display != last.display else { return nil }
      area = display?.spec.workArea
    }
    guard let area, !area.contains(pointer) else { return nil }
    return CGPoint(x: area.midX, y: area.midY)
  }
}
