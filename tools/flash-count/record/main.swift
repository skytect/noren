// Records where each swatch colour (Palette) is on the main display, at up to 60 frames a second,
// through ScreenCaptureKit: one line per frame in which anything changed, the time since 1970 then,
// for each colour on screen, its index, the box of the rows and columns it fills in global points,
// and how many pixels it covers there at the capture's scale. Nothing of the screen is kept. Needs Screen Recording.
// Usage: record SECONDS [SCALE-DIVISOR, 2]
import AppKit
import CoreMedia
import Foundation
import ScreenCaptureKit

let seconds = Double(CommandLine.arguments.dropFirst().first ?? "60") ?? 60
let divisor = Int(CommandLine.arguments.dropFirst(2).first ?? "2") ?? 2

final class Recorder: NSObject, SCStreamOutput, @unchecked Sendable {
  /// The matching pixels a row or column needs to count as part of a window, at the capture's
  /// scale: a sliver of a window has hundreds, stray matches a few
  static let fullLine = 8
  let origin: CGPoint
  let scale: Double
  /// The work area, in the capture's pixels: the menu bar and the Dock are glass that shows the
  /// windows near them, which would read as windows where none are
  let area: (x: Range<Int>, y: Range<Int>)
  var last = ""

  init(origin: CGPoint, scale: Double, area: (x: Range<Int>, y: Range<Int>)) {
    self.origin = origin
    self.scale = scale
    self.area = area
  }

  func stream(
    _ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType
  ) {
    let now = Date().timeIntervalSince1970
    guard type == .screen, buffer.isValid,
      let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
        as? [[SCStreamFrameInfo: Any]],
      let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
      let image = CMSampleBufferGetImageBuffer(buffer)
    else { return }
    CVPixelBufferLockBaseAddress(image, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
    let width = CVPixelBufferGetWidth(image)
    let height = CVPixelBufferGetHeight(image)
    let row = CVPixelBufferGetBytesPerRow(image)
    let base = CVPixelBufferGetBaseAddress(image)!.assumingMemoryBound(to: UInt8.self)
    let count = Palette.colors.count
    // Matching pixels per colour in each row and each column: a window's colour fills whole runs
    // of them, where the wallpaper and the Dock's glass match a colour only in scattered pixels
    var rows = [[Int]](repeating: [Int](repeating: 0, count: height), count: count)
    var columns = [[Int]](repeating: [Int](repeating: 0, count: width), count: count)
    let tolerance = Palette.tolerance
    for y in area.y.clamped(to: 0..<height) {
      let line = base + y * row
      for x in area.x.clamped(to: 0..<width) {
        let pixel = line + x * 4
        let b = Int(pixel[0])
        let g = Int(pixel[1])
        let r = Int(pixel[2])
        for index in 0..<count {
          let (cr, cg, cb) = Palette.colors[index]
          if abs(r - Int(cr)) <= tolerance && abs(g - Int(cg)) <= tolerance
            && abs(b - Int(cb)) <= tolerance
          {
            rows[index][y] += 1
            columns[index][x] += 1
            break
          }
        }
      }
    }
    var parts: [String] = []
    for index in 0..<count {
      let full = { (line: Int) in line >= Self.fullLine }
      guard let y0 = rows[index].firstIndex(where: full),
        let y1 = rows[index].lastIndex(where: full),
        let x0 = columns[index].firstIndex(where: full),
        let x1 = columns[index].lastIndex(where: full)
      else { continue }
      let n = rows[index][y0...y1].reduce(0, +)
      parts.append(
        String(
          format: "%d:%.0f,%.0f,%.0f,%.0f,%d", index, origin.x + Double(x0) * scale,
          origin.y + Double(y0) * scale, origin.x + Double(x1 + 1) * scale,
          origin.y + Double(y1 + 1) * scale, n))
    }
    let text = parts.joined(separator: " ")
    guard text != last else { return }
    last = text
    print(String(format: "%.4f ", now) + text)
    fflush(stdout)
  }
}

// Awaited at the top level: a Task here would run on the main actor, which a semaphore wait on
// the main thread would never let start
do {
  let content = try await SCShareableContent.current
  guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() })
  else { throw NSError(domain: "record", code: 1) }
  let configuration = SCStreamConfiguration()
  configuration.width = display.width / divisor
  configuration.height = display.height / divisor
  configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
  configuration.pixelFormat = kCVPixelFormatType_32BGRA
  configuration.colorSpaceName = CGColorSpace.sRGB
  configuration.showsCursor = false
  configuration.queueDepth = 4
  // The work area in global top-left points (AppKit's is bottom-left), then in capture pixels
  let screen = NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.screens[0]
  let visible = screen.visibleFrame
  let scale = Double(display.width) / Double(configuration.width)
  let top = screen.frame.maxY - visible.maxY
  let pixels = { (from: Double, to: Double) in Int(from / scale)..<Int(to / scale) }
  let area = (
    x: pixels(visible.minX - display.frame.minX, visible.maxX - display.frame.minX),
    y: pixels(top - display.frame.minY, top + visible.height - display.frame.minY)
  )
  let recorder = Recorder(origin: display.frame.origin, scale: scale, area: area)
  let stream = SCStream(
    filter: SCContentFilter(display: display, excludingWindows: []),
    configuration: configuration, delegate: nil)
  try stream.addStreamOutput(
    recorder, type: .screen, sampleHandlerQueue: DispatchQueue(label: "record"))
  try await stream.startCapture()
  print("start", Date().timeIntervalSince1970, display.frame.debugDescription)
  fflush(stdout)
  try await Task.sleep(for: .seconds(seconds))
  try await stream.stopCapture()
} catch {
  FileHandle.standardError.write("record: \(error)\n".data(using: .utf8)!)
}
