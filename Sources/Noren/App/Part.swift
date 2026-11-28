import NorenCore

/// One of noren's parts: the bar, the strip, the border and so on. Each is made from its config
/// section in makeParts, started once, then handed every AeroSpace event, all on the main actor.
protocol Part: AnyObject {
  /// Starts the part. Called once, before any event.
  func start()
  /// Readies AeroSpace each time the connection to it opens, before any part is handed
  /// `.connected`: awaited part by part, with AeroSpace's events held until all are done, so the
  /// parts read AeroSpace as it is once ready, not on the way there.
  func prepare() async
  /// Follows `event`; `.connected` first, and again each time AeroSpace comes back.
  func handle(_ event: AeroSpaceEvent)
  /// Follows a request from the `noren` command; most parts take none.
  func handle(_ request: Request)
}

extension Part {
  func start() {}
  func prepare() async {}
  func handle(_ event: AeroSpaceEvent) {}
  func handle(_ request: Request) {}
}
