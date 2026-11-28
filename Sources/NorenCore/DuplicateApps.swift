// Two copies of one app running at once: the same bundle id from two places, as when an app's own
// updater installs a second copy beside the one a package manager put there, or a login item keeps
// an old copy's path. Each copy runs its own key bindings and servers, and they fight. noren says so
// (Duplicates.swift); it stops neither, as which copy is the right one is the person's to say.

/// A running app, as far as telling copies apart goes.
public struct RunningCopy: Equatable, Sendable {
  public let bundleId: String
  public let path: String

  public init(bundleId: String, path: String) {
    self.bundleId = bundleId
    self.path = path
  }
}

public enum DuplicateApps {
  /// The places other than `launched`'s that its app also runs from among `running`, sorted
  public static func others(of launched: RunningCopy, among running: [RunningCopy]) -> [String] {
    Set(
      running.filter { $0.bundleId == launched.bundleId && $0.path != launched.path }.map(\.path)
    ).sorted()
  }
}
