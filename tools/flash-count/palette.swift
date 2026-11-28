// The swatch windows' colours, far enough apart in sRGB to tell each from the others and from
// macOS's greys after the display's colour matching.
enum Palette {
  static let colors: [(UInt8, UInt8, UInt8)] = [
    (255, 0, 0), (0, 255, 0), (0, 0, 255), (255, 255, 0),
    (255, 0, 255), (0, 255, 255), (255, 128, 0), (128, 0, 255),
  ]
  /// How far, per channel, a captured pixel may be from its colour
  static let tolerance = 40
}
