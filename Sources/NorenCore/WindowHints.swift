// Window hints, as Vimium's link hints: a letter on each window on screen, typed to focus it.
// Letters go to windows the way the keys lie: home row first, from the left.
import CoreGraphics

public enum WindowHints {
  /// The letters in the order windows get them
  public static let letters = Array("asdfghjklqwertyuiopzxcvbnm")

  /// A letter for each of `windows` (each with its frame, y down), from the leftmost, and of
  /// windows one above the other the top one first; windows past the last letter get none.
  public static func assign<ID>(_ windows: [(id: ID, frame: CGRect)]) -> [(
    id: ID, letter: Character
  )] {
    let ordered = windows.sorted {
      ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY)
    }
    return zip(ordered, letters).map { ($0.id, $1) }
  }
}

extension WindowHints {
  /// The windows to letter in niri mode at `now`: the tiles where they settle on the workspaces
  /// shown, then the windows floating over those workspaces, where the window server has them.
  /// Windows in the special workspace get none.
  public static func windows(in model: Model, at now: Double) -> [(id: WindowID, frame: CGRect)] {
    let tiles = model.layout.placements(at: now).filter(\.isTargetVisible).map {
      (id: $0.window, frame: $0.target)
    }
    let shown = Set(model.layout.displays.map { $0.workspaces[$0.activeWorkspace].id })
    let floating = model.floating.compactMap { floating -> (id: WindowID, frame: CGRect)? in
      guard shown.contains(floating.workspace), let window = model.windows[floating.window],
        !window.special, let frame = window.actual
      else { return nil }
      return (floating.window, frame)
    }
    return (tiles + floating).filter { model.windows[$0.id]?.special != true }
  }
}
