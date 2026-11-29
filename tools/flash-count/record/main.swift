// Records where each swatch colour (Palette) is on the main display, at up to 60 frames a second,
// through ScreenCaptureKit: one line per frame in which anything changed, the time since 1970 then,
// for each colour on screen, its index, its bounding box in global points and how many pixels it
// covers at the capture's scale. Nothing of the screen is kept. Needs Screen Recording.
// Usage: record SECONDS [SCALE-DIVISOR, 2]
import CoreMedia
import Foundation
import ScreenCaptureKit

let seconds = Double(CommandLine.arguments.dropFirst().first ?? "60") ?? 60
let divisor = Int(CommandLine.arguments.dropFirst(2).first ?? "2") ?? 2

final class Recorder: NSObject, SCStreamOutput, @unchecked Sendable {
  let origin: CGPoint
  let scale: Double
  var last = ""

  init(origin: CGPoint, scale: Double) {
    self.origin = origin
    self.scale = scale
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
    var box = [(Int, Int, Int, Int, Int)](repeating: (Int.max, Int.max, -1, -1, 0), count: count)
    let tolerance = Palette.tolerance
    for y in 0..<height {
      let line = base + y * row
      for x in 0..<width {
        let pixel = line + x * 4
        let b = Int(pixel[0])
        let g = Int(pixel[1])
        let r = Int(pixel[2])
        for index in 0..<count {
          let (cr, cg, cb) = Palette.colors[index]
          if abs(r - Int(cr)) <= tolerance && abs(g - Int(cg)) <= tolerance
            && abs(b - Int(cb)) <= tolerance
          {
            var found = box[index]
            found = (
              min(found.0, x), min(found.1, y), max(found.2, x), max(found.3, y), found.4 + 1
            )
            box[index] = found
            break
          }
        }
      }
    }
    var parts: [String] = []
    for index in 0..<count where box[index].4 > 0 {
      let (x0, y0, x1, y1, n) = box[index]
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
  let recorder = Recorder(
    origin: display.frame.origin, scale: Double(display.width) / Double(configuration.width))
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
