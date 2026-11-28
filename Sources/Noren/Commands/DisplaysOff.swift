// `noren displays-off`: SLSDisplayManagerRequestDisplaysIdle from the private SkyLight framework,
// the call `pmset displaysleepnow` makes (pmset.m in apple-oss-distributions/PowerManagement):
// every display goes to sleep, as after the display sleep timer. Any input wakes them, letting go
// of the keys that ran the command included, so it first waits until nothing has been pressed or
// moved for a moment, for a few seconds at most.
import CoreGraphics
import Foundation

enum DisplaysOff {
  private typealias RequestDisplaysIdle = @convention(c) () -> Int32

  /// How long with no input counts as hands off
  private static let stillFor = 0.3
  /// The longest it waits for that, in seconds
  private static let waitAtMost = 5.0

  static func run(_ arguments: [String]) -> Int32 {
    guard arguments == [] || arguments == ["check"] else {
      return Commands.fail("usage: noren displays-off [check]", status: 2)
    }
    guard
      let skyLight = dlopen(
        "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    else {
      return Commands.fail("displays-off: cannot load SkyLight: \(String(cString: dlerror()))")
    }
    guard let symbol = dlsym(skyLight, "SLSDisplayManagerRequestDisplaysIdle") else {
      return Commands.fail("displays-off: SLSDisplayManagerRequestDisplaysIdle not found")
    }
    if arguments == ["check"] {
      print("displays-off: SLSDisplayManagerRequestDisplaysIdle found")
      return 0
    }
    waitForStillness()
    let error = unsafeBitCast(symbol, to: RequestDisplaysIdle.self)()
    guard error == CGError.success.rawValue else {
      return Commands.fail("displays-off: the displays did not go to sleep (error \(error))")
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
