import CoreGraphics
import NorenCore
import Testing

@Suite struct CardinalDirectionTests {
  // A laptop, a wider display centred above it, a tablet to its right
  let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
  let above = CGRect(x: -524, y: -1440, width: 2560, height: 1440)
  let tablet = CGRect(x: 1512, y: 0, width: 1366, height: 1024)
  var screens: [CGRect] { [laptop, above, tablet] }

  @Test func `up from the laptop is the display above it`() {
    #expect(CardinalDirection.up.screen(from: laptop, among: screens) == above)
  }

  @Test func `right from the laptop is the tablet beside it`() {
    #expect(CardinalDirection.right.screen(from: laptop, among: screens) == tablet)
  }

  @Test func `down from the display above is the laptop`() {
    #expect(CardinalDirection.down.screen(from: above, among: screens) == laptop)
  }

  @Test func `no screen lies left of the laptop`() {
    #expect(CardinalDirection.left.screen(from: laptop, among: screens) == nil)
  }

  @Test(arguments: CardinalDirection.allCases)
  func `a lone screen has no screen any way`(direction: CardinalDirection) {
    #expect(direction.screen(from: laptop, among: [laptop]) == nil)
  }

  @Test func `screens above and below are ordered by their left edge, as AeroSpace orders them`() {
    // Above, but starting right of the laptop's left edge: AeroSpace's `move up` does not reach it,
    // its `move down` does
    let aboveRight = CGRect(x: 200, y: -1080, width: 1920, height: 1080)

    #expect(CardinalDirection.up.screen(from: laptop, among: [laptop, aboveRight]) == nil)
    #expect(CardinalDirection.down.screen(from: laptop, among: [laptop, aboveRight]) == aboveRight)
  }
}
