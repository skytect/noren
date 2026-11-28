// A cat's meows (NorenCore/Meow) when the battery runs low: once as it drops to `warn-at` on
// battery, and again as the Mac goes to sleep on battery that low, which it does by itself when
// the battery is about to run out; sleep waits for the meows (the system lets a process hold it
// up to 30 seconds).
import AppKit
import IOKit.pwr_mgt
import NorenCore
import os

final class LowBattery: Part {
  /// IOKit's kIOMessageCanSystemSleep and kIOMessageSystemWillSleep (IOMessage.h:
  /// iokit_common_msg(0x270) and (0x280)), macros Swift does not import
  private static let canSleep: natural_t = 0xE000_0270
  private static let willSleep: natural_t = 0xE000_0280

  private let log = Logger(subsystem: "local.noren", category: "low-battery")
  private let warnAt: Int
  private let sound: NSSound?
  private var battery: Battery?
  /// Meowed for this discharge already: again only after charging
  private var warned = false
  private var powerPort: io_connect_t = 0
  private var notifier: io_object_t = 0
  private var notifyPort: IONotificationPortRef?

  init(config: BatteryConfig) {
    warnAt = config.warnAt
    sound =
      config.sound.map {
        NSSound(contentsOfFile: ($0 as NSString).expandingTildeInPath, byReference: true)
      } ?? NSSound(data: Meow.wav())
  }

  func start() {
    if sound == nil { Problems.report("noren could not open the low battery sound") }
    battery = Battery { [unowned self] in changed($0) }
    powerPort = IORegisterForSystemPower(
      Unmanaged.passUnretained(self).toOpaque(), &notifyPort,
      { context, _, message, argument in
        guard let context else { return }
        let part = Unmanaged<LowBattery>.fromOpaque(context).takeUnretainedValue()
        MainActor.assumeIsolated { part.power(message, argument) }
      }, &notifier)
    guard powerPort != 0, let notifyPort else {
      log.error("could not follow sleep")
      return
    }
    CFRunLoopAddSource(
      CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(notifyPort).takeUnretainedValue(),
      .defaultMode)
  }

  /// Whether the battery is what the Mac runs on, at warnAt or under
  private func isLow(_ battery: StatusReadings.Battery?) -> Bool {
    guard let battery, !battery.onPower else { return false }
    return battery.percent <= warnAt
  }

  private func changed(_ battery: StatusReadings.Battery?) {
    if battery?.onPower != false { warned = false }
    guard isLow(battery), !warned else { return }
    warned = true
    meow()
  }

  private func power(_ message: natural_t, _ argument: UnsafeMutableRawPointer?) {
    let notification = Int(bitPattern: argument)
    switch message {
    case Self.canSleep:
      IOAllowPowerChange(powerPort, notification)
    case Self.willSleep:
      guard isLow(Battery.now()), let sound else {
        IOAllowPowerChange(powerPort, notification)
        return
      }
      meow()
      DispatchQueue.main.asyncAfter(deadline: .now() + sound.duration + 0.2) { [powerPort] in
        IOAllowPowerChange(powerPort, notification)
      }
    default: break
    }
  }

  private func meow() {
    sound?.stop()
    sound?.play()
  }
}
