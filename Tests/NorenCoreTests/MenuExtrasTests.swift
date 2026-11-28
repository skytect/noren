import CoreGraphics
import NorenCore
import Testing

@Suite struct MenuExtrasTests {
  /// A built-in screen with another screen above it, in the window server's coordinates (y down).
  private let builtIn = CGRect(x: 0, y: 0, width: 1800, height: 1182)
  private let upper = CGRect(x: 0, y: -1080, width: 1920, height: 1080)

  private func item(_ identifier: String?, x: CGFloat, y: CGFloat) -> MenuBarItem {
    MenuBarItem(identifier: identifier, frame: CGRect(x: x, y: y, width: 22, height: 22))
  }

  @Test func `the item pressed is the one on the clicked screen`() {
    let items = [
      item("com.apple.menuextra.wifi", x: 1500, y: 16),
      item("com.apple.menuextra.sound", x: 1403, y: -1076),
      item("com.apple.menuextra.wifi", x: 1620, y: -1076),
    ]

    #expect(
      MenuExtraPlacement.item("com.apple.menuextra.wifi", among: items, onScreen: upper) == 2)
    #expect(
      MenuExtraPlacement.item("com.apple.menuextra.wifi", among: items, onScreen: builtIn) == 0)
  }

  @Test func `an item the clicked screen does not show is not pressed`() {
    let items = [item("com.apple.menuextra.wifi", x: 1500, y: 16)]

    #expect(
      MenuExtraPlacement.item("com.apple.menuextra.wifi", among: items, onScreen: upper) == nil)
    #expect(
      MenuExtraPlacement.item("com.apple.menuextra.bluetooth", among: items, onScreen: builtIn)
        == nil)
  }

  @Test func `an app's item, without an identifier, is pressed only on its screen`() {
    let items = [item(nil, x: 1354, y: 15)]

    #expect(MenuExtraPlacement.item(nil, among: items, onScreen: builtIn) == 0)
    #expect(MenuExtraPlacement.item(nil, among: items, onScreen: upper) == nil)
  }

  @Test func `a popup with room moves the whole way`() {
    let visible = CGRect(x: 1250, y: 30, width: 300, height: 400)

    #expect(MenuExtraPlacement.popupShift(120, visible: visible, within: builtIn) == 120)
    #expect(MenuExtraPlacement.popupShift(-300, visible: visible, within: builtIn) == -300)
  }

  @Test func `a popup stops at the screen's edges`() {
    let visible = CGRect(x: 1250, y: 30, width: 300, height: 400)

    #expect(MenuExtraPlacement.popupShift(400, visible: visible, within: builtIn) == 250)
    #expect(MenuExtraPlacement.popupShift(-2000, visible: visible, within: builtIn) == -1250)
  }

  @Test func `a popup macOS put past an edge goes no further past it`() {
    let visible = CGRect(x: 1700, y: -1050, width: 300, height: 400)

    #expect(MenuExtraPlacement.popupShift(50, visible: visible, within: upper) == 0)
    #expect(MenuExtraPlacement.popupShift(-50, visible: visible, within: upper) == -50)
  }

  @Test func `macOS's own items stand in Control Center when hidden, an app's nothing`() {
    #expect(MenuExtra.sound.standIn == .controlCenter)
    #expect(MenuExtra.wiFi.standIn == .controlCenter)
    #expect(MenuExtra.controlCenter.standIn == nil)
    #expect(MenuExtra.app(bundleId: "io.tailscale.ipn.macsys").standIn == nil)
  }
}
