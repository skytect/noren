import NorenCore
import Testing

@Suite struct FrontWindowTests {
  func window(
    _ nativeId: UInt32?, fullscreen: Bool = false, visible: Bool = true, pid: Int32 = 1
  ) -> ListedWindow {
    ListedWindow(
      id: 100 + (nativeId ?? 0), nativeId: nativeId, layout: "h_tiles", isFullscreen: fullscreen,
      workspace: "1", isWorkspaceVisible: visible, pid: pid, bundleId: nil, appName: "App")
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

  @Test func `a window on a hidden workspace tells nothing`() {
    // AeroSpace parks inactive workspaces' windows in a screen corner; floating ones stay above
    // sunken tiled windows in CGWindowListCopyWindowInfo
    #expect(FrontWindow(7, listed: [window(7, visible: false)]) == .unknown)
  }

  @Test func `AeroSpace's own numbering is not the window server's`() {
    #expect(FrontWindow(103, listed: [window(3)]) == .unknown)
  }

  @Test func `AeroSpace's window of the front process has focus`() {
    #expect(FrontWindow(aeroSpace: window(7, pid: 40), front: 40) == .focused(7))
  }

  @Test func `AeroSpace's window of a process the window server moved off tells nothing`() {
    // A click moved focus to process 50; AeroSpace has not heard yet
    #expect(FrontWindow(aeroSpace: window(7, pid: 40), front: 50) == .unknown)
  }

  @Test func `AeroSpace focusing no window unmarks whatever is front`() {
    #expect(FrontWindow(aeroSpace: nil, front: 50) == .unmarked)
  }

  @Test func `AeroSpace's window filling its monitor is not marked`() {
    #expect(FrontWindow(aeroSpace: window(7, fullscreen: true, pid: 40), front: 40) == .unmarked)
  }

  @Test func `AeroSpace's answer counts when the window server cannot tell the front process`() {
    #expect(FrontWindow(aeroSpace: window(7, pid: 40), front: nil) == .focused(7))
  }
}

@Suite struct ClickedWindowTests {
  func window(_ nativeId: UInt32, pid: Int32) -> ListedWindow {
    ListedWindow(
      id: 100 + nativeId, nativeId: nativeId, layout: "h_tiles", workspace: "1", pid: pid,
      bundleId: nil, appName: "App")
  }

  @Test func `a click in the front app focuses the clicked window at the press`() {
    var clicked = ClickedWindow()
    #expect(clicked.pressed(638, owner: 40, front: 40) == 638)
  }

  @Test func `a click in another app focuses the clicked window once that app is front`() {
    // Process 40 raises all its windows coming front; the window list still has 565 on top
    var clicked = ClickedWindow()
    #expect(clicked.pressed(638, owner: 40, front: 50) == nil)
    #expect(clicked.frontChanged(to: 40, top: 565) == 638)
  }

  @Test func `an app brought front without a click has its topmost window focused`() {
    var clicked = ClickedWindow()
    _ = clicked.pressed(638, owner: 40, front: 40)
    #expect(clicked.frontChanged(to: 50, top: 572) == 572)
  }

  @Test func `a click counts no more once another app came front`() {
    var clicked = ClickedWindow()
    _ = clicked.pressed(638, owner: 40, front: 40)
    _ = clicked.frontChanged(to: 50, top: 572)
    #expect(clicked.frontChanged(to: 40, top: 565) == 565)
  }

  @Test func `a press on no window forgets the click`() {
    var clicked = ClickedWindow()
    _ = clicked.pressed(638, owner: 40, front: 50)
    _ = clicked.pressed(nil, owner: nil, front: 50)
    #expect(clicked.frontChanged(to: 40, top: 565) == 565)
  }

  @Test func `AeroSpace's answer from before a click in the same app tells nothing`() {
    var clicked = ClickedWindow()
    _ = clicked.pressed(638, owner: 40, front: 40)
    #expect(clicked.judge(aeroSpace: window(565, pid: 40), front: 40, top: 638) == .unknown)
  }

  @Test func `AeroSpace naming the clicked window lets its later answers stand`() {
    var clicked = ClickedWindow()
    _ = clicked.pressed(638, owner: 40, front: 40)
    _ = clicked.judge(aeroSpace: window(638, pid: 40), front: 40, top: 638)
    // AeroSpace moved focus within the app; the window list has not caught up yet
    #expect(clicked.judge(aeroSpace: window(565, pid: 40), front: 40, top: 638) == .focused(565))
  }

  @Test func `AeroSpace naming the window now on top after a click stands`() {
    // The clicked window closed, or a key cycled the app's windows
    var clicked = ClickedWindow()
    _ = clicked.pressed(638, owner: 40, front: 40)
    #expect(clicked.judge(aeroSpace: window(565, pid: 40), front: 40, top: 565) == .focused(565))
  }

  @Test func `AeroSpace saying no window is focused, from before a click, tells nothing`() {
    var clicked = ClickedWindow()
    _ = clicked.pressed(638, owner: 40, front: 40)
    #expect(clicked.judge(aeroSpace: nil, front: 40, top: 638) == .unknown)
  }

  @Test func `a key moving focus after a click lets AeroSpace's answer stand`() {
    var clicked = ClickedWindow()
    _ = clicked.pressed(638, owner: 40, front: 40)
    clicked.forget()
    #expect(clicked.judge(aeroSpace: window(565, pid: 40), front: 40, top: 638) == .focused(565))
  }
}
