// Making one window of an app the key window. Activating an app through AppKit keys whichever of
// its windows macOS last had key, often one on another display (AeroSpace #101), so the window is
// named to the window server instead: the sequence yabai and Amethyst use, with yabai's handoff
// when the app is already frontmost (Hammerspoon #370, comment 545545468). The SkyLight calls are
// looked up at run time; without them the app is activated the public way.
import AppKit
import os

nonisolated enum KeyWindow {
  private static let log = Logger(subsystem: "local.noren", category: "windows")

  private typealias SetFrontProcess =
    @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UInt32, UInt32) -> Int32
  private typealias PostEventRecord =
    @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) ->
    Int32
  private typealias ProcessForPID =
    @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus

  private struct Calls: Sendable {
    let setFrontProcess: SetFrontProcess
    let postEventRecord: PostEventRecord
    let processForPID: ProcessForPID
  }

  /// SkyLight's calls, nil when one is missing
  private static let calls: Calls? = {
    let skyLight = dlopen(
      "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    // GetProcessForPID is public but deprecated; looked up so it builds without the warning
    let services = dlopen(
      "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY)
    guard let skyLight, let services,
      let setFront = dlsym(skyLight, "_SLPSSetFrontProcessWithOptions"),
      let post = dlsym(skyLight, "SLPSPostEventRecordTo"),
      let processForPID = dlsym(services, "GetProcessForPID")
    else {
      log.error("SkyLight's key window calls are missing; focus activates apps instead")
      return nil
    }
    return Calls(
      setFrontProcess: unsafeBitCast(setFront, to: SetFrontProcess.self),
      postEventRecord: unsafeBitCast(post, to: PostEventRecord.self),
      processForPID: unsafeBitCast(processForPID, to: ProcessForPID.self))
  }()

  /// kCPSUserGenerated: the activation counts as the person's own
  private static let userGenerated: UInt32 = 0x200
  /// The length of a window server event record
  private static let recordLength = 0xf8

  /// Makes `window`, of the app with process id `pid`, the key window and its app frontmost.
  /// `previous` is the app's key window when the app is frontmost already: it is released first,
  /// or the app snaps back to it.
  static func make(_ window: CGWindowID, of pid: pid_t, releasing previous: CGWindowID?) {
    guard let calls else {
      NSRunningApplication(processIdentifier: pid)?.activate()
      return
    }
    var process = ProcessSerialNumber()
    guard calls.processForPID(pid, &process) == noErr else { return }
    var record = [UInt8](repeating: 0, count: recordLength)
    if let previous {
      record[0x04] = 0xf8
      record[0x08] = 0x0d
      record[0x8a] = 0x02
      write(previous, into: &record, at: 0x3c)
      _ = calls.postEventRecord(&process, &record)
      // yabai's wait between the release and the new key window; together the app ignores them
      usleep(40_000)
      record[0x8a] = 0x01
      write(window, into: &record, at: 0x3c)
      _ = calls.postEventRecord(&process, &record)
    }
    _ = calls.setFrontProcess(&process, window, userGenerated)
    // Two key window events, differing only in byte 0x08
    record = [UInt8](repeating: 0, count: recordLength)
    record[0x04] = 0xf8
    record[0x3a] = 0x10
    write(window, into: &record, at: 0x3c)
    for offset in 0x20..<0x30 { record[offset] = 0xff }
    record[0x08] = 0x01
    _ = calls.postEventRecord(&process, &record)
    record[0x08] = 0x02
    _ = calls.postEventRecord(&process, &record)
  }

  private static func write(_ window: CGWindowID, into record: inout [UInt8], at offset: Int) {
    withUnsafeBytes(of: window.littleEndian) { bytes in
      record.replaceSubrange(offset..<offset + 4, with: bytes)
    }
  }
}
