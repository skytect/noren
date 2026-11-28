import NorenCore

/// One of noren's parts: the bar, the border, the windows and so on. Each is made from its config
/// section in makeParts, started once, and reads the World; all on the main actor.
protocol Part: AnyObject {
  /// Starts the part. Called once.
  func start()
  /// Follows a request from the `noren` command; most parts take none.
  func handle(_ request: Request)
}

extension Part {
  func start() {}
  func handle(_ request: Request) {}
}
