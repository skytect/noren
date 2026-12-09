// Work done one item at a time on the main actor, in the order it was handed over, as each of
// noren's parts does with its calls to AeroSpace and the Dock payload: an item that waits (on
// AeroSpace's answer, say) holds the ones after it, so they see what it left.

/// Work run one item after another, each once the one before it has finished.
@MainActor
public final class SerialQueue {
  /// The item enqueued last, which the next one waits for
  private var last: Task<Void, Never>?

  public init() {}

  /// Runs `work` once everything enqueued before it has finished. The task returned ends when
  /// `work` has.
  @discardableResult
  public func enqueue(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
    let task = Task { [previous = last] in
      await previous?.value
      await work()
    }
    last = task
    return task
  }
}
