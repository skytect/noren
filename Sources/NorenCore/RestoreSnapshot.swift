// The apps and windows a session had, saved so they can be brought back after a restart or a
// logout. The JSON is the snapshot file's format (snapshot.json in noren's Application Support
// folder); a snapshot saved by one version of noren is restored by the next.
import Foundation

/// The regular apps that were running, and each one's windows.
public struct RestoreSnapshot: Codable, Equatable, Sendable {
  public struct App: Codable, Equatable, Sendable {
    public var bundleId: String
    public var windows: [Window]

    public init(bundleId: String, windows: [Window]) {
      self.bundleId = bundleId
      self.windows = windows
    }
  }

  public struct Window: Codable, Equatable, Sendable {
    /// The workspace the window was on, as `workspace(of:in:)` names it.
    public var workspace: String
    public var title: String

    public init(workspace: String, title: String) {
      self.workspace = workspace
      self.title = title
    }
  }

  /// The boot it was taken in (kern.bootsessionuuid), new at each boot.
  public var boot: String
  public var apps: [App]
  /// Whether it was taken as the session ended (a logout, restart or shutdown).
  public var ending: Bool

  public init(boot: String, apps: [App], ending: Bool) {
    self.boot = boot
    self.apps = apps
    self.ending = ending
  }

  /// The snapshot of `apps`, in their order, each with its windows among `windows` (in theirs).
  /// Windows of other apps are left out.
  public init(boot: String, apps: [String], windows: [(appId: String?, window: Window)]) {
    var byApp = Dictionary(apps.map { ($0, [Window]()) }, uniquingKeysWith: { first, _ in first })
    for (appId, window) in windows {
      if let appId { byApp[appId]?.append(window) }
    }
    self.init(
      boot: boot, apps: apps.map { App(bundleId: $0, windows: byApp[$0] ?? []) }, ending: false)
  }

  /// Whether noren, starting in the boot `boot`, brings this snapshot's apps back: when it ended
  /// a session, or is from an earlier boot (a crash or power loss marks no end).
  public func isRestored(inBoot boot: String) -> Bool {
    ending || self.boot != boot
  }

  public init(json: Data) throws {
    self = try JSONDecoder().decode(Self.self, from: json)
  }

  public func json() throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return try encoder.encode(self)
  }
}

extension RestoreSnapshot {
  /// How a niri-mode snapshot names a window's workspace: by its name when it has one, else by its
  /// display and its place from the top ("display#index"); WorkspaceIDs start afresh with noren.
  /// nil for a window on no workspace.
  public static func workspace(of window: WindowID, in model: Model) -> String? {
    let floatingOn = model.floating.first { $0.window == window }?.workspace
    for display in model.layout.displays {
      for (index, workspace) in display.workspaces.enumerated()
      where workspace.id == floatingOn || workspace.windows.contains(window) {
        return workspace.name ?? "\(display.id.raw)#\(index)"
      }
    }
    return nil
  }

  /// The workspace a niri-mode snapshot's `name` names in `model`: the one of that name, or the
  /// one at that place on that display, else the display's last (empty) one when it has fewer
  /// now. nil when no such display is attached.
  public static func workspace(named name: String, in model: Model) -> WorkspaceID? {
    let displays = model.layout.displays
    if let named = displays.lazy.flatMap(\.workspaces).first(where: { $0.name == name }) {
      return named.id
    }
    guard let mark = name.lastIndex(of: "#"), let index = Int(name[name.index(after: mark)...]),
      let display = displays.first(where: { $0.id.raw == String(name[..<mark]) }),
      let last = display.workspaces.last
    else { return nil }
    return display.workspaces.indices.contains(index) ? display.workspaces[index].id : last.id
  }
}
