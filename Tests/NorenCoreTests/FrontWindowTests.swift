import NorenCore
import Testing

@Suite struct FrontWindowTests {
  func window(_ nativeId: UInt32?, fullscreen: Bool = false) -> ListedWindow {
    ListedWindow(
      id: 100 + (nativeId ?? 0), nativeId: nativeId, layout: "h_tiles", isFullscreen: fullscreen,
      workspace: "1", pid: 1, bundleId: nil, appName: "App", title: "")
  }

  @Test func `a window AeroSpace keeps has focus`() {
    #expect(FrontWindow(7, listed: [window(3), window(7)]) == .focused(7))
  }

  @Test func `a window AeroSpace does not keep tells nothing`() {
    #expect(FrontWindow(7, listed: [window(3), window(nil)]) == .unknown)
    #expect(FrontWindow(7, listed: []) == .unknown)
  }

  @Test func `a window filling its monitor is not marked`() {
    #expect(FrontWindow(7, listed: [window(7, fullscreen: true)]) == .unmarked)
  }

  @Test func `AeroSpace's own numbering is not the window server's`() {
    #expect(FrontWindow(103, listed: [window(3)]) == .unknown)
  }
}
