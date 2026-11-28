import Foundation
import ImageIO
import NorenCore
import Testing

@Suite struct WallpaperScheduleTests {
  /// The apple_desktop:h24 tag of a dynamic wallpaper with six frames: 06:30, 08:00, 11:00,
  /// 17:00, 19:00 and 20:00
  static let sixFrames =
    "YnBsaXN0MDDSAQIDGFJ0aVJhcKYECQwPEhXSBQYHCFF0UWkjP9FVVVVVVVUQANIFBgoLIz/VVVVVVVVVEAHSBQYNDiM/3VVVVVVVVRAC0gUGEBEjP+aqqqqqqqsQA9IFBhMUIz/pVVVVVVVVEATSBQYWFyM/6qqqqqqqqxAF0hkaDhdRbFFkCA0QExofISMsLjM8PkNMTlNcXmNsbnN8foOFAAAAAAAAAQEAAAAAAAAAGwAAAAAAAAAAAAAAAAAAAIc="
  let schedule = WallpaperSchedule(h24: Self.sixFrames)!

  /// `hour`:`minute` as a fraction of the day
  func at(_ hour: Double, _ minute: Double = 0) -> Double { (hour * 60 + minute) / 1440 }

  @Test func `a frame shows from its start`() {
    #expect(schedule.frame(at: at(11)) == 2)
  }

  @Test func `a frame shows until the next starts`() {
    #expect(schedule.frame(at: at(16, 59)) == 2)
  }

  @Test func `after midnight the evening's last frame still shows`() {
    #expect(schedule.frame(at: at(3)) == 5)
  }

  @Test func `the next change is the next frame's start`() {
    #expect(schedule.nextChange(after: at(9)) == at(11))
  }

  @Test func `after the last frame starts, the next change is tomorrow's first`() {
    #expect(schedule.nextChange(after: at(21)) == 1 + at(6, 30))
  }

  /// The wall clock of `zone`
  func calendar(_ zone: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar
  }

  func date(_ iso8601: String) throws -> Date {
    try Date(iso8601, strategy: .iso8601)
  }

  @Test func `at a moment, the frame is the one of the local time of day`() throws {
    // 02:33 in Singapore
    let frame = schedule.frame(at: try date("2026-11-28T18:33:00Z"), in: calendar("Asia/Singapore"))

    #expect(frame == 5)
  }

  @Test func `the next change is at the local time of the next frame's start`() throws {
    // 09:00 in Singapore; 11:00 is 03:00 UTC
    let next = schedule.nextChange(
      after: try date("2026-11-29T01:00:00Z"), in: calendar("Asia/Singapore"))

    #expect(next == (try date("2026-11-29T03:00:00Z")))
  }

  @Test func `after the evening's last change, the next is tomorrow morning`() throws {
    // 21:00 in Singapore; 06:30 the next day is 22:30 UTC
    let next = schedule.nextChange(
      after: try date("2026-11-29T13:00:00Z"), in: calendar("Asia/Singapore"))

    #expect(next == (try date("2026-11-29T22:30:00Z")))
  }

  @Test func `on the day the clocks go forward, a change keeps its time on the clock`() throws {
    // 01:00 EST in New York, an hour before the clocks go forward; 06:30 EDT is 10:30 UTC
    let next = schedule.nextChange(
      after: try date("2026-03-08T06:00:00Z"), in: calendar("America/New_York"))

    #expect(next == (try date("2026-03-08T10:30:00Z")))
  }

  /// A one-pixel PNG, with `h24` as its apple_desktop:h24 tag when given
  func image(h24: String?) throws -> CGImageSource {
    let pixel = try #require(
      CGContext(
        data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
    let metadata = CGImageMetadataCreateMutable()
    if let h24 {
      let namespace = "http://ns.apple.com/namespace/1.0/" as CFString
      CGImageMetadataRegisterNamespaceForPrefix(
        metadata, namespace, "apple_desktop" as CFString, nil)
      let tag = try #require(
        CGImageMetadataTagCreate(
          namespace, "apple_desktop" as CFString, "h24" as CFString, .string, h24 as CFString))
      CGImageMetadataSetTagWithPath(metadata, nil, "apple_desktop:h24" as CFString, tag)
    }
    let data = NSMutableData()
    let destination = try #require(
      CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImageAndMetadata(destination, pixel, metadata, nil)
    try #require(CGImageDestinationFinalize(destination))
    return try #require(CGImageSourceCreateWithData(data, nil))
  }

  @Test func `a wallpaper file's schedule is read from its first image`() throws {
    let read = WallpaperSchedule(source: try image(h24: Self.sixFrames))

    #expect(read == schedule)
  }

  @Test func `a plain image has no schedule`() throws {
    #expect(WallpaperSchedule(source: try image(h24: nil)) == nil)
  }

  @Test func `a value that is no schedule gives none`() {
    #expect(WallpaperSchedule(h24: "not base64 at all") == nil)
  }
}
