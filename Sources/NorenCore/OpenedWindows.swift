// The windows opened while noren runs, each handed out once: what sticky apps, swallowing and
// learned placement act on. A window found already open (at start, or as Accessibility finds it)
// is not one; Model's `opened` says which are.

/// Hands out each window of the model that opened, once.
public struct OpenedWindows {
  /// The opened windows handed out so far that are still open
  private var handed: Set<WindowID> = []

  public init() {}

  /// The windows opened since the last call, in id order.
  public mutating func take(from model: Model) -> [WindowID] {
    handed.formIntersection(model.windows.keys)
    let new = model.windows.values.filter { $0.opened && !handed.contains($0.id) }.map(\.id)
    handed.formUnion(new)
    return new.sorted()
  }
}
