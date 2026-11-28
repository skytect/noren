// M0 spike app (niri plan): owns the only windows the spikes touch. Window 0 sits under window 1
// at the same frame, so a click that passes through a hidden window 1 lands on 0, never on another
// app. It logs every click, scroll, hover, move and occlusion change it gets, and takes commands on
// port local.noren.spikeapp (see `run`).
//
// Usage: spike-app COUNT [anim] [titled]   anim: every window redraws at 60 Hz, for the CPU spike
import AppKit

let count = Int(CommandLine.arguments[1]) ?? 2
let animates = CommandLine.arguments.contains("anim")
/// Titled windows, which AppKit keeps on a screen, rather than borderless ones
let titled = CommandLine.arguments.contains("titled")
let started = Date()

func log(_ text: String) {
  FileHandle.standardError.write(
    (String(format: "%8.3f ", Date().timeIntervalSince(started)) + text + "\n").data(using: .utf8)!)
}

/// The window server's top-left coordinates for an AppKit frame
func topLeft(_ frame: NSRect) -> NSRect {
  let height = NSScreen.screens[0].frame.height
  return NSRect(x: frame.minX, y: height - frame.maxY, width: frame.width, height: frame.height)
}

final class Pane: NSView {
  let index: Int
  var hue: CGFloat

  init(index: Int) {
    self.index = index
    hue = CGFloat(index) / CGFloat(max(count, 1))
    super.init(frame: .zero)
  }

  required init?(coder: NSCoder) { fatalError() }

  override func draw(_ dirtyRect: NSRect) {
    NSColor(hue: hue, saturation: 0.6, brightness: 0.9, alpha: 1).setFill()
    bounds.fill()
    ("spike \(index)" as NSString).draw(
      at: NSPoint(x: 12, y: 12), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 22)])
  }

  override func updateTrackingAreas() {
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(
      NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
  }

  override func mouseDown(with event: NSEvent) { log("click window \(index)") }
  override func scrollWheel(with event: NSEvent) { log("scroll window \(index)") }
  override func mouseEntered(with event: NSEvent) { log("enter window \(index)") }
}

final class SpikeWindow: NSWindow {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
var windows: [SpikeWindow] = []
let visible = NSScreen.screens[0].visibleFrame
let size = NSSize(width: 200, height: 140)
for index in 0..<count {
  // 0 and 1 share the bottom-right slot; the rest go left of it, then up
  let slot = max(index - 1, 0)
  let origin = NSPoint(
    x: visible.maxX - size.width * CGFloat(slot % 8 + 1) - 8,
    y: visible.minY + 8 + size.height * CGFloat(slot / 8))
  let window = SpikeWindow(
    contentRect: NSRect(origin: origin, size: size), styleMask: titled ? [.titled, .closable, .resizable] : [.borderless], backing: .buffered,
    defer: false)
  window.title = "noren-spike \(index)"
  window.isReleasedWhenClosed = false
  window.collectionBehavior = [.fullScreenNone]
  window.contentView = Pane(index: index)
  window.orderFrontRegardless()
  windows.append(window)
  NotificationCenter.default.addObserver(
    forName: NSWindow.didMoveNotification, object: window, queue: .main
  ) { _ in log("moved window \(index) appkit \(topLeft(window.frame))") }
  NotificationCenter.default.addObserver(
    forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
  ) { _ in log("occlusion window \(index) visible=\(window.occlusionState.contains(.visible))") }
}
log("ids " + windows.map { String($0.windowNumber) }.joined(separator: " "))

if animates {
  Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { _ in
    for window in windows {
      let pane = window.contentView as! Pane
      pane.hue = (pane.hue + 0.01).truncatingRemainder(dividingBy: 1)
      pane.needsDisplay = true
    }
  }
}

typealias FindWindow = @convention(c) (
  Int32, UInt32, Int32, Int32, UnsafeMutablePointer<CGPoint>, UnsafeMutablePointer<CGPoint>,
  UnsafeMutablePointer<UInt32>, UnsafeMutablePointer<Int32>
) -> CGError
let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
let mainConnection = unsafeBitCast(
  dlsym(skyLight, "SLSMainConnectionID"), to: (@convention(c) () -> Int32).self)
let findWindow = unsafeBitCast(dlsym(skyLight, "SLSFindWindowAndOwner"), to: FindWindow.self)

func run(_ line: String) -> String {
  let words = line.split(separator: " ").map(String.init)
  let top = windows[1]
  switch words.first {
  case "ids":
    return windows.map { String($0.windowNumber) }.joined(separator: " ")
  case "frames":
    return windows.enumerated().map { "\($0) \(topLeft($1.frame))" }.joined(separator: "\n")
  case "occl":
    return windows.enumerated().map { "\($0) \($1.occlusionState.contains(.visible))" }
      .joined(separator: " ")
  case "cgl":
    let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(top.windowNumber))
      as? [[String: Any]]
    return info.map { "\($0)" } ?? "none"
  case "activate":
    // What Cmd-Tab does: the app comes forward and its key window with it
    app.activate(ignoringOtherApps: true)
    top.makeKeyAndOrderFront(nil)
    return "ok"
  case "front":
    top.orderFrontRegardless()
    return "ok"
  case "ignore":
    top.ignoresMouseEvents = words[2] == "1"
    return "ok"
  case "appalpha":
    top.alphaValue = CGFloat(Double(words[2])!)
    return "ok"
  case "hit":
    var point = CGPoint(x: Double(words[1])!, y: Double(words[2])!)
    var local = CGPoint.zero
    var found: UInt32 = 0
    var owner: Int32 = 0
    let below = words.count > 3 ? UInt32(words[3])! : 0
    let error = findWindow(mainConnection(), below, below == 0 ? 1 : -1, 0, &point, &local, &found, &owner)
    return "err=\(error.rawValue) window=\(found)"
  case "click":
    // A real click at a point, the cursor put back after; only the spike's own windows lie there
    let point = CGPoint(x: Double(words[1])!, y: Double(words[2])!)
    let back = CGEvent(source: nil)!.location
    for type in [CGEventType.leftMouseDown, .leftMouseUp] {
      CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)!
        .post(tap: .cghidEventTap)
    }
    CGWarpMouseCursorPosition(back)
    return "ok"
  case "frontmost":
    let front = NSWorkspace.shared.frontmostApplication
    return "\(front?.processIdentifier ?? 0) \(front?.localizedName ?? "")"
  case "refront":
    NSRunningApplication(processIdentifier: pid_t(words[1])!)?.activate()
    return "ok"
  case "quit":
    DispatchQueue.main.async { exit(0) }
    return "ok"
  default:
    return "unknown"
  }
}

let port = CFMessagePortCreateLocal(
  nil, "local.noren.spikeapp" as CFString,
  { _, _, data, _ in
    let line = String(data: data! as Data, encoding: .utf8)!
    let reply = run(line)
    log("\(line) -> \(reply)")
    return Unmanaged.passRetained(reply.data(using: .utf8)! as CFData)
  }, nil, nil)!
CFRunLoopAddSource(
  CFRunLoopGetMain(), CFMessagePortCreateRunLoopSource(nil, port, 0), .commonModes)
app.run()
