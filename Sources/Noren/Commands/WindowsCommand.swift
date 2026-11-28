// `noren windows`: the displays and windows as noren sees them. Each display is listed by the id
// `[[layout.display]]` names it by; each window by its id, whether it tiles, floats or is left
// alone, its app, where it is and its title. The windows are read by the app's own code
// (AppWindows), so this needs the Accessibility permission the app has, and shows what the app
// would place.
import AppKit
import NorenCore
import Synchronization

enum WindowsCommand {
  /// How long an app has to answer; one that does not is hung, or cannot be followed
  private static let answerWithin = 2.0

  static func run(_ arguments: [String]) -> Int32 {
    guard arguments.isEmpty else { return Commands.fail("usage: noren windows", status: 2) }
    let rules: WindowRules
    do {
      rules = try ConfigFile.config(ConfigFile.text()).windows
    } catch {
      return Commands.fail("noren windows: \(ConfigFile.url.path): \(error)")
    }
    for display in World.displayFacts() {
      print("display \(display.id)")
    }
    guard AXIsProcessTrusted() else {
      return Commands.fail("noren windows: this noren has no Accessibility permission")
    }
    let found = Mutex<[WindowFacts]>([])
    let answered = Mutex<Set<pid_t>>([])
    let group = DispatchGroup()
    let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
    // The apps the app follows: regular ones, and an accessory one once it is frontmost
    let apps = NSWorkspace.shared.runningApplications.filter {
      $0.activationPolicy == .regular
        || $0.activationPolicy == .accessory && $0.processIdentifier == frontmost
    }
    let followed = apps.map { app in
      let windows = AppWindows(app, rules: rules) { event in
        if case .windowAppeared(let facts) = event { found.withLock { $0.append(facts) } }
      }
      group.enter()
      windows.whenScanned {
        answered.withLock { _ = $0.insert(app.processIdentifier) }
        group.leave()
      }
      return windows
    }
    _ = group.wait(timeout: .now() + answerWithin)
    for windows in followed { windows.stop() }
    let windows = found.withLock { $0 }.sorted {
      ($0.appName, $0.id) < ($1.appName, $1.id)
    }
    for window in windows {
      let frame = window.frame.integral
      print(
        "window \(window.id) \(window.kind) \(window.appName) "
          + "\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height)): "
          + window.title)
    }
    let silent = answered.withLock { answered in
      apps.filter { !answered.contains($0.processIdentifier) }
    }
    for app in silent {
      print("no answer from \(app.localizedName ?? "\(app.processIdentifier)")")
    }
    return 0
  }
}
