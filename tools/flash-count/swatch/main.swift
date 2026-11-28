// Opens plain windows, each one solid colour (Palette), for the recorder to find on screen: noren
// places them as any app's. Usage: swatch FIRST COUNT, opening colours FIRST to FIRST+COUNT-1.
import AppKit

let arguments = CommandLine.arguments.dropFirst().compactMap { Int($0) }
guard arguments.count == 2, arguments[0] >= 0, arguments[0] + arguments[1] <= Palette.colors.count
else {
  FileHandle.standardError.write(
    "usage: swatch FIRST COUNT (at most \(Palette.colors.count))\n".data(using: .utf8)!)
  exit(2)
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
var windows: [NSWindow] = []
for index in arguments[0]..<(arguments[0] + arguments[1]) {
  let (r, g, b) = Palette.colors[index]
  let window = NSWindow(
    contentRect: NSRect(x: 100 + 40 * index, y: 100 + 40 * index, width: 500, height: 400),
    styleMask: [.titled, .resizable, .closable, .miniaturizable], backing: .buffered, defer: false)
  window.title = "swatch \(index)"
  window.isReleasedWhenClosed = false
  let view = NSView()
  view.wantsLayer = true
  view.layer?.backgroundColor = CGColor(
    srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
  window.contentView = view
  window.makeKeyAndOrderFront(nil)
  windows.append(window)
}
app.activate()
app.run()
