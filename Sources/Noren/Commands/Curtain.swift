// `noren curtain`: freezes every display under a static screenshot overlay while noren, Dock, or
// AeroSpace restarts (e.g. during `darwin-rebuild switch` or config reload), then fades out once
// the new noren posts `local.noren.ready` (or after a hard safety timeout).
import AppKit
import Foundation
import ScreenCaptureKit

enum Curtain {
  static let readyNotification = "local.noren.ready"

  @MainActor
  static func main(_ arguments: [String]) -> Never {
    NSApplication.shared.setActivationPolicy(.accessory)
    Task { @MainActor in
      let status = await run(arguments)
      exit(status)
    }
    NSApplication.shared.run()
    exit(0)
  }

  @MainActor
  static func run(_ arguments: [String]) async -> Int32 {
    var readyFile: String?
    var timeout: TimeInterval = 4.0
    var i = 0
    while i < arguments.count {
      switch arguments[i] {
      case "--ready" where i + 1 < arguments.count:
        readyFile = arguments[i + 1]
        i += 2
      case "--timeout" where i + 1 < arguments.count:
        if let v = TimeInterval(arguments[i + 1]), v > 0, v <= 15 { timeout = v }
        i += 2
      default:
        return Commands.fail("usage: noren curtain [--ready PATH] [--timeout SECONDS]", status: 2)
      }
    }

    NSApplication.shared.setActivationPolicy(.accessory)
    let screens = NSScreen.screens
    guard !screens.isEmpty else {
      signalReady(readyFile)
      return 0
    }

    let displays: [CGDirectDisplayID: SCDisplay]
    do {
      let content = try await SCShareableContent.current
      displays = Dictionary(
        content.displays.map { ($0.displayID, $0) }, uniquingKeysWith: { first, _ in first })
    } catch {
      signalReady(readyFile)
      return 0
    }

    var windows: [NSWindow] = []
    for screen in screens {
      guard let display = displays[screen.displayID] else { continue }
      let frame = screen.frame
      let filter = SCContentFilter(display: display, excludingWindows: [])
      let config = SCStreamConfiguration()
      config.width = Int((frame.width * CGFloat(filter.pointPixelScale)).rounded())
      config.height = Int((frame.height * CGFloat(filter.pointPixelScale)).rounded())
      config.showsCursor = false
      guard
        let image = try? await SCScreenshotManager.captureImage(
          contentFilter: filter, configuration: config)
      else { continue }

      let window = NSWindow(
        contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.isOpaque = true
      window.hasShadow = false
      window.ignoresMouseEvents = true
      window.level = .screenSaver
      window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
      window.contentView?.wantsLayer = true
      window.contentView?.layer?.contents = image
      window.setFrame(frame, display: false)
      window.orderFrontRegardless()
      windows.append(window)
    }

    // Flush the curtain windows to WindowServer before telling the caller to restart noren/Dock
    CATransaction.flush()
    signalReady(readyFile)
    guard !windows.isEmpty else { return 0 }

    // Wait for the new noren to announce readiness, or fall back to the hard safety timeout
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      var resumed = false
      var observer: NSObjectProtocol?
      let finish: @MainActor () -> Void = {
        guard !resumed else { return }
        resumed = true
        if let observer {
          DistributedNotificationCenter.default().removeObserver(observer)
        }
        continuation.resume()
      }
      observer = DistributedNotificationCenter.default().addObserver(
        forName: .init(readyNotification), object: nil, queue: .main
      ) { _ in
        MainActor.assumeIsolated { finish() }
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
        MainActor.assumeIsolated { finish() }
      }
    }

    // Fade the curtain away smoothly once the new noren/Bar/Border are rendered
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.12
        context.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
        for window in windows { window.animator().alphaValue = 0 }
      } completionHandler: {
        continuation.resume()
      }
    }
    for window in windows { window.orderOut(nil) }
    return 0
  }

  private static func signalReady(_ path: String?) {
    guard let path else { return }
    FileManager.default.createFile(atPath: path, contents: Data("ready\n".utf8))
  }
}
