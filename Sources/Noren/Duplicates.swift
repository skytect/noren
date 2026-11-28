// Says when an app starts while another copy of it, from another place, is running
// (NorenCore/DuplicateApps): the person decides which copy goes.
import AppKit
import NorenCore

final class Duplicates: Part {
  func start() {
    _ = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
    ) { note in
      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
      MainActor.assumeIsolated {
        guard let app, let launched = Self.copy(app) else { return }
        let running = NSWorkspace.shared.runningApplications.compactMap(Self.copy)
        let others = DuplicateApps.others(of: launched, among: running)
        guard !others.isEmpty else { return }
        let name = app.localizedName ?? launched.bundleId
        Problems.report(
          "Two copies of \(name) are running: \(launched.path), and \(others.joined(separator: ", "))"
        )
      }
    }
  }

  private static func copy(_ app: NSRunningApplication) -> RunningCopy? {
    guard let bundleId = app.bundleIdentifier,
      let path = app.bundleURL?.resolvingSymlinksInPath().path
    else { return nil }
    return RunningCopy(bundleId: bundleId, path: path)
  }
}
