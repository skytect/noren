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
