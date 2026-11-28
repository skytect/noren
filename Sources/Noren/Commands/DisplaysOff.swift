// `noren displays-off`: every display goes to sleep, as after the display sleep timer, through
// `pmset displaysleepnow`. The SkyLight call pmset makes (SLSDisplayManagerRequestDisplaysIdle)
// is refused from any other process on macOS 27 with kCGErrorInvalidConnection, so noren runs
// pmset itself. Any input wakes the displays, letting go of the keys that ran the command
// included, so it first waits until nothing has been pressed or moved for a moment, for a few
// seconds at most.
import CoreGraphics
import Foundation

enum DisplaysOff {
  private static let pmset = URL(fileURLWithPath: "/usr/bin/pmset")

  /// How long with no input counts as hands off
  private static let stillFor = 0.3
  /// The longest it waits for that, in seconds
  private static let waitAtMost = 5.0

  static func run(_ arguments: [String]) -> Int32 {
    guard arguments == [] || arguments == ["check"] else {
      return Commands.fail("usage: noren displays-off [check]", status: 2)
    }
    guard FileManager.default.isExecutableFile(atPath: pmset.path) else {
      return Commands.fail("displays-off: \(pmset.path) is missing")
    }
    if arguments == ["check"] {
      print("displays-off: \(pmset.path) found")
      return 0
    }
    waitForStillness()
    let process = Process()
    process.executableURL = pmset
    process.arguments = ["displaysleepnow"]
    do {
      try process.run()
    } catch {
      return Commands.fail("displays-off: cannot run pmset: \(error)")
    }
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      return Commands.fail(
        "displays-off: the displays did not go to sleep (pmset \(process.terminationStatus))")
    }
    return 0
  }

  /// Returns once no input has come for `stillFor`, or after `waitAtMost`.
  private static func waitForStillness() {
    let deadline = Date.now.addingTimeInterval(waitAtMost)
    while Date.now < deadline {
      let idle = CGEventSource.secondsSinceLastEventType(
        .combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
      if idle >= stillFor { return }
      Thread.sleep(forTimeInterval: stillFor - idle)
    }
  }
}
