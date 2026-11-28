// A dynamic wallpaper's frames by the time of day. macOS reads the schedule from the first image of
// the wallpaper's HEIC file, as the XMP tag apple_desktop:h24: a base64 binary property list,
// {ti: [{t: when the frame starts, as a fraction of the day, i: the frame's image index}],
// ap: {l: the frame for Light appearance, d: the frame for Dark}}. macOS's own wallpapers have
// `ap` too, for when the wallpaper follows the appearance instead of the time.
//
// macOS 14 and later read the appearance's frames from a tag of their own, apple_desktop:apr,
// {l, d} as in `ap`. A wallpaper is shown by the time only when System Settings' menu for it says
// Dynamic; set any other way (NSWorkspace, the default "Automatic") it is shown by the
// appearance, through apr, or its first image when the file has no apr.
import Foundation
import ImageIO

/// The frames of a wallpaper that changes with the time of day, each from its start until the
/// next frame's. Times are fractions of the day since midnight, 0 up to 1.
public struct WallpaperSchedule: Equatable, Sendable {
  public struct Change: Equatable, Sendable {
    public let start: Double
    public let frame: Int

    public init(start: Double, frame: Int) {
      self.start = start
      self.frame = frame
    }
  }

  /// In order of start; never empty
  public let changes: [Change]

  /// The schedule of `changes`, or nil when there are none.
  public init?(changes: [Change]) {
    guard !changes.isEmpty else { return nil }
    self.changes = changes.sorted { $0.start < $1.start }
  }

  /// The schedule in an apple_desktop:h24 tag's value, or nil when it holds none.
  public init?(h24 value: String) {
    guard let data = Data(base64Encoded: value),
      let list = try? PropertyListDecoder().decode(List.self, from: data)
    else { return nil }
    self.init(changes: list.ti.map { Change(start: $0.t, frame: $0.i) })
  }

  /// The schedule in the apple_desktop:h24 tag of `source`'s first image, or nil when it has
  /// none: a wallpaper that does not change with the time of day.
  public init?(source: CGImageSource) {
    guard let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
      let value = CGImageMetadataCopyStringValueWithPath(
        metadata, nil, "apple_desktop:h24" as CFString)
    else { return nil }
    self.init(h24: value as String)
  }

  /// The schedule as an apple_desktop:h24 tag's value, with the appearance's frames as `ap`.
  public var h24: String {
    Self.encoded(
      List(ti: changes.map { List.Time(t: $0.start, i: $0.frame) }, ap: appearance))
  }

  /// The appearance's frames as an apple_desktop:apr tag's value, for macOS 14 and later.
  public var apr: String {
    Self.encoded(appearance)
  }

  /// For the appearance, Light is the frame shown at noon and Dark the one shown at midnight.
  private var appearance: List.Appearance {
    List.Appearance(l: frame(at: 0.5), d: frame(at: 0))
  }

  /// The frame shown at `time`: the last to start by then, or before the day's first start,
  /// the frame left from the evening before.
  public func frame(at time: Double) -> Int {
    (changes.last { $0.start <= time } ?? changes[changes.count - 1]).frame
  }

  /// When the frame shown at `time` gives way to the next: past 1 when that is tomorrow.
  public func nextChange(after time: Double) -> Double {
    changes.first { $0.start > time }?.start ?? changes[0].start + 1
  }

  /// The frame shown at `date` by the wall clock of `calendar`.
  public func frame(at date: Date, in calendar: Calendar) -> Int {
    frame(at: Self.timeOfDay(date, in: calendar))
  }

  /// When the frame shown at `date` gives way to the next, by the wall clock of `calendar`: on a
  /// day the clocks change, a change at 06:30 is still at 06:30.
  public func nextChange(after date: Date, in calendar: Calendar) -> Date {
    let second = Int((nextChange(after: Self.timeOfDay(date, in: calendar)) * 86400).rounded())
    let clock = DateComponents(
      hour: second / 3600 % 24, minute: second / 60 % 60, second: second % 60)
    // A time of day always comes round again
    return calendar.nextDate(after: date, matching: clock, matchingPolicy: .nextTime)!
  }

  /// `date` as a fraction of the day on the wall clock of `calendar`.
  private static func timeOfDay(_ date: Date, in calendar: Calendar) -> Double {
    let clock = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
    let seconds =
      Double((clock.hour ?? 0) * 3600 + (clock.minute ?? 0) * 60 + (clock.second ?? 0))
      + Double(clock.nanosecond ?? 0) / 1e9
    return seconds / 86400
  }

  private static func encoded(_ value: some Encodable) -> String {
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    // Plain numbers and arrays always encode
    return try! encoder.encode(value).base64EncodedString()
  }

  private struct List: Codable {
    struct Time: Codable {
      let t: Double
      let i: Int
    }
    struct Appearance: Codable {
      let l: Int
      let d: Int
    }
    let ti: [Time]
    let ap: Appearance?
  }
}
