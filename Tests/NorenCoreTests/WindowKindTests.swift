import NorenCore
import Testing

@Suite struct WindowKindTests {
  @Test(arguments: aeroSpaceDumps)
  func `each recorded window gets the kind AeroSpace gives it`(_ dump: AeroSpaceDump) {
    #expect(dump.traits.kind() == dump.kind)
  }

  /// A browser window opened by a page with a size has no fullscreen button
  let popupWindow = WindowTraits(
    bundleID: "com.example.browser", policy: .regular, level: 0, subrole: "AXStandardWindow",
    identifier: nil, title: "Sign in", close: .enabled, fullscreen: .disabled, zoom: .enabled,
    minimize: .enabled, isFocused: true, isMain: true, isAppFocusedWindow: true)

  @Test func `a window without a fullscreen button floats`() {
    #expect(popupWindow.kind() == .float)
  }

  @Test func `an app named to tile tiles its windows that would float`() {
    let rules = WindowRules(tileApps: ["com.example.browser"])

    #expect(popupWindow.kind(rules: rules) == .tile)
  }

  @Test func `an app named to float floats its windows that would tile`() {
    var window = popupWindow
    window.fullscreen = .enabled
    let rules = WindowRules(floatApps: ["com.example.browser"])

    #expect(window.kind(rules: rules) == .float)
  }

  @Test func `a rule never makes a window of a popup`() {
    let tooltip = WindowTraits(
      bundleID: "com.example.browser", policy: .regular, level: 0, subrole: "AXUnknown",
      identifier: nil, title: "", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: false, isMain: false, isAppFocusedWindow: false)
    let rules = WindowRules(tileApps: ["com.example.browser"])

    #expect(tooltip.kind(rules: rules) == .ignore)
  }

  @Test func `a buttonless window that does not say whether it is focused stays a window`() {
    let window = WindowTraits(
      bundleID: "com.example.app", policy: .regular, level: 0, subrole: "AXDialog",
      identifier: nil, title: "", close: .absent, fullscreen: .absent, zoom: .absent,
      minimize: .absent, isFocused: nil, isMain: nil, isAppFocusedWindow: false)

    #expect(window.kind() == .float)
  }
}
