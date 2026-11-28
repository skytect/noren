// A finger on a touchscreen, told to the bundled AeroSpace as a press. Holding a window by its title
// bar, the window server moves it under the finger itself, with no mouse event: AeroSpace, seeing
// no button down, took each move for the app's own and laid the window back in its tile, so the
// window jumped between the finger and its tile. Told of the touch
// (local.noren.touch.began and .ended, nix/aerospace/external-drag.patch), AeroSpace takes the
// moves for a drag, as it does a mouse's, and drops the window where it is let go.
//
// macOS hands a touch to no other app (NorenCore/TouchStream), so the touch is read from every
// touchscreen digitizer's report stream, which needs Input Monitoring, as the strip's trackpad
// frames do.
import AppKit
import IOKit.hid
import NorenCore
import os

final class Touchscreen: Part {
  private let log = Logger(subsystem: "local.noren", category: "touch")
  private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
  /// Each touchscreen's report buffer, while it is there
  private var buffers: [IOHIDDevice: UnsafeMutableRawBufferPointer] = [:]
  private var stream = TouchStream()
  /// Looks for the lift while a finger is down
  private var looking: Timer?
  /// The touch going on: when it landed, and the longest wait between its reports, for the log
  private var touch: (landed: Double, last: Double, longestGap: Double)?

  func start() {
    IOHIDManagerSetDeviceMatching(
      manager,
      [
        kIOHIDPrimaryUsagePageKey: kHIDPage_Digitizer,
        kIOHIDPrimaryUsageKey: kHIDUsage_Dig_TouchScreen,
      ] as CFDictionary)
    let context = Unmanaged.passUnretained(self).toOpaque()
    // The manager is on the main run loop, so are its callbacks
    IOHIDManagerRegisterDeviceMatchingCallback(
      manager,
      { context, _, _, device in
        MainActor.assumeIsolated { Touchscreen.from(context).attach(device) }
      }, context)
    IOHIDManagerRegisterDeviceRemovalCallback(
      manager,
      { context, _, _, device in
        MainActor.assumeIsolated { Touchscreen.from(context).detach(device) }
      }, context)
    IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    let opened = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    if opened != kIOReturnSuccess {
      log.error(
        "cannot read touchscreens (Input Monitoring?): IOReturn \(UInt32(bitPattern: opened), format: .hex)"
      )
    }
  }

  private static func from(_ context: UnsafeMutableRawPointer?) -> Touchscreen {
    Unmanaged<Touchscreen>.fromOpaque(context!).takeUnretainedValue()
  }

  private func attach(_ device: IOHIDDevice) {
    let size =
      IOHIDDeviceGetProperty(device, kIOHIDMaxInputReportSizeKey as CFString) as? Int ?? 0
    guard size > 0, buffers[device] == nil else { return }
    let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: size, alignment: 1)
    buffers[device] = buffer
    IOHIDDeviceRegisterInputReportCallback(
      device, buffer.baseAddress!.assumingMemoryBound(to: UInt8.self), size,
      { context, _, _, _, _, _, _ in
        MainActor.assumeIsolated { Touchscreen.from(context).reported() }
      }, Unmanaged.passUnretained(self).toOpaque())
    log.info("reading a touchscreen")
  }

  private func detach(_ device: IOHIDDevice) {
    buffers.removeValue(forKey: device)?.deallocate()
  }

  private func reported() {
    let now = ProcessInfo.processInfo.systemUptime
    if let touch {
      self.touch = (touch.landed, now, max(touch.longestGap, now - touch.last))
    }
    follow(stream.report(at: now), at: now)
  }

  private func follow(_ change: TouchStream.Change?, at now: Double) {
    switch change {
    case .landed:
      touch = (now, now, 0)
      tellAeroSpace(began: true)
      let timer = Timer(timeInterval: TouchStream.lift / 2, repeats: true) { [unowned self] _ in
        MainActor.assumeIsolated {
          let now = ProcessInfo.processInfo.systemUptime
          follow(stream.look(at: now), at: now)
        }
      }
      RunLoop.main.add(timer, forMode: .common)
      looking = timer
    case .lifted:
      looking?.invalidate()
      looking = nil
      if let touch {
        log.info(
          "touch held \(touch.last - touch.landed, format: .fixed(precision: 3)) s, longest gap \(touch.longestGap * 1000, format: .fixed(precision: 1)) ms"
        )
      }
      touch = nil
      tellAeroSpace(began: false)
    case nil:
      break
    }
  }

  private func tellAeroSpace(began: Bool) {
    DistributedNotificationCenter.default().postNotificationName(
      .init(began ? "local.noren.touch.began" : "local.noren.touch.ended"), object: nil,
      userInfo: nil, deliverImmediately: true)
  }
}
