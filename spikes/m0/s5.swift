// S5: how long an app takes to resize a window asked over Accessibility. Opens a new window of its
// own in the named app (File > New Window, pressed through Accessibility, no keys), floats it in
// AeroSpace so nothing else moves, measures, then closes exactly that window.
// Usage: s5 APP-NAME AEROSPACE-CLI
import AppKit
import ApplicationServices

@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

let name = CommandLine.arguments[1]
let aerospace = CommandLine.arguments[2]
guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == name })
else { fatalError("no \(name)") }
let axApp = AXUIElementCreateApplication(app.processIdentifier)

func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
  var value: CFTypeRef?
  guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
  return value as? T
}

func windows() -> [CGWindowID: AXUIElement] {
  var result: [CGWindowID: AXUIElement] = [:]
  for window in (attribute(axApp, kAXWindowsAttribute) as [AXUIElement]?) ?? [] {
    var id: CGWindowID = 0
    if _AXUIElementGetWindow(window, &id) == .success { result[id] = window }
  }
  return result
}

func menuItem(_ element: AXUIElement, titled title: String, depth: Int = 0) -> AXUIElement? {
  if depth > 4 { return nil }
  if (attribute(element, kAXTitleAttribute) as String?) == title,
    (attribute(element, kAXRoleAttribute) as String?) == kAXMenuItemRole
  {
    return element
  }
  for child in (attribute(element, kAXChildrenAttribute) as [AXUIElement]?) ?? [] {
    if let found = menuItem(child, titled: title, depth: depth + 1) { return found }
  }
  return nil
}

func serverSize(_ id: CGWindowID) -> CGSize? {
  guard let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]])?.first,
    let bounds = info[kCGWindowBounds as String] as? [String: CGFloat]
  else { return nil }
  return CGSize(width: bounds["Width"]!, height: bounds["Height"]!)
}

func ms(since start: UInt64) -> Double { Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6 }

let before = Set(windows().keys)
guard let menuBar: AXUIElement = attribute(axApp, kAXMenuBarAttribute),
  let newWindow = menuItem(menuBar, titled: "New Window")
else { fatalError("no File > New Window in \(name)") }
let opened = DispatchTime.now().uptimeNanoseconds
AXUIElementPerformAction(newWindow, kAXPressAction as CFString)
var mine: (CGWindowID, AXUIElement)?
while mine == nil && ms(since: opened) < 5000 {
  mine = windows().first { !before.contains($0.key) }
  if mine == nil { usleep(20_000) }
}
guard let (id, window) = mine else { fatalError("no new window") }
print("\(name): opened window \(id) in \(Int(ms(since: opened))) ms")
let float = Process()
float.executableURL = URL(fileURLWithPath: aerospace)
float.arguments = ["layout", "floating", "--window-id", "\(id)"]
try float.run()
float.waitUntilExit()
usleep(500_000)

var calls: [Double] = []
var landed: [Double] = []
for step in 0..<12 {
  var size = step % 2 == 0 ? CGSize(width: 760, height: 520) : CGSize(width: 640, height: 440)
  let start = DispatchTime.now().uptimeNanoseconds
  AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &size)!)
  calls.append(ms(since: start))
  while ms(since: start) < 2000 {
    if let now = serverSize(id), abs(now.width - size.width) <= 2, abs(now.height - size.height) <= 2 {
      break
    }
    usleep(1000)
  }
  landed.append(ms(since: start))
  usleep(150_000)
}
func summary(_ values: [Double]) -> String {
  let sorted = values.sorted()
  return String(
    format: "p50 %.1f ms, p90 %.1f ms, max %.1f ms", sorted[sorted.count / 2],
    sorted[sorted.count * 9 / 10], sorted.last!)
}
print("  AX set-size call returns: \(summary(calls))")
print("  window server has the size: \(summary(landed))")

let close: AXUIElement? = attribute(window, kAXCloseButtonAttribute)
if let close { AXUIElementPerformAction(close, kAXPressAction as CFString) }
usleep(800_000)
print("  closed window \(id): \(windows()[id] == nil ? "yes" : "NO, still open")")
